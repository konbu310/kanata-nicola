[CmdletBinding()]
param(
    [string]$KanataPath,
    [switch]$CheckIme
)

$ErrorActionPreference = 'Stop'

if (-not ('NicolaIme' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class NicolaIme
{
    public enum InputMode { Unavailable, Alphanumeric, Kana }

    private const int JapaneseLanguage = 0x0411;
    private const uint ImeControl = 0x0283;
    private const int GetConversionMode = 0x0001;
    private const int GetOpenStatus = 0x0005;
    private const ulong NativeMode = 0x0001;
    private const uint AbortIfHungOrExited = 0x0022;

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo
    {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public int CaretLeft, CaretTop, CaretRight, CaretBottom;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr processId);

    [DllImport("user32.dll")]
    private static extern bool GetGUIThreadInfo(uint threadId, ref GuiThreadInfo info);

    [DllImport("user32.dll")]
    private static extern IntPtr GetKeyboardLayout(uint threadId);

    [DllImport("imm32.dll")]
    private static extern IntPtr ImmGetDefaultIMEWnd(IntPtr window);

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern IntPtr SendMessageTimeoutW(
        IntPtr window, uint message, IntPtr command, IntPtr parameter,
        uint flags, uint timeout, out UIntPtr result);

    public static InputMode GetInputMode()
    {
        IntPtr foreground = GetForegroundWindow();
        if (foreground == IntPtr.Zero)
            return InputMode.Unavailable;

        uint thread = GetWindowThreadProcessId(foreground, IntPtr.Zero);
        if (thread == 0)
            return InputMode.Unavailable;
        if ((GetKeyboardLayout(thread).ToInt64() & 0xffff) != JapaneseLanguage)
            return InputMode.Alphanumeric;

        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        if (GetGUIThreadInfo(thread, ref info) && info.Focus != IntPtr.Zero && info.Focus != foreground)
        {
            InputMode mode = ReadInputMode(info.Focus);
            if (mode != InputMode.Unavailable)
                return mode;
        }

        return ReadInputMode(foreground);
    }

    private static InputMode ReadInputMode(IntPtr window)
    {
        IntPtr imeWindow = ImmGetDefaultIMEWnd(window);
        if (imeWindow == IntPtr.Zero)
            return InputMode.Unavailable;

        ulong? open = ReadImeValue(imeWindow, GetOpenStatus);
        if (!open.HasValue)
            return InputMode.Unavailable;
        if (open.Value == 0)
            return InputMode.Alphanumeric;

        ulong? mode = ReadImeValue(imeWindow, GetConversionMode);
        if (!mode.HasValue)
            return InputMode.Unavailable;
        return (mode.Value & NativeMode) != 0 ? InputMode.Kana : InputMode.Alphanumeric;
    }

    private static ulong? ReadImeValue(IntPtr imeWindow, int command)
    {
        UIntPtr value;
        IntPtr sent = SendMessageTimeoutW(
            imeWindow, ImeControl, new IntPtr(command), IntPtr.Zero,
            AbortIfHungOrExited, 25, out value);
        return sent == IntPtr.Zero ? (ulong?)null : value.ToUInt64();
    }
}
'@
}

if ($CheckIme) {
    [NicolaIme]::GetInputMode().ToString()
    return
}

if (-not $KanataPath) {
    $commandNames = 'kanata_windows_tty_winIOv2_x64.exe', 'kanata_winIOv2.exe', 'kanata.exe'
    $kanataCommand = Get-Command $commandNames -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $kanataCommand) {
        throw 'Kanata was not found. Run again with -KanataPath <path to the Kanata executable>.'
    }
    $KanataPath = $kanataCommand.Source
}

$KanataPath = (Resolve-Path -LiteralPath $KanataPath).ProviderPath
$processNames = [IO.Path]::GetFileNameWithoutExtension($KanataPath), 'kanata', 'kanata_windows_*'
if (Get-Process -Name $processNames -ErrorAction SilentlyContinue) {
    throw 'Close the already running Kanata instance, then run this script again.'
}

# Pick an available loopback port for this run.
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$listener.Start()
try {
    $port = $listener.LocalEndpoint.Port
}
finally {
    $listener.Stop()
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$kanataArguments = '--cfg', 'nicola.kbd', '--port', "127.0.0.1:$port", '--no-wait'
$kanata = Start-Process -FilePath $KanataPath -WorkingDirectory $projectRoot -ArgumentList $kanataArguments -WindowStyle Hidden -PassThru
$client = $null
$reloadIcon = $null

try {
    $startup = [Diagnostics.Stopwatch]::StartNew()
    $startupError = $null
    while (-not $client -and -not $kanata.HasExited -and $startup.Elapsed.TotalSeconds -lt 8) {
        $connection = [Net.Sockets.TcpClient]::new([Net.Sockets.AddressFamily]::InterNetwork)
        try {
            $attempt = $connection.ConnectAsync([Net.IPAddress]::Loopback, $port)
            if ($attempt.Wait(250)) {
                $client = $connection
            }
        }
        catch {
            $startupError = $_.Exception.GetBaseException().Message
        }
        finally {
            if (-not $client) { $connection.Dispose() }
        }
        if (-not $client) { Start-Sleep -Milliseconds 100 }
    }
    if (-not $client) {
        throw "Could not connect to Kanata on 127.0.0.1:$port. $startupError"
    }

    $stream = $client.GetStream()
    $writer = [IO.StreamWriter]::new($stream, [Text.UTF8Encoding]::new($false))
    $writer.NewLine = [string][char]10
    $writer.AutoFlush = $true
    $reader = [IO.StreamReader]::new($stream)
    $nextMessage = $reader.ReadLineAsync()
    $lastLayer = $null
    $lastMode = $null
    $reportedUnavailable = $false
    Write-Host 'Kanata IME switching is active. Switch this console to alphanumeric input and press Ctrl+C to stop.'

    :watch while (-not $kanata.HasExited) {
        while ($nextMessage.IsCompleted) {
            $line = $nextMessage.GetAwaiter().GetResult()
            if ($null -eq $line) { break watch }
            $message = ConvertFrom-Json -InputObject $line
            if ($message.Error) { throw "Kanata: $($message.Error.msg)" }
            if ($message.ConfigFileReload) {
                $lastLayer = $null
                $text = 'nicola.kbd を再読み込みしました'
                Write-Host $text
                try {
                    if (!$reloadIcon) {
                        Add-Type -AssemblyName System.Windows.Forms
                        $reloadIcon = [System.Windows.Forms.NotifyIcon]::new()
                        $reloadIcon.Icon = [System.Drawing.SystemIcons]::Information
                        $reloadIcon.Text = 'Kanata NICOLA'
                    }
                    $reloadIcon.Visible = $true
                    $hideIconAt = [DateTime]::UtcNow.AddSeconds(8)
                    $reloadIcon.ShowBalloonTip(3000, 'Kanata NICOLA', $text, 'Info')
                }
                catch { Write-Warning "Reload notification failed: $_" }
            }
            if ($message.MessagePush.message -eq 'edit-kanata-config') {
                $configFile = Join-Path $projectRoot 'nicola.kbd'
                Start-Process -FilePath notepad.exe -ArgumentList ('"{0}"' -f $configFile)
            }
            $nextMessage = $reader.ReadLineAsync()
        }

        $mode = [NicolaIme]::GetInputMode().ToString()
        if ($mode -ne $lastMode) {
            Write-Verbose "Foreground input mode: $mode"
            $lastMode = $mode
        }
        if ($mode -eq 'Unavailable' -and -not $reportedUnavailable) {
            Write-Warning 'Windows did not report the foreground IME mode. For IME switching, start this script from a normal Windows terminal with the same privileges as the target app.'
            $reportedUnavailable = $true
        }
        $layer = if ($mode -eq 'Kana') { 'nicola' } else { 'jis' }
        if ($layer -ne $lastLayer) {
            $writer.WriteLine(('{{"ChangeLayer":{{"new":"{0}"}}}}' -f $layer))
            $lastLayer = $layer
        }
        if ($reloadIcon -and $reloadIcon.Visible -and [DateTime]::UtcNow -ge $hideIconAt) {
            $reloadIcon.Visible = $false
        }
        Start-Sleep -Milliseconds 25
    }
    if ($kanata.WaitForExit(100) -and $kanata.ExitCode -ne 0) {
        throw "Kanata exited with code $($kanata.ExitCode)."
    }
}
finally {
    if ($reloadIcon) { $reloadIcon.Dispose() }
    if ($client) { $client.Dispose() }
    if (-not $kanata.HasExited) { Stop-Process -InputObject $kanata -ErrorAction SilentlyContinue }
    $kanata.Dispose()
}

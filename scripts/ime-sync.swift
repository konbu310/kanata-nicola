import Carbon
import Darwin
import Foundation

// Query the selected input mode, not the underlying hardware keyboard layout.
func currentSource() -> String {
    let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
        return ""
    }
    return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
}

func layer(for source: String) -> String {
    switch source {
    case "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese",
         "com.apple.inputmethod.Kotoeri.Japanese",
         "com.google.inputmethod.Japanese.base":
        return "nicola"
    default:
        let japanese = source.hasPrefix("com.apple.inputmethod.Kotoeri.RomajiTyping.") ||
                       source.hasPrefix("com.apple.inputmethod.Kotoeri.Japanese.") ||
                       source.hasPrefix("com.google.inputmethod.Japanese.")
        return japanese && source.hasSuffix("Katakana") ? "nicola" : "jis"
    }
}

func connectToKanata(port: UInt16) -> Int32 {
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    for _ in 0..<100 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 { break }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result == 0 { return fd }
        close(fd)
        usleep(100_000)
    }
    fputs("Cannot connect to Kanata. Stop with Ctrl+C and restart.\n", stderr)
    exit(1)
}

func handleMessage(_ line: Data, lastLayer: inout String?) {
    guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
    if message["ConfigFileReload"] != nil {
        lastLayer = nil
        print("nicola.kbd を再読み込みしました")
        let notification = Process()
        notification.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        notification.arguments = ["-e", #"display notification "nicola.kbd を再読み込みしました" with title "Kanata NICOLA""#]
        do { try notification.run() } catch { print(error) }
    }
    if let error = message["Error"] { print("Kanata error: \(error)") }
    if let push = message["MessagePush"] as? [String: String],
       push["message"] == "edit-kanata-config" {
        let editor = Process()
        editor.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        editor.arguments = ["-t", "nicola.kbd"]
        do { try editor.run() } catch { print(error) }
    }
}

func watch(port: UInt16) throws {
    let fd = connectToKanata(port: port)
    let socketFile = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    signal(SIGPIPE, SIG_IGN)
    var lastLayer: String?
    var pending = Data()
    var bytes = [UInt8](repeating: 0, count: 4096)
    while true {
        let count = bytes.withUnsafeMutableBytes { buffer in
            recv(fd, buffer.baseAddress, buffer.count, MSG_DONTWAIT)
        }
        if count == 0 { return }
        if count < 0 && errno != EAGAIN && errno != EINTR { throw POSIXError(.ECONNRESET) }
        if count > 0 {
            pending.append(contentsOf: bytes.prefix(count))
            while let newline = pending.firstIndex(of: 10) {
                handleMessage(Data(pending[..<newline]), lastLayer: &lastLayer)
                pending.removeSubrange(...newline)
            }
        }

        let source = currentSource()
        let selected = layer(for: source)
        if selected != lastLayer {
            let command = "{\"ChangeLayer\":{\"new\":\"\(selected)\"}}\n"
            try socketFile.write(contentsOf: Data(command.utf8))
            print("\(source) -> \(selected)")
            lastLayer = selected
        }
        // Service input-source change notifications on the main thread.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.025))
    }
}

if CommandLine.arguments.last == "--check" {
    let source = currentSource()
    print("\(source) -> \(layer(for: source))")
} else if let port = UInt16(CommandLine.arguments.last ?? "") {
    try watch(port: port)
} else {
    exit(2)
}

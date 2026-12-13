# Kanata NICOLA

親指シフトの配列とショートカットは、Windows と macOS で共通の [nicola.kbd](nicola.kbd) にまとめています。

| 用途 | Windows | macOS |
| --- | --- | --- |
| 起動 | [Start-Nicola.cmd](Start-Nicola.cmd) | [Start-Nicola.command](Start-Nicola.command) |
| IME 連携・通知 | [scripts/ime-sync.ps1](scripts/ime-sync.ps1) | [scripts/ime-sync.swift](scripts/ime-sync.swift) |

## 起動

- Windows では Kanata を PATH に追加し、Start-Nicola.cmd をダブルクリックします。
- macOS では Kanata、対応する Karabiner VirtualHIDDevice、Swift の開発ツールを用意します。このフォルダで初回に `chmod +x Start-Nicola.command` を実行し、通常ユーザーで Start-Nicola.command を開きます。

起動ファイルが scripts 内の処理を呼び出し、入力モードに合わせて配列を切り替えます。終了するには起動した端末で英数入力に切り替え、Ctrl + C を押します。

## 設定の変更

Ctrl + Alt + E で nicola.kbd を開き、保存後に Ctrl + Alt + R で再読み込みします。macOS では Alt は Option です。起動ファイルや scripts 内のファイルを変更した場合は再起動します。

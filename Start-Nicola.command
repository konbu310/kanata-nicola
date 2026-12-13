#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ $(uname -s) != Darwin || $EUID == 0 ]]; then
    echo "Run this launcher on macOS as your login user, without sudo." >&2
    exit 1
fi

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
kanata=$(command -v kanata) || {
    echo "Install Kanata and its matching Karabiner VirtualHIDDevice driver first." >&2
    exit 1
}
"$kanata" --check --cfg nicola.kbd
if [[ ${1:-} == --check ]]; then
    exec /usr/bin/xcrun swift scripts/ime-sync.swift --check
fi

# Compile before taking control of the keyboard. Keep TIS in the user session.
scratch=$(mktemp -d)
watcher=
cleanup() {
    if [[ -n $watcher ]]; then
        kill "$watcher" 2>/dev/null || true
        wait "$watcher" 2>/dev/null || true
    fi
    rm -f "$scratch/ime-sync"
    rmdir "$scratch"
}
trap cleanup EXIT
/usr/bin/xcrun swiftc -swift-version 5 scripts/ime-sync.swift -o "$scratch/ime-sync"
sudo -v
port=$((49152 + RANDOM % 16384))
"$scratch/ime-sync" "$port" &
watcher=$!
sudo "$kanata" --cfg nicola.kbd --port "127.0.0.1:$port" --no-wait

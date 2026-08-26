#!/bin/bash
# FullMod fan kontrolü yardımcısını kurar. root olarak çalışmalı.
# Kaldırmak için: uninstall-helper.sh (yanında durur).
set -euo pipefail

LABEL="com.fullmod.helper"
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN_DEST="/usr/local/libexec/fullmodd"
PLIST="/Library/LaunchDaemons/$LABEL.plist"

if [ "$(id -u)" -ne 0 ]; then
    echo "Bu betik root olarak çalışmalı." >&2
    exit 1
fi
if [ ! -x "$HERE/fullmodd" ]; then
    echo "Yardımcı ikilisi bulunamadı: $HERE/fullmodd" >&2
    exit 1
fi

mkdir -p /usr/local/libexec
install -m 755 -o root -g wheel "$HERE/fullmodd" "$BIN_DEST"

cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key><array><string>$BIN_DEST</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Background</string>
</dict>
</plist>
PLISTEOF
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

launchctl bootout system/$LABEL 2>/dev/null || true
launchctl bootstrap system "$PLIST"

# Soketin belirmesini bekle.
for _ in $(seq 1 20); do
    [ -S /var/run/fullmod.sock ] && break
    sleep 0.25
done

if [ -S /var/run/fullmod.sock ]; then
    echo "✓ Yardımcı kuruldu ve çalışıyor."
else
    echo "Yardımcı kuruldu ama soket açılmadı; log: log show --predicate 'process == \"fullmodd\"'" >&2
    exit 1
fi

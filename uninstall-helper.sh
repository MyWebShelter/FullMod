#!/bin/bash
# FullMod fan kontrolü yardımcısını tamamen kaldırır ve fanı sistem otomatiğine bırakır.
# install-helper.sh'nin yaptığı her şeyi geri alır.
set -euo pipefail

LABEL="com.fullmod.helper"
PLIST="/Library/LaunchDaemons/$LABEL.plist"

if [ "$(id -u)" -ne 0 ]; then
    echo "Bu betik root olarak çalışmalı." >&2
    exit 1
fi

# bootout SIGTERM yollar; daemon çıkarken fanı otomatiğe döndürür.
launchctl bootout system/$LABEL 2>/dev/null || true
sleep 1

rm -f "$PLIST"
rm -f /usr/local/libexec/fullmodd
rm -f /var/run/fullmod.sock
rmdir /usr/local/libexec 2>/dev/null || true

echo "✓ Yardımcı kaldırıldı, fan sistem kontrolünde."

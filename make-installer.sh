#!/bin/bash
# Tek dosyalık kurulum paketi üretir: dist/FullMod-<sürüm>.pkg
# Çift tıklanınca uygulamayı, root yardımcısını ve girişte başlatmayı kurar.
set -euo pipefail

APP_NAME="FullMod"
BUNDLE_ID="com.fullmod.app"
HELPER_NAME="fullmodd"
VERSION="1.1"
TARGET="arm64-apple-macosx13.0"

ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="$ROOT/Sources"
HELPER_DIR="$ROOT/Helper"
OUT="$ROOT/dist"
STAGE="$OUT/payload"
SCRIPTS="$OUT/scripts"

rm -rf "$OUT"
mkdir -p "$STAGE/Applications" "$SCRIPTS"
APP="$STAGE/Applications/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ Yapım bilgisi üretiliyor…"
cat > "$SRC_DIR/BuildInfo.swift" <<INFO
// build.sh / make-installer.sh tarafından üretilir, elle düzenlemeyin.
enum BuildInfo {
    static let version = "$VERSION"
    static let buildNumber = "$(date +%Y%m%d%H%M)"
    static let date = "$(LC_ALL=tr_TR.UTF-8 date '+%-d %B %Y, %H:%M')"
    static let machine = "$(sysctl -n hw.model) · $(sysctl -n machdep.cpu.brand_string)"
    static let system = "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
}
INFO

echo "→ Uygulama derleniyor (arm64 · Apple Silicon)…"
swiftc -O -target "$TARGET" \
    -framework AppKit -framework IOKit -framework CoreImage -framework QuartzCore \
    -o "$APP/Contents/MacOS/$APP_NAME" "$SRC_DIR"/*.swift

echo "→ Yardımcı derleniyor…"
swiftc -O -target "$TARGET" -framework IOKit \
    -o "$APP/Contents/Resources/$HELPER_NAME" \
    "$HELPER_DIR/main.swift" "$SRC_DIR/SMC.swift"

cp "$ROOT/install-helper.sh" "$ROOT/uninstall-helper.sh" "$APP/Contents/Resources/"
chmod +x "$APP/Contents/Resources/"*.sh

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

echo "→ İmzalanıyor (ad-hoc)…"
codesign --force --sign - --timestamp=none "$APP/Contents/Resources/$HELPER_NAME"
codesign --force --sign - --timestamp=none "$APP"

# Kurulum sonrası betiği: installer bunu root olarak çalıştırır.
cat > "$SCRIPTS/postinstall" <<'POST'
#!/bin/bash
# FullMod kurulum sonrası: fan yardımcısı + girişte başlatma + ilk açılış.
set -uo pipefail
APP="/Applications/FullMod.app"
LOG="/var/log/fullmod-install.log"

say() { echo "$(date '+%H:%M:%S')  $1" >> "$LOG"; }

# Eski sürüm çalışıyorsa kapat.
pkill -x FullMod 2>/dev/null || true

# 1) Fan kontrolü yardımcısı. root gerekiyor, installer zaten root.
if "$APP/Contents/Resources/install-helper.sh" >> "$LOG" 2>&1; then
    say "yardımcı kuruldu"
else
    say "yardımcı kurulamadı, uygulama salt okunur çalışır (fan kademesi pasif)"
fi

# 2) Girişte başlatma ve ilk açılış, oturumdaki kullanıcı adına yapılmalı.
USER_NAME=$(stat -f "%Su" /dev/console 2>/dev/null || echo "")
if [ -n "$USER_NAME" ] && [ "$USER_NAME" != "root" ]; then
    USER_ID=$(id -u "$USER_NAME")
    launchctl asuser "$USER_ID" sudo -u "$USER_NAME" \
        "$APP/Contents/MacOS/FullMod" --install-login-item >> "$LOG" 2>&1 || say "giriş öğesi kurulamadı"
    launchctl asuser "$USER_ID" sudo -u "$USER_NAME" \
        open -a "$APP" >> "$LOG" 2>&1 || say "uygulama başlatılamadı"
    say "kullanıcı: $USER_NAME"
fi

say "bitti"
exit 0
POST
chmod +x "$SCRIPTS/postinstall"

echo "→ Paket üretiliyor…"
pkgbuild \
    --root "$STAGE" \
    --scripts "$SCRIPTS" \
    --identifier "$BUNDLE_ID" \
    --version "$VERSION" \
    --install-location / \
    "$OUT/$APP_NAME-$VERSION.pkg" >/dev/null

rm -rf "$STAGE" "$SCRIPTS"
echo "✓ Hazır: $OUT/$APP_NAME-$VERSION.pkg"
ls -lh "$OUT/$APP_NAME-$VERSION.pkg"

#!/bin/bash
# FullMod'u (uygulama + root yardımcısı) derleyip .app paketi olarak kurar.
set -euo pipefail

APP_NAME="FullMod"
BUNDLE_ID="com.fullmod.app"
HELPER_NAME="fullmodd"
ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="$ROOT/Sources"
HELPER_DIR="$ROOT/Helper"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"
TARGET="arm64-apple-macosx13.0"

rm -rf "$BUILD_DIR"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Hakkında penceresinde gösterilen bilgiler derleme anında gömülür.
echo "→ Yapım bilgisi üretiliyor…"
cat > "$SRC_DIR/BuildInfo.swift" <<INFO
// build.sh tarafından her derlemede yeniden üretilir, elle düzenlemeyin.
enum BuildInfo {
    static let version = "2.0"
    static let buildNumber = "$(date +%Y%m%d%H%M)"
    static let date = "$(LC_ALL=tr_TR.UTF-8 date '+%-d %B %Y, %H:%M')"
    static let machine = "$(sysctl -n hw.model) · $(sysctl -n machdep.cpu.brand_string)"
    static let system = "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
}
INFO

echo "→ Uygulama derleniyor…"
swiftc -O -j10 -swift-version 5 \
    -target "$TARGET" \
    -framework AppKit -framework IOKit -framework CoreImage -framework QuartzCore \
    -framework SystemConfiguration -framework Carbon \
    -o "$APP/Contents/MacOS/$APP_NAME" \
    "$SRC_DIR"/*.swift

echo "→ Yardımcı derleniyor…"
swiftc -O \
    -target "$TARGET" \
    -framework IOKit \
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
    <key>CFBundleShortVersionString</key><string>2.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>Başlatıcı Terminal'de komut çalıştırmak, Temizlik Çöp'ü boşaltmak ve Safari geçmişini silmek için kullanır.</string>
    <key>NSAccessibilityUsageDescription</key><string>Fare tekerleğini çevirmek, kırmızı çarpıyla uygulamayı kapatmak ve pano geçmişinden yapıştırmak için.</string>
</dict>
</plist>
PLIST

# İmza: proje kökünde .sign-identity dosyası varsa (git'e girmez) içindeki sertifika adıyla,
# yoksa ad-hoc. Kendi sertifikanla imzalarsan Erişilebilirlik izni derlemeler arasında kalır.
IDENTITY="-"
if [ -f "$ROOT/.sign-identity" ]; then
    NAME="$(head -1 "$ROOT/.sign-identity")"
    security find-identity -v -p codesigning 2>/dev/null | grep -q "$NAME" && IDENTITY="$NAME"
fi
echo "→ İmzalanıyor ($IDENTITY)…"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP/Contents/Resources/$HELPER_NAME"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP"

echo "→ Eski FanMon kalıntıları temizleniyor…"
launchctl bootout "gui/$(id -u)/com.fanmon.agent" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/com.fanmon.agent.plist"
pkill -x FanMon 2>/dev/null || true
rm -rf /Applications/FanMon.app "$HOME/Applications/FanMon.app"
# Ayarlar yeni bundle kimliğine taşınsın (bir kez).
if defaults read com.fanmon.app >/dev/null 2>&1 && ! defaults read $BUNDLE_ID >/dev/null 2>&1; then
    defaults export com.fanmon.app - | defaults import $BUNDLE_ID -
fi

echo "→ Kuruluyor…"
DEST="/Applications/$APP_NAME.app"
if ! touch /Applications/.fullmod-write-test 2>/dev/null; then
    DEST="$HOME/Applications/$APP_NAME.app"
    mkdir -p "$HOME/Applications"
else
    rm -f /Applications/.fullmod-write-test
fi

pkill -x "$APP_NAME" 2>/dev/null || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"

echo "→ Girişte otomatik başlatma kuruluyor…"
"$DEST/Contents/MacOS/$APP_NAME" --install-login-item

# Launchpad/Spotlight build kopyasini ikinci uygulama gibi gostermesin.
rm -rf "$BUILD_DIR"

echo "✓ Kuruldu: $DEST"
echo "$DEST"

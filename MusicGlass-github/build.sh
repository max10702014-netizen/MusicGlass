#!/bin/bash
# MusicGlass.app 을 만들고 (선택) /Applications 에 복사한다.
#   ./build.sh            → ./MusicGlass.app
#   ./build.sh install    → /Applications/MusicGlass.app 에도 설치
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64   # Apple Silicon 전용
BIN="$(swift build -c release --arch arm64 --show-bin-path)/MusicGlass"

APP="MusicGlass.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MusicGlass"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>MusicGlass</string>
    <key>CFBundleDisplayName</key><string>MusicGlass</string>
    <key>CFBundleIdentifier</key><string>local.personal.musicglass</string>
    <key>CFBundleExecutable</key><string>MusicGlass</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "✅ 빌드 완료: $(pwd)/$APP"

# DMG 만들기 (열면 앱을 Applications 폴더로 끌어다 놓는 창이 나온다)
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f MusicGlass.dmg
hdiutil create -volname "MusicGlass" -srcfolder "$STAGE" -ov -format UDZO MusicGlass.dmg >/dev/null
rm -rf "$STAGE"
echo "✅ DMG 완료: $(pwd)/MusicGlass.dmg"

if [ "${1:-}" = "install" ]; then
    rm -rf "/Applications/$APP"
    cp -R "$APP" /Applications/
    echo "✅ /Applications/$APP 에 설치했어요"
fi

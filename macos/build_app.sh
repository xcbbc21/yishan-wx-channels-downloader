#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="一闪｜视频号下载助手"
BUNDLE_ID="com.yishanlab.wx-channels-downloader"
VERSION="1.0.0"
BUILD_NUM="1"

BUILD_OUT="$SCRIPT_DIR/build"
APP_DIR="$BUILD_OUT/${APP_NAME}.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> 1/5 检查并生成翠鸟品牌图标..."
if [[ ! -f "Assets/AppIcon.icns" || ! -f "Assets/MenuBarIcon.png" || ! -f "Assets/AppIcon_256.png" ]]; then
  swift scripts/generate_icons.swift Assets/yishanlab_kingfisher_light_badge_v2.svg Assets
  rm -rf Assets/AppIcon.iconset
  mkdir -p Assets/AppIcon.iconset
  for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" Assets/AppIcon_1024.png --out "Assets/AppIcon.iconset/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z "$sz2" "$sz2" Assets/AppIcon_1024.png --out "Assets/AppIcon.iconset/icon_${sz}x${sz}@2x.png" >/dev/null
  done
  iconutil -c icns Assets/AppIcon.iconset -o Assets/AppIcon.icns
  rm -rf Assets/AppIcon.iconset
fi

echo "==> 2/5 运行 Swift 单元测试..."
swift run SphCoreTestRunner

echo "==> 3/5 编译 Release 二进制..."
swift build -c release --product YishanChannelsApp
BIN_PATH="$(swift build -c release --show-bin-path)/YishanChannelsApp"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "ERROR: release binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> 4/5 组装 macOS .app 应用包..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/YishanChannelsApp"
chmod +x "$MACOS_DIR/YishanChannelsApp"

cp Assets/AppIcon.icns "$RESOURCES_DIR/AppIcon.icns"
cp Assets/AppIcon_256.png "$RESOURCES_DIR/AppIcon_256.png"
cp Assets/MenuBarIcon.png "$RESOURCES_DIR/MenuBarIcon.png"
cp Assets/MenuBarIcon@2x.png "$RESOURCES_DIR/MenuBarIcon@2x.png"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>YishanChannelsApp</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUM}</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> 5/5 执行 Ad-hoc 签名并校验..."
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "✓ 打包完成: $APP_DIR"

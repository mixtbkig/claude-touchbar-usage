#!/bin/bash
# Build ClaudeUsageBar.app with the Command Line Tools (no Xcode needed),
# install it to ~/Applications, start it, and make it start at login.
#   bash app/build.sh            build + install + start + login item
#   bash app/build.sh --no-login build + install + start only
#   bash app/build.sh --uninstall
set -e
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME="ClaudeUsageBar"
ID="com.mixtbkig.claude-usage-bar"
DEST="$HOME/Applications/$NAME.app"
AGENT="$HOME/Library/LaunchAgents/$ID.plist"

if [ "${1:-}" = "--uninstall" ]; then
  launchctl bootout "gui/$(id -u)/$ID" 2>/dev/null || true
  pkill -x "$NAME" 2>/dev/null || true
  rm -rf "$DEST" "$AGENT"
  echo "已卸载 $NAME"
  exit 0
fi

# The app runs ~/.claude-touchbar/refresh.sh; make sure the helper scripts are there.
bash "$HERE/../install.sh" >/dev/null

command -v swiftc >/dev/null || { echo "缺少 swiftc，请先运行：xcode-select --install"; exit 1; }

BUILD="$(mktemp -d)"
APP="$BUILD/$NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "编译中…"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos10.15" \
  -framework AppKit "$HERE/main.swift" -o "$APP/Contents/MacOS/$NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>Claude Usage Bar</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>10.15</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

# Replace any running copy, then install.
pkill -x "$NAME" 2>/dev/null || true
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
mv "$APP" "$DEST"
rm -rf "$BUILD"
echo "已安装到 $DEST"

if [ "${1:-}" != "--no-login" ]; then
  mkdir -p "$(dirname "$AGENT")"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$ID</string>
  <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-g</string><string>$DEST</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
  launchctl bootout "gui/$(id -u)/$ID" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$AGENT" 2>/dev/null || true
  echo "已设置开机自动启动"
fi

open -g "$DEST"
echo "已启动：看 Touch Bar 右侧的小人，点一下看详情。"

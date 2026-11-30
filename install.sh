#!/bin/bash
# Install claude-usage-bar into ~/.claude-touchbar, hook it into Claude Code's
# status line, and print Touch Bar snippets.
set -e
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${CLAUDE_TOUCHBAR_DIR:-$HOME/.claude-touchbar}"
SETTINGS="${CLAUDE_SETTINGS_FILE:-$HOME/.claude/settings.json}"
js() { osascript -l JavaScript "$DEST/lib/usage.js" "$@"; }

mkdir -p "$DEST/lib"
cp "$SRC/claude-usage-bar.sh" "$SRC/statusline.sh" "$SRC/refresh.sh" "$DEST/"
cp "$SRC/lib/usage.js" "$DEST/lib/"
chmod +x "$DEST/claude-usage-bar.sh" "$DEST/statusline.sh" "$DEST/refresh.sh"
rm -f "$DEST/token"   # left over from an older version; no longer used
echo "已安装到 $DEST"

# Point Claude Code's statusLine at statusline.sh, keeping any previous command.
HOOK="$DEST/statusline.sh"
mkdir -p "$(dirname "$SETTINGS")"
OLD_TEXT="$(cat "$SETTINGS" 2>/dev/null || true)"
OLD_CMD="$(js getstatus "$OLD_TEXT")"
if [ "$OLD_CMD" != "$HOOK" ]; then
  NEW_TEXT="$(js setstatus "$OLD_TEXT" "$HOOK")"
  if [ -z "$NEW_TEXT" ]; then
    echo "⚠️  $SETTINGS 不是合法的 JSON，没有改动。请手动加入："
    echo "  \"statusLine\": { \"type\": \"command\", \"command\": \"$HOOK\" }"
  else
    [ -n "$OLD_TEXT" ] && cp "$SETTINGS" "$SETTINGS.bak-touchbar"
    if [ -n "$OLD_CMD" ]; then
      printf '%s\n' "$OLD_CMD" > "$DEST/previous-statusline"
      echo "你原来的状态栏命令已保留，会照常显示：$OLD_CMD"
    fi
    printf '%s\n' "$NEW_TEXT" > "$SETTINGS"
    echo "已在 $SETTINGS 里接入 Claude Code 状态栏${OLD_TEXT:+（原文件备份为 settings.json.bak-touchbar）}"
  fi
else
  echo "Claude Code 状态栏已接入"
fi

echo
echo "当前显示：$("$DEST/claude-usage-bar.sh" short)"
echo
echo "—— BetterTouchTool：Shell Script 小部件里填这一行 ——"
echo "$DEST/claude-usage-bar.sh short"
echo
echo "—— MTMR：把下面这段加进 ~/Library/Application Support/MTMR/items.json ——"
sed "s#__SCRIPT__#$DEST/claude-usage-bar.sh#" "$SRC/touchbar/mtmr-item.json"

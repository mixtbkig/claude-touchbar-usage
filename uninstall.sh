#!/bin/bash
# Remove claude-usage-bar and restore Claude Code's previous status line.
DEST="${CLAUDE_TOUCHBAR_DIR:-$HOME/.claude-touchbar}"
SETTINGS="${CLAUDE_SETTINGS_FILE:-$HOME/.claude/settings.json}"
js() { osascript -l JavaScript "$DEST/lib/usage.js" "$@"; }
if [ -f "$SETTINGS" ] && [ "$(js getstatus "$(cat "$SETTINGS")")" = "$DEST/statusline.sh" ]; then
  PREV="$(cat "$DEST/previous-statusline" 2>/dev/null)"
  if [ -n "$PREV" ]; then
    js setstatus "$(cat "$SETTINGS")" "$PREV" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
    echo "已恢复原来的状态栏命令：$PREV"
  else
    js unsetstatus "$(cat "$SETTINGS")" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
    echo "已从 $SETTINGS 移除状态栏配置"
  fi
fi
rm -rf "$DEST" "$HOME/Library/Caches/claude-usage-bar"
echo "已卸载。记得删掉 BetterTouchTool / MTMR 里的小部件。"

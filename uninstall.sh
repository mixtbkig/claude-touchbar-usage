#!/bin/bash
# Remove everything: the Touch Bar app, its login item, the helper scripts,
# and restore Claude Code's previous status line.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$HERE/app/build.sh" ] && bash "$HERE/app/build.sh" --uninstall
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
echo "已卸载。如果用过 BetterTouchTool / MTMR 的小部件，记得在里面删掉。"

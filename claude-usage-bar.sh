#!/bin/bash
# claude-usage-bar: print Claude's 5-hour and weekly usage as one short line,
# for a Touch Bar widget (BetterTouchTool / MTMR) or any status bar.
#
# Usage: claude-usage-bar.sh [short|long|5h|7d|json|doctor]
#
# It only reads a local file. The numbers come from Claude Code itself: its
# status line feature hands rate_limits to statusline.sh after every reply, which
# saves them. No tokens, no Keychain, no network requests.

STYLE="${1:-short}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/usage.js"
CACHE_DIR="${CLAUDE_USAGE_CACHE_DIR:-$HOME/Library/Caches/claude-usage-bar}"
CACHE="$CACHE_DIR/usage.json"
SETTINGS="${CLAUDE_SETTINGS_FILE:-$HOME/.claude/settings.json}"
export PATH="$PATH:/usr/bin:/bin:/usr/sbin:/sbin"

js() { osascript -l JavaScript "$LIB" "$@"; }
now_ms() { echo "$(( $(date +%s) * 1000 ))"; }

if [ "$STYLE" = doctor ]; then
  echo "== claude-usage-bar 自检 =="
  CMD="$(js getstatus "$(cat "$SETTINGS" 2>/dev/null)")"
  echo "Claude Code 状态栏配置: ${CMD:-未配置}"
  case "$CMD" in *statusline.sh*) echo "  -> 已接入" ;; *) echo "  -> 未接入，请重新运行 bash install.sh" ;; esac
  echo "Touch Bar App: $(pgrep -x ClaudeUsageBar >/dev/null && echo 运行中 || echo 未运行（bash app/build.sh 安装或 open ~/Applications/ClaudeUsageBar.app 启动）)"
  echo "Claude Code 登录: $(command -v claude >/dev/null && (claude auth status 2>/dev/null | grep -o '"email": *"[^"]*"' | head -1) || echo 未找到 claude 命令)"
  if [ -s "$CACHE_DIR/refresh_error" ]; then
    echo "最近一次后台查询失败: $(head -c 200 "$CACHE_DIR/refresh_error")"
  fi
  if [ -s "$CACHE" ]; then
    AGE=$(( $(date +%s) - $(stat -f %m "$CACHE") ))
    echo "用量文件: $CACHE（$(( AGE / 60 )) 分钟前更新）"
    echo "内容: $(js format "$(cat "$CACHE")" long "$(now_ms)")"
  else
    echo "用量文件: 还没有。打开 Claude Code 发一句话后再看（需要 Pro/Max 订阅登录）。"
  fi
  exit 0
fi

if [ -s "$CACHE" ]; then
  js format "$(cat "$CACHE")" "$STYLE" "$(now_ms)"
else
  echo "Claude ⏳ 等待数据"
fi

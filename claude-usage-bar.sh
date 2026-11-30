#!/bin/bash
# claude-usage-bar: print Claude's 5-hour and weekly usage as one short line,
# for a Touch Bar widget (BetterTouchTool / MTMR) or any status bar.
#
# Usage: claude-usage-bar.sh [short|long|5h|7d|json] [--refresh]
#
# Data comes from the same endpoint Claude Code's /usage uses, authenticated with
# the OAuth token Claude Code keeps in the macOS Keychain. Results are cached so
# the Touch Bar can poll often without hitting the API every time.

STYLE="${1:-short}"
FORCE=0
[ "$2" = "--refresh" ] || [ "$1" = "--refresh" ] && FORCE=1
[ "$STYLE" = "--refresh" ] && STYLE="short"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/usage.js"
CACHE_DIR="${CLAUDE_USAGE_CACHE_DIR:-$HOME/Library/Caches/claude-usage-bar}"
CACHE="$CACHE_DIR/usage.json"
TTL="${CLAUDE_USAGE_TTL:-120}"   # seconds between real API calls
API="https://api.anthropic.com/api/oauth/usage"
export PATH="$PATH:/usr/bin:/bin:/usr/sbin:/sbin"

mkdir -p "$CACHE_DIR"

js() { osascript -l JavaScript "$LIB" "$@"; }
now_ms() { echo "$(( $(date +%s) * 1000 ))"; }
cache_age() {
  [ -f "$CACHE" ] || { echo 999999; return; }
  echo $(( $(date +%s) - $(stat -f %m "$CACHE") ))
}
print_cached() {
  if [ -s "$CACHE" ]; then
    js format "$(cat "$CACHE")" "$STYLE" "$(now_ms)"
    return 0
  fi
  return 1
}

# Fresh enough cache: no network.
if [ "$FORCE" = 0 ] && [ "$(cache_age)" -lt "$TTL" ] && print_cached; then
  exit 0
fi

# 1) Find the OAuth token.
TOKEN="${CLAUDE_CODE_OAUTH_TOKEN:-}"
if [ -z "$TOKEN" ]; then
  CREDS="$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null)"
  if [ -z "$CREDS" ] && [ -f "$HOME/.claude/.credentials.json" ]; then
    CREDS="$(cat "$HOME/.claude/.credentials.json")"
  fi
  TOKEN="$(js token "$CREDS" "$(now_ms)")"
fi

case "$TOKEN" in
  ""|NOTFOUND) print_cached || echo "Claude ⚠️ 未找到登录，先运行 claude 登录"; exit 0 ;;
  EXPIRED)     print_cached || echo "Claude ⏳ 令牌过期，打开 Claude Code 即可刷新"; exit 0 ;;
esac

# 2) Call the usage endpoint. The token goes in via stdin so it never shows in `ps`.
TMP="$(mktemp "$CACHE_DIR/resp.XXXXXX")"
CODE="$(printf 'Authorization: Bearer %s\n' "$TOKEN" | curl -sS -m 8 \
  -o "$TMP" -w '%{http_code}' \
  -H @- \
  -H "anthropic-beta: oauth-2025-04-20" \
  -H "Accept: application/json" \
  "$API" 2>/dev/null)"

if [ "$CODE" = "200" ]; then
  mv "$TMP" "$CACHE"
  print_cached
  exit 0
fi
rm -f "$TMP"

# 3) Failure: fall back to the last good value if we have one.
if [ -s "$CACHE" ]; then
  echo "$(print_cached) ·旧"
  exit 0
fi
case "$CODE" in
  401|403) echo "Claude ⏳ 令牌失效，打开 Claude Code 即可刷新" ;;
  429)     echo "Claude ⏳ 请求太频繁，稍后再试" ;;
  000|"")  echo "Claude ⚠️ 网络不通" ;;
  *)       echo "Claude ⚠️ 接口返回 $CODE" ;;
esac

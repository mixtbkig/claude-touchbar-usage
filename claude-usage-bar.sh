#!/bin/bash
# claude-usage-bar: print Claude's 5-hour and weekly usage as one short line,
# for a Touch Bar widget (BetterTouchTool / MTMR) or any status bar.
#
# Usage: claude-usage-bar.sh [short|long|5h|7d|json|doctor] [--refresh]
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
export PATH="$PATH:/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"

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
if [ "$STYLE" != doctor ] && [ "$FORCE" = 0 ] && [ "$(cache_age)" -lt "$TTL" ] && print_cached; then
  exit 0
fi

# 1) Find the OAuth token.
# Claude Code sends `User-Agent: claude-code/<version>`; mimic it (version cached for a day).
user_agent() {
  local f="$CACHE_DIR/ua" v
  if [ -s "$f" ] && [ $(( $(date +%s) - $(stat -f %m "$f") )) -lt 86400 ]; then cat "$f"; return; fi
  v="$(claude --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
  echo "claude-code/${v:-2.1.0}" | tee "$f"
}
# call_api TOKEN OUTFILE -> prints HTTP status. Token goes via stdin, never in argv.
call_api() {
  printf 'Authorization: Bearer %s\n' "$1" | curl -sS -m 8 -o "$2" -w '%{http_code}' \
    -H @- \
    -H "anthropic-beta: oauth-2025-04-20" \
    -H "User-Agent: $(user_agent)" \
    -H "Accept: application/json" \
    "$API" 2>/dev/null
}

# Keychain services Claude Code may use: the default one, plus any suffixed variant
# (e.g. when CLAUDE_CONFIG_DIR is set). dump-keychain without -d lists names only.
keychain_services() {
  echo "Claude Code-credentials"
  security dump-keychain 2>/dev/null \
    | grep -o '"svce"<blob>="Claude Code-credentials[^"]*"' \
    | sed 's/^"svce"<blob>="//; s/"$//' | sort -u
}
read_creds() {
  local svc v
  while IFS= read -r svc; do
    v="$(security find-generic-password -s "$svc" -w 2>/dev/null)"
    if [ -n "$v" ]; then printf '%s' "$v"; return 0; fi
  done < <(keychain_services | awk '!seen[$0]++')
  for f in "${CLAUDE_CONFIG_DIR:-}/.credentials.json" "$HOME/.claude/.credentials.json" "$HOME/.config/claude/.credentials.json"; do
    [ -f "$f" ] && { cat "$f"; return 0; }
  done
  return 1
}

if [ "$STYLE" = "doctor" ]; then
  echo "== claude-usage-bar 自检 =="
  echo "claude 命令: $(command -v claude || echo 未找到)"
  echo "钥匙串里的 Claude 条目:"
  security dump-keychain 2>/dev/null | grep -o '"svce"<blob>="[^"]*[Cc]laude[^"]*"' | sed 's/^"svce"<blob>=/  /' | sort -u
  CREDS="$(read_creds)"
  if [ -z "$CREDS" ]; then
    echo "读取凭证: 失败（钥匙串和 ~/.claude/.credentials.json 都没有）"
  else
    echo "读取凭证: 成功，${#CREDS} 字节，顶层字段: $(printf '%s' "$CREDS" | grep -o '"[A-Za-z_]*":' | head -5 | tr '\n' ' ')"
    T="$(js token "$CREDS" "$(now_ms)")"
    case "$T" in
      NOTFOUND|EXPIRED|"") echo "令牌: ${T:-空}" ;;
      *) echo "令牌: 正常（${T:0:10}…）"
         echo "过期时间: $(printf '%s' "$CREDS" | grep -oE '"expiresAt": *[0-9]+' | grep -oE '[0-9]+$' | sed 's/...$//' | xargs -I{} date -r {} '+%Y-%m-%d %H:%M' 2>/dev/null)"
         echo "User-Agent: $(user_agent)"
         B="$(mktemp)"; C="$(call_api "$T" "$B")"
         echo "接口返回: HTTP $C"
         [ "$C" != 200 ] && echo "返回内容: $(head -c 300 "$B")"
         rm -f "$B" ;;
    esac
  fi
  exit 0
fi

TOKEN="${CLAUDE_CODE_OAUTH_TOKEN:-}"
if [ -z "$TOKEN" ]; then
  CREDS="$(read_creds)"
  TOKEN="$(js token "$CREDS" "$(now_ms)")"
fi

case "$TOKEN" in
  ""|NOTFOUND) print_cached || echo "Claude ⚠️ 未找到登录，先运行 claude 登录"; exit 0 ;;
  EXPIRED)     print_cached || echo "Claude ⏳ 令牌过期，打开 Claude Code 即可刷新"; exit 0 ;;
esac

# 2) Call the usage endpoint. The token goes in via stdin so it never shows in `ps`.
TMP="$(mktemp "$CACHE_DIR/resp.XXXXXX")"
CODE="$(call_api "$TOKEN" "$TMP")"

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

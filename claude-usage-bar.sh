#!/bin/bash
# claude-usage-bar: print Claude's 5-hour and weekly usage as one short line,
# for a Touch Bar widget (BetterTouchTool / MTMR) or any status bar.
#
# Usage: claude-usage-bar.sh [short|long|5h|7d|json|doctor] [--refresh]
#
# Data source, first one available wins:
#   1. A long-lived token from `claude setup-token`, saved in ~/.claude-touchbar/token
#      (or $CLAUDE_USAGE_TOKEN). It cannot call the usage endpoint, so the script sends
#      the smallest possible message (Haiku, max_tokens 1) and reads the usage
#      percentages from the response headers. Separate from any login: it neither
#      logs out Claude Code nor the desktop app, and needs no Keychain access.
#   2. Claude Code's own login from the Keychain, via the endpoint behind /usage.
#      Only used when no token file exists; may trigger a Keychain prompt.

STYLE="${1:-short}"
FORCE=0
[ "$2" = "--refresh" ] || [ "$1" = "--refresh" ] && FORCE=1
[ "$STYLE" = "--refresh" ] && STYLE="short"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/usage.js"
CACHE_DIR="${CLAUDE_USAGE_CACHE_DIR:-$HOME/Library/Caches/claude-usage-bar}"
CACHE="$CACHE_DIR/usage.json"
TOKEN_FILE="${CLAUDE_USAGE_TOKEN_FILE:-$HOME/.claude-touchbar/token}"
TTL="${CLAUDE_USAGE_TTL:-300}"   # seconds between real API calls
MODEL="${CLAUDE_USAGE_MODEL:-claude-haiku-4-5}"
API="https://api.anthropic.com"
export PATH="$PATH:/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"

mkdir -p "$CACHE_DIR"

js() { osascript -l JavaScript "$LIB" "$@"; }
now_ms() { echo "$(( $(date +%s) * 1000 ))"; }
mtime() { stat -f %m "$1"; }
cache_age() {
  [ -f "$CACHE" ] || { echo 999999; return; }
  echo $(( $(date +%s) - $(mtime "$CACHE") ))
}
print_cached() {
  [ -s "$CACHE" ] || return 1
  js format "$(cat "$CACHE")" "$STYLE" "$(now_ms)"
}

# Fresh enough cache: no network.
if [ "$STYLE" != doctor ] && [ "$FORCE" = 0 ] && [ "$(cache_age)" -lt "$TTL" ] && print_cached; then
  exit 0
fi

# ----------------------------------------------- source 1: setup-token file
saved_token() {
  if [ -n "${CLAUDE_USAGE_TOKEN:-}" ]; then printf '%s' "$CLAUDE_USAGE_TOKEN"; return 0; fi
  [ -s "$TOKEN_FILE" ] && tr -d ' \n\r' < "$TOKEN_FILE"
}
fetch_token() {   # fetch_token TOKEN OUTFILE -> HTTP status; writes usage JSON on 200
  local hdr body code u
  hdr="$(mktemp "$CACHE_DIR/hdr.XXXXXX")"; body="$(mktemp "$CACHE_DIR/body.XXXXXX")"
  code="$(printf 'Authorization: Bearer %s\n' "$1" | curl -sS -m 15 -D "$hdr" -o "$body" -w '%{http_code}' \
    -H @- \
    -H "anthropic-version: 2023-06-01" \
    -H "anthropic-beta: oauth-2025-04-20" \
    -H "content-type: application/json" \
    -d "{\"model\":\"$MODEL\",\"max_tokens\":1,\"messages\":[{\"role\":\"user\",\"content\":\".\"}]}" \
    "$API/v1/messages" 2>/dev/null)"
  u="$(js headers "$(cat "$hdr")")"
  if [ -n "$u" ]; then printf '%s' "$u" > "$2"; code=200
  elif [ "$code" = 200 ]; then code=NOHEADERS; fi
  [ "$code" != 200 ] && cp "$body" "$CACHE_DIR/last_error" 2>/dev/null
  rm -f "$hdr" "$body"
  echo "${code:-000}"
}

# ------------------------------------------- source 2: Claude Code's login
user_agent() {   # Claude Code sends claude-code/<version>; version cached for a day
  local f="$CACHE_DIR/ua" v
  if [ -s "$f" ] && [ $(( $(date +%s) - $(mtime "$f") )) -lt 86400 ]; then cat "$f"; return; fi
  v="$(claude --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
  echo "claude-code/${v:-2.1.0}" | tee "$f"
}
read_creds() {
  local f
  security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null && return 0
  for f in "${CLAUDE_CONFIG_DIR:-}/.credentials.json" "$HOME/.claude/.credentials.json"; do
    [ -f "$f" ] && { cat "$f"; return 0; }
  done
  return 1
}
fetch_oauth() {   # fetch_oauth OUTFILE -> HTTP status, or NOTFOUND / EXPIRED
  local tok
  tok="$(js token "$(read_creds)" "$(now_ms)")"
  case "$tok" in ""|NOTFOUND) echo NOTFOUND; return ;; EXPIRED) echo EXPIRED; return ;; esac
  printf 'Authorization: Bearer %s\n' "$tok" | curl -sS -m 8 -o "$1" -w '%{http_code}' \
    -H @- \
    -H "anthropic-beta: oauth-2025-04-20" \
    -H "User-Agent: $(user_agent)" \
    -H "Accept: application/json" \
    "$API/api/oauth/usage" 2>/dev/null
}

# ------------------------------------------------------------------- doctor
if [ "$STYLE" = "doctor" ]; then
  echo "== claude-usage-bar 自检 =="
  TK="$(saved_token)"
  if [ -n "$TK" ]; then
    echo "长期令牌: 已保存（${TK:0:14}…）"
    B="$(mktemp)"; C="$(fetch_token "$TK" "$B")"
    echo "请求结果: $C"
    if [ "$C" = 200 ]; then
      cp "$B" "$CACHE"
      echo "用量: $(js format "$(cat "$B")" long "$(now_ms)")"
    else
      echo "返回内容: $(head -c 300 "$CACHE_DIR/last_error" 2>/dev/null)"
    fi
    rm -f "$B"
  else
    echo "长期令牌: 未保存（$TOKEN_FILE）。按 README 运行 claude setup-token 后保存。"
    echo "Claude Code 命令: $(command -v claude || echo 未找到)"
    B="$(mktemp)"; C="$(fetch_oauth "$B")"
    echo "Claude Code 登录: $C"
    [ "$C" = 200 ] && echo "用量: $(js format "$(cat "$B")" long "$(now_ms)")" || echo "返回内容: $(head -c 300 "$B")"
    rm -f "$B"
  fi
  exit 0
fi

# --------------------------------------------------------------------- main
TMP="$(mktemp "$CACHE_DIR/resp.XXXXXX")"
TK="$(saved_token)"
if [ -n "$TK" ]; then
  CODE="$(fetch_token "$TK" "$TMP")"
else
  CODE="$(fetch_oauth "$TMP")"
fi

if [ "$CODE" = 200 ]; then
  mv "$TMP" "$CACHE"
  print_cached
  exit 0
fi
rm -f "$TMP"

# Failure: fall back to the last good value if we have one.
if [ -s "$CACHE" ]; then
  echo "$(print_cached) ·旧"
  exit 0
fi
case "$CODE" in
  NOTFOUND)  echo "Claude ⚠️ 未设置令牌，见 README 第一步" ;;
  EXPIRED)   echo "Claude ⏳ 登录已过期，建议改用长期令牌" ;;
  401|403)   echo "Claude ⚠️ 令牌无效 ($CODE)，运行 doctor 查看" ;;
  429)       echo "Claude ⏳ 请求太频繁，稍后再试" ;;
  000|"")    echo "Claude ⚠️ 网络不通" ;;
  *)         echo "Claude ⚠️ 出错 ($CODE)，运行 doctor 查看" ;;
esac

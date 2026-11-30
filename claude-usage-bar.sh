#!/bin/bash
# claude-usage-bar: print Claude's 5-hour and weekly usage as one short line,
# for a Touch Bar widget (BetterTouchTool / MTMR) or any status bar.
#
# Usage: claude-usage-bar.sh [short|long|5h|7d|json|doctor] [--refresh]
#
# Two data sources, tried in this order (override with CLAUDE_USAGE_SOURCE=web|oauth):
#   web   - the claude.ai usage page, using the login of the Claude desktop app
#           (its sessionKey cookie), or a sessionKey you saved yourself.
#   oauth - the endpoint behind Claude Code's /usage, using Claude Code's token.
# Neither one logs anything in or out; both only read. Results are cached.

STYLE="${1:-short}"
FORCE=0
[ "$2" = "--refresh" ] || [ "$1" = "--refresh" ] && FORCE=1
[ "$STYLE" = "--refresh" ] && STYLE="short"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/usage.js"
CACHE_DIR="${CLAUDE_USAGE_CACHE_DIR:-$HOME/Library/Caches/claude-usage-bar}"
CACHE="$CACHE_DIR/usage.json"
TTL="${CLAUDE_USAGE_TTL:-120}"   # seconds between real API calls
SOURCE="${CLAUDE_USAGE_SOURCE:-auto}"
OAUTH_API="https://api.anthropic.com/api/oauth/usage"
WEB="https://claude.ai"
APP_DIR="${CLAUDE_APP_DIR:-$HOME/Library/Application Support/Claude}"
KEY_FILE="${CLAUDE_SESSION_KEY_FILE:-$HOME/.claude-touchbar/session_key}"
BROWSER_UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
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

# ---------------------------------------------------------------- web source
# Chromium/Electron cookie: "v10" + AES-128-CBC(key = PBKDF2-SHA1(safe-storage
# password, "saltysalt", 1003), iv = 16 spaces). Newer cookie DBs (meta version
# >= 24) prefix the plaintext with a 32-byte hash of the domain.
cookie_db() {
  local f
  for f in "$APP_DIR/Cookies" "$APP_DIR/Network/Cookies"; do
    [ -f "$f" ] && { echo "$f"; return 0; }
  done
  return 1
}
CK_KEY=""
read_app_cookie() {   # read_app_cookie NAME -> value
  local db hex ver pw
  db="$(cookie_db)" || return 1
  hex="$(sqlite3 "file:$db?immutable=1" "select hex(encrypted_value) from cookies where host_key like '%claude.ai' and name='$1' order by length(host_key) desc limit 1;" 2>/dev/null)"
  [ -n "$hex" ] || return 1
  if [ -z "$CK_KEY" ]; then
    pw="$(security find-generic-password -s "Claude Safe Storage" -w 2>/dev/null)" || return 1
    CK_KEY="$(js cookiekey "$pw")"
  fi
  ver="$(sqlite3 "file:$db?immutable=1" "select value from meta where key='version';" 2>/dev/null)"
  case "$hex" in 763130*|763131*) hex="${hex:6}" ;; *) return 1 ;; esac
  printf '%s' "$hex" | xxd -r -p \
    | openssl enc -d -aes-128-cbc -K "$CK_KEY" -iv 20202020202020202020202020202020 2>/dev/null \
    | { if [ "${ver:-0}" -ge 24 ]; then tail -c +33; else cat; fi; }
}
session_key() {
  if [ -n "${CLAUDE_SESSION_KEY:-}" ]; then printf '%s' "$CLAUDE_SESSION_KEY"; return 0; fi
  if [ -s "$KEY_FILE" ]; then tr -d ' \n\r' < "$KEY_FILE"; return 0; fi
  read_app_cookie sessionKey
}
web_get() {   # web_get SESSIONKEY PATH OUTFILE -> HTTP status; cookie passed via stdin config
  printf 'header = "Cookie: sessionKey=%s"\n' "$1" | curl -sS -m 8 -K - -o "$3" -w '%{http_code}' \
    -H "User-Agent: $BROWSER_UA" -H "Accept: application/json" -H "Referer: $WEB/settings/usage" \
    "$WEB$2" 2>/dev/null
}
fetch_web() {   # fetch_web OUTFILE -> HTTP status, or NOSESSION
  local sk org t code
  sk="$(session_key)"
  [ -n "$sk" ] || { echo NOSESSION; return; }
  org="${CLAUDE_ORG_ID:-}"
  [ -n "$org" ] || org="$(cat "$CACHE_DIR/org" 2>/dev/null)"
  [ -n "$org" ] || org="$(read_app_cookie lastActiveOrg 2>/dev/null)"
  if [ -z "$org" ]; then
    t="$(mktemp "$CACHE_DIR/org.XXXXXX")"
    code="$(web_get "$sk" /api/organizations "$t")"
    [ "$code" = 200 ] && org="$(js pickorg "$(cat "$t")")"
    rm -f "$t"
    [ -n "$org" ] || { echo "${code:-000}"; return; }
  fi
  code="$(web_get "$sk" "/api/organizations/$org/usage" "$1")"
  if [ "$code" = 200 ]; then echo "$org" > "$CACHE_DIR/org"
  elif [ "$code" = 403 ] || [ "$code" = 404 ]; then rm -f "$CACHE_DIR/org"; fi
  echo "$code"
}

# -------------------------------------------------------------- oauth source
user_agent() {   # Claude Code sends claude-code/<version>; version cached for a day
  local f="$CACHE_DIR/ua" v
  if [ -s "$f" ] && [ $(( $(date +%s) - $(mtime "$f") )) -lt 86400 ]; then cat "$f"; return; fi
  v="$(claude --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
  echo "claude-code/${v:-2.1.0}" | tee "$f"
}
keychain_services() {
  echo "Claude Code-credentials"
  security dump-keychain 2>/dev/null \
    | grep -o '"svce"<blob>="Claude Code-credentials[^"]*"' \
    | sed 's/^"svce"<blob>="//; s/"$//' | sort -u
}
read_creds() {
  local svc v f
  while IFS= read -r svc; do
    v="$(security find-generic-password -s "$svc" -w 2>/dev/null)"
    if [ -n "$v" ]; then printf '%s' "$v"; return 0; fi
  done < <(keychain_services | awk '!seen[$0]++')
  for f in "${CLAUDE_CONFIG_DIR:-}/.credentials.json" "$HOME/.claude/.credentials.json"; do
    [ -f "$f" ] && { cat "$f"; return 0; }
  done
  return 1
}
oauth_token() {
  if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]; then echo "$CLAUDE_CODE_OAUTH_TOKEN"; return; fi
  js token "$(read_creds)" "$(now_ms)"
}
fetch_oauth() {   # fetch_oauth OUTFILE -> HTTP status, or NOTFOUND / EXPIRED
  local tok
  tok="$(oauth_token)"
  case "$tok" in ""|NOTFOUND) echo NOTFOUND; return ;; EXPIRED) echo EXPIRED; return ;; esac
  printf 'Authorization: Bearer %s\n' "$tok" | curl -sS -m 8 -o "$1" -w '%{http_code}' \
    -H @- \
    -H "anthropic-beta: oauth-2025-04-20" \
    -H "User-Agent: $(user_agent)" \
    -H "Accept: application/json" \
    "$OAUTH_API" 2>/dev/null
}

# ------------------------------------------------------------------- doctor
if [ "$STYLE" = "doctor" ]; then
  echo "== claude-usage-bar 自检 =="
  echo "[Claude 客户端 / 网页登录]"
  if [ -n "${CLAUDE_SESSION_KEY:-}" ]; then echo "  sessionKey 来源: 环境变量"
  elif [ -s "$KEY_FILE" ]; then echo "  sessionKey 来源: $KEY_FILE"
  else
    echo "  Cookie 数据库: $(cookie_db || echo "未找到（$APP_DIR）")"
    echo "  钥匙串 Claude Safe Storage: $(security find-generic-password -s "Claude Safe Storage" >/dev/null 2>&1 && echo 有 || echo 没有)"
  fi
  SK="$(session_key)"
  if [ -n "$SK" ]; then
    echo "  sessionKey: 读取成功（${SK:0:12}…）"
    B="$(mktemp)"; C="$(fetch_web "$B")"
    echo "  用量接口: HTTP $C"
    if [ "$C" = 200 ]; then echo "  结果: $(js format "$(cat "$B")" long "$(now_ms)")"
    else echo "  返回内容: $(head -c 200 "$B")"; fi
    rm -f "$B"
  else
    echo "  sessionKey: 读取失败"
  fi
  echo "[Claude Code]"
  echo "  claude 命令: $(command -v claude || echo 未找到)"
  T="$(oauth_token)"
  case "$T" in
    NOTFOUND|EXPIRED|"") echo "  令牌: ${T:-空}" ;;
    *) echo "  令牌: 读取成功（${T:0:10}…）"
       B="$(mktemp)"; C="$(fetch_oauth "$B")"
       echo "  用量接口: HTTP $C"
       [ "$C" = 200 ] || echo "  返回内容: $(head -c 200 "$B")"
       rm -f "$B" ;;
  esac
  exit 0
fi

# --------------------------------------------------------------------- main
TMP="$(mktemp "$CACHE_DIR/resp.XXXXXX")"
WEB_CODE="-"; OAUTH_CODE="-"
if [ "$SOURCE" != oauth ]; then
  WEB_CODE="$(fetch_web "$TMP")"
fi
if [ "$WEB_CODE" != 200 ] && [ "$SOURCE" != web ]; then
  OAUTH_CODE="$(fetch_oauth "$TMP")"
fi

if [ "$WEB_CODE" = 200 ] || [ "$OAUTH_CODE" = 200 ]; then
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
case "$WEB_CODE/$OAUTH_CODE" in
  */429|429/*)                    echo "Claude ⏳ 请求太频繁，稍后再试" ;;
  NOSESSION/NOTFOUND|NOSESSION/-) echo "Claude ⚠️ 未找到登录，先登录 Claude 客户端" ;;
  */000|000/*)                    echo "Claude ⚠️ 网络不通" ;;
  NOSESSION/EXPIRED)              echo "Claude ⏳ 登录已过期，打开 Claude 客户端即可" ;;
  *)                              echo "Claude ⚠️ 登录失效 ($WEB_CODE/$OAUTH_CODE)，运行 doctor 查看" ;;
esac

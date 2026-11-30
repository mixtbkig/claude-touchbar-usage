#!/bin/bash
# End-to-end test of claude-usage-bar.sh on Linux/CI, with shims standing in for
# the macOS tools (osascript -> node, security, curl, BSD stat, sqlite3, xxd).
# Needs: bash, node, python3, openssl.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
SHIM="$T/bin"; mkdir -p "$SHIM"
export HOME="$T/home"; mkdir -p "$HOME"
export CLAUDE_USAGE_CACHE_DIR="$T/cache" CLAUDE_APP_DIR="$T/app"
unset CLAUDE_CODE_OAUTH_TOKEN CLAUDE_SESSION_KEY CLAUDE_ORG_ID CLAUDE_USAGE_SOURCE

cat > "$SHIM/osascript" <<'S'
#!/bin/bash
shift 2; lib="$1"; shift
node -e 'const m=require(process.argv[1]); console.log(m.run(process.argv.slice(2)))' "$lib" "$@"
S
cat > "$SHIM/security" <<'S'
#!/bin/bash
# FAKE_SVC: service the Claude Code creds live under; FAKE_HEX=1 returns them hex-encoded
svc_name="${FAKE_SVC:-Claude Code-credentials}"
if [ "$1" = dump-keychain ]; then
  [ -f "$FAKE_CREDS" ] && echo "    \"svce\"<blob>=\"$svc_name\""; exit 0
fi
if [ "$3" = "Claude Safe Storage" ]; then
  [ -n "${FAKE_SAFE:-}" ] || exit 44
  [ "${4:-}" = -w ] && printf '%s\n' "$FAKE_SAFE"; exit 0
fi
[ "$3" = "$svc_name" ] && [ -f "$FAKE_CREDS" ] || exit 44
if [ "${FAKE_HEX:-0}" = 1 ]; then od -An -tx1 "$FAKE_CREDS" | tr -d ' \n'; else cat "$FAKE_CREDS"; fi
S
cat > "$SHIM/curl" <<'S'
#!/bin/bash
# Records stdin + args per endpoint; serves $FAKE_DIR/<name>.body with status from <name>.code
stdin="$(cat)"; args="$*"
out=""; url=""; while [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; url="$1"; shift; done
case "$url" in
  */api/oauth/usage) n=oauth ;;
  */api/organizations) n=orgs ;;
  */api/organizations/*/usage) n=web; echo "$url" > "$FAKE_DIR/web.url" ;;
  *) n=unknown ;;
esac
printf '%s' "$stdin" > "$FAKE_DIR/$n.stdin"; echo "$args" > "$FAKE_DIR/$n.args"
cat "$FAKE_DIR/$n.body" > "$out" 2>/dev/null; cat "$FAKE_DIR/$n.code" 2>/dev/null || printf 000
S
cat > "$SHIM/stat" <<'S'
#!/bin/bash
[ "$1" = "-f" ] && exec /usr/bin/stat -c %Y "$3"; exec /usr/bin/stat "$@"
S
cat > "$SHIM/sqlite3" <<'S'
#!/usr/bin/env python3
import sqlite3, sys
db = sys.argv[1].split("?")[0].removeprefix("file:")
for row in sqlite3.connect(db).execute(sys.argv[2]):
    print("|".join(str(c) for c in row))
S
cat > "$SHIM/xxd" <<'S'
#!/usr/bin/env python3
import sys
sys.stdout.buffer.write(bytes.fromhex(sys.stdin.read().strip()))
S
chmod +x "$SHIM"/*
export PATH="$SHIM:$PATH" FAKE_CREDS="$T/creds" FAKE_DIR="$T/fake"
mkdir -p "$FAKE_DIR"
respond() { printf '%s' "$2" > "$FAKE_DIR/$1.code"; printf '%s' "$3" > "$FAKE_DIR/$1.body"; }
reset() { rm -rf "$CLAUDE_USAGE_CACHE_DIR" "$FAKE_DIR"; mkdir -p "$FAKE_DIR"; }

fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1 -> $2"; else echo "FAIL $1: got [$2] want [$3]"; fail=1; fi; }
far=$(( ($(date +%s) + 3600) * 1000 ))
USAGE='{"five_hour":{"utilization":12.0,"resets_at":null},"seven_day":{"utilization":55.2,"resets_at":null}}'
USAGE2='{"five_hour":{"utilization":80,"resets_at":null},"seven_day":{"utilization":3,"resets_at":null}}'
BAR="$ROOT/claude-usage-bar.sh"

# ---- Claude Code OAuth source -------------------------------------------
reset
check "no creds" "$("$BAR")" "Claude ⚠️ 未找到登录，先登录 Claude 客户端"

echo "{\"claudeAiOauth\":{\"accessToken\":\"tok\",\"expiresAt\":1}}" > "$FAKE_CREDS"
check "expired" "$("$BAR")" "Claude ⏳ 登录已过期，打开 Claude 客户端即可"

echo "{\"claudeAiOauth\":{\"accessToken\":\"tok-123\",\"expiresAt\":$far}}" > "$FAKE_CREDS"
respond oauth 200 "$USAGE"
check "oauth ok" "$("$BAR")" "🟢 5h 12% · 周 55%"
check "token via stdin" "$(cat "$FAKE_DIR/oauth.stdin")" "Authorization: Bearer tok-123"
grep -q 'tok-123' "$FAKE_DIR/oauth.args" && { echo "FAIL token leaked in argv"; fail=1; } || echo "ok   token not in argv"
grep -q 'anthropic-beta: oauth-2025-04-20' "$FAKE_DIR/oauth.args" && echo "ok   beta header" || { echo "FAIL beta header"; fail=1; }
grep -q 'User-Agent: claude-code/' "$FAKE_DIR/oauth.args" && echo "ok   UA header" || { echo "FAIL UA header"; fail=1; }

rm -f "$FAKE_DIR/oauth.args"
check "cached 5h style" "$("$BAR" 5h)" "🟢 5h 12%"
[ -f "$FAKE_DIR/oauth.args" ] && { echo "FAIL cache bypassed"; fail=1; } || echo "ok   served from cache"

respond oauth 429 ""
check "stale on 429" "$("$BAR" short --refresh)" "🟢 5h 12% · 周 55% ·旧"

rm -rf "$CLAUDE_USAGE_CACHE_DIR"; respond oauth 401 '{"type":"error"}'
check "401" "$("$BAR")" "Claude ⚠️ 登录失效 (NOSESSION/401)，运行 doctor 查看"

reset; respond oauth 200 "$USAGE"
check "suffixed+hex" "$(FAKE_SVC="Claude Code-credentials-1a2b3c" FAKE_HEX=1 "$BAR")" "🟢 5h 12% · 周 55%"

# ---- desktop app cookie source -----------------------------------------
reset
SAFE="c2FmZS1zdG9yYWdlLXB3ZA=="
mkdir -p "$CLAUDE_APP_DIR"
python3 - "$CLAUDE_APP_DIR/Cookies" "$SAFE" <<'PY'
import hashlib, sqlite3, subprocess, sys
db, pw = sys.argv[1], sys.argv[2]
key = hashlib.pbkdf2_hmac("sha1", pw.encode(), b"saltysalt", 1003, 16).hex()
def enc(host, val):  # Chromium meta version 24: 32-byte sha256(host) prefix
    plain = hashlib.sha256(host.encode()).digest() + val.encode()
    ct = subprocess.run(["openssl", "enc", "-aes-128-cbc", "-K", key, "-iv", "20" * 16],
                        input=plain, capture_output=True, check=True).stdout
    return b"v10" + ct
c = sqlite3.connect(db)
c.execute("create table meta(key text, value text)")
c.execute("insert into meta values('version','24')")
c.execute("create table cookies(host_key text, name text, encrypted_value blob)")
c.execute("insert into cookies values('.claude.ai','sessionKey',?)", (enc(".claude.ai", "sk-ant-sid01-SECRET"),))
c.execute("insert into cookies values('.example.com','sessionKey',?)", (b"v10junk",))
c.commit()
PY
rm -f "$FAKE_CREDS"
respond orgs 200 '[{"uuid":"org-api","capabilities":["api"]},{"uuid":"org-max","capabilities":["chat","claude_max"]}]'
respond web 200 "$USAGE2"
check "no safe storage" "$("$BAR")" "Claude ⚠️ 未找到登录，先登录 Claude 客户端"
export FAKE_SAFE="$SAFE"
check "web ok" "$("$BAR" --refresh)" "🟡 5h 80% · 周 3%"
check "web url org" "$(cat "$FAKE_DIR/web.url")" "https://claude.ai/api/organizations/org-max/usage"
grep -q 'Cookie: sessionKey=sk-ant-sid01-SECRET' "$FAKE_DIR/web.stdin" && echo "ok   cookie via stdin" || { echo "FAIL cookie"; fail=1; }
grep -q SECRET "$FAKE_DIR/web.args" && { echo "FAIL cookie in argv"; fail=1; } || echo "ok   cookie not in argv"
check "org cached" "$(cat "$CLAUDE_USAGE_CACHE_DIR/org")" "org-max"
rm -f "$FAKE_DIR/orgs.args"; "$BAR" --refresh >/dev/null
[ -f "$FAKE_DIR/orgs.args" ] && { echo "FAIL org refetched"; fail=1; } || echo "ok   org not refetched"

# web fails -> falls back to Claude Code oauth
rm -rf "$CLAUDE_USAGE_CACHE_DIR"; respond web 401 '{}'; respond oauth 200 "$USAGE"
echo "{\"claudeAiOauth\":{\"accessToken\":\"tok-123\",\"expiresAt\":$far}}" > "$FAKE_CREDS"
check "fallback to oauth" "$("$BAR")" "🟢 5h 12% · 周 55%"

# manual sessionKey file wins over the app cookie
rm -rf "$CLAUDE_USAGE_CACHE_DIR"; respond web 200 "$USAGE2"
mkdir -p "$HOME/.claude-touchbar"; echo " sk-manual " > "$HOME/.claude-touchbar/session_key"
check "manual key" "$("$BAR")" "🟡 5h 80% · 周 3%"
grep -q 'sessionKey=sk-manual"' "$FAKE_DIR/web.stdin" && echo "ok   manual key used" || { echo "FAIL manual key"; fail=1; }
rm -f "$HOME/.claude-touchbar/session_key"

# doctor
"$BAR" doctor | grep -q "结果: 🟡 5h 80%" && echo "ok   doctor web" || { echo "FAIL doctor web"; "$BAR" doctor; fail=1; }

# env token, oauth only
reset; rm -f "$FAKE_CREDS"; respond oauth 200 "$USAGE"
check "env token" "$(CLAUDE_USAGE_SOURCE=oauth CLAUDE_CODE_OAUTH_TOKEN=envtok "$BAR")" "🟢 5h 12% · 周 55%"

[ $fail = 0 ] && echo "all passed" || { echo "FAILED"; exit 1; }

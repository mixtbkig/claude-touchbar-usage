#!/bin/bash
# End-to-end test of claude-usage-bar.sh on Linux/CI, with shims standing in for
# the macOS tools (osascript -> node, security, curl, BSD stat).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
SHIM="$T/bin"; mkdir -p "$SHIM"
export CLAUDE_USAGE_CACHE_DIR="$T/cache" HOME="$T/home"; mkdir -p "$HOME"
unset CLAUDE_CODE_OAUTH_TOKEN

cat > "$SHIM/osascript" <<'S'
#!/bin/bash
shift 2; lib="$1"; shift
node -e 'const m=require(process.argv[1]); console.log(m.run(process.argv.slice(2)))' "$lib" "$@"
S
cat > "$SHIM/security" <<'S'
#!/bin/bash
# FAKE_SVC: service name the creds live under; FAKE_HEX=1 returns them hex-encoded
svc_name="${FAKE_SVC:-Claude Code-credentials}"
if [ "$1" = dump-keychain ]; then
  [ -f "$FAKE_CREDS" ] && echo "    \"svce\"<blob>=\"$svc_name\""; exit 0
fi
[ "$3" = "$svc_name" ] && [ -f "$FAKE_CREDS" ] || exit 44
if [ "${FAKE_HEX:-0}" = 1 ]; then od -An -tx1 "$FAKE_CREDS" | tr -d ' \n'; else cat "$FAKE_CREDS"; fi
S
cat > "$SHIM/curl" <<'S'
#!/bin/bash
# record stdin header + args, write canned body to -o file, print status
cat > "$FAKE_LOG.stdin"; echo "$@" > "$FAKE_LOG.args"
out=""; while [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; shift; done
cat "$FAKE_BODY" > "$out"; printf '%s' "$FAKE_CODE"
S
cat > "$SHIM/stat" <<'S'
#!/bin/bash
[ "$1" = "-f" ] && exec /usr/bin/stat -c %Y "$3"; exec /usr/bin/stat "$@"
S
chmod +x "$SHIM"/*
export PATH="$SHIM:$PATH" FAKE_CREDS="$T/creds" FAKE_BODY="$T/body" FAKE_LOG="$T/log" FAKE_CODE=200

fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1 -> $2"; else echo "FAIL $1: got [$2] want [$3]"; fail=1; fi; }
far=$(( ($(date +%s) + 3600) * 1000 ))

# no credentials
check "no creds" "$("$ROOT/claude-usage-bar.sh")" "Claude ⚠️ 未找到登录，先运行 claude 登录"

# expired token, no cache
echo "{\"claudeAiOauth\":{\"accessToken\":\"tok\",\"expiresAt\":1}}" > "$FAKE_CREDS"
check "expired" "$("$ROOT/claude-usage-bar.sh")" "Claude ⏳ 令牌过期，打开 Claude Code 即可刷新"

# happy path
echo "{\"claudeAiOauth\":{\"accessToken\":\"tok-123\",\"expiresAt\":$far}}" > "$FAKE_CREDS"
echo '{"five_hour":{"utilization":12.0,"resets_at":null},"seven_day":{"utilization":55.2,"resets_at":null}}' > "$FAKE_BODY"
check "ok" "$("$ROOT/claude-usage-bar.sh")" "🟢 5h 12% · 周 55%"
check "token via stdin" "$(cat "$FAKE_LOG.stdin")" "Authorization: Bearer tok-123"
grep -q 'tok-123' "$FAKE_LOG.args" && { echo "FAIL token leaked in argv"; fail=1; } || echo "ok   token not in argv"
grep -q 'anthropic-beta: oauth-2025-04-20' "$FAKE_LOG.args" && echo "ok   beta header" || { echo "FAIL beta header"; fail=1; }

# cached: curl must not be called again
rm -f "$FAKE_LOG.args"
check "cached 5h style" "$("$ROOT/claude-usage-bar.sh" 5h)" "🟢 5h 12%"
[ -f "$FAKE_LOG.args" ] && { echo "FAIL cache bypassed"; fail=1; } || echo "ok   served from cache"

# forced refresh failing with 429 -> stale value marked
FAKE_CODE=429 check "stale on 429" "$(FAKE_CODE=429 "$ROOT/claude-usage-bar.sh" short --refresh)" "🟢 5h 12% · 周 55% ·旧"

# no cache + 401
rm -rf "$CLAUDE_USAGE_CACHE_DIR"
check "401" "$(FAKE_CODE=401 "$ROOT/claude-usage-bar.sh")" "Claude ⏳ 令牌失效，打开 Claude Code 即可刷新"

# creds under a suffixed service name, hex-encoded
rm -rf "$CLAUDE_USAGE_CACHE_DIR"
check "suffixed+hex" "$(FAKE_SVC="Claude Code-credentials-1a2b3c" FAKE_HEX=1 "$ROOT/claude-usage-bar.sh")" "🟢 5h 12% · 周 55%"
check "suffixed token" "$(cat "$FAKE_LOG.stdin")" "Authorization: Bearer tok-123"
FAKE_SVC=x "$ROOT/claude-usage-bar.sh" doctor | grep -q "读取凭证: 失败" && echo "ok   doctor reports missing" || { echo "FAIL doctor"; fail=1; }
"$ROOT/claude-usage-bar.sh" doctor | grep -q "接口返回: HTTP 200" && echo "ok   doctor full" || { echo "FAIL doctor full"; fail=1; }

# env token wins
rm -f "$FAKE_CREDS"
check "env token" "$(CLAUDE_CODE_OAUTH_TOKEN=envtok "$ROOT/claude-usage-bar.sh" --refresh)" "🟢 5h 12% · 周 55%"

[ $fail = 0 ] && echo "all passed" || { echo "FAILED"; exit 1; }

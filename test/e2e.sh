#!/bin/bash
# End-to-end test of claude-usage-bar.sh on Linux/CI, with shims standing in for
# the macOS tools (osascript -> node, security, curl, BSD stat). Needs bash + node.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
SHIM="$T/bin"; mkdir -p "$SHIM"
export HOME="$T/home"; mkdir -p "$HOME"
export CLAUDE_USAGE_CACHE_DIR="$T/cache"
unset CLAUDE_USAGE_TOKEN CLAUDE_USAGE_TOKEN_FILE

cat > "$SHIM/osascript" <<'S'
#!/bin/bash
shift 2; lib="$1"; shift
node -e 'const m=require(process.argv[1]); console.log(m.run(process.argv.slice(2)))' "$lib" "$@"
S
cat > "$SHIM/security" <<'S'
#!/bin/bash
echo "security $*" >> "$FAKE_DIR/security.log"
[ -f "$FAKE_CREDS" ] && cat "$FAKE_CREDS" || exit 44
S
cat > "$SHIM/curl" <<'S'
#!/bin/bash
# Serves $FAKE_DIR/<name>.{code,body,headers}; records stdin + args.
stdin="$(cat)"; args="$*"
out=""; hdr=""; url=""
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2" ;; -D) hdr="$2" ;; esac; url="$1"; shift
done
case "$url" in */v1/messages) n=msg ;; */api/oauth/usage) n=oauth ;; *) n=unknown ;; esac
printf '%s' "$stdin" > "$FAKE_DIR/$n.stdin"; echo "$args" > "$FAKE_DIR/$n.args"
echo x >> "$FAKE_DIR/$n.calls"
[ -n "$hdr" ] && cat "$FAKE_DIR/$n.headers" > "$hdr" 2>/dev/null
cat "$FAKE_DIR/$n.body" > "$out" 2>/dev/null; cat "$FAKE_DIR/$n.code" 2>/dev/null || printf 000
S
cat > "$SHIM/stat" <<'S'
#!/bin/bash
[ "$1" = "-f" ] && exec /usr/bin/stat -c %Y "$3"; exec /usr/bin/stat "$@"
S
chmod +x "$SHIM"/*
export PATH="$SHIM:$PATH" FAKE_CREDS="$T/creds" FAKE_DIR="$T/fake"
respond() { printf '%s' "$2" > "$FAKE_DIR/$1.code"; printf '%s' "$3" > "$FAKE_DIR/$1.body"; printf '%b' "${4:-}" > "$FAKE_DIR/$1.headers"; }
reset() { rm -rf "$CLAUDE_USAGE_CACHE_DIR" "$FAKE_DIR"; mkdir -p "$FAKE_DIR"; }

fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1 -> $2"; else echo "FAIL $1: got [$2] want [$3]"; fail=1; fi; }
far=$(( ($(date +%s) + 3600) * 1000 ))
USAGE='{"five_hour":{"utilization":12.0,"resets_at":null},"seven_day":{"utilization":55.2,"resets_at":null}}'
HDRS='HTTP/2 200\r\nanthropic-ratelimit-unified-status: allowed\r\nanthropic-ratelimit-unified-5h-utilization: 0.8\r\nanthropic-ratelimit-unified-5h-reset: 4102444800\r\nanthropic-ratelimit-unified-7d-utilization: 0.034\r\nanthropic-ratelimit-unified-7d-reset: 4102444800\r\n\r\n'
BAR="$ROOT/claude-usage-bar.sh"

# ---- setup-token source --------------------------------------------------
reset
mkdir -p "$HOME/.claude-touchbar"; printf ' sk-ant-oat01-LONGLIVED \n' > "$HOME/.claude-touchbar/token"
respond msg 200 '{"type":"message"}' "$HDRS"
check "token ok" "$("$BAR")" "🟡 5h 80% · 周 3%"
check "token via stdin" "$(cat "$FAKE_DIR/msg.stdin")" "Authorization: Bearer sk-ant-oat01-LONGLIVED"
grep -q LONGLIVED "$FAKE_DIR/msg.args" && { echo "FAIL token in argv"; fail=1; } || echo "ok   token not in argv"
grep -q '"max_tokens":1' "$FAKE_DIR/msg.args" && echo "ok   max_tokens 1" || { echo "FAIL body"; fail=1; }
grep -q 'claude-haiku-4-5' "$FAKE_DIR/msg.args" && echo "ok   haiku" || { echo "FAIL model"; fail=1; }
[ -f "$FAKE_DIR/security.log" ] && { echo "FAIL keychain touched"; fail=1; } || echo "ok   no keychain access"
"$BAR" >/dev/null; "$BAR" 5h >/dev/null
check "cached (one call)" "$(wc -l < "$FAKE_DIR/msg.calls" | tr -d ' ')" "1"

# over the limit: 429 still carries headers -> show them
reset; respond msg 429 '{"type":"error"}' "$HDRS"
check "429 with headers" "$("$BAR")" "🟡 5h 80% · 周 3%"

respond msg 401 '{"type":"error","error":{"message":"invalid"}}' 'HTTP/2 401\r\n\r\n'
check "stale on 401" "$("$BAR" --refresh)" "🟡 5h 80% · 周 3% ·旧"
rm -rf "$CLAUDE_USAGE_CACHE_DIR"
check "401 no cache" "$("$BAR")" "Claude ⚠️ 令牌无效 (401)，运行 doctor 查看"
"$BAR" doctor | grep -q '返回内容: {"type":"error"' && echo "ok   doctor shows error" || { echo "FAIL doctor err"; fail=1; }

reset; respond msg 200 '{}' 'HTTP/2 200\r\n\r\n'
check "200 without headers" "$("$BAR")" "Claude ⚠️ 出错 (NOHEADERS)，运行 doctor 查看"

reset; respond msg 200 '{}' "$HDRS"
"$BAR" doctor | grep -q "用量: 🟢 5h 80%\|用量: 🟡 5h 80%" && echo "ok   doctor token" || { echo "FAIL doctor token"; "$BAR" doctor; fail=1; }
check "env token" "$(CLAUDE_USAGE_TOKEN=envtok "$BAR" --refresh)" "🟡 5h 80% · 周 3%"
check "env token used" "$(cat "$FAKE_DIR/msg.stdin")" "Authorization: Bearer envtok"
rm -f "$HOME/.claude-touchbar/token"

# ---- Claude Code login fallback --------------------------------------------
reset
check "nothing set up" "$("$BAR")" "Claude ⚠️ 未设置令牌，见 README 第一步"
echo "{\"claudeAiOauth\":{\"accessToken\":\"tok\",\"expiresAt\":1}}" > "$FAKE_CREDS"
check "expired" "$("$BAR")" "Claude ⏳ 登录已过期，建议改用长期令牌"
echo "{\"claudeAiOauth\":{\"accessToken\":\"tok-123\",\"expiresAt\":$far}}" > "$FAKE_CREDS"
respond oauth 200 "$USAGE"
check "oauth ok" "$("$BAR")" "🟢 5h 12% · 周 55%"
check "oauth token via stdin" "$(cat "$FAKE_DIR/oauth.stdin")" "Authorization: Bearer tok-123"
grep -q 'User-Agent: claude-code/' "$FAKE_DIR/oauth.args" && echo "ok   UA header" || { echo "FAIL UA"; fail=1; }

[ $fail = 0 ] && echo "all passed" || { echo "FAILED"; exit 1; }

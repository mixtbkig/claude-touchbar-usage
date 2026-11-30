#!/bin/bash
# End-to-end test on Linux/CI: install into a fake HOME, feed statusline.sh the
# JSON Claude Code would send, check what the Touch Bar script prints.
# Shims stand in for macOS tools (osascript -> node, BSD stat). Needs bash + node.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
SHIM="$T/bin"; mkdir -p "$SHIM"
export HOME="$T/home"; mkdir -p "$HOME"
unset CLAUDE_USAGE_CACHE_DIR CLAUDE_SETTINGS_FILE CLAUDE_TOUCHBAR_DIR

cat > "$SHIM/osascript" <<'S'
#!/bin/bash
shift 2; lib="$1"; shift
node -e 'const m=require(process.argv[1]); console.log(m.run(process.argv.slice(2)))' "$lib" "$@"
S
cat > "$SHIM/stat" <<'S'
#!/bin/bash
[ "$1" = "-f" ] && exec /usr/bin/stat -c %Y "$3"; exec /usr/bin/stat "$@"
S
for t in security curl; do printf '#!/bin/bash\necho "%s $*" >> "$HOME/forbidden.log"; exit 1\n' "$t" > "$SHIM/$t"; done
chmod +x "$SHIM"/*
export PATH="$SHIM:$PATH"

fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1 -> $2"; else echo "FAIL $1: got [$2] want [$3]"; fail=1; fi; }
D="$HOME/.claude-touchbar"; S="$HOME/.claude/settings.json"; BAR="$D/claude-usage-bar.sh"
future=$(( $(date +%s) + 7200 )); future2=$(( $(date +%s) + 86400 * 3 )); past=$(( $(date +%s) - 60 ))
SL_JSON="{\"model\":{\"display_name\":\"Opus\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":23.5,\"resets_at\":$future},\"seven_day\":{\"used_percentage\":71,\"resets_at\":$future2}}}"

# fresh install, no settings.json yet
bash "$ROOT/install.sh" >/dev/null
check "settings created" "$(node -e 'console.log(require(process.argv[1]).statusLine.command)' "$S")" "$D/statusline.sh"
check "before any session" "$("$BAR")" "Claude ⏳ 用一次 Claude Code 后显示"

# Claude Code calls the status line
out="$(printf '%s' "$SL_JSON" | "$D/statusline.sh")"
case "$out" in "🟢 5h 24% ↻"*"🟡 周 71% ↻"*) echo "ok   statusline output -> $out" ;; *) echo "FAIL statusline output [$out]"; fail=1 ;; esac
check "touch bar short" "$("$BAR")" "🟡 5h 24% · 周 71%"
check "touch bar 7d" "$("$BAR" 7d | cut -d' ' -f1-3)" "🟡 7d 71%"

# a session without rate_limits (e.g. API key) must not wipe the saved numbers
printf '{"model":{}}' | "$D/statusline.sh" >/dev/null
check "kept without rate_limits" "$("$BAR")" "🟡 5h 24% · 周 71%"

# 5-hour window reset since last update -> 0%
printf '%s' "{\"rate_limits\":{\"five_hour\":{\"used_percentage\":90,\"resets_at\":$past},\"seven_day\":{\"used_percentage\":71,\"resets_at\":$future2}}}" | "$D/statusline.sh" >/dev/null
check "reset window shows 0" "$("$BAR")" "🟡 5h 0% · 周 71%"
"$BAR" doctor | grep -q "已接入" && echo "ok   doctor" || { echo "FAIL doctor"; "$BAR" doctor; fail=1; }

# reinstall over an existing custom status line: keep it and chain to it
rm -rf "$D" "$HOME/.claude"; mkdir -p "$HOME/.claude"
printf '{\n  "model": "opus",\n  "statusLine": {"type": "command", "command": "cat >/dev/null; echo MY-LINE", "padding": 1}\n}\n' > "$S"
bash "$ROOT/install.sh" >/dev/null
check "backup made" "$(grep -c MY-LINE "$S.bak-touchbar")" "1"
check "other settings kept" "$(node -e 'const s=require(process.argv[1]);console.log(s.model, s.statusLine.padding)' "$S")" "opus 1"
check "chained output" "$(printf '%s' "$SL_JSON" | "$D/statusline.sh")" "MY-LINE"
check "still saved" "$("$BAR")" "🟡 5h 24% · 周 71%"
bash "$ROOT/install.sh" >/dev/null
check "idempotent chain" "$(cat "$D/previous-statusline")" "cat >/dev/null; echo MY-LINE"

# broken settings.json is left alone
rm -rf "$D"; printf '{oops' > "$S"
bash "$ROOT/install.sh" | grep -q "不是合法的 JSON" && echo "ok   invalid json warned" || { echo "FAIL invalid json"; fail=1; }
check "invalid json untouched" "$(cat "$S")" "{oops"

# refresh.sh: ask the (fake) Claude Code CLI for /usage
rm -rf "$HOME/.claude"; mkdir -p "$HOME/.claude"; rm -rf "$D"; bash "$ROOT/install.sh" >/dev/null
cat > "$SHIM/claude" <<'S'
#!/bin/bash
[ "$1 $2 $3" = "-p /usage --no-session-persistence" ] || exit 9
printf 'Current session: 34%% used · resets 11pm (Asia/Shanghai)\nCurrent week (all models): 91%% used · resets Dec 2 at 12pm (Asia/Shanghai)\n'
S
chmod +x "$SHIM/claude"
"$D/refresh.sh" >/dev/null && echo "ok   refresh ran" || { echo "FAIL refresh"; fail=1; }
check "after refresh" "$("$BAR")" "🔴 5h 34% · 周 91%"
printf '#!/bin/bash\necho "Not logged in"\n' > "$SHIM/claude"
"$D/refresh.sh" 2>/dev/null && { echo "FAIL refresh should fail"; fail=1; } || echo "ok   refresh fails cleanly"
check "data kept after failed refresh" "$("$BAR")" "🔴 5h 34% · 周 91%"
rm -f "$SHIM/claude"

# uninstall restores the previous command
printf '{"statusLine":{"type":"command","command":"echo OLD"}}' > "$S"; rm -rf "$D"
bash "$ROOT/install.sh" >/dev/null; bash "$ROOT/uninstall.sh" >/dev/null
check "uninstall restores" "$(node -e 'console.log(require(process.argv[1]).statusLine.command)' "$S")" "echo OLD"
[ -d "$D" ] && { echo "FAIL dir left"; fail=1; } || echo "ok   files removed"

[ -f "$HOME/forbidden.log" ] && { echo "FAIL touched network/keychain: $(cat "$HOME/forbidden.log")"; fail=1; } || echo "ok   no network or keychain use"
[ $fail = 0 ] && echo "all passed" || { echo "FAILED"; exit 1; }

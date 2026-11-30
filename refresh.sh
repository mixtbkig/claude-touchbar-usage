#!/bin/bash
# Ask the official Claude Code CLI for current usage and save it for the Touch Bar.
# `claude -p "/usage"` prints the same numbers as /usage; it makes no model call
# and costs nothing. Used so the Touch Bar stays current while you only use the
# Claude desktop app or the web. The app runs this every few minutes.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/usage.js"
CACHE_DIR="${CLAUDE_USAGE_CACHE_DIR:-$HOME/Library/Caches/claude-usage-bar}"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH:/usr/bin:/bin:/usr/sbin:/sbin"

command -v claude >/dev/null || { echo "claude not found" >&2; exit 1; }
mkdir -p "$CACHE_DIR" "$DIR/probe"
cd "$DIR/probe"   # fixed, empty working folder for the CLI

OUT="$(claude -p "/usage" --no-session-persistence 2>&1)"
USAGE="$(osascript -l JavaScript "$LIB" parseusage "$OUT" "$(( $(date +%s) * 1000 ))")"
if [ -z "$USAGE" ]; then
  printf '%s\n' "$OUT" | head -c 500 > "$CACHE_DIR/refresh_error"
  echo "could not read usage: $(head -c 200 "$CACHE_DIR/refresh_error")" >&2
  exit 1
fi
rm -f "$CACHE_DIR/refresh_error"
TMP="$(mktemp "$CACHE_DIR/usage.XXXXXX")"
printf '%s' "$USAGE" > "$TMP" && mv "$TMP" "$CACHE_DIR/usage.json"
echo "$USAGE"

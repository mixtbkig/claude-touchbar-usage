#!/bin/bash
# Claude Code statusLine command. Claude Code pipes session info (including
# rate_limits: 5-hour and weekly usage) to this script on stdin after each reply.
# It saves the usage for the Touch Bar, then prints a status line: the output of
# your previous statusLine command if you had one, otherwise the usage itself.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/usage.js"
CACHE_DIR="${CLAUDE_USAGE_CACHE_DIR:-$HOME/Library/Caches/claude-usage-bar}"
CHAIN="$DIR/previous-statusline"
export PATH="$PATH:/usr/bin:/bin:/usr/sbin:/sbin"
js() { osascript -l JavaScript "$LIB" "$@"; }

INPUT="$(cat)"
mkdir -p "$CACHE_DIR"
USAGE="$(js statusline "$INPUT")"
if [ -n "$USAGE" ]; then
  TMP="$(mktemp "$CACHE_DIR/usage.XXXXXX")"
  printf '%s' "$USAGE" > "$TMP" && mv "$TMP" "$CACHE_DIR/usage.json"
fi

if [ -s "$CHAIN" ]; then
  printf '%s' "$INPUT" | bash -c "$(cat "$CHAIN")"
elif [ -n "$USAGE" ]; then
  js format "$USAGE" long "$(( $(date +%s) * 1000 ))"
fi

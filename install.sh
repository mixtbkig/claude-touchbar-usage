#!/bin/bash
# Install claude-usage-bar into ~/.claude-touchbar and print Touch Bar snippets.
set -e
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${CLAUDE_TOUCHBAR_DIR:-$HOME/.claude-touchbar}"

mkdir -p "$DEST/lib"
cp "$SRC/claude-usage-bar.sh" "$DEST/"
cp "$SRC/lib/usage.js" "$DEST/lib/"
chmod +x "$DEST/claude-usage-bar.sh"

echo "已安装到 $DEST"
echo
echo "试运行一次（第一次会弹出钥匙串授权，选「始终允许」）："
"$DEST/claude-usage-bar.sh" short --refresh || true
echo
echo "—— BetterTouchTool：Shell Script 小部件里填这一行 ——"
echo "$DEST/claude-usage-bar.sh short"
echo
echo "—— MTMR：把下面这段加进 ~/Library/Application Support/MTMR/items.json ——"
sed "s#__SCRIPT__#$DEST/claude-usage-bar.sh#" "$SRC/touchbar/mtmr-item.json"

#!/bin/bash
# Install claude-usage-bar into ~/.claude-touchbar, save a long-lived token,
# and print Touch Bar snippets.
set -e
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${CLAUDE_TOUCHBAR_DIR:-$HOME/.claude-touchbar}"

mkdir -p "$DEST/lib"
cp "$SRC/claude-usage-bar.sh" "$DEST/"
cp "$SRC/lib/usage.js" "$DEST/lib/"
chmod +x "$DEST/claude-usage-bar.sh"
echo "已安装到 $DEST"

if [ ! -s "$DEST/token" ] && [ -t 0 ]; then
  echo
  echo "需要一个长期令牌（约一年有效，不影响 Claude 客户端和 Claude Code 的登录）。"
  echo "另开一个终端窗口运行：  claude setup-token"
  echo "浏览器授权后，终端会打印一串 sk-ant-oat01- 开头的令牌，复制它。"
  printf "粘贴到这里后回车（输入不显示，直接回车跳过）："
  read -rs TOKEN; echo
  if [ -n "$TOKEN" ]; then
    (umask 077; printf '%s\n' "$TOKEN" > "$DEST/token")
    echo "令牌已保存到 $DEST/token（仅你本人可读）"
  fi
fi

echo
echo "试运行："
"$DEST/claude-usage-bar.sh" short --refresh || true
echo
echo "—— BetterTouchTool：Shell Script 小部件里填这一行 ——"
echo "$DEST/claude-usage-bar.sh short"
echo
echo "—— MTMR：把下面这段加进 ~/Library/Application Support/MTMR/items.json ——"
sed "s#__SCRIPT__#$DEST/claude-usage-bar.sh#" "$SRC/touchbar/mtmr-item.json"

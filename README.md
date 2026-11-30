# claude-touchbar-usage

在 MacBook 的 Touch Bar 上显示 Claude 订阅的 **5 小时窗口用量** 和 **每周用量**，效果像这样：

```
🟡 5h 42% · 周 78%
```

圆点颜色取两者中较高的一项：🟢 低于 70%，🟡 70% 到 89%，🔴 90% 及以上。

## 原理

数据有两个来源，脚本按顺序尝试，哪个通就用哪个。两个都只读，不会登录或登出任何东西。

1. **Claude 桌面客户端的登录（默认优先）**：读取客户端保存的 claude.ai 登录 Cookie（`sessionKey`），
   请求网页版「设置 → 用量」页背后的接口 `GET https://claude.ai/api/organizations/<组织ID>/usage`。
   Cookie 是加密存储的，解密钥匙放在钥匙串的 `Claude Safe Storage` 里，第一次读取会弹授权。
   这条路不碰 Claude Code，所以不会出现“登录一边、另一边被踢掉”的问题。
2. **Claude Code 的登录（备用）**：读取钥匙串 `Claude Code-credentials` 里的 OAuth 令牌，
   请求 Claude Code 里 `/usage` 用的接口 `GET https://api.anthropic.com/api/oauth/usage`。

两个接口都直接返回官方算好的百分比和重置时间，比 ccusage 这类根据本地日志估算的工具准。
注意它们都不是公开文档里的接口，以后可能改动。

其他细节：

- **显示**：一个 shell 脚本输出一行文字，交给 BetterTouchTool 或 MTMR 的“脚本小部件”定时刷新。
  解析和解密用的都是 macOS 自带的工具（`osascript -l JavaScript`、`sqlite3`、`openssl`），不需要装 Python 或 Node。
- **安全**：Cookie 和令牌只在本机使用，经 stdin 交给 curl，不会出现在进程列表里，也不写进任何文件。
- **缓存**：结果缓存 120 秒（`~/Library/Caches/claude-usage-bar/`），Touch Bar 每分钟刷一次也不会频繁请求接口。
  请求失败时显示上次的数值，并在末尾加“·旧”。

## 前提

1. 带 Touch Bar 的 MacBook Pro。
2. Claude 桌面客户端已用订阅账号（Pro / Max）登录；或者终端里的 Claude Code 已登录。两者有一个就行。
3. 下面两个 Touch Bar 工具任选其一：
   - [BetterTouchTool](https://folivora.ai/)（付费，有试用，维护活跃，推荐）
   - [MTMR](https://github.com/Toxblh/MTMR)（免费开源）

## 安装

```bash
git clone https://github.com/mixtbkig/claude-touchbar-usage.git
cd claude-touchbar-usage
bash install.sh
```

脚本会被装到 `~/.claude-touchbar/`，并试运行一次。
**第一次运行会弹出钥匙串授权窗口（读 `Claude Safe Storage`），输入登录密码后选「始终允许」**，之后就不会再问。
试运行能看到 `🟢 5h 12% · 周 55%` 这样的输出，就说明数据通了。

### 方案 A：BetterTouchTool

1. 打开 BetterTouchTool 设置，左上角选 **Touch Bar**，触发范围选 **All Apps**。
2. 点 **+ Widget/Gesture**，选 **Shell Script / Task Widget**。
3. 右侧配置：
   - Launch Path：`/bin/bash`
   - Parameters：`-c`
   - Script：`~/.claude-touchbar/claude-usage-bar.sh short`
   - Execute periodically every：`60` 秒
4. 可选：给这个小部件加一个点击动作 **Execute Terminal Command (Async, non-blocking)**，
   填 `~/.claude-touchbar/claude-usage-bar.sh short --refresh`，点一下立即刷新。

> 第一次由 BetterTouchTool 去读钥匙串时，可能会再弹一次授权（因为发起者换成了 BTT），同样选「始终允许」。

### 方案 B：MTMR

1. 点菜单栏 MTMR 图标 → **Preferences**，会打开 `~/Library/Application Support/MTMR/items.json`。
2. 把 `install.sh` 最后打印出来的那段 JSON 加进数组里（已经替换好了你的路径），模板在
   [`touchbar/mtmr-item.json`](touchbar/mtmr-item.json)。
3. 保存后 MTMR 会自动重载。

## 显示样式

脚本第一个参数控制样式：

| 参数 | 输出示例 | 说明 |
|---|---|---|
| `short`（默认） | `🟡 5h 42% · 周 78%` | 适合 Touch Bar |
| `long` | `🟢 5h 42% ↻20:30  🟡 周 78% ↻周四 09:00` | 带重置时间，较宽 |
| `5h` | `🟢 5h 42% ↻20:30` | 只看 5 小时窗口 |
| `7d` | `🟡 7d 78% ↻周四 09:00` | 只看本周 |
| `doctor` | 逐步检查：钥匙串条目、凭证、令牌、接口 | 出问题时先跑这个，不会显示完整令牌 |
| `json` | `{"five_hour":{...},"seven_day":{...}}` | 给其他工具用 |

加 `--refresh` 跳过缓存，立即请求接口。也可以做两个小部件，一个 `5h`、一个 `7d`，分开显示。


## 常见提示

出问题先跑自检，它会逐步告诉你卡在哪：

```bash
~/.claude-touchbar/claude-usage-bar.sh doctor
```

| Touch Bar 上显示 | 原因和处理 |
|---|---|
| `Claude ⚠️ 未找到登录…` | 客户端没登录，或钥匙串授权时点了「拒绝」。先登录 Claude 客户端；若点过拒绝，到「钥匙串访问」里找到 `Claude Safe Storage`，在「访问控制」里把 BetterTouchTool / MTMR / 终端 加回来。 |
| `Claude ⚠️ 登录失效 (401/401)…` | 两个来源都被拒。重新打开 Claude 客户端看是否仍在登录状态；仍不行就用下面的“手动填 sessionKey”。 |
| 数字后面带 `·旧` | 这次请求失败（断网、限流等），显示的是上一次成功的数据。 |
| `Claude ⚠️ 网络不通` | curl 连不上 claude.ai / api.anthropic.com，检查网络或代理。 |

### 手动填 sessionKey（自动读取失败时）

1. 用浏览器打开 claude.ai 并登录，按 `⌥⌘I` 打开开发者工具 → Application（应用）→ Cookies → `https://claude.ai`。
2. 复制 `sessionKey` 的值（以 `sk-ant-sid` 开头）。
3. 存到文件里，脚本会优先用它：

```bash
pbpaste > ~/.claude-touchbar/session_key && chmod 600 ~/.claude-touchbar/session_key
```

这个值等同于你的登录凭证，不要发给别人。网页退出登录后它会失效，需要重新复制。

### 可调的环境变量

- `CLAUDE_USAGE_SOURCE`：`web` 只用客户端登录，`oauth` 只用 Claude Code，默认两个都试。
- `CLAUDE_USAGE_TTL`：缓存秒数，默认 120。
- `CLAUDE_ORG_ID`：指定组织 ID（有多个组织时）。

## 开发和测试

不需要 Mac 也能跑测试（用 Node 代替 osascript，用假的 security / curl）：

```bash
node test/run.js     # 解析和格式化
bash test/e2e.sh     # 整个脚本的流程：钥匙串、缓存、失败回退
```

## 卸载

删掉 Touch Bar 工具里的小部件，然后：

```bash
rm -rf ~/.claude-touchbar ~/Library/Caches/claude-usage-bar   # 含手动保存的 session_key
```

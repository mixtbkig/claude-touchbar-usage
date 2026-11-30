# claude-touchbar-usage

在 MacBook 的 Touch Bar 上显示 Claude 订阅的 **5 小时窗口用量** 和 **每周用量**，效果像这样：

```
🟡 5h 42% · 周 78%
```

圆点颜色取两者中较高的一项：🟢 低于 70%，🟡 70% 到 89%，🔴 90% 及以上。

## 原理

- **令牌**：用 Claude Code 自带的 `claude setup-token` 生成一个长期令牌（约一年有效），保存在本机
  `~/.claude-touchbar/token`（权限 600，只有你能读）。它是一个独立的令牌：
  **按设计和客户端、Claude Code 的登录互不影响**，也不需要读钥匙串，不会弹密码框。
- **数据**：这个令牌没有权限调用户用量接口，所以脚本每 5 分钟用它发一条最小的消息
  （Haiku 模型，内容一个点，最多回 1 个 token），然后从响应头里读出官方给的
  5 小时和每周用量百分比、重置时间（`anthropic-ratelimit-unified-5h/7d-*`）。
  每次消耗只有十来个 token，一天约 288 次，对额度的影响可以忽略。
- **备用**：没保存令牌时，会退回读取 Claude Code 存在钥匙串里的登录，请求 `/usage` 背后的接口。
  如果你同时用客户端和 Claude Code、互相会踢下线，这条路就不稳定，建议用令牌。
- **显示**：一个 shell 脚本输出一行文字，交给 BetterTouchTool 或 MTMR 的“脚本小部件”定时刷新。
  只用 macOS 自带工具（`curl`、`osascript -l JavaScript`），不需要装 Python 或 Node。
- **安全**：令牌经 stdin 交给 curl，不会出现在进程列表里；仓库里不含任何个人信息。
  令牌只授予“发消息”的权限，泄露的话别人能用你的额度，所以别发给别人；
  不用了删掉 `~/.claude-touchbar/token` 即可。
- **缓存**：结果缓存 5 分钟（`~/Library/Caches/claude-usage-bar/`），Touch Bar 每分钟刷一次也只读缓存。
  请求失败时显示上次的数值，并在末尾加“·旧”。

注意：响应头里的用量字段和 `/usage` 接口都不是公开文档，以后可能改动。

## 前提

1. 带 Touch Bar 的 MacBook Pro。
2. 装了 Claude Code（只用来运行一次 `claude setup-token`），订阅是 Pro 或 Max。
3. 下面两个 Touch Bar 工具任选其一：
   - [BetterTouchTool](https://folivora.ai/)（付费，有试用，维护活跃，推荐）
   - [MTMR](https://github.com/Toxblh/MTMR)（免费开源）

## 安装

```bash
git clone https://github.com/mixtbkig/claude-touchbar-usage.git
cd claude-touchbar-usage
bash install.sh
```

安装脚本会提示你：另开一个终端窗口运行 `claude setup-token`，在浏览器里授权，
把终端打印出来的 `sk-ant-oat01-…` 令牌粘贴回来。之后会试运行一次，
看到 `🟢 5h 12% · 周 55%` 这样的输出就说明数据通了。

以后想换令牌，直接改 `~/.claude-touchbar/token` 文件，或者删掉它再运行一次 `bash install.sh`。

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
| `doctor` | 检查令牌、请求结果、接口返回 | 出问题时先跑这个，不会显示完整令牌 |
| `json` | `{"five_hour":{...},"seven_day":{...}}` | 给其他工具用 |

加 `--refresh` 跳过缓存，立即请求接口。也可以做两个小部件，一个 `5h`、一个 `7d`，分开显示。


## 常见提示

出问题先跑自检，它会显示令牌是否保存、请求结果和接口返回的内容：

```bash
~/.claude-touchbar/claude-usage-bar.sh doctor
```

| Touch Bar 上显示 | 原因和处理 |
|---|---|
| `Claude ⚠️ 未设置令牌…` | 还没保存令牌，按上面「安装」重新运行 `bash install.sh`。 |
| `Claude ⚠️ 令牌无效 (401)…` | 令牌被撤销或复制错了。重新运行 `claude setup-token`，把新令牌写进 `~/.claude-touchbar/token`。 |
| `Claude ⚠️ 出错 (NOHEADERS)…` | 请求成功但响应里没有用量字段，可能接口改了，欢迎提 issue。 |
| `Claude ⚠️ 出错 (400/404)…` | 可能是模型名变了。可设置 `CLAUDE_USAGE_MODEL` 换一个模型名再试。 |
| 数字后面带 `·旧` | 这次请求失败（断网等），显示的是上一次成功的数据。 |
| `Claude ⚠️ 网络不通` | 连不上 api.anthropic.com，检查网络或代理。 |

### 可调的环境变量

- `CLAUDE_USAGE_TTL`：缓存秒数，默认 300。
- `CLAUDE_USAGE_MODEL`：发探测消息用的模型，默认 `claude-haiku-4-5`。
- `CLAUDE_USAGE_TOKEN`：直接指定令牌，不读文件。

## 开发和测试

不需要 Mac 也能跑测试（用 Node 代替 osascript，用假的 curl / security）：

```bash
node test/run.js     # 解析和格式化
bash test/e2e.sh     # 整个脚本的流程：钥匙串、缓存、失败回退
```

## 卸载

删掉 Touch Bar 工具里的小部件，然后：

```bash
rm -rf ~/.claude-touchbar ~/Library/Caches/claude-usage-bar   # 含保存的令牌
```

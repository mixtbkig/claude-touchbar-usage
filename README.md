# claude-touchbar-usage

<img src="docs/mascot.png" width="96" align="right" alt="Claude 像素小人">

一个原生 macOS 小 App：在 MacBook 的 Touch Bar 上常驻显示 Claude 订阅的 **5 小时窗口用量** 和 **本周用量**，
配一个会眨眼的 Claude 像素小人。不需要装任何第三方软件。

## 效果

平时：Touch Bar 右侧的控制条里常驻小人和两个数字，**前一个是 5 小时用量，后一个是本周用量**（已用百分比），在任何 App 里都看得到。

![收起状态](docs/touchbar-collapsed.png)

点一下小人：展开整条详情，显示两项用量、重置时间（↻）、数据多久前更新，以及「退出」按钮。点左边的 ✕ 收起。

![展开状态](docs/touchbar-expanded.png)

（以上为示意图，实际以你的 Touch Bar 为准。）

- **颜色**：数字按用量变色，🟢 低于 70%，🟡 70% 到 89%，🔴 90% 及以上。
- **小人**：每隔几秒眨一次眼；收到新数据时会走几步。
- **重置**：某个窗口的重置时间一过，那一项自动显示为 0%。

## 数据从哪来、多久更新

数据都来自官方 Claude Code（终端里的 `claude`），有两条路，写进同一个本地文件
`~/Library/Caches/claude-usage-bar/usage.json`，App 每 10 秒读一次：

| 来源 | 什么时候更新 | 说明 |
|---|---|---|
| 后台查询 `claude -p "/usage"` | App 每 5 分钟查一次，点开详情时也会查 | 和 Claude Code 里 `/usage` 是同一份数据，查的是整个账号的额度，所以**只用桌面客户端或网页时也会更新**。不调用模型，不花额度。 |
| Claude Code 状态栏（[status line](https://code.claude.com/docs/en/statusline)） | 在 Claude Code 里每次收到回复后 | Claude Code 把用量交给状态栏脚本，几秒内反映到 Touch Bar。 |

所以：在 Claude Code 里聊天时几乎实时；只用客户端或网页时，最多延迟 5 分钟。

**合规与安全**：本工具不读取、不保存任何登录令牌，不碰钥匙串，也不自己请求 Anthropic 的接口，
只使用官方 Claude Code 自己给出的数据（[官方规定](https://code.claude.com/docs/en/legal-and-compliance)：订阅账号的令牌不能拿到其他工具里使用）。
不会把 Claude 客户端或 Claude Code 踢下线。

## 前提

1. 带 Touch Bar 的 MacBook Pro。
2. 装了 Claude Code，并用 **Pro 或 Max 订阅账号** 登录（终端运行 `claude`，输入 `/login`）。
   用 API Key 登录时没有订阅用量数据。
3. Command Line Tools，用来编译 App。没有的话先运行 `xcode-select --install`，不需要完整的 Xcode。

## 安装

```bash
git clone https://github.com/mixtbkig/claude-touchbar-usage.git
cd claude-touchbar-usage
bash app/build.sh
```

这一条命令会：

1. 把辅助脚本装到 `~/.claude-touchbar/`。
2. 在 `~/.claude/settings.json` 里把 Claude Code 的状态栏指向 `~/.claude-touchbar/statusline.sh`。
   改之前会备份为 `settings.json.bak-touchbar`。如果你原来配过状态栏，原来的显示会保留，本工具只是顺手把用量存下来。
3. 编译 `ClaudeUsageBar.app`，装到 `~/Applications`，启动，并设置开机自动启动。App 没有 Dock 图标。

装好后几秒内 Touch Bar 右侧就会出现小人。已经开着的 Claude Code 会话需要重开一次，才会用上新的状态栏配置。

更新到新版本：

```bash
git pull && bash app/build.sh
```

可选参数：

- `bash app/build.sh --no-login`：装好并启动，但不开机自启。
- `bash app/build.sh --uninstall`：只卸载 App。

## 常见问题

先跑自检，它会显示 App 是否在运行、Claude Code 登录的账号、状态栏是否接入、数据多久前更新、最近一次后台查询有没有出错：

```bash
~/.claude-touchbar/claude-usage-bar.sh doctor
```

| 现象 | 原因和处理 |
|---|---|
| Touch Bar 上没有小人 | 到「系统设置 → 键盘 → Touch Bar 设置」，确认打开了「显示控制条」；再确认 App 在运行（`doctor` 第一行），没在运行就 `open ~/Applications/ClaudeUsageBar.app`。 |
| 显示 `--` | 还没拿到数据。确认终端里的 Claude Code 已登录（`claude auth status`），然后点一下小人触发一次查询。 |
| 数字长时间不变 | 看 `doctor` 里的「最近一次后台查询失败」。最常见的是 Claude Code 登录失效，重新 `/login` 即可。 |
| 账号不对 | 运行 `claude auth status` 看登录的邮箱。如果 `~/.claude/settings.json` 的 `env` 里有 `CLAUDE_CODE_OAUTH_TOKEN`（某些账号切换工具会写进去），它会覆盖 `/login` 的账号，删掉后重新登录。 |
| 系统大版本更新后小人消失 | 常驻控制条用到了 macOS 的私有接口（Pock、MTMR 也用同样的接口），系统更新后可能失效，重新运行 `bash app/build.sh` 试试，不行就提 issue。 |

## 卸载

```bash
bash uninstall.sh
```

会退出并删除 App 和开机自启项，把 Claude Code 的状态栏恢复成原来的设置，并删除 `~/.claude-touchbar` 和缓存。

## 其他用法（可选）

`~/.claude-touchbar/claude-usage-bar.sh` 会把用量输出成一行文字，可以接到任何能运行脚本的地方，
比如 BetterTouchTool / MTMR 的脚本小部件、SwiftBar 菜单栏、tmux 状态栏：

| 参数 | 输出示例 |
|---|---|
| `short`（默认） | `🟡 5h 24% · 周 71%` |
| `long` | `🟢 5h 24% ↻20:30  🟡 周 71% ↻周四 09:00` |
| `5h` | `🟢 5h 24% ↻20:30` |
| `7d` | `🟡 7d 71% ↻周四 09:00` |
| `json` | `{"five_hour":{...},"seven_day":{...}}` |
| `doctor` | 自检信息 |

这条脚本只读本地文件，要让数据保持更新，App 需要在运行；不用 App 的话，也可以自己定时运行 `~/.claude-touchbar/refresh.sh`。

- **BetterTouchTool**：Touch Bar → + Widget → Shell Script / Task Widget，Launch Path `/bin/bash`，Parameters `-c`，
  Script `~/.claude-touchbar/claude-usage-bar.sh short`，每 30 秒执行。
- **MTMR**：把 [`touchbar/mtmr-item.json`](touchbar/mtmr-item.json) 里的 `__SCRIPT__` 换成 `~/.claude-touchbar/claude-usage-bar.sh` 的完整路径，加进 `items.json`。

## 文件说明

| 文件 | 作用 |
|---|---|
| `app/main.swift`、`app/build.sh` | 原生 Touch Bar App 及其编译安装脚本 |
| `refresh.sh` | 运行 `claude -p "/usage"`，解析后写入用量文件（App 每 5 分钟调用） |
| `statusline.sh` | Claude Code 状态栏命令，每次回复后写入用量文件 |
| `claude-usage-bar.sh` | 把用量文件输出成一行文字，含 `doctor` 自检 |
| `lib/usage.js` | 解析和格式化（用 macOS 自带的 `osascript -l JavaScript` 运行） |
| `install.sh`、`uninstall.sh` | 安装 / 卸载辅助脚本和状态栏配置 |

## 开发和测试

不需要 Mac 也能跑测试（用 Node 代替 osascript）：

```bash
node test/run.js     # 解析、格式化、settings.json 读写
bash test/e2e.sh     # 安装、状态栏写入、后台查询、卸载的完整流程
```

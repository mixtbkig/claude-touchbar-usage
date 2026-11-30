# claude-touchbar-usage

在 MacBook 的 Touch Bar 上显示 Claude 订阅的 **5 小时窗口用量** 和 **每周用量**：

```
🟡 5h 24% · 周 71%
```

圆点颜色取两者中较高的一项：🟢 低于 70%，🟡 70% 到 89%，🔴 90% 及以上。

## 原理

数据来自 Claude Code 官方的 [状态栏（status line）功能](https://code.claude.com/docs/en/statusline)。
Pro / Max 用户每次收到 Claude 的回复后，Claude Code 都会把当前的 5 小时和每周用量百分比、重置时间
（`rate_limits` 字段）交给你配置的状态栏脚本。本工具的 `statusline.sh` 把这份数据存到本地文件，
Touch Bar 小部件再读这个文件显示出来。

- **合规**：不读取、不保存任何登录令牌，也不自己请求 Anthropic 的接口，只用 Claude Code 主动交给状态栏的数据。
  （[官方规定](https://code.claude.com/docs/en/legal-and-compliance)：订阅账号的登录令牌不能拿到其他工具里使用。）
- **不影响登录**：不碰钥匙串，不会弹密码框，也不会把 Claude 客户端或 Claude Code 踢下线。
- **不花额度**：不发任何额外请求。
- **只用客户端也能更新**：原生 App 每 5 分钟在后台运行一次官方的 `claude -p "/usage"`
  （和 Claude Code 里的 `/usage` 同一份数据，不调用模型、不花额度），所以你只用桌面客户端或网页时，
  数字也会跟着走。需要终端里的 Claude Code 保持登录。
- 用 Claude Code 时，每次回复后立刻更新（约 10 秒内反映到 Touch Bar）；某个窗口的重置时间过了会自动显示为 0%。
- **只用 macOS 自带工具**（`osascript -l JavaScript`），不需要装 Python 或 Node。

## 前提

1. 带 Touch Bar 的 MacBook Pro。
2. 用 Claude Pro 或 Max 订阅账号登录的 Claude Code（终端里的 `claude`）。
3. 显示端任选其一：
   - **自带的原生小 App（推荐）**：不用装第三方软件，只需要 Command Line Tools（`xcode-select --install`）来编译。
   - 或者 [BetterTouchTool](https://folivora.ai/) / [MTMR](https://github.com/Toxblh/MTMR) 的脚本小部件。

## 安装

```bash
git clone https://github.com/mixtbkig/claude-touchbar-usage.git
cd claude-touchbar-usage
bash install.sh
```

安装脚本会：

1. 把脚本复制到 `~/.claude-touchbar/`。
2. 在 `~/.claude/settings.json` 里把 Claude Code 的状态栏指向 `~/.claude-touchbar/statusline.sh`。
   原文件会备份为 `settings.json.bak-touchbar`。如果你原来已经配置过状态栏，
   原来的命令会被保留并照常显示，本工具只是在中间顺手把用量存下来。
3. 打印 Touch Bar 小部件的配置。

装好后，打开 Claude Code 随便发一句话，Claude Code 底部会出现用量，Touch Bar 也就有数据了。
已经开着的 Claude Code 会话需要重开一次才会读到新配置。

### 显示端：原生 App（推荐）

```bash
bash app/build.sh
```

它会编译 `ClaudeUsageBar.app`、装到 `~/Applications`、启动，并设置开机自动启动。

- Touch Bar 右侧（Control Strip）会常驻一个 Claude 像素小人和 `23·18`：前一个是 5 小时用量，后一个是本周用量，颜色随用量变化（绿 / 黄 / 红）。
- 点一下展开详情：两项百分比、重置时间、多久前更新，以及「退出」按钮。
- 小人会眨眼；收到新数据时会走几步。
- 每 5 分钟用 `claude -p "/usage"` 刷新一次（不花额度），点开详情时也会刷新。
- 只读本地的用量文件，不联网、不碰登录和钥匙串。
- 常驻 Control Strip 用到了 macOS 的私有接口（Pock、MTMR 也用同样的接口），系统大版本更新后有可能失效。
- 不想开机自启：`bash app/build.sh --no-login`；卸载：`bash app/build.sh --uninstall`。

### 方案 A：BetterTouchTool

1. 打开 BetterTouchTool 设置，左上角选 **Touch Bar**，触发范围选 **All Apps**。
2. 点 **+ Widget/Gesture**，选 **Shell Script / Task Widget**。
3. 右侧配置：
   - Launch Path：`/bin/bash`
   - Parameters：`-c`
   - Script：`~/.claude-touchbar/claude-usage-bar.sh short`
   - Execute periodically every：`30` 秒

### 方案 B：MTMR

1. 点菜单栏 MTMR 图标 → **Preferences**，会打开 `~/Library/Application Support/MTMR/items.json`。
2. 把 `install.sh` 最后打印出来的那段 JSON 加进数组里（已经替换好了你的路径），模板在
   [`touchbar/mtmr-item.json`](touchbar/mtmr-item.json)。
3. 保存后 MTMR 会自动重载。

## 显示样式

脚本第一个参数控制样式：

| 参数 | 输出示例 | 说明 |
|---|---|---|
| `short`（默认） | `🟡 5h 24% · 周 71%` | 适合 Touch Bar |
| `long` | `🟢 5h 24% ↻20:30  🟡 周 71% ↻周四 09:00` | 带重置时间，较宽 |
| `5h` | `🟢 5h 24% ↻20:30` | 只看 5 小时窗口 |
| `7d` | `🟡 7d 71% ↻周四 09:00` | 只看本周 |
| `json` | `{"five_hour":{...},"seven_day":{...}}` | 给其他工具用 |
| `doctor` | 检查状态栏是否接入、数据多久前更新 | 出问题时先跑这个 |

也可以做两个小部件，一个 `5h`、一个 `7d`，分开显示。

## 常见问题

先跑自检：

```bash
~/.claude-touchbar/claude-usage-bar.sh doctor
```

| 现象 | 原因和处理 |
|---|---|
| Touch Bar 显示 `Claude ⏳ 用一次 Claude Code 后显示` | 还没收到数据。打开 Claude Code 发一句话；已开着的会话要重开。 |
| 发了消息还是没数据 | 状态栏的用量只对 Pro / Max 订阅登录提供，用 API Key 登录时没有。也确认 `doctor` 显示“已接入”。 |
| 数字很久不变 | 只有用 Claude Code 时才更新，这是正常的。`doctor` 会显示上次更新是几分钟前。 |
| 想换回原来的状态栏 | 运行 `bash uninstall.sh`，会恢复原来的状态栏命令并删除本工具。 |

## 开发和测试

不需要 Mac 也能跑测试（用 Node 代替 osascript）：

```bash
node test/run.js     # 解析、格式化、settings.json 读写
bash test/e2e.sh     # 安装、状态栏写入、Touch Bar 读取、卸载的完整流程
```

## 卸载

```bash
bash uninstall.sh
```

然后删掉 Touch Bar 工具里的小部件。

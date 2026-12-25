# Agent Island（中文说明）

> 纯原生 Swift 打造的 macOS 灵动岛 + 像素办公区看台，统一管理 **Antigravity (`agy`)**、**Codex**、**Claude Code (`cc`)**、**WorkBuddy / CodeBuddy**。

[English README](./README.md) · [签名与安装指南](./docs/SIGNING_AND_INSTALL.md)

![Agent Island 14秒演示动图](./docs/assets/demo.gif)

<p align="center">
  <img src="./docs/assets/preview-overview.png" alt="Agent HQ 全楼总览" width="32%" />
  <img src="./docs/assets/preview-inspector.png" alt="员工详情与秘书碰头询问" width="32%" />
  <img src="./docs/assets/preview-settings.png" alt="四工具可插拔设置面板" width="32%" />
</p>

---

## 核心特性

- **纯原生 Swift（约 5 MB，静默 0% CPU）**：无 Python、无 Electron、无后台 Web 服务。
- **可插拔多工具接入**：只装 1 个或 4 个全装都能用，启动自动探测，设置面板支持逐项切换「自动 / 开启 / 关闭」。
- **同一栋像素办公楼（`Agent HQ`）**：同一个项目目录下的多个工具对话自动合并到同一部门房间，工位和员工挂统一来源角标（`AGY` / `CDX` / `CC` / `WB`）；保留统一状态色、全员空闲自动关灯、秘书走过去碰头大字气泡。
- **灵动岛动态适配 + 纯用量模式**：顶部收起态与展开态按你实际启用的工具动态展示额度圆环和卡片；关掉右上角「看台」开关后立刻释放二级窗口和文件监听，只保留轻量额度监控。
- **严格只读 & 默认零隐私外发**：所有工具 SQLite 数据库一律只读打开。可选 AI 秘书增强与可选远程 GPU SSH 监控默认关闭。

## 四种工具支持现状

| 工具 | 只读数据源 | 剩余额度 | 点击返回 |
| --- | --- | --- | --- |
| **Antigravity (`agy`)** | `~/.gemini/antigravity/` 与 `~/.gemini/antigravity-cli/` | 自动执行 `agy usage --json` | 唤醒应用 + 可选侧边栏直达 |
| **Codex** | `~/.codex/state_5.sqlite`（已自动过滤内部 `guardian` 记录）与 `sessions/` | 自动读取日志 `rate_limits` | 复制 `codex resume <id>` 并打开目录 |
| **Claude Code (`cc`)** | `~/.claude/projects/`、`subagents/`、`teams/`、`tasks/` | 附带可选 `statusLine` 桥接脚本（`5h`/`7d`） | 复制 `claude --resume <id>` 并打开目录 |
| **WorkBuddy / CodeBuddy** | `~/.workbuddy/workbuddy.db` + `projects/`（兼容 `~/.codebuddy/` 命令行） | 暂无本地剩余额度文件，显示 `--` | 唤醒 `WorkBuddy.app` 或复制恢复命令 |

## 快速开始

```bash
# 1. 运行脱敏单元测试
swift test

# 2. 执行隐私/硬编码扫描
./Scripts/check_privacy.sh

# 3. 打包到 ./build/AgentIsland.app（默认本地自签，不会覆盖 /Applications）
./Scripts/build_app.sh

# 4. 用 100% 模拟假数据体验四工具协同演示模式
./build/AgentIsland.app/Contents/MacOS/AgentIsland --demo

# 5. （可选）安装到 /Applications/AgentIsland.app
./Scripts/build_app.sh --install
```

签名细节与 macOS 27.3 灵动岛小组件授权注意点请见 [docs/SIGNING_AND_INSTALL.md](./docs/SIGNING_AND_INSTALL.md)。

## 可选：Claude Code 额度桥接

Claude Code 默认不会把订阅剩余额度写入静态文件。如需在灵动岛显示 `5h`/`7d` 剩余百分比，可在 `~/.claude/settings.json` 中挂载随附脚本：

```json
{
  "statusLine": {
    "type": "command",
    "command": "/path/to/AgentIsland/Scripts/claude_statusline_bridge.sh"
  }
}
```

该脚本**只写入**额度百分比与重置时间到 `~/Library/Caches/AgentIsland/claude_quota_cache.json`，不保存任何对话内容或密钥。

## 录制 15 秒演示动图

```bash
./Scripts/record_demo_gif.sh --launch
# 按提示录制 15 秒屏幕（Cmd+Shift+5），然后转成高清动图：
./Scripts/record_demo_gif.sh recording.mov docs/assets/demo.gif
```

## 开源协议

[MIT](./LICENSE)

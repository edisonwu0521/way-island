<div align="center">

# WayIsland（中文说明）

**同时运行多个 AI 编程代理，不必在终端与编辑器之间来回切换。**

WayIsland 把它们安静地收进 Mac 刘海，抬头即可看清谁在运行中、谁在待回复、谁有未读消息，以及各家剩余额度。原生 Swift 打造，支持 **Claude Code**、**Cursor**、**Codex**、**Antigravity** 与 **WorkBuddy / CodeBuddy**。

[![macOS CI](https://github.com/waystudio-dev/way-island/actions/workflows/ci.yml/badge.svg)](https://github.com/waystudio-dev/way-island/actions/workflows/ci.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-15%2B%20%7C%2027.3%2B%20%E5%AE%9E%E6%97%B6%E6%B4%BB%E5%8A%A8-000000)
![包体积](https://img.shields.io/badge/包体积-~10%20MB-2ea44f)
![静默 CPU](https://img.shields.io/badge/静默%20CPU-~0%25-0ea5e9)
![开源协议](https://img.shields.io/badge/License-MIT-blue.svg)

**[English README](./README.md)** · **[快速开始](#快速开始)** · **[接入新工具](./docs/ADDING_A_HARNESS.md)** · **[签名指南](./docs/SIGNING_AND_INSTALL.md)**

</div>

---

![WayIsland 16秒像素办公室演示](./docs/assets/demo-zh.gif)

- **一眼分辨状态**：绿灯运行中，红灯待回复，蓝灯有未读，橙火容量偏高，点击即可回到对应的编辑器或终端窗口。
- **需要安静时切入纯额度模式**：收起像素办公室，仅在刘海保留各家额度环，静默时几乎不占资源。
- **只读运行，零打扰**：不改动现有工具配置，不安装钩子插件，不上传对话内容，100% MIT 开源免费。

### 试用与安装

先用 100% 模拟数据体验完整 6 房间办公室（完全不读取本机真实对话）：

```bash
git clone https://github.com/waystudio-dev/way-island.git && cd way-island && make demo-zh
```

准备直接安装到 `/Applications/WayIsland.app`：

```bash
curl -fsSL https://raw.githubusercontent.com/waystudio-dev/way-island/v1.0.4/Scripts/install.sh | bash
```

<sub>Apple Silicon · macOS 15.0+ · 需 Xcode（Swift 6+）本机编译约 20 秒 · [官网](https://island.waystudio.dev/)</sub>

![WayIsland 五工具像素办公室与刘海胶囊](./docs/assets/island-showcase-zh.png)

<p align="center">
  <img src="./docs/assets/preview-overview-zh.png" alt="WayIsland 中文像素办公室总览" width="32%" />
  <img src="./docs/assets/preview-inspector-zh.png" alt="员工详情与 AI 秘书询问" width="32%" />
  <img src="./docs/assets/preview-settings-zh.png" alt="五工具可插拔设置面板" width="32%" />
</p>

---

## 技术定位与对比

> **与 Pixel Agents、Claude Squad、cmux 的区别：** Pixel Agents 以 VS Code 面板或本地浏览器办公室形态运行，Claude Squad 负责托管 tmux 会话，cmux 是一款需要你切换过去的终端；WayIsland（Way Studio 独立开源项目，与 `agentisland.si` 及 `agent-island.dev` 无关）独立运行、只读监控，跨五款工具把同仓库会话合并成一间像素办公室，绝不接管你的 PTY。

| 对比项 | **WayIsland** | 常见 Electron / 网页看板 |
| --- | --- | --- |
| **应用体积** | **约 10 MB** 原生 Swift 应用 | 180–400 MB |
| **静默状态** | **收起即暂停动画与会话扫描**（纯额度模式） | 持续轮询 2–8% |
| **运行时依赖** | **零依赖**（无 Python / Node / 后台服务） | 需要常驻脚本或服务 |
| **数据安全性** | **100% 只读访问**本地数据库与日志 | 常需注入钩子或常驻守护 |
| **隐私设计** | **纯本地优先**（AI 秘书与远程 GPU 默认关闭） | 需云端登录或外发数据 |
| **界面语言** | **中文 & English**（自动跟随系统或设置一键切换） | 多为单一语言 |

---

## 100% 免费与 MIT 开源

**WayIsland 采用 MIT 协议 100% 免费开源。** 零付费墙、零授权校验、零遥测，直接从本仓库按你的 macOS SDK 本地编译运行。

- **官网：** [https://island.waystudio.dev/](https://island.waystudio.dev/)
- **源码发布页（`v1.0.4`）：** [GitHub Releases](https://github.com/waystudio-dev/way-island/releases/tag/v1.0.4)

---

## 可核验的纯只读信任清单

WayIsland **绝不修改你的任何编码工具数据、不注入钩子、不常驻后台服务。**

- **仅只读打开以下本地路径（`SQLITE_OPEN_READONLY` + `PRAGMA query_only=ON`，不写任何表数据/结构，已关闭的 WAL 库零旁路文件创建；活跃中的 WAL 库按 SQLite 标准共享内存机制只读附着）：**
  - `~/.claude/`（`projects/`、`subagents/`、`teams/`、`tasks/`、`sessions/`）
  - `~/Library/Application Support/Cursor/User/`（`workspaceStorage/` 与 `globalStorage/state.vscdb` 按主键只读查询；目前读取改名 `Grok Build` 前的旧版 Cursor 路径，新版 Grok Build 适配追踪见 [Issue #4](https://github.com/waystudio-dev/way-island/issues/4)）
  - `~/.codex/`（`state_<N>.sqlite`，当前 `state_5.sqlite`，支持 `CODEX_HOME` / `CODEX_SQLITE_HOME`，及 `sessions/`）
  - `~/.gemini/antigravity/` 与 `~/.gemini/antigravity-cli/`
  - `~/.workbuddy/`（`workbuddy.db`、`projects/`）与 `~/.codebuddy/`
- **本机缓存说明：**
  - 为加快重启并保留近期动态视图，WayIsland 会在 `~/Library/Caches/WayIsland/` 下保存本地缓存（`telemetry_cache.json` 中的会话标题、简短活动摘要及后台命令/提示词预览与日志尾，可选 AI 摘要 `flash_lite_cache.json`，以及本地跳转日志 `ax_nav.log`）。该目录全程不出本机，删除即可一键清空。
- **联网说明：**
  - **零遥测，默认零后台联网。** Claude Code、Cursor、Codex、WorkBuddy 全程纯本地读取。
  - **可选 Antigravity 额度查询（默认关闭）：** 在设置中开启「Antigravity 自动查询剩余额度」后，才会每 5 分钟调用 Antigravity CLI（`agy usage --json`）联系 Google；关闭状态下仍可点击菜单手动刷新。
  - 在可选 AI 秘书与 Antigravity 自动额度查询均未启用（默认状态）时，唯一内置 HTTP 请求是**用户手动点击**菜单里的「检查更新…」（仅向 GitHub Releases 查询最新版本号，不上传任何本地数据）。
  - 可选 AI 秘书（支持 Google Gemini、OpenAI、Anthropic Claude、DeepSeek、OpenRouter、本地免 Key Ollama 及自定义 OpenAI 兼容接口；密钥按接口与域名隔离存本机钥匙串，或仅限官方默认域名读取本地环境变量）与远程 SSH GPU 监控**默认关闭**。
- **点击跳转涉及的可选 macOS 权限说明：**
  - **自动化 / Apple Events（可选，首次点击 CLI 会话触发）：** 仅在本地内存中只读查询你本人的匹配 CLI 进程（`ps`、`lsof` 与 `KERN_PROCARGS2` 原始启动参数，用于精准匹配标签页，不上传），并请求 macOS 自动化权限将对应的 `Terminal.app` 或 `iTerm2` 标签页切到前台。绝不注入命令、不安装钩子、不读取或上传终端画面内容；拒绝后仍会复制精确恢复命令。
  - **辅助功能（可选）：** 仅用于自动切换 Antigravity 桌面端侧边栏对话。
  - **Cursor 工作区直开：** 零额外系统权限。
  - **旧版 `AgentIsland` 升级：** 启动时在本机一次性只读迁移缺失的偏好设置（不上传）；钥匙串密钥与授权码使用新域 `io.github.way-island.WayIsland.*`，旧版 `/Applications/AgentIsland.app` 可手动移到废纸篓。

---

## 支持的五个工具（单用或任意组合）

启动自动探测本机装了哪些工具，设置面板支持逐项切换 **「自动 / 开启 / 关闭」**。

| 工具 | 角标 | 只读数据源 | 剩余额度 | 点击返回 |
| --- | :---: | --- | --- | --- |
| **Claude Code (`cc`)** | `CC` | `~/.claude/projects/`、`subagents/`、`teams/`、`tasks/` | 可选 `statusLine` 桥接（`5h`/`7d`） | 只读进程匹配 + 可选自动化权限切回 Terminal/iTerm2 标签页，否则复制 `claude --resume <id>` |
| **Cursor (`cur`)** | `CUR` | `~/Library/Application Support/Cursor/User/`（仅主键只读查询） | 显示 `--`（本机暂无额度文件） | 零额外权限精准唤起对应 `Cursor.app` 项目窗口 |
| **Codex** | `CDX` | `~/.codex/state_<N>.sqlite`（当前 `state_5.sqlite`，支持 `CODEX_HOME` / `CODEX_SQLITE_HOME`；已过滤内部 `guardian` 记录）与 `sessions/` | 自动读取日志 `rate_limits` | 可选自动化权限切回 Terminal/iTerm2 标签页或唤醒 `Codex.app` 并复制 `codex resume <id>` |
| **Antigravity (`agy`)** | `AGY` | `~/.gemini/antigravity/` 与 `antigravity-cli/` | 可选 `agy usage --json`（默认关闭） | CLI：可选自动化权限切回标签页 / 复制 `agy --conversation <id>`；桌面端：可选辅助功能直达 |
| **WorkBuddy / CodeBuddy** | `WB` | `~/.workbuddy/workbuddy.db` + `projects/`（兼容 `~/.codebuddy/`） | 显示 `--`（本机暂无额度文件） | 唤醒 `WorkBuddy.app` 或可选自动化权限切回 CLI 标签页 / 复制恢复命令 |

> 同一个代码项目里的多工具会话会**自动合并到同一间办公室**，用 `CC / CUR / CDX / AGY / WB` 来源角标清晰区分；房间全员空闲时**自动关灯**。

---

## 整体架构

```mermaid
flowchart LR
    D["ClaudeCodeAdapter\n(projects + subagents + teams)"] --> C["MultiHarnessStateCollector\n(严格只读 · 同目录合并)"]
    F1["CursorAdapter\n(workspace + 仅主键查询)"] --> C
    B["CodexAdapter\n(state_5.sqlite + JSONL)"] --> C
    A["AntigravityAdapter\n(SQLite + CLI)"] --> C
    E["WorkBuddyAdapter\n(workbuddy.db + CodeBuddy CLI)"] --> C
    C --> F["一级刘海胶囊与实时活动\n(1–4 动态额度环 + 办公室开关)"]
    C --> G["二级像素办公室\n(SpriteKit + 双语详情 + 本地 AI 秘书)"]
```

---

## 快速开始

### 一行源码编译（固定 `v1.0.4`）

```bash
curl -fsSL https://raw.githubusercontent.com/waystudio-dev/way-island/v1.0.4/Scripts/install.sh | bash
```

需要本机安装完整 **Xcode（Swift 6+）**，会在本地编译出 ad-hoc 签名的应用（若 tag 拉取失败会直接报错退出，不会静默回退 `main`）。macOS 27.3+ 会附带原生实时活动扩展：在支持灵动岛的机型显示于灵动岛，其他机型显示于菜单栏；macOS 15.0–27.2 自动启用刘海胶囊 / 菜单栏模式，并安装到 `/Applications/WayIsland.app`。

### 本地编译与纯假数据样板楼

```bash
git clone https://github.com/waystudio-dev/way-island.git
cd way-island

make privacy    # 脱敏扫描
make test       # 单元测试
make build      # 编译打包 ./build/WayIsland.app

# 体验 100% 假数据的 6 房间演示办公室（不读任何真实记录）
make demo-zh    # 或：make demo-en

# （可选）安装到 /Applications/WayIsland.app
make install
```

### 系统版本兼容性
- **macOS 27.3+ SDK**：完整编译主程序 + 原生实时活动小组件（`WayIslandWidget.appex`，支持灵动岛的机型显示于灵动岛，其他机型显示于菜单栏）。
- **macOS 15.0 – 27.2 SDK**：自动降级为菜单栏 + 浮动状态胶囊模式（二级像素办公区完整保留，已在 GitHub 云端 `macos-latest` 实测通过）。

签名与授权细节见 [docs/SIGNING_AND_INSTALL.md](./docs/SIGNING_AND_INSTALL.md)。

---

## 可选：Claude Code 额度桥接

Claude Code 默认不把订阅剩余额度写入静态文件。如需显示 `5h` / `7d` 剩余百分比，可在 `~/.claude/settings.json` 中挂载：

```json
{
  "statusLine": {
    "type": "command",
    "command": "/path/to/way-island/Scripts/claude_statusline_bridge.sh"
  }
}
```

脚本仅保存 `{five_hour, seven_day, model}` 到 `~/Library/Caches/WayIsland/claude_quota_cache.json`，不保存任何对话或密钥。

---

## 坦诚说明与后续路线

- **欢迎 Claude Code 用户实测反馈**：目前适配器已通过模拟数据单测与桥接脚本 CI 验证，欢迎真机用户反馈边界情况。
- **WorkBuddy 额度**：目前本地不存储剩余额度百分比，因此如实显示 `--`。
- **计划支持更多工具**：OpenCode、Cline、Windsurf、Gemini CLI、Aider —— 每个只需一个约 150 行的 Swift 文件，详见 **[docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md)**。

## 参与贡献与开源协议

欢迎提交 PR 或 Issue —— 见 [CONTRIBUTING.md](./CONTRIBUTING.md) 与 [docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md)。

采用 [MIT License](./LICENSE) 开源。

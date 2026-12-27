<div align="center">

# Agent Island（中文说明）

**把你的 Mac 刘海胶囊与实时活动，变成多 Agent 编码助手的实时像素指挥楼。**

纯原生 Swift 打造，支持 **Claude Code (`cc`)**、**Cursor (`cur`)**、**Codex**、**Antigravity (`agy`)**、**WorkBuddy / CodeBuddy** 单用或任意组合。

[![macOS CI](https://github.com/edisonwu0521/agent-island/actions/workflows/ci.yml/badge.svg)](https://github.com/edisonwu0521/agent-island/actions/workflows/ci.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-15%2B%20%7C%2027.3%2B%20刘海胶囊-000000)
![包体积](https://img.shields.io/badge/包体积-~6%20MB-2ea44f)
![静默 CPU](https://img.shields.io/badge/静默%20CPU-~0%25-0ea5e9)
![开源协议](https://img.shields.io/badge/License-MIT-blue.svg)

**[English README](./README.md)** · **[快速开始](#快速开始)** · **[接入新工具](./docs/ADDING_A_HARNESS.md)** · **[签名指南](./docs/SIGNING_AND_INSTALL.md)**

</div>

---

![Agent Island 14秒像素指挥楼演示](./docs/assets/demo-zh.gif)

```bash
brew install --cask edisonwu0521/tap/agent-island
```

**免费苹果公证版 `.dmg`（3.3 MB，Apple Silicon）：** [下载最新版本](https://github.com/edisonwu0521/agent-island/releases/latest) · **纯假数据演示楼：** `make demo-zh`

![macOS 刘海胶囊与实时活动四态演示](./docs/assets/island-showcase-zh.png)

<p align="center">
  <img src="./docs/assets/preview-overview-zh.png" alt="Agent HQ 中文全楼总览" width="32%" />
  <img src="./docs/assets/preview-inspector-zh.png" alt="员工详情与秘书碰头询问" width="32%" />
  <img src="./docs/assets/preview-settings-zh.png" alt="五工具可插拔设置面板" width="32%" />
</p>

---

## 为什么做它？

同时开好几个 AI 编程工具并行干活时，最头疼的就是：**谁还在跑、谁在等我拍板、谁的上下文快爆了、各家本周额度还剩多少**。

> **与 Pixel Agents、Claude Squad、cmux 的区别：** Pixel Agents 绑定单一编辑器，Claude Squad 负责托管 tmux 会话，cmux 是替代终端的播放器；Agent Island 是**独立于进程之外的只读 macOS 刘海看台**，跨五款工具把同仓库会话合并成一间办公室，不接管你的终端 PTY。

| 对比项 | **Agent Island** | 常见 Electron / 网页看板 |
| --- | --- | --- |
| **应用体积** | **约 6 MB**（公证 `.dmg` 为 `3.3 MB`） | 180–400 MB |
| **静默 CPU** | **~0%**（文件事件驱动 + 纯用量模式） | 持续轮询 2–8% |
| **运行时依赖** | **零依赖**（无 Python / Node / 后台服务） | 需要常驻脚本或服务 |
| **数据安全性** | **100% 只读访问**本地数据库与日志 | 常需注入钩子或常驻守护 |
| **隐私设计** | **纯本地优先**（AI 秘书与远程 GPU 默认关闭） | 需云端登录或外发数据 |
| **界面语言** | **中文 & English**（自动跟随系统或设置一键切换） | 多为单一语言 |

---

## 永久免费开源 + 可选早鸟支持者

**Agent Island 核心本地监控功能与苹果公证安装包 100% 永久免费（MIT 开源）**，开源代码里绝无任何付费锁或遥测。MIT 核心监控永久免费开放；规划中的 Pro 1.x 本地进阶功能将以独立授权扩展包形式发布。

| 对比 | **免费版 — \$0** | **早鸟支持者 — \$9.90（一次性）** |
| --- | :---: | :---: |
| **安装方式** | `brew install --cask` 或公证版 `.dmg` | 同款苹果公证 `.dmg`（Creem 支持支付宝收款） |
| **功能范围** | 完整本地监控与像素办公楼（MIT） | 支持独立开发持续更新 |
| **后续 Pro 1.x** | — | 赠送规划中的 **Pro 1.x 本地版**永久授权（跨工具费用上限预警、Bark/ntfy/Telegram 手机只读提醒、局域网多机总览、额外主题；不含未来可能推出的云托管服务） |
| **退款保障** | — | 14 天无理由退款 + 若 6 个月内未发布 Pro 1.x 全额退款 |

- **Homebrew 免费安装：** `brew install --cask edisonwu0521/tap/agent-island`
- **免费公证 `.dmg` 直链：** [GitHub Releases](https://github.com/edisonwu0521/agent-island/releases/latest)
- **自愿支持独立开发：** [Early Supporter（\$9.90，Creem）](https://www.creem.io/product/prod_PHmH8FSQddCHXpXspNBIy) · [官网](https://agentisland.waystudio.dev/)

---

## 可核验的纯只读信任清单

Agent Island **绝不修改你的任何编码工具数据、不注入钩子、不常驻后台服务。**

- **仅只读打开以下本地路径（`SQLITE_OPEN_READONLY` + `PRAGMA query_only=ON`，不写任何表数据/结构，已关闭的 WAL 库零旁路文件创建；活跃中的 WAL 库按 SQLite 标准共享内存机制只读附着）：**
  - `~/.claude/`（`projects/`、`subagents/`、`teams/`、`tasks/`、`sessions/`）
  - `~/Library/Application Support/Cursor/User/`（`workspaceStorage/` 与 `globalStorage/state.vscdb` 按主键只读查询）
  - `~/.codex/`（`sqlite/state_5.sqlite` 或 `state_5.sqlite`、`sessions/`）
  - `~/.gemini/antigravity/` 与 `~/.gemini/antigravity-cli/`
  - `~/.workbuddy/`（`workbuddy.db`、`projects/`）与 `~/.codebuddy/`
- **联网说明：**
  - **零遥测，默认零后台联网。** Claude Code、Cursor、Codex、WorkBuddy 全程纯本地读取。
  - **可选 Antigravity 额度查询（默认关闭）：** 在设置中开启「Antigravity 自动查询剩余额度」后，才会每 5 分钟调用 `agy usage --json`（通过你的 `agy` CLI 联系 Google）；关闭状态下仍可点击菜单手动刷新。
  - 在可选 AI 秘书与 Antigravity 自动额度查询均关闭（默认状态）时，唯一内置 HTTP 请求是**用户手动点击**菜单里的「检查更新…」（仅向 GitHub Releases 查询最新版本号，不上传任何本地数据）。
  - 可选 AI 秘书（支持 Google Gemini、OpenAI、Anthropic Claude、DeepSeek、OpenRouter、本地免 Key Ollama 及自定义 OpenAI 兼容接口；密钥按接口与域名隔离存本机钥匙串，或仅限官方默认域名读取本地环境变量）与远程 SSH GPU 监控**默认关闭**。

---

## 支持的五个工具（单用或任意组合）

启动自动探测本机装了哪些工具，设置面板支持逐项切换 **「自动 / 开启 / 关闭」**。

| 工具 | 角标 | 只读数据源 | 剩余额度 | 点击返回 |
| --- | :---: | --- | --- | --- |
| **Claude Code (`cc`)** | `CC` | `~/.claude/projects/`、`subagents/`、`teams/`、`tasks/` | 可选 `statusLine` 桥接（`5h`/`7d`） | 复制 `claude --resume <id>` 并打开目录 |
| **Cursor (`cur`)** | `CUR` | `~/Library/Application Support/Cursor/User/`（仅主键只读查询） | 显示 `--`（本机暂无额度文件） | 唤醒 `Cursor.app` 并打开项目目录 |
| **Codex** | `CDX` | `~/.codex/sqlite/state_5.sqlite` 或 `state_5.sqlite`（已过滤内部 `guardian` 记录）与 `sessions/` | 自动读取日志 `rate_limits` | 复制 `codex resume <id>` 并打开目录 |
| **Antigravity (`agy`)** | `AGY` | `~/.gemini/antigravity/` 与 `antigravity-cli/` | 可选 `agy usage --json`（默认关闭） | 唤醒应用 + 可选侧边栏直达 |
| **WorkBuddy / CodeBuddy** | `WB` | `~/.workbuddy/workbuddy.db` + `projects/`（兼容 `~/.codebuddy/`） | 显示 `--`（本机暂无额度文件） | 唤醒 `WorkBuddy.app` 或复制恢复命令 |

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
    C --> F["一级刘海胶囊与实时活动\n(1–4 动态额度环 + 看台开关)"]
    C --> G["二级像素办公区\n(SpriteKit + 双语详情 + 纯本地秘书)"]
```

---

## 快速开始

### Homebrew 安装（推荐，10 秒装完、苹果公证零拦截）

```bash
brew install --cask edisonwu0521/tap/agent-island
```

也可直接从 [GitHub Releases](https://github.com/edisonwu0521/agent-island/releases/latest) 免费下载苹果公证版 `.dmg`（`arm64`，3.3 MB）。

### 一行源码编译（备选）

```bash
curl -fsSL https://raw.githubusercontent.com/edisonwu0521/agent-island/main/Scripts/install.sh | bash
```

会自动按你本机的 macOS SDK 本地编译（macOS 27.3+ 自动带上原生实时活动小组件，macOS 15.0–27.2 自动启用刘海胶囊 / 菜单栏模式）并安装到 `/Applications/AgentIsland.app`。

### 从源码编译 / 体验演示样板楼

```bash
git clone https://github.com/edisonwu0521/agent-island.git
cd agent-island

make privacy    # 脱敏扫描
make test       # 单元测试
make build      # 编译打包 ./build/AgentIsland.app

# 体验 100% 假数据的 6 房间完整样板楼（不读任何真实记录）
make demo-zh    # 或：make demo-en

# （可选）安装到 /Applications/AgentIsland.app
make install
```

不想装 Xcode？可直接前往 [GitHub Releases](https://github.com/edisonwu0521/agent-island/releases/latest) **免费**下载 Developer ID 签名与苹果公证版 `.dmg`（`arm64`，3.3 MB），或通过 `brew install --cask edisonwu0521/tap/agent-island` 安装。详见 [官网](https://agentisland.waystudio.dev/#download)。

### 系统版本兼容性
- **macOS 27.3+ SDK**：完整编译主程序 + 原生实时活动小组件（`AgentIslandWidget.appex`）。
- **macOS 15.0 – 27.2 SDK**：自动降级为菜单栏 + 浮动状态胶囊模式（二级像素办公区完整保留，已在 GitHub 云端 `macos-latest` 实测通过）。

签名与授权细节见 [docs/SIGNING_AND_INSTALL.md](./docs/SIGNING_AND_INSTALL.md)。

---

## 可选：Claude Code 额度桥接

Claude Code 默认不把订阅剩余额度写入静态文件。如需显示 `5h` / `7d` 剩余百分比，可在 `~/.claude/settings.json` 中挂载：

```json
{
  "statusLine": {
    "type": "command",
    "command": "/path/to/agent-island/Scripts/claude_statusline_bridge.sh"
  }
}
```

脚本仅保存 `{five_hour, seven_day, model}` 到 `~/Library/Caches/AgentIsland/claude_quota_cache.json`，不保存任何对话或密钥。

---

## 坦诚说明与后续路线

- **欢迎 Claude Code 用户实测反馈**：目前适配器已通过模拟数据单测与桥接脚本 CI 验证，欢迎真机用户反馈边界情况。
- **WorkBuddy 额度**：目前本地不存储剩余额度百分比，因此如实显示 `--`。
- **计划支持更多工具**：OpenCode、Cline、Windsurf、Gemini CLI、Aider —— 每个只需一个约 150 行的 Swift 文件，详见 **[docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md)**。

## 参与贡献与开源协议

欢迎提交 PR 或 Issue —— 见 [CONTRIBUTING.md](./CONTRIBUTING.md) 与 [docs/ADDING_A_HARNESS.md](./docs/ADDING_A_HARNESS.md)。

采用 [MIT License](./LICENSE) 开源。

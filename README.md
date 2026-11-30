# Agy Mobile

[English](#english) | [中文说明](#中文说明)

<a id="中文说明"></a>
## 中文说明

**Agy Mobile** 是一个严格遵循官方 [Agent Client Protocol (ACP)](https://agentclientprotocol.com/) 的原生 Flutter iOS 移动端客户端与解耦桥接服务端单仓项目，用于通过内网 / VPN（如 Tailscale、WireGuard）随时在手机上安全操控本机 Antigravity CLI（`agy acp`）。

### 架构概览

```mermaid
flowchart LR
  iOS["Agy Mobile (Flutter iOS)\nSQLite 缓存 + Keychain 令牌"]
  Bridge["bridge/server.mjs\nBearer 鉴权 WebSocket (:8795)\n只读工作区 / 离线账本 / 按需 /usage"]
  Runtime["bridge/runtime_daemon.mjs\n常驻 Unix Socket 守护进程 (0600)"]
  ACP["agy acp --stdio\n唯一官方 ACP 子进程"]

  iOS <-->|"wss/ws + Bearer Token"| Bridge
  Bridge <-->|"Local Unix Socket"| Runtime
  Runtime <-->|"stdio JSON-RPC"| ACP
```

- **双进程解耦（热重启零中断）**：`runtime_daemon.mjs` 单独托管唯一 1 个官方 `agy acp --stdio` 进程；重启上层 `server.mjs` 时不会杀掉正在执行的会话任务。
- **严格合规底线**：100% 走官方 ACP 协议与 `agy` CLI；不注入系统提示词、不伪装客户端标识、不调用私有后端接口、不后台轮询额度、不派生多余无头进程。

### 核心特性

- **零刷新体验与性能隔离**：本地 SQLite 缓存 + 回前台静默 `session/resume`；偏好状态与流式消息解耦，缓存 `ThemeData` + `RepaintBoundary` 隔离重绘。
- **完整 ACP 交互**：多服务器档案与 Keychain 隔离、目录分组会话抽屉（置顶/重命名/归档/下拉刷新）、时间线保序展示（思考折叠、工具调用抽屉与原始输入输出、Diff 审查）、权限审批队列（1/N 切换与会话级免审）、Elicitation 问答卡片、模型/思考强度一体切换、斜杠命令与 `@` 文件联想。
- **移动端阅读与原生体验**：长代码块自动折叠（>25 行）+ 全屏横看、链接/图片全屏缩放与保存相册、`file://` 文档行号只读预览、iOS 原生分享面板（AirDrop/微信/文件 App）、回底「正在输出」动态胶囊、超长回复一键回开头、语音听写与跨会话离线全文搜索。
- **零 Token 工作区与用量透明**：只读 Git 状态/Diff 审查与改动一键引用、离线 Token 账本与缓存命中率统计、按需手动触发 `/usage` 额度查询（30 秒冷却）。

### 目录结构

```text
.
├── lib/                   # Flutter 客户端核心与 UI（全模块 < 800 行）
├── ios/                   # iOS 原生轻量桥接（分享、相册、外链、语音、文件选择）
├── test/                  # Flutter 单元、Widget 与 Golden 回归测试
├── bridge/                # Node.js 解耦 ACP 桥接服务与 runtime 守护进程
│   ├── deploy/systemd/    # 通用 systemd 服务单元示例模板
│   ├── guard-bin/         # 可选防误杀运行时护栏脚本
│   ├── test/              # Node 原生 node:test 单元测试
│   └── .env.example       # 环境变量配置模板
└── .github/workflows/     # 自动测试 CI 与 macOS 无签名 IPA 发布流水线
```

### 快速开始

#### 1. 启动服务端桥接（`bridge/`）

要求：Node.js >= 20，宿主机已安装并登录官方 `agy` CLI。详见 [bridge/README.md](bridge/README.md)。

```bash
cd bridge
npm ci --omit=dev

# 生成随机 Bearer 令牌
export AGY_ACP_BEARER_TOKEN="$(openssl rand -hex 32)"
export BIND_HOST="127.0.0.1"   # 建议改为你的 Tailscale / 内网 IP
export BIND_PORT="8795"

# 终端 1：启动常驻 ACP 运行时守护进程
npm run start:runtime

# 终端 2：启动 WebSocket 桥接服务
npm start
```

生产环境推荐使用 [bridge/deploy/systemd/](bridge/deploy/systemd/) 下的双 systemd 单元模板运行。

#### 2. 安装 iOS 客户端

- **直接下载无签名 IPA**：前往本仓库 [Releases](../../releases) 下载最新 `Agy-unsigned.ipa`（无 `.entitlements`，可通过 AltStore / SideStore / Sideloadly / 自有证书签名安装）。
- **本地开发与测试**：
  ```bash
  flutter pub get
  flutter analyze
  flutter test
  ```
- **连接配置**：打开 App → 设置 → 填写桥接地址（如 `ws://<你的内网IP>:8795` 或反向代理后的 `wss://...`）与 `AGY_ACP_BEARER_TOKEN`。
- **自定义 Bundle ID**：源码默认使用 `com.gaolfun.agymobile`，使用自有开发者账号重签时可在 Xcode 中替换为个人反向域名。

---

<a id="english"></a>
## English

**Agy Mobile** is a monorepo combining a native Flutter iOS client and a decoupled Node.js bridge for the official [Agent Client Protocol (ACP)](https://agentclientprotocol.com/) (`agy acp`).

- **Protocol-Compliant**: Spawns a single official `agy acp --stdio` process; zero private APIs, zero prompt injection, zero client spoofing, zero background quota polling.
- **Zero-Interruption Architecture**: `bridge/runtime_daemon.mjs` keeps the ACP child process alive over a `0600` local Unix socket while `bridge/server.mjs` exposes Bearer-authenticated WebSocket endpoints and read-only workspace/stats helpers.
- **Native iOS UX**: SQLite offline cache & cross-session search, Keychain token storage, collapsible/fullscreen code blocks, streaming scroll-to-bottom pill, native share sheet & photo library save, `file://` read-only line-range preview, and automated unsigned `.ipa` builds via GitHub Actions.

See [bridge/README.md](bridge/README.md), [CONTRIBUTING.md](CONTRIBUTING.md), and [SECURITY.md](SECURITY.md) for deployment, development, and security details.

## License

[MIT](LICENSE)

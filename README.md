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

### 能力边界：能做什么 vs 不能做什么

#### ✅ 能做到什么
- **远程操控宿主机官方 `agy acp` 会话**：通过内网 / VPN（如 Tailscale、WireGuard）随时新建、切换、恢复历史会话，发送文本、图片、文件附件与语音听写，实时流式查看回复、思考过程、工具调用详情与代码 Diff。
- **移动端审批与任务控制**：随时响应工具权限审批（支持多会话 1/N 队列与单会话临时免审）与 Elicitation 交互式提问，支持运行中插话或取消当前回合，切后台/断连后无缝 `session/resume` 续看而不清屏。
- **桥接热重启零中断**：`runtime_daemon.mjs` 与 `server.mjs` 双进程解耦，重启上层 WebSocket 桥接服务不会杀掉正在执行的 Agent 任务。
- **零 Token 工作区审查、账本与离线检索**：只读浏览目录树、源码与行号 `@` 引用、`file://` 链接行号预览、Git 状态与 Diff；纯本地离线统计 Token 用量与缓存命中率；跨会话离线全文检索本地缓存消息；按需手动触发官方 `/usage` 查询剩余额度（30 秒冷却）。
- **原生移动端阅读与分享**：长代码块折叠与全屏横看、图片全屏缩放与保存相册、iOS 系统分享面板（AirDrop / 文件 / 备忘录等）、多服务器档案与 iOS Keychain 令牌隔离。

#### ❌ 不能做到什么（及刻意不做）
- **不能脱离宿主机独立运行**：App 本身不内置模型、也不直连云端大模型 API，必须配合已安装并登录官方 `agy` CLI 的 Linux / macOS 宿主机运行 `bridge/`。
- **不提供交互式 SSH 终端（PTY）或在线代码编辑 / Git 提交**：工作区面板严格**只读**（用于审查与引用），不支持运行 `vim`/`top` 等交互终端，也不直接在 UI 中修改文件或执行 `git commit/push`（改动需通过对话交由 Agent 执行并经审批）。
- **不适合直接裸露公网，也不支持多用户租户**：桥接层面向**个人自托管**，仅提供单 Bearer Token 鉴权并默认监听 `127.0.0.1`，不内置 HTTPS 证书、账号体系或 RBAC 多租户；必须通过 Tailscale / WireGuard 或带 TLS 的反向代理访问。
- **不支持 iOS 后台长连与苹果 APNs 推送**：无签名自签 IPA 不含 `aps-environment` 权限，无法使用 APNs 离线唤醒；如需在断连或锁屏时收到任务完成/审批通知，请通过服务端 `AGY_NOTIFY_CMD` 接入自有通知通道。
- **不提供 App Store 上架版本与 Android / 桌面端官方成品包**：当前仅提供并持续验证 **iOS 无签名 `.ipa`**（需自行签名安装）；Android / Web 端未适配全部原生能力（如语音听写、系统相册保存与原生分享）。
- **绝不突破官方协议与安全底线**：刻意不调用未公开私有接口、不伪装 `clientInfo`、不注入隐藏提示词、不后台定时轮询额度、不派生多余无头 ACP 进程，且硬拦截 `.env`、`.secrets`、`.ssh` 等敏感路径读取。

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

### Capabilities & Limitations

- **What it can do**:
  - Remotely drive your host machine's official `agy acp` sessions over a private network/VPN (create, switch, resume, stream thinking/tool calls/diffs, approve permissions, answer elicitations, send images/files/voice dictation).
  - Hot-restart the WebSocket bridge (`server.mjs`) without interrupting active agent turns thanks to the decoupled `runtime_daemon.mjs`.
  - Inspect workspace files/Git diffs (read-only), cite line ranges (`@path:L10-L20`), view local offline token stats, search cached cross-session history offline, and query `/usage` on demand (30s cooldown).
  - Share exports via iOS native Share Sheet, save images to Photos, and isolate server tokens in iOS Keychain.
- **What it cannot do (by design)**:
  - **Cannot run standalone without a host**: Requires a Linux/macOS host with official `agy` CLI installed and logged in running `bridge/`.
  - **No interactive PTY shell or direct file editing / Git commits**: Workspace inspection is strictly read-only; edits and commands go through agent turns with explicit approval.
  - **Single-user self-hosted only (not for raw public exposure)**: Uses a single Bearer token and binds `127.0.0.1` by default, with no built-in TLS, user accounts, or multi-tenant RBAC—always put it behind Tailscale/WireGuard or a TLS reverse proxy.
  - **No APNs push or permanent iOS background socket**: Unsigned sideloaded IPAs intentionally omit `aps-environment`; configure `AGY_NOTIFY_CMD` on the bridge for offline alerts.
  - **iOS unsigned IPA focus only**: No App Store distribution and no native channel parity for Android/Web builds.
  - **No protocol bypasses**: No private cloud endpoints, no spoofed `clientInfo`, no hidden prompt injection, no background quota polling, and hard blocks on reading sensitive credential paths (`.env`, `.secrets`, `.ssh`, etc.).

See [bridge/README.md](bridge/README.md), [CONTRIBUTING.md](CONTRIBUTING.md), and [SECURITY.md](SECURITY.md) for deployment, development, and security details.

## License

[MIT](LICENSE)

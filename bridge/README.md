# Agy ACP Bridge (`bridge/`)

为 Agy Mobile 提供解耦、安全、零中断的 Antigravity ACP（`agy acp --stdio`）WebSocket 桥接层。

## 架构说明

本服务拆分为两个独立进程，通过 `0600` 权限本地 Unix Socket（默认 `/run/agy-acp-bridge/acp.sock`）通信：

1. **`runtime_daemon.mjs`（常驻运行时）**：
   - 仅管理唯一 1 个官方 `agy acp --stdio` 子进程，不加载任何桥接鉴权令牌。
   - 在桥接重启短窗口内缓冲 stdout 帧与会话运行态，实现桥接热更新零中断。
2. **`server.mjs`（WebSocket 桥接层）**：
   - 默认仅监听 `127.0.0.1:8795`，强制校验 `AGY_ACP_BEARER_TOKEN`（`crypto.timingSafeEqual`），内置心跳保活、Origin 白名单与单 IP 401 滑动限流（`ws_guard.mjs`）。
   - 同时放行 `/` 与 `/acp` WebSocket 升级，提供只读 `GET /healthz`（`200 JSON`）健康检查、工作区文件/Git 审查（防符号链接与敏感路径穿越）、离线本地账本统计、按需 `/usage` 额度查询（30 秒冷却）与多通道离线提醒（默认关闭）。

## 快速启动

```bash
npm ci --omit=dev
cp .env.example .env
# 编辑 .env 设置随机 AGY_ACP_BEARER_TOKEN 与内网 BIND_HOST（切勿提交 .env）
```

### 前台试运行

```bash
# 终端 1：启动常驻运行时
AGY_RUNTIME_SOCK=/tmp/agy-acp.sock npm run start:runtime

# 终端 2：启动桥接服务
AGY_RUNTIME_SOCK=/tmp/agy-acp.sock \
AGY_ACP_BEARER_TOKEN="$(openssl rand -hex 32)" \
BIND_HOST=127.0.0.1 \
BIND_PORT=8795 \
npm start
```

### 终端扫码配对

```bash
# 在交互终端中生成连接二维码与 agy://connect 链接（支持 --print 非交互脚本输出）
npm run pair
```

### systemd 部署（推荐）

参考并复制 [deploy/systemd/agy-acp-runtime.service.example](deploy/systemd/agy-acp-runtime.service.example) 与 [deploy/systemd/agy-acp-bridge.service.example](deploy/systemd/agy-acp-bridge.service.example) 到 `/etc/systemd/system/`，替换其中的 `YOUR_USER`、路径及 `EnvironmentFile`（确保环境文件权限 `chmod 600`）后启用：

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now agy-acp-runtime.service agy-acp-bridge.service
```

## 环境变量说明

完整配置项见 [.env.example](.env.example)：

| 变量 | 必填 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `AGY_ACP_BEARER_TOKEN` | 是 | 无 | WebSocket Bearer 鉴权密钥 |
| `BIND_HOST` | 否 | `127.0.0.1` | 监听地址（建议设为内网/Tailscale IP） |
| `BIND_PORT` | 否 | `8795` | 监听端口 |
| `WS_PING_INTERVAL_MS` | 否 | `18000` | WebSocket Ping/Pong 心跳间隔（毫秒） |
| `ALLOWED_ORIGINS` | 否 | 空（仅放行无 Origin 原生端） | 允许的浏览器 Origin 白名单（逗号分隔） |
| `AGY_RUNTIME_SOCK` | 否 | `/run/agy-acp-bridge/acp.sock` | 双进程本地 Unix Socket 路径 |
| `DEFAULT_CWD` | 否 | `$HOME` | 新建会话默认浏览的工作区目录 |
| `AGY_BRAIN_DIR` | 否 | `~/.gemini/antigravity-cli/brain` | 本地离线用量账本目录 |
| `AGY_NOTIFY_CMD` | 否 | 空（关闭） | 可选外部离线提醒可执行脚本路径 |
| `AGY_BARK_URL` | 否 | 空（关闭） | Bark 推送地址（如 `https://api.day.app/<key>`） |
| `AGY_NTFY_URL` | 否 | 空（关闭） | ntfy 推送主题地址（如 `https://ntfy.sh/<topic>`） |
| `AGY_NTFY_TOKEN` | 否 | 空 | 可选 ntfy Bearer 鉴权令牌 |
| `AGY_WEBHOOK_URL` | 否 | 空（关闭） | 通用 Webhook POST JSON 地址 |
| `NOTIFY_CONFIG_PATH` | 否 | `bridge/notify_config.json` | 提醒偏好持久化路径 |

## 运行单元测试

使用 Node.js 内置 `node:test`（零外部测试依赖、不联网、不触发真实 CLI）：

```bash
npm test
```

# Security Policy

## Architectural Security Baselines

This repository follows a zero-trust, official-protocol-only design:

1. **Official ACP Only**: The bridge spawns a single official `agy acp --stdio` child process and communicates over standard JSON-RPC ACP. No undocumented private APIs, no spoofed client identities, and no background polling loops.
2. **Credential Isolation**:
   - The persistent runtime daemon (`bridge/runtime_daemon.mjs`) runs without loading bridge secrets.
   - The WebSocket bridge (`bridge/server.mjs`) enforces Bearer token authentication using constant-time comparison (`crypto.timingSafeEqual`) and binds to `127.0.0.1` by default.
   - Workspace read-only inspection (`bridge/workspace_fs.mjs`) resolves real paths via `fs.realpathSync` and blocks sensitive directories/files (`.env`, `.secrets`, `.ssh`, `.gnupg`, private keys, `/etc`, `/proc`, etc.) as well as symlink traversal.
3. **Client Storage & Sideload Safety**:
   - Server Bearer tokens are stored in iOS Keychain (`flutter_secure_storage`), never in plaintext preferences.
   - The iOS build ships unsigned without `.entitlements` files so users can safely sign and install with their own Apple ID or certificate.

## Reporting a Vulnerability

If you discover a security issue (such as path traversal, token leakage, or authentication bypass), please do **not** open a public issue with exploit details.

Instead, report it privately via GitHub Security Advisories for this repository, including:
- Affected component (`lib/`, `ios/`, or `bridge/`) and version/commit
- Minimal reproduction steps and impact assessment

We will acknowledge reports promptly and coordinate a fix before public disclosure.

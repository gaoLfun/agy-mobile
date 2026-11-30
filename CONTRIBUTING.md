# Contributing to Agy Mobile

Thanks for your interest in contributing! This repository is a monorepo containing both the Flutter iOS client (root) and the Node.js ACP bridge (`bridge/`).

## Repository Layout

- `lib/core/` — ACP WebSocket client, state controller, SQLite local store, offline search, native iOS channel wrappers
- `lib/ui/` — Pages and reusable UI widgets (kept modular, each Dart file `< 800` lines)
- `ios/` — Minimal Swift native bridges (`AppDelegate.swift`: link opening, voice dictation, file picker, native share, photo save)
- `test/` — Unit, widget, and golden UI tests
- `bridge/` — Decoupled Node.js runtime daemon + WebSocket bridge + `node:test` unit suite

## Coding Guidelines

1. **Keep files focused and bounded**: Keep Dart/MJS source files under 800 lines; split by responsibility rather than growing monolithic files.
2. **Respect protocol compliance**: Never inject hidden prompts, never spoof `clientInfo`, never call private cloud endpoints, and never add background quota polling.
3. **No secrets or personal paths**: Never commit tokens, private IPs, `.env`, `notify_config.json`, or `*.entitlements`. Use environment variables and `os.homedir()` defaults.
4. **Clear comments & error handling**: Add concise header doc comments for modules and avoid bare empty `catch` blocks.

## Local Verification Before Opening a PR

### Flutter Client
```bash
flutter pub get
flutter analyze
flutter test
```

### ACP Bridge
```bash
cd bridge
npm ci
npm test
```

Pull requests should pass both `ci.yml` workflows (Flutter analyze/tests + Bridge unit tests) with zero warnings.

# Agy Mobile

A compliant, native Flutter iOS client for the official [Agent Client Protocol (ACP)](https://agentclientprotocol.com/) (`agy acp`).

## Highlights
- Native Flutter rendering (no WebView shell), local SQLite cache for zero-reload foreground resume (`session/resume`).
- Full ACP interaction: session list/create/resume/load, Markdown & code blocks, collapsible thinking, tool call cards, permission approval bar, model & mode pickers, slash commands, image attachments, and built-in diagnostic logs.
- Automated unsigned iOS `.ipa` builds via GitHub Actions (`macos-26` + Flutter 3.50.1).

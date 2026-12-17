---
id: cch-03
title: The helper clicks, types, scrolls and presses keys, and refuses when it must
type: AFK
status: todo
blocked_by: [cch-01]
parent: wenrwa-arena docs/adr/0062-computer-control-lives-in-the-hiveop-desktop-app.md
repo: hiveop-apps
---

CGEvent primitives (`click`, `type`, `key`, `scroll`, `move`). Refuses with a reason when: no Accessibility grant, screen locked, secure input on, or the front app is on the ADR-0061 §6 deny list (Terminal, iTerm, Warp, VS Code, Cursor, HiveOp, Keychain Access, System Settings, password managers). The deny check runs per event, not per task.

---
id: cch-05
title: Tasks run as a Claude computer-use loop in the managed bridge, under every ADR-0061 §6 rule
type: AFK
status: todo
blocked_by: [cch-02, cch-03, cch-04]
parent: wenrwa-arena docs/adr/0062-computer-control-lives-in-the-hiveop-desktop-app.md
repo: Wenrwa-Marketplace cli (coordinate with the S6 owner)
---

`computer-task` → loop (screenshot → Claude computer-use tool → helper primitive) with fresh passkey proof, draft-only preamble, time limit, dead-man rule, Stop, billed in credits at or above cost. Replaces S6-on-Freefall. Every act carries `expect` = the app the model saw at that point in the latest screenshot (cch-03), and the loop re-screenshots on `target-changed` instead of retrying blind.

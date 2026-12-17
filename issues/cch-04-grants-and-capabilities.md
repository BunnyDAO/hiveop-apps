---
id: cch-04
title: Ask for the two grants from the app, and advertise computer.screen / computer.act only when held
type: HITL
status: todo
blocked_by: [cch-01]
parent: wenrwa-arena docs/adr/0062-computer-control-lives-in-the-hiveop-desktop-app.md
repo: hiveop-apps + Wenrwa-Marketplace cli
---

App menu + pane checklist: "Let HiveOp see this Mac" / "Let HiveOp use this Mac" open the exact System Settings pane; the helper's live `status` shows ✓ as soon as the switch flips. The managed bridge reads the helper's status and advertises `computer.screen` / `computer.act` (ADR-0062 §4). The CLI-only bridge never does. HITL: owner flips the switches.

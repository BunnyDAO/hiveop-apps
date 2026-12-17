---
id: cch-04
title: Ask for the two grants from the app, and advertise computer.screen / computer.act only when held
type: HITL
status: in-progress (owner drill)
blocked_by: [cch-01]
parent: wenrwa-arena docs/adr/0062-computer-control-lives-in-the-hiveop-desktop-app.md
repo: hiveop-apps + Wenrwa-Marketplace cli
---

App menu + pane checklist: "Let HiveOp see this Mac" / "Let HiveOp use this Mac" open the exact System Settings pane; the helper's live `status` shows ✓ as soon as the switch flips. The managed bridge reads the helper's status and advertises `computer.screen` / `computer.act` (ADR-0062 §4). The CLI-only bridge never does. HITL: owner flips the switches.

## Progress (2026-12-16)

App side done in 0.1.7 (built, notarized, installed on the owner's Mac only — NOT published as a release): helper `request {grant}` (screen: `CGRequestScreenCaptureAccess` + opens Privacy_ScreenCapture; accessibility: `AXIsProcessTrustedWithOptions(prompt)` + opens Privacy_Accessibility); tray "Computer control" rows from `computerMenu.ts` (✓ held / "Let HiveOp see|use this Mac…" missing), refreshed every 5 s. Live: the installed app's helper reports screen=false, accessibility=false (its own identity, not iTerm's). Parent watch hardened with a kqueue exit source (next build). Left: owner clicks both rows and confirms macOS lists "HiveOp"; then the bridge advertises computer.screen/act (Marketplace cli, with cch-05).

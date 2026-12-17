---
id: cch-02
title: The helper draws a HiveOp-cyan cursor and task strip while HiveOp controls the Mac
type: AFK
status: done
blocked_by: [cch-01]
parent: wenrwa-arena docs/adr/0062-computer-control-lives-in-the-hiveop-desktop-app.md
repo: hiveop-apps
---

`overlay {show|move|hide, x, y, label}`: a click-through, all-Spaces window with a #00D4FF cursor and a one-line strip ("HiveOp · drafting…", Stop). Hidden whenever no task runs. Respects Reduce Motion.

## Done (2026-12-16)

`overlay {action: show|move|hide, x, y, label}` (HelperCore `OverlayCommand`: finite, ±20000 pt, label ≤ 80 chars; else `bad-request`). `OverlayController`: borderless non-activating panel at the overlay window level, click-through, all Spaces + full-screen; a #00D4FF ring and dot (`Brand.accentHex`), the label as a cyan pill; moves animate 0.15 s unless Reduce Motion. The helper now runs as an accessory NSApplication (no Dock icon). Verified on the owner's Mac: ring centre lands on the requested CG point and follows `move`; the helper's own `capture` leaves the overlay out. 12 Swift tests. Stop button and the task strip wait for cch-05 (they need a task to stop).

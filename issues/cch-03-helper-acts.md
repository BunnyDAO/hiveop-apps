---
id: cch-03
title: The helper clicks, types, scrolls and presses keys, and refuses when it must
type: AFK
status: done
blocked_by: [cch-01]
parent: wenrwa-arena docs/adr/0062-computer-control-lives-in-the-hiveop-desktop-app.md
repo: hiveop-apps
---

CGEvent primitives (`click`, `type`, `key`, `scroll`, `move`). Refuses with a reason when: no Accessibility grant, screen locked, secure input on, or the front app is on the ADR-0061 §6 deny list (Terminal, iTerm, Warp, VS Code, Cursor, HiveOp, Keychain Access, System Settings, password managers). The deny check runs per event, not per task.

## Code done (2026-12-16); live drill pending

`act {action: click|move|type|key|scroll, …, expect?}`. HelperCore `ActCommand` (left/right, 1–2 clicks, text ≤ 2000, named keys + a–z/0–9, ≤ 3 modifiers, scroll ±50) and `ActGuard` checked before EVERY event: not-granted → locked → secure-input (keyboard only; clicks still allowed) → denied-app (front app OR the app owning the window under the point; ADR-0061 §6 list + other terminals, editors, password managers, Script Editor, Automator). New: `expect` names the app the model saw there; a different app now → `target-changed` with `found` (the screen moved on since the screenshot). `MacActions` posts CGEvents (HID tap) and reads CGSession lock, `IsSecureEventInputEnabled`, frontmost app, `CGWindowListCopyWindowInfo` owner at the point (own overlay skipped). 21 Swift tests.

Live on the owner's Mac: a click while iTerm was front → `denied-app` ✓; with another app (VisionUI) holding secure input, typing → `secure-input` ✓. NOT yet live-verified: a click/type landing in a known test window — the owner's desktop kept changing under the test (Bunny Ops, then Word came to the front), which is exactly what `expect` now refuses. Run the drill with the desktop quiet: a dedicated test window, `expect` set, read the result back.

## Live drill passed (2026-12-17)

On the owner's Mac, owner watching, both grants on (installed 0.1.8 identity verified: status screen+accessibility true, a real capture). Test window: click the text box → type "hello from HiveOp" → click the button, each with `expect: com.google.Chrome`; read back from the page: text present, button clicked. First attempt was refused `target-changed` (found com.openai.sky.dive): Skydive keeps a click-through window at layer 102 over the whole display. Fix: `WindowPick` skips a raised window that covers a whole display (and alpha ≤ 0.05); a raised smaller one (menu, popover) still counts. Ships in the next app build (0.1.9); the installed 0.1.8 helper still has the old rule.

---
id: cch-01
title: A HiveOp helper inside the app reports its grants and takes a still of the screen
type: AFK
status: done
blocked_by: []
parent: wenrwa-arena docs/adr/0062-computer-control-lives-in-the-hiveop-desktop-app.md
repo: hiveop-apps
---

## What to build

`desktop/helper`: a Swift package building `HiveOp Computer Helper`. The app launches it with `--socket <path>` in a 0700 folder under the app's data dir. It speaks line-delimited JSON (`{id, op, ...}` → `{id, ok, ...}`): `status` (macOS version, screen + accessibility grants via `CGPreflightScreenCaptureAccess` / `AXIsProcessTrusted`), `capture {maxWidth, quality}` (ScreenCaptureKit still → base64 JPEG; `not-granted` without the grant; `unsupported` before macOS 14). The app side (`src/computerHelper.ts`) spawns it, restarts it with backoff, and offers `request(op)` with timeouts.

## Acceptance criteria

- [x] Swift tests: request parsing, replies, refusal of unknown ops and oversize lines
- [x] vitest: client matches replies by id, times out, survives a helper exit
- [x] Local run: `status` answers; `capture` answers `not-granted` or a JPEG
- [x] The packaged app carries the helper in `Contents/Helpers`, signed with the app

## Blocked by

None.

## Done (2026-12-16)

`desktop/helper` (Swift 6, macOS 13+, capture 14+): HelperCore `Handler` (status, capture, fixed refusal words, 16 KB line cap) + `MacSystem` (CGPreflightScreenCaptureAccess / AXIsProcessTrusted, ScreenCaptureKit still excluding the helper's own windows) + a 0600 Unix-socket server that exits when its parent goes. App side: `src/computerHelper.ts` (client by id, timeouts, helper-gone, supervisor with 2s→30s backoff) and `src/computerHelperHost.ts` (0700 `userData/helper`), started in main.ts on macOS (not in smoke runs); it logs `status` and asks for nothing. `npm run helper:build` makes one universal binary in `helper/dist`; electron-builder `extraFiles` puts it in `Contents/Helpers`, signed Developer ID Wenrwa LLC with the hardened runtime (`codesign --verify --deep --strict` OK). Verified: 7 Swift tests, 11 new vitest (312 total), a live status + 960 px capture from the dev and the signed binary. Not yet: which name macOS shows on the grant when the packaged app asks — cch-04 (HITL).

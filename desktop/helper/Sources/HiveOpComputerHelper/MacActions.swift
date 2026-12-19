import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import HelperCore

/// cch-03: read the Mac right before an event, and post the event.
enum MacActions {
    static func state(for c: ActCommand) async -> ActState {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked = (session?["CGSSessionScreenIsLocked"] as? Bool) == true
            || (session?[kCGSessionOnConsoleKey as String] as? Bool) == false
        let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        let target: String?
        if let (x, y) = point(of: c) { target = ownerBundle(atX: x, y: y) ?? front } else { target = front }
        return ActState(accessibility: AXIsProcessTrusted(), locked: locked, secureInput: IsSecureEventInputEnabled(),
                        frontBundle: front, targetBundle: target)
    }

    static func point(of c: ActCommand) -> (Double, Double)? {
        switch c {
        case let .click(x, y, _, _), let .move(x, y), let .scroll(x, y, _, _): return (x, y)
        case .type, .key: return nil
        }
    }

    /// The app whose on-screen window is frontmost at this point (our own overlay skipped).
    static func ownerBundle(atX x: Double, y: Double) -> String? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let windows: [WindowInfo] = list.compactMap { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? [String: Double],
                  let rect = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
            return WindowInfo(pid: pid, layer: w[kCGWindowLayer as String] as? Int ?? 0, alpha: w[kCGWindowAlpha as String] as? Double ?? 1, bounds: rect)
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        let displays = ids.prefix(Int(n)).map { CGDisplayBounds($0) }
        guard let pid = WindowPick.owner(at: CGPoint(x: x, y: y), windows: windows, displays: displays, selfPid: getpid()) else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    static func perform(_ c: ActCommand) async {
        let src = CGEventSource(stateID: .hidSystemState)
        switch c {
        case let .move(x, y):
            CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?.post(tap: .cghidEventTap)
        case let .click(x, y, button, count):
            let p = CGPoint(x: x, y: y)
            let (down, up, cg): (CGEventType, CGEventType, CGMouseButton) = button == .left
                ? (.leftMouseDown, .leftMouseUp, .left) : (.rightMouseDown, .rightMouseUp, .right)
            CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: cg)?.post(tap: .cghidEventTap)
            for n in 1...count {
                for t in [down, up] {
                    let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: cg)
                    e?.flags = []
                    e?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                    e?.post(tap: .cghidEventTap)
                    try? await Task.sleep(nanoseconds: 12_000_000)
                }
            }
        case let .type(text):
            let units = Array(text.utf16)
            // Short text one key at a time, like a keyboard: some apps (Calculator)
            // drop all but the first character of a multi-character event, and the
            // model then saw half its input and redid it (measured 2026-12-18).
            if units.count <= 64 {
                for u in units {
                    for down in [true, false] {
                        let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                        // Never inherit a modifier from the shortcut before (Cmd-L then "w" must not be Cmd-W).
                        e?.flags = []
                        var one = u
                        e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &one)
                        e?.post(tap: .cghidEventTap)
                    }
                    try? await Task.sleep(nanoseconds: 4_000_000)
                }
                return
            }
            var i = 0
            while i < units.count {
                let chunk = Array(units[i..<min(i + 16, units.count)])
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                    e?.flags = []
                    chunk.withUnsafeBufferPointer { e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                    e?.post(tap: .cghidEventTap)
                }
                i += 16
                try? await Task.sleep(nanoseconds: 8_000_000)
            }
        case let .key(key, modifiers):
            guard let code = keyCode(key) else { return }
            var flags = CGEventFlags()
            for m in modifiers {
                switch m {
                case .cmd: flags.insert(.maskCommand)
                case .shift: flags.insert(.maskShift)
                case .option: flags.insert(.maskAlternate)
                case .control: flags.insert(.maskControl)
                }
            }
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
                e?.flags = flags
                e?.post(tap: .cghidEventTap)
            }
        case let .scroll(x, y, dx, dy):
            CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?.post(tap: .cghidEventTap)
            CGEvent(scrollWheelEvent2Source: src, units: .line, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)?.post(tap: .cghidEventTap)
        }
    }

    static func keyCode(_ k: String) -> CGKeyCode? {
        let named: [String: Int] = [
            "return": kVK_Return, "tab": kVK_Tab, "escape": kVK_Escape, "delete": kVK_Delete,
            "forwarddelete": kVK_ForwardDelete, "space": kVK_Space, "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "up": kVK_UpArrow, "down": kVK_DownArrow, "home": kVK_Home, "end": kVK_End,
            "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        ]
        if let n = named[k] { return CGKeyCode(n) }
        let ansi: [Character: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
            "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
            "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
            "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        ]
        guard k.count == 1, let c = k.first, let v = ansi[c] else { return nil }
        return CGKeyCode(v)
    }
}

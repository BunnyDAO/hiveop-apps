import AppKit
import ApplicationServices
import Foundation
import HelperCore

/// Reads the front window's accessibility tree into AXItems (HelperCore/AXItems.swift).
/// Bounded: at most `visitLimit` nodes and `budget` seconds, so a huge web page
/// never stalls a command. Chromium and Electron apps build their tree only when
/// asked (AXManualAccessibility / AXEnhancedUserInterface), as screen readers do.
enum AXWalk {
    static let visitLimit = 4000
    static let budget: TimeInterval = 0.35
    static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.brave.Browser", "com.microsoft.edgemac",
        "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium",
    ]

    /// The part of a window (global, top-left origin) that is on the display it mostly sits on.
    static func onDisplay(_ r: CGRect) -> CGRect {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var n: UInt32 = 0
        guard CGGetDisplaysWithRect(r, 8, &ids, &n) == .success, n > 0 else { return r }
        var best = r, area: CGFloat = -1
        // The usable part of each display: not under the menu bar or the Dock, where a click
        // on a half-hidden item misses (a "first result" at the very bottom edge did).
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        for d in ids.prefix(Int(n)) {
            var usable = CGDisplayBounds(d)
            if let scr = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == d }) {
                let v = scr.visibleFrame
                usable = CGRect(x: v.minX, y: mainHeight - v.maxY, width: v.width, height: v.height)
            }
            // A hidden Dock wakes at the bottom edge and swallows a click there (2026-12-18).
            usable.size.height -= 12
            let cut = r.intersection(usable)
            if !cut.isNull, cut.width * cut.height > area { area = cut.width * cut.height; best = cut }
        }
        return best
    }

    static func snapshot(max: Int) -> AXSnapshot? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.2)
        let bundle = front.bundleIdentifier ?? ""
        // Electron apps expose their tree only when asked; Chromium browsers via enhanced UI.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if chromium.contains(bundle) {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &winRef) == .success, let winRef else {
            return AXSnapshot(app: front.localizedName ?? "", bundle: bundle, items: [])
        }
        let window = winRef as! AXUIElement
        let wf = frame(of: window)
        let started = Date()
        var queue: [AXUIElement] = [window]
        var i = 0
        var raw: [AXItem] = []
        let attrs = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                     "AXPlaceholderValue", kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute] as CFArray
        while i < queue.count, i < visitLimit, Date().timeIntervalSince(started) < budget {
            let el = queue[i]; i += 1
            var valuesRef: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(el, attrs, AXCopyMultipleAttributeOptions(rawValue: 0), &valuesRef) == .success,
                  let values = valuesRef as? [AnyObject], values.count == 9 else { continue }
            let role = values[0] as? String ?? ""
            let sub = values[1] as? String ?? ""
            if let kids = values[8] as? [AXUIElement] { queue.append(contentsOf: kids) }
            let kind = AXItem.roles[sub] ?? AXItem.roles[role]
            guard let kind else { continue }
            let title = values[2] as? String ?? ""
            let desc = values[3] as? String ?? ""
            let val = values[4] as? String
            let placeholder = values[5] as? String ?? ""
            var label = !title.isEmpty ? title : !desc.isEmpty ? desc : placeholder
            if label.isEmpty, kind == "text" || kind == "heading" { label = val ?? "" }
            guard let p = point(values[6]), let s = size(values[7]) else { continue }
            let showValue = ["field", "textarea", "search", "combo", "checkbox", "radio", "popup", "slider"].contains(kind)
            raw.append(AXItem(role: kind, label: label, value: showValue ? val : nil, x: p.x, y: p.y, w: s.width, h: s.height))
        }
        // A window can run past the screen's edge: only what is on the display can be clicked.
        let seen = wf.map { onDisplay($0) }
        let items = AXItem.compact(raw, within: seen.map { ($0.minX, $0.minY, $0.width, $0.height) }, max: max)
        return AXSnapshot(app: front.localizedName ?? "", bundle: bundle, items: items)
    }

    private static func frame(of el: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &s) == .success,
              let pt = point(p), let sz = size(s) else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    private static func point(_ v: AnyObject?) -> CGPoint? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &pt) ? pt : nil
    }

    private static func size(_ v: AnyObject?) -> CGSize? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var sz = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &sz) ? sz : nil
    }
}

/// An app's windows and raising one (owner 2026-12-18: "open regular chrome" when
/// incognito and two profiles are open in one Chrome).
enum AXWindows {
    /// By bundle id, or "pid:N" for an app with no bundle id (a dev build run from its folder,
    /// like "Vesper": live 2026-12-19). Apps that have a bundle id are reached only by it.
    static func app(_ key: String) -> NSRunningApplication? {
        if key.hasPrefix("pid:"), let pid = pid_t(key.dropFirst(4)), pid > 0 {
            guard let a = NSRunningApplication(processIdentifier: pid), a.bundleIdentifier == nil, a.activationPolicy == .regular else { return nil }
            return a
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: key).first
    }

    static func list(bundle: String) -> [AppWindow]? {
        guard let app = app(bundle) else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.2)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &ref) == .success, let wins = ref as? [AXUIElement] else { return nil }
        var mainRef: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(el, kAXMainWindowAttribute as CFString, &mainRef)
        var out: [AppWindow] = []
        for (i, w) in wins.enumerated() {
            let role = str(w, kAXSubroleAttribute)
            if role != nil && role != "AXStandardWindow" { continue }
            let title = str(w, kAXTitleAttribute) ?? ""
            let minimized = (bool(w, kAXMinimizedAttribute)) ?? false
            let main = mainRef.map { CFEqual($0, w) } ?? false
            out.append(AppWindow(index: i, title: title, main: main, minimized: minimized, toolbar: toolbarLabels(w)))
        }
        return out
    }

    static func raise(bundle: String, index: Int) -> Bool {
        guard let app = app(bundle) else { return false }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &ref) == .success, let wins = ref as? [AXUIElement], index < wins.count else { return false }
        let w = wins[index]
        AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        // A background helper's activate() can be refused (macOS 14 cooperative activation): the
        // app's own frontmost attribute, through Accessibility, is not.
        AXUIElementSetAttributeValue(el, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        app.activate()
        return true
    }

    /// The labels of buttons near the top of a window (Chrome's avatar button says "Incognito" or the profile).
    private static func toolbarLabels(_ w: AXUIElement) -> [String] {
        var labels: [String] = []
        var queue: [AXUIElement] = [w]
        var i = 0
        var topY: CGFloat = .greatestFiniteMagnitude
        var pRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &pRef) == .success, let pRef, CFGetTypeID(pRef) == AXValueGetTypeID() {
            var pt = CGPoint.zero
            if AXValueGetValue(pRef as! AXValue, .cgPoint, &pt) { topY = pt.y }
        }
        let started = Date()
        while i < queue.count, i < 400, labels.count < 12, Date().timeIntervalSince(started) < 0.08 {
            let el = queue[i]; i += 1
            let role = str(el, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" { continue }
            if role == "AXButton" || role == "AXPopUpButton" || role == "AXMenuButton" {
                var y: CGFloat = 0
                var r2: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &r2) == .success, let r2, CFGetTypeID(r2) == AXValueGetTypeID() {
                    var pt = CGPoint.zero
                    if AXValueGetValue(r2 as! AXValue, .cgPoint, &pt) { y = pt.y }
                }
                if topY == .greatestFiniteMagnitude || y - topY < 120 {
                    let l = [str(el, kAXTitleAttribute), str(el, kAXDescriptionAttribute)].compactMap { $0 }.first { !$0.isEmpty } ?? ""
                    if !l.isEmpty && !labels.contains(l) { labels.append(l) }
                }
            }
            var kids: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &kids) == .success, let ks = kids as? [AXUIElement] { queue.append(contentsOf: ks) }
        }
        return labels
    }

    private static func str(_ el: AXUIElement, _ a: String) -> String? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, a as CFString, &v) == .success ? v as? String : nil
    }
    private static func bool(_ el: AXUIElement, _ a: String) -> Bool? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, a as CFString, &v) == .success ? (v as? Bool) : nil
    }
}

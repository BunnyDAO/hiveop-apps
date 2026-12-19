import AppKit
import HelperCore

/// The HiveOp cursor (ADR-0062 §1 "show"): a click-through, all-Spaces panel
/// with a cyan ring and an optional one-line label. It never takes focus or
/// clicks, and capture leaves it out (the helper's own windows are excluded).
@MainActor
final class OverlayController {
    private let size = CGSize(width: 220, height: 64)
    private lazy var panel: NSPanel = makePanel()
    private let ring = CursorView(frame: .zero)
    private let bubble = BubbleController()
    /// Where the ring is (CoreGraphics), so a message sits next to it.
    private var ringAt: CGPoint?
    /// A box points into one app's window (owner 2026-12-18: it stayed up after alt-tab):
    /// it goes when that app is no longer in front, or after a few seconds.
    private var boxGen = 0
    private var switchWatch: NSObjectProtocol?
    static let boxSeconds: Double = 8

    private func dropBox() {
        guard ring.box != nil else { return }
        boxGen += 1
        ring.box = nil
        ringAt = nil
        panel.orderOut(nil)
        bubble.hide()
    }

    private func watchSwitches() {
        guard switchWatch == nil else { return }
        switchWatch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dropBox() }
        }
    }

    func apply(_ c: OverlayCommand) {
        switch c {
        case let .say(text, x, y, seconds):
            let at = x.flatMap { x in y.map { CGPoint(x: x, y: $0) } } ?? (panel.isVisible ? ringAt : nil)
            bubble.say(text, near: at, seconds: seconds)
        case .unsay:
            bubble.hide()
        case .hide:
            ringAt = nil
            panel.orderOut(nil)
        case let .show(x, y, label):
            ring.box = nil
            ring.label = label
            place(x: x, y: y, animate: false)
            panel.orderFrontRegardless()
        case let .move(x, y):
            ring.box = nil
            place(x: x, y: y, animate: panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        case let .box(x, y, w, h, label):
            ring.label = label
            ring.box = CGSize(width: w, height: h)
            // The panel covers the box plus a margin, and the label pill above it.
            let pad = CursorView.boxPad
            let mainHeight = NSScreen.screens.first?.frame.height ?? 0
            // Wide enough for the whole tag above a small box (it was clipped to "Boo").
            let tag = label.map { NSAttributedString(string: $0, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).size().width + 14 + 8 } ?? 0
            let frame = CGRect(x: x - pad, y: mainHeight - (y + h) - pad, width: max(w + pad * 2, ceil(tag) + pad), height: h + pad * 2 + CursorView.pillHeight + 4)
            ringAt = CGPoint(x: x + w, y: y + h)
            panel.setFrame(frame, display: true)
            ring.frame = CGRect(origin: .zero, size: frame.size)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            watchSwitches()
            boxGen += 1
            let gen = boxGen
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.boxSeconds) { [weak self] in
                MainActor.assumeIsolated { if let self, self.boxGen == gen { self.dropBox() } }
            }
        }
    }

    /// CoreGraphics (top-left of the main display) → Cocoa (bottom-left).
    private func place(x: Double, y: Double, animate: Bool) {
        ringAt = CGPoint(x: x, y: y)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let origin = CGPoint(x: x - CursorView.ringRadius - 4, y: mainHeight - y - size.height + CursorView.ringRadius + 4)
        let frame = CGRect(origin: origin, size: size)
        ring.frame = CGRect(origin: .zero, size: size)
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        ring.frame = CGRect(origin: .zero, size: size)
        p.contentView = ring
        return p
    }
}

final class CursorView: NSView {
    static let ringRadius: CGFloat = 14
    static let boxPad: CGFloat = 6
    static let pillHeight: CGFloat = 20
    var label: String? { didSet { needsDisplay = true } }
    /// Pointing at a region: draw a box of this size instead of the ring.
    var box: CGSize? { didSet { needsDisplay = true } }

    private var accent: NSColor {
        let h = Brand.accentHex
        return NSColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
    }

    override func draw(_ dirty: NSRect) {
        if let box { drawBox(box); return }
        let r = Self.ringRadius
        let center = CGPoint(x: r + 4, y: bounds.height - r - 4)
        let ringRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        accent.withAlphaComponent(0.18).setFill()
        NSBezierPath(ovalIn: ringRect).fill()
        let stroke = NSBezierPath(ovalIn: ringRect.insetBy(dx: 1.5, dy: 1.5))
        stroke.lineWidth = 3
        accent.setStroke()
        stroke.stroke()
        accent.setFill()
        NSBezierPath(ovalIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)).fill()

        guard let label, !label.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.black]
        let text = NSAttributedString(string: label, attributes: attrs)
        let tw = min(text.size().width, bounds.width - 16)
        let pill = CGRect(x: 2, y: 2, width: tw + 14, height: 20)
        accent.setFill()
        NSBezierPath(roundedRect: pill, xRadius: 10, yRadius: 10).fill()
        text.draw(with: CGRect(x: pill.minX + 7, y: pill.minY + 3, width: tw, height: 16), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
    }

    private func drawBox(_ box: CGSize) {
        let pad = Self.boxPad
        let rect = CGRect(x: pad, y: pad, width: box.width, height: box.height)
        accent.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        let stroke = NSBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), xRadius: 6, yRadius: 6)
        stroke.lineWidth = 3
        accent.setStroke()
        stroke.stroke()
        guard let label, !label.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.black]
        let text = NSAttributedString(string: label, attributes: attrs)
        let tw = min(text.size().width, max(bounds.width - 16, 40))
        let pill = CGRect(x: pad, y: rect.maxY + 4, width: tw + 14, height: Self.pillHeight)
        accent.setFill()
        NSBezierPath(roundedRect: pill, xRadius: 10, yRadius: 10).fill()
        text.draw(with: CGRect(x: pill.minX + 7, y: pill.minY + 3, width: tw, height: 16), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin])
    }
}

/// The message bubble (owner 2026-12-18, as Skydive does): black, rounded,
/// white text, next to the HiveOp cursor or the pointer; click-through, never
/// focus, flips at screen edges, fades after its reading time.
@MainActor
final class BubbleController {
    private static let maxWidth: CGFloat = 320
    private static let pad: CGFloat = 12
    private static let gap: CGFloat = 18
    private lazy var panel: NSPanel = makePanel()
    private let view = BubbleView(frame: .zero)
    private var generation = 0

    func say(_ text: String, near at: CGPoint?, seconds: Double) {
        generation += 1
        let mine = generation
        view.text = text
        let size = view.fit(maxWidth: Self.maxWidth, pad: Self.pad)
        // Anchor in Cocoa coordinates: the given CoreGraphics point, else the pointer.
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let anchor = at.map { CGPoint(x: $0.x, y: mainHeight - $0.y) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(anchor) }) ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Below-right of the anchor; flip left / above at the edges.
        var x = anchor.x + Self.gap
        var y = anchor.y - Self.gap - size.height
        if x + size.width > vis.maxX - 8 { x = anchor.x - Self.gap - size.width }
        if y < vis.minY + 8 { y = anchor.y + Self.gap }
        x = min(max(x, vis.minX + 8), vis.maxX - size.width - 8)
        y = min(max(y, vis.minY + 8), vis.maxY - size.height - 8)
        panel.setFrame(CGRect(x: x, y: y, width: size.width, height: size.height), display: true)
        view.frame = CGRect(origin: .zero, size: size)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible {
            panel.alphaValue = reduce ? 1 : 0
            panel.orderFrontRegardless()
            if !reduce { NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 } }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine else { return }
                self.hide()
            }
        }
    }

    func hide() {
        generation += 1
        guard panel.isVisible else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { panel.orderOut(nil); return }
        let p = panel
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; p.animator().alphaValue = 0 }, completionHandler: {
            MainActor.assumeIsolated { if p.alphaValue < 0.05 { p.orderOut(nil) } }
        })
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.contentView = view
        return p
    }
}

final class BubbleView: NSView {
    /// Top-down, so wrapped lines run down from the first one (unflipped, only one line fit).
    override var isFlipped: Bool { true }
    var text = "" { didSet { needsDisplay = true } }
    private var inset: CGFloat = 12
    private var attrs: [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        para.lineSpacing = 2
        return [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: para]
    }

    // One layout measures and draws, so the box is always as tall as the lines drawn
    // (owner 2026-12-18: text was cut off with room to spare).
    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let container = NSTextContainer(size: .zero)
    private var wired = false

    /// The size for this text: `maxWidth` wide, as tall as it needs (at most 10 lines).
    func fit(maxWidth: CGFloat, pad: CGFloat) -> CGSize {
        inset = pad
        if !wired { layout.addTextContainer(container); storage.addLayoutManager(layout); container.lineFragmentPadding = 0; wired = true }
        container.size = CGSize(width: maxWidth - pad * 2, height: .greatestFiniteMagnitude)
        container.maximumNumberOfLines = 10
        container.lineBreakMode = .byTruncatingTail
        storage.setAttributedString(NSAttributedString(string: text, attributes: attrs))
        layout.ensureLayout(for: container)
        let h = ceil(layout.usedRect(for: container).height)
        return CGSize(width: maxWidth, height: h + pad * 2)
    }

    override func draw(_ dirty: NSRect) {
        NSColor(white: 0.04, alpha: 0.97).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14).fill()
        guard wired else { return }
        let glyphs = layout.glyphRange(for: container)
        layout.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: inset, y: inset))
    }
}

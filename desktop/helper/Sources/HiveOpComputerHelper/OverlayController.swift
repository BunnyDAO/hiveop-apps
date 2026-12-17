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

    func apply(_ c: OverlayCommand) {
        switch c {
        case .hide:
            panel.orderOut(nil)
        case let .show(x, y, label):
            ring.label = label
            place(x: x, y: y, animate: false)
            panel.orderFrontRegardless()
        case let .move(x, y):
            place(x: x, y: y, animate: panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }

    /// CoreGraphics (top-left of the main display) → Cocoa (bottom-left).
    private func place(x: Double, y: Double, animate: Bool) {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let origin = CGPoint(x: x - CursorView.ringRadius - 4, y: mainHeight - y - size.height + CursorView.ringRadius + 4)
        let frame = CGRect(origin: origin, size: size)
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
    var label: String? { didSet { needsDisplay = true } }

    private var accent: NSColor {
        let h = Brand.accentHex
        return NSColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
    }

    override func draw(_ dirty: NSRect) {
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
}

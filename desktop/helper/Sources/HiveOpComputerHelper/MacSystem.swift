import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import HelperCore
import ScreenCaptureKit

/// The real Mac. Reads grants without prompting (prompts are cch-04's job).
struct MacSystem: HelperSystem {
    let overlayController: OverlayController
    func overlay(_ c: OverlayCommand) async {
        await MainActor.run { overlayController.apply(c) }
    }
    func requestGrant(_ g: Grant) async {
        switch g {
        case .screen:
            // Registers HiveOp in the Screen Recording list (macOS asks once), then shows that list.
            if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
            await openSettings("Privacy_ScreenCapture")
        case .accessibility:
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary // kAXTrustedCheckOptionPrompt
            if !AXIsProcessTrustedWithOptions(opts) { await openSettings("Privacy_Accessibility") }
        }
    }
    private func openSettings(_ anchor: String) async {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }
    func actState(for c: ActCommand) async -> ActState { await MacActions.state(for: c) }
    func perform(_ c: ActCommand) async { await MacActions.perform(c) }
    func axSnapshot(max: Int) async -> AXSnapshot? { AXWalk.snapshot(max: max) }
    func appWindows(bundle: String) async -> [AppWindow]? { AXWindows.list(bundle: bundle) }
    func raiseWindow(bundle: String, index: Int) async -> Bool { await MainActor.run { AXWindows.raise(bundle: bundle, index: index) } }

    func screenGranted() -> Bool { CGPreflightScreenCaptureAccess() }
    func accessibilityGranted() -> Bool { AXIsProcessTrusted() }
    func macOSVersion() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
    func captureAvailable() -> Bool {
        if #available(macOS 14.0, *) { return true }
        return false
    }

    func captureJPEG(maxWidth: Int, quality: Double) async throws -> Data {
        try await captureJPEG(display: nil, maxWidth: maxWidth, quality: quality)
    }

    func displays() async -> [DisplayInfo] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return [] }
        let names: [CGDirectDisplayID: String] = await MainActor.run {
            var m: [CGDirectDisplayID: String] = [:]
            for s in NSScreen.screens {
                if let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber { m[id.uint32Value] = s.localizedName }
            }
            return m
        }
        return ids.prefix(Int(n)).map { id in
            let b = CGDisplayBounds(id)
            return DisplayInfo(id: id, name: names[id] ?? "Display", x: b.origin.x, y: b.origin.y, width: b.width, height: b.height, main: CGDisplayIsMain(id) != 0)
        }
    }

    func captureJPEG(display want: UInt32?, maxWidth: Int, quality: Double) async throws -> Data {
        guard #available(macOS 14.0, *) else { throw HelperError.captureFailed("macOS 14+") }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let target = want ?? CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == target }) ?? (want == nil ? content.displays.first : nil) else {
            throw HelperError.captureFailed("no display")
        }
        // Never picture HiveOp's own overlay (cch-02) in what the model sees.
        let mine = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let scale = min(1.0, Double(maxWidth) / Double(display.width))
        config.width = max(1, Int(Double(display.width) * scale))
        config.height = max(1, Int(Double(display.height) * scale))
        config.showsCursor = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            throw HelperError.captureFailed("encode")
        }
        return data
    }
}

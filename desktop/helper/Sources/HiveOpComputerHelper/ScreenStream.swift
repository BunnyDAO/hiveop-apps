import AppKit
import CoreImage
import CoreMedia
import HelperCore
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// mlv-02: a ScreenCaptureKit stream of one display → JPEG frames.
/// Unchanged screens produce no frames (SCFrameStatus.idle); our own windows are never pictured.
final class ScreenStream: NSObject, FrameSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var stream: SCStream?
    private var onFrame: (@Sendable (Data, Int, Int) -> Void)?
    private var onEnd: (@Sendable (String) -> Void)?
    private var quality = 0.5
    private let queue = DispatchQueue(label: "hiveop.stream", qos: .userInteractive)
    private let ci = CIContext(options: [.cacheIntermediates: false])

    func start(_ a: StreamArgs, onFrame: @escaping @Sendable (Data, Int, Int) -> Void, onEnd: @escaping @Sendable (String) -> Void) async -> String? {
        guard #available(macOS 14.0, *) else { return "unsupported" }
        await stop()
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let target = a.display ?? CGMainDisplayID()
            guard let display = content.displays.first(where: { $0.displayID == target }) else { return a.display == nil ? "capture-failed" : "bad-display" }
            let mine = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            let config = SCStreamConfiguration()
            let scale = min(1.0, Double(a.maxWidth) / Double(display.width))
            config.width = max(1, Int(Double(display.width) * scale))
            config.height = max(1, Int(Double(display.height) * scale))
            config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(a.fps))
            config.queueDepth = 3
            config.showsCursor = true
            config.pixelFormat = kCVPixelFormatType_32BGRA
            let s = SCStream(filter: filter, configuration: config, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            lock.withLock { self.stream = s; self.onFrame = onFrame; self.onEnd = onEnd; self.quality = a.quality }
            try await s.startCapture()
            return nil
        } catch {
            lock.withLock { self.stream = nil; self.onFrame = nil; self.onEnd = nil }
            return "capture-failed"
        }
    }

    func stop() async {
        let s: SCStream? = lock.withLock {
            let s = stream
            stream = nil; onFrame = nil; onEnd = nil
            return s
        }
        if let s { try? await s.stopCapture() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = sb.imageBuffer
        else { return }
        let (deliver, q): ((@Sendable (Data, Int, Int) -> Void)?, Double) = lock.withLock { (self.stream === stream ? onFrame : nil, quality) }
        guard let deliver else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        guard let cg = ci.createCGImage(image, from: image.extent) else { return }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return }
        deliver(data as Data, cg.width, cg.height)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let end: (@Sendable (String) -> Void)? = lock.withLock { self.stream === stream ? onEnd : nil }
        end?("capture-failed")
    }
}

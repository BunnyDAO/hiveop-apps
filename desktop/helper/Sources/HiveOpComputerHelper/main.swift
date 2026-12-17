import AppKit
import Darwin
import Foundation
import HelperCore

// HiveOp Computer Helper — `--socket <path>`. Line-delimited JSON over a Unix
// socket that only this user can open (0600 in a 0700 folder the app made).
// Exits when its parent (the HiveOp app) goes away.

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("hiveop-helper: \(msg)\n".utf8))
    exit(2)
}

let args = CommandLine.arguments
guard let i = args.firstIndex(of: "--socket"), i + 1 < args.count else { fail("usage: --socket <path>") }
let socketPath = args[i + 1]
guard socketPath.utf8.count < 104 else { fail("socket path too long") }

// An accessory app: no Dock icon, no menu bar, but it may draw the overlay.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let overlay = MainActor.assumeIsolated { OverlayController() }
let macSystem = MacSystem(overlayController: overlay)
let handler = Handler(system: macSystem)
let parent = getppid()

unlink(socketPath)
let server = socket(AF_UNIX, SOCK_STREAM, 0)
guard server >= 0 else { fail("socket") }
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutableBytes(of: &addr.sun_path) { buf in
    _ = socketPath.utf8CString.withUnsafeBytes { src in memcpy(buf.baseAddress!, src.baseAddress!, min(buf.count - 1, src.count)) }
}
let bound = withUnsafePointer(to: &addr) { p in
    p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard bound == 0 else { fail("bind \(errno)") }
chmod(socketPath, 0o600)
guard listen(server, 8) == 0 else { fail("listen") }

/// Serves one connection: read lines, answer each (answers may interleave; ids match them).
@Sendable func serve(_ fd: Int32) {
    let out = NSLock()
    let writeLine: @Sendable (String) -> Void = { line in
        let l = line + "\n"
        out.withLock { _ = l.utf8CString.withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count - 1) } }
    }
    // mlv-02: this connection's live stream (frames pushed as lines between replies).
    let streams = StreamController(source: ScreenStream(), system: macSystem, send: writeLine)
    var pending = Data()
    var chunk = [UInt8](repeating: 0, count: 8192)
    while true {
        let n = read(fd, &chunk, chunk.count)
        if n <= 0 { break }
        pending.append(contentsOf: chunk[0..<n])
        if pending.count > Handler.maxLineBytes * 4 { break } // a peer that never sends a newline
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = String(decoding: pending[pending.startIndex..<nl], as: UTF8.self)
            pending.removeSubrange(pending.startIndex...nl)
            Task {
                if let r = await streams.handle(line: line) { writeLine(r); return }
                writeLine(await handler.handle(line: line))
            }
        }
    }
    let done = DispatchSemaphore(value: 0)
    Task { await streams.close(); done.signal() }
    done.wait()
    close(fd)
}

Thread.detachNewThread {
    while true {
        let fd = accept(server, nil, nil)
        if fd < 0 { continue }
        Thread.detachNewThread { serve(fd) }
    }
}

// Parent watch: an orphaned helper must not keep holding the grants.
// A kernel exit notification (independent of the main thread), plus a 1 s poll as backup.
let parentExit = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .global())
parentExit.setEventHandler { unlink(socketPath); exit(0) }
parentExit.resume()
if getppid() != parent { exit(0) } // the parent died before the source was armed
Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
    if getppid() != parent { unlink(socketPath); exit(0) }
}
app.run()

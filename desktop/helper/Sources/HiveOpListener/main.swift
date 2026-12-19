import AppKit
import AVFoundation
import Foundation
import HelperCore
import Speech

// HiveOp Listener — the "HiveOp" / "Hey HiveOp" wake cue (owner 2026-12-18).
// A separate binary from the Computer Helper so the helper's Screen Recording
// and Accessibility grants never move. On-device speech only. Writes one JSON
// line per event on stdout: {"wake":true,"rest":"open chrome"} or
// {"error":"speech-denied"}. Exits when its parent (the HiveOp app) goes away.

func emit(_ obj: [String: Any]) {
    guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
    FileHandle.standardOutput.write(d + Data("\n".utf8))
}

final class WakeListener: @unchecked Sendable {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var startedAt = Date()
    private var lastWake = Date.distantPast
    private var pending: String?
    private var pendingAt = Date()
    private var generation = 0

    /// After the cue, this much quiet ends the command.
    let quietSec = 0.6
    /// A recognition task is restarted before the recognizer's ~1 minute limit.
    let restartSec = 50.0
    /// After a wake, ignore the cue for this long (its own echo in the next task).
    let muteSec = 2.5

    func start() {
        SFSpeechRecognizer.requestAuthorization { st in
            DispatchQueue.main.async {
                guard st == .authorized else { emit(["error": "speech-denied"]); exit(3) }
                self.begin()
            }
        }
    }

    private func begin() {
        guard let r = recognizer, r.isAvailable else { emit(["error": "speech-unavailable"]); exit(4) }
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in self?.request?.append(buf) }
        engine.prepare()
        do { try engine.start() } catch { emit(["error": "mic-failed"]); exit(5) }
        emit(["ready": true, "onDevice": r.supportsOnDeviceRecognition])
        newTask()
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func newTask() {
        task?.cancel()
        request?.endAudio()
        guard let r = recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.contextualStrings = ["HiveOp", "Hey HiveOp"]
        request = req
        startedAt = Date()
        generation += 1
        let gen = generation
        task = r.recognitionTask(with: req) { [weak self] res, err in
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                if let res { self.heard(res.bestTranscription.formattedString, final: res.isFinal) }
                if err != nil || res?.isFinal == true { if self.pending != nil { self.fire() } else { self.newTask() } }
            }
        }
    }

    private func heard(_ text: String, final: Bool) {
        guard Date().timeIntervalSince(lastWake) > muteSec else { return }
        guard let hit = WakePhrase.find(in: text) else { return }
        if hit.rest != pending { pending = hit.rest; pendingAt = Date() }
    }

    private func tick() {
        if pending != nil, Date().timeIntervalSince(pendingAt) >= quietSec { fire(); return }
        if pending == nil, Date().timeIntervalSince(startedAt) >= restartSec { newTask() }
    }

    private func fire() {
        emit(["wake": true, "rest": pending ?? ""])
        pending = nil
        lastWake = Date()
        newTask()
    }
}

/// `--once`: one spoken command for the HiveOp bar (owner 2026-12-18: "<1 sec", "SNAPPY"):
/// on-device, no upload. Streams {"partial":"…"} while the person speaks, then one
/// {"final":"…"} after `quietSec` of no new words (or {"final":""} if nothing was said
/// within `patienceSec`), and exits 0. Closing stdin (the app's Stop) finalizes at once.
final class OnceListener: @unchecked Sendable {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var changedAt = Date()
    private let startedAt = Date()
    private var done = false

    let quietSec = 0.6
    let patienceSec = 6.0
    let maxSec = 30.0

    func start() {
        SFSpeechRecognizer.requestAuthorization { st in
            DispatchQueue.main.async {
                guard st == .authorized else { emit(["error": "speech-denied"]); exit(3) }
                self.begin()
            }
        }
    }

    private func begin() {
        guard let r = recognizer, r.isAvailable else { emit(["error": "speech-unavailable"]); exit(4) }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        if #available(macOS 13.0, *) { req.addsPunctuation = false }
        req.taskHint = .dictation
        req.contextualStrings = ["HiveOp", "Chrome", "Safari", "TextEdit", "Calculator", "YouTube", "new tab"]
        request = req
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 512, format: fmt) { [weak self] buf, _ in self?.request?.append(buf) }
        engine.prepare()
        do { try engine.start() } catch { emit(["error": "mic-failed"]); exit(5) }
        emit(["ready": true, "onDevice": r.supportsOnDeviceRecognition])
        task = r.recognitionTask(with: req) { [weak self] res, err in
            DispatchQueue.main.async {
                guard let self, !self.done else { return }
                if let res {
                    let t = res.bestTranscription.formattedString
                    if t != self.text { self.text = t; self.changedAt = Date(); emit(["partial": t]) }
                    if res.isFinal { self.finish() }
                }
                if err != nil { self.finish() }
            }
        }
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        // The app closes stdin to stop listening: finish with what was heard.
        DispatchQueue.global().async { [weak self] in
            _ = FileHandle.standardInput.readDataToEndOfFile()
            DispatchQueue.main.async { self?.finish() }
        }
    }

    private func tick() {
        let now = Date()
        if !text.isEmpty, now.timeIntervalSince(changedAt) >= quietSec { finish(); return }
        if text.isEmpty, now.timeIntervalSince(startedAt) >= patienceSec { finish(); return }
        if now.timeIntervalSince(startedAt) >= maxSec { finish() }
    }

    func finish() {
        guard !done else { return }
        done = true
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        request?.endAudio()
        task?.cancel()
        emit(["final": text])
        exit(0)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let parent = getppid()
Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in if getppid() != parent { exit(0) } }
if CommandLine.arguments.contains("--once") {
    let once = OnceListener()
    once.start()
    app.run()
} else {
    let listener = WakeListener()
    listener.start()
    app.run()
}

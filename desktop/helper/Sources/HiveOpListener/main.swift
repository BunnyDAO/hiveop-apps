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
    let quietSec = 0.8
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

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let parent = getppid()
Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in if getppid() != parent { exit(0) } }
let listener = WakeListener()
listener.start()
app.run()

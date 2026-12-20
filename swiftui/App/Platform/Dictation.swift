// HYDRA-UMC-IOS-CONTROL - dictation for the assistant: what is said is written into the text box, on the device unless the person allows Apple's online recognition.
// Nothing is sent to the server by it: the person reads the text and presses Send.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
import AVFoundation
import Foundation
import Speech

enum DictationOutcome: Equatable {
    case text(String)
    case denied, unavailable, needsOnline, empty, failed
}

@MainActor
final class Dictation {
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var finish: ((DictationOutcome) -> Void)?
    private var best = ""
    private var timeout: Task<Void, Never>?

    var isListening: Bool { finish != nil }

    private func authorized() async -> Bool {
        let speech: Bool = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
    }

    /// Listens until `stop()`, a pause in the speech or 30 s, and gives what was heard.
    func listen(language: String, allowOnline: Bool) async -> DictationOutcome {
        guard !isListening else { return .failed }
        guard await authorized() else { return .denied }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language == "pt" ? "pt_PT" : language)), recognizer.isAvailable else { return .unavailable }
        if !recognizer.supportsOnDeviceRecognition && !allowOnline { return .needsOnline }
        self.recognizer = recognizer
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition && !allowOnline
        self.request = request
        best = ""
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
            engine.prepare()
            try engine.start()
        } catch {
            cleanUp()
            return .failed
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<DictationOutcome, Never>) in
            finish = { continuation.resume(returning: $0) }
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.isListening else { return }
                    if let result {
                        self.best = result.bestTranscription.formattedString
                        if result.isFinal { self.end() }
                    } else if error != nil {
                        self.end(failed: self.best.isEmpty)
                    }
                }
            }
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if !Task.isCancelled { self?.end() }
            }
        }
    }

    /// Ends the listening; what was heard so far is given.
    func stop() { end() }

    private func end(failed: Bool = false) {
        guard let done = finish else { return }
        finish = nil
        let heard = best.trimmingCharacters(in: .whitespacesAndNewlines)
        cleanUp()
        done(failed ? .failed : heard.isEmpty ? .empty : .text(heard))
    }

    private func cleanUp() {
        timeout?.cancel()
        timeout = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

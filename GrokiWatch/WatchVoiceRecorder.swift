import Foundation
import AVFoundation

@MainActor
final class WatchVoiceRecorder {
    var onStarted: (@MainActor () -> Void)?
    private var recorder: AVAudioRecorder?
    private var monitor: Task<Void, Never>?
    private var continuation: CheckedContinuation<Data, any Error>?
    private var file: URL?
    private var generation: UUID?
    private var detector = VoiceActivityDetector()

    /// - Parameter holdToTalk: keep recording through pauses until `stopAndSend()` (button released).
    func record(holdToTalk: Bool = false) async throws -> Data {
        let id = UUID()
        generation = id
        let granted = await AVAudioApplication.requestRecordPermission()
        try Task.checkCancellation()
        guard generation == id else { throw CancellationError() }
        guard granted else { generation = nil; throw VoiceError.microphoneDenied }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.record, mode: .default)
                    try session.setActive(true)
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("GrokiVoice", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    for old in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                        try? FileManager.default.removeItem(at: old)
                    }
                    let url = directory.appendingPathComponent(id.uuidString).appendingPathExtension("m4a")
                    file = url
                    let recorder = try AVAudioRecorder(url: url, settings: [
                        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000,
                        AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 16_000
                    ])
                    self.recorder = recorder
                    recorder.isMeteringEnabled = true
                    detector = VoiceActivityDetector(stopsOnPause: !holdToTalk)
                    guard recorder.record(forDuration: 20) else { throw VoiceError.recordingFailed }
                    onStarted?()
                    let started = Date()
                    monitor = Task { [weak self] in
                        while !Task.isCancelled {
                            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                            guard let self, self.generation == id, let recorder = self.recorder else { return }
                            recorder.updateMeters()
                            let elapsed = Date().timeIntervalSince(started)
                            let decision = self.detector.observe(decibels: recorder.averagePower(forChannel: 0), elapsed: elapsed)
                            if decision == .noSpeech { self.finish(error: VoiceError.noSpeech); return }
                            if decision == .finish { self.finish(); return }
                            if !recorder.isRecording {
                                self.finish(error: elapsed >= 19.5 && self.detector.heardVoice ? nil : VoiceError.recordingFailed)
                                return
                            }
                        }
                    }
                } catch { finish(error: VoiceError.recordingFailed) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.generation == id else { return }
                self?.cancel()
            }
        }
    }

    func stopAndSend() { finish(error: detector.heardVoice ? nil : VoiceError.noSpeech) }
    func cancel() { finish(error: CancellationError()) }

    private func finish(error: (any Error)? = nil) {
        generation = nil
        monitor?.cancel(); monitor = nil
        recorder?.stop(); recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let callback = continuation
        continuation = nil
        let url = file; file = nil
        defer { if let url { try? FileManager.default.removeItem(at: url) } }
        guard let callback else { return }
        if let error { callback.resume(throwing: error); return }
        do {
            guard let url else { throw VoiceError.recordingFailed }
            let data = try Data(contentsOf: url)
            _ = try VoicePacket(id: UUID(), audio: data)
            callback.resume(returning: data)
        } catch { callback.resume(throwing: error) }
    }
}

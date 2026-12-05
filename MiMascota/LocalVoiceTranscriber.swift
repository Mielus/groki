import Foundation
import Speech
import UIKit
import AVFoundation

/// Prerecorded audio only. No iPhone microphone or external transcription API.
@MainActor
final class LocalVoiceTranscriber {
    static let shared = LocalVoiceTranscriber()
    private var activeID: UUID?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var completion: (@MainActor (VoiceReply) -> Void)?
    private var timer: Task<Void, Never>?
    private var background: UIBackgroundTaskIdentifier = .invalid
    private var audioURL: URL?

    var setupMessage: String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            return "Activa la voz una vez para que el reloj pueda usar tu iPhone bloqueado."
        }
        guard SFSpeechRecognizer(locale: Locale(identifier: "es-ES"))?.supportsOnDeviceRecognition == true else {
            return VoiceError.localRecognitionUnavailable.localizedDescription
        }
        return "Permiso activado y reconocimiento local disponible. Puedes bloquear el iPhone y probar desde el reloj."
    }

    func authorize() async -> String {
        guard UIApplication.shared.applicationState == .active else {
            return "Mantén esta pantalla abierta para activar la voz."
        }
        let status = await Self.requestSpeechAuthorization()
        guard status == .authorized else {
            return "Permite Reconocimiento de voz para Groki en Ajustes del iPhone > Privacidad y seguridad."
        }
        return setupMessage
    }

    func transcribe(_ packet: VoicePacket, completion: @escaping @MainActor (VoiceReply) -> Void) {
        guard activeID == nil else {
            completion(VoiceReply(id: packet.id, text: nil, error: .busy)); return
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            completion(VoiceReply(id: packet.id, text: nil, error: .permissionRequired)); return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "es-ES")),
              recognizer.supportsOnDeviceRecognition else {
            completion(VoiceReply(id: packet.id, text: nil, error: .localRecognitionUnavailable)); return
        }
        activeID = packet.id
        self.completion = completion
        self.recognizer = recognizer
        background = UIApplication.shared.beginBackgroundTask(withName: "GrokiVoice") { [weak self] in
            Task { @MainActor [weak self] in self?.finish(id: packet.id, error: .timedOut) }
        }
        guard background != .invalid else { finish(id: packet.id, error: .timedOut); return }
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("GrokiVoice", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            // Remove leftovers from an interrupted prior process, never unrelated files.
            for old in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                try? FileManager.default.removeItem(at: old)
            }
            let url = directory.appendingPathComponent(packet.id.uuidString).appendingPathExtension("m4a")
            audioURL = url
            try packet.audio.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let audio = try AVAudioFile(forReading: url)
            let duration = Double(audio.length) / audio.processingFormat.sampleRate
            guard duration.isFinite, duration > 0, duration <= 21 else {
                finish(id: packet.id, error: .tooLarge); return
            }
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            request.taskHint = .dictation
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(18)) } catch { return }
                self?.finish(id: packet.id, error: .timedOut)
            }
            let id = packet.id
            task = Self.startRecognition(recognizer, request) { text, failed in
                Task { @MainActor in
                    if let text { LocalVoiceTranscriber.shared.finish(id: id, text: text) }
                    else if failed { LocalVoiceTranscriber.shared.finish(id: id, error: .recognitionFailed) }
                }
            }
        } catch {
            finish(id: packet.id, error: .recognitionFailed)
        }
    }

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status) }
        }
    }

    nonisolated private static func startRecognition(_ recognizer: SFSpeechRecognizer, _ request: SFSpeechURLRecognitionRequest, handler: @escaping @Sendable (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { @Sendable result, error in
            let text = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
            handler(text, error != nil)
        }
    }

    private func finish(id: UUID, text: String? = nil, error: VoiceError? = nil) {
        guard activeID == id else { return }
        activeID = nil
        let callback = completion
        completion = nil
        timer?.cancel(); timer = nil
        task?.cancel(); task = nil; recognizer = nil
        if let audioURL { try? FileManager.default.removeItem(at: audioURL) }
        audioURL = nil
        callback?(VoiceReply(id: id, text: text.map { String($0.prefix(500)) }, error: error))
        if background != .invalid {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
    }
}

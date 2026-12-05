import AVFoundation

/// Speech starts only after Escuchar. No background audio or silent playback.
@MainActor
final class SpeechController: NSObject, AVSpeechSynthesizerDelegate {
    var onSpeakingChanged: (@MainActor (Bool) -> Void)?
    private let synthesizer = AVSpeechSynthesizer()
    private var currentUtterance: ObjectIdentifier?

    override init() {
        super.init()
        synthesizer.usesApplicationAudioSession = false
        synthesizer.delegate = self
    }

    @discardableResult
    func speak(_ text: String) -> Bool {
        stop()
        guard let voice = AVSpeechSynthesisVoice(language: "es-ES") else { return false }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.94
        currentUtterance = ObjectIdentifier(utterance)
        onSpeakingChanged?(true)
        synthesizer.speak(utterance)
        return true
    }

    func stop() {
        currentUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        onSpeakingChanged?(false)
    }

    private func finished(_ id: ObjectIdentifier) {
        guard currentUtterance == id else { return }
        currentUtterance = nil
        onSpeakingChanged?(false)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.finished(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.finished(id) }
    }
}

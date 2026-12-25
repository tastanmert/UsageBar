import Foundation
import Observation

/// One pass at entering an ElevenLabs key: the key is tried first and kept only when ElevenLabs
/// accepts it, so a typo never replaces a key that works. Everything it touches is handed in, so
/// tests/elevenlabs runs it without a network, a keychain or the app.
@MainActor @Observable
final class ElevenLabsKeyEntry {
    enum Phase: Equatable {
        case editing, checking
        case failed(title: String, detail: String?)
    }

    var text = ""
    private(set) var phase = Phase.editing
    /// Counts the passes; an answer that comes back to a closed sheet changes nothing.
    private var pass = 0

    typealias Outcome = Result<ElevenLabsUsage.Reading, ElevenLabsUsage.Problem>
    private let check: @Sendable (String) async -> Outcome
    private let store: @Sendable (String) -> Bool
    private let explain: (ElevenLabsUsage.Problem) -> (title: String, detail: String?)

    init(check: @escaping @Sendable (String) async -> Outcome, store: @escaping @Sendable (String) -> Bool,
         explain: @escaping (ElevenLabsUsage.Problem) -> (title: String, detail: String?)) {
        self.check = check
        self.store = store
        self.explain = explain
    }

    var canSubmit: Bool { phase != .checking && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The reading the new key gave, once it is stored; nil when it was refused or the sheet closed.
    func submit() async -> ElevenLabsUsage.Reading? {
        guard canSubmit else { return nil }
        guard let key = ElevenLabsFetch.cleaned(text) else {
            phase = .failed(title: L("This is not an API key"), detail: nil)
            return nil
        }
        pass += 1
        let mine = pass
        phase = .checking
        let outcome = await check(key)
        guard pass == mine else { return nil }
        switch outcome {
        case .failure(let problem):
            let words = explain(problem)
            // The card's advice for a refused key is to come to this very sheet.
            phase = .failed(title: words.title, detail: problem == .refusedKey ? nil : words.detail)
            return nil
        case .success(let reading):
            guard store(key) else {
                phase = .failed(title: L("The key could not be saved to Keychain"),
                                detail: L("Unlock your login keychain and try again."))
                return nil
            }
            close()
            return reading
        }
    }

    /// Drops the typed key and any check still running.
    func close() {
        pass += 1
        text = ""
        phase = .editing
    }
}

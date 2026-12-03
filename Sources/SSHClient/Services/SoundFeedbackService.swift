import AppKit

@MainActor
enum SoundFeedbackService {
    enum Effect {
        case success
        case error
        case delete
        case notify
    }

    static func play(_ effect: Effect) {
        guard AppStore.shared.data.settings.soundEffectsEnabled else { return }
        let name: NSSound.Name
        switch effect {
        case .success: name = NSSound.Name("Glass")
        case .error: name = NSSound.Name("Basso")
        case .delete: name = NSSound.Name("Funk")
        case .notify: name = NSSound.Name("Pop")
        }
        NSSound(named: name)?.play()
    }
}

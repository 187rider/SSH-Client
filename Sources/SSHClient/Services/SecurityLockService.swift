import Foundation
import LocalAuthentication
import SwiftUI

@MainActor
final class SecurityLockService: ObservableObject {
    static let shared = SecurityLockService()

    @Published var isLocked: Bool = false
    @Published var lastAuthError: String?

    private var lastActivityDate = Date()
    private var inactivityTimer: Timer?

    private init() {
        startInactivityWatcher()
    }

    var canUseDeviceAuth: Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }

    func applyLaunchLockIfNeeded(settings: TerminalSettings) {
        if settings.requireBiometricLock {
            isLocked = true
        }
    }

    func recordActivity() {
        lastActivityDate = Date()
    }

    func lockNow() {
        lastAuthError = nil
        isLocked = true
    }

    func unlock() {
        lastAuthError = nil
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        var error: NSError?

        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock SSHClient") { [weak self] success, authError in
                Task { @MainActor in
                    guard let self else { return }
                    if success {
                        self.isLocked = false
                        self.lastActivityDate = Date()
                        self.lastAuthError = nil
                    } else {
                        self.lastAuthError = authError?.localizedDescription ?? "Authentication canceled."
                    }
                }
            }
        } else {
            lastAuthError = error?.localizedDescription ?? "Device authentication unavailable."
        }
    }

    func authenticate(reason: String) async -> (success: Bool, errorMessage: String?) {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        var error: NSError?

        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return (false, error?.localizedDescription ?? "Device authentication unavailable.")
        }

        return await withCheckedContinuation { continuation in
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, authError in
                let message = success ? nil : (authError?.localizedDescription ?? "Authentication canceled.")
                continuation.resume(returning: (success, message))
            }
        }
    }

    private func startInactivityWatcher() {
        inactivityTimer?.invalidate()
        inactivityTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isLocked else { return }
                let minutes = AppStore.shared.data.settings.autoLockMinutes
                guard minutes > 0 else { return }
                if Date().timeIntervalSince(self.lastActivityDate) >= Double(minutes * 60) {
                    self.lockNow()
                }
            }
        }
    }
}

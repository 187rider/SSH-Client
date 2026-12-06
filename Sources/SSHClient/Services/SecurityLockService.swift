import AppKit
import Foundation
import LocalAuthentication
import SwiftUI

@MainActor
final class SecurityLockService: ObservableObject {
    static let shared = SecurityLockService()

    private nonisolated static let stateLock = NSLock()
    private nonisolated(unsafe) static var _isLockedSnapshot: Bool = false

    /// Thread-safe lock check usable from non-MainActor services (`KeychainService`, `SSHConnectionFactory`, etc.).
    nonisolated static var isCurrentlyLocked: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isLockedSnapshot
    }

    private nonisolated static func setLockedSnapshot(_ locked: Bool) {
        stateLock.lock()
        _isLockedSnapshot = locked
        stateLock.unlock()
    }

    @Published private(set) var isLocked: Bool = false {
        didSet {
            Self.setLockedSnapshot(isLocked)
        }
    }
    @Published var lastAuthError: String?

    private var lastActivityDate = Date()
    private var inactivityTimer: Timer?
    private nonisolated(unsafe) var eventMonitor: Any?

    private init() {
        startInactivityWatcher()
        installActivityMonitor()
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private var activePolicy: LAPolicy {
        AppStore.shared.data.settings.biometricsOnlyLock
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication
    }

    var canUseBiometrics: Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    var canUseDeviceAuth: Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(activePolicy, error: &err)
    }

    func applyLaunchLockIfNeeded(settings: TerminalSettings) {
        if settings.requireBiometricLock {
            lockNow()
        }
    }

    func recordActivity() {
        guard !isLocked else { return }
        lastActivityDate = Date()
    }

    func lockNow() {
        lastAuthError = nil
        isLocked = true

        // Actively neutralize live state when locking:
        // 1. Remove keyboard focus from terminal views so keystrokes cannot reach PTYs.
        for window in NSApp.windows {
            window.makeFirstResponder(nil)
        }
        // 2. Close active SSH port-forward / SOCKS5 listeners.
        TunnelManager.shared.stopAll()
        // 3. Dismiss any open SFTP/Docker child sheets on active desktop sessions.
        for ds in WorkspaceManager.shared.desktopSessions {
            ds.sftp?.editingFile = nil
            ds.docker?.logsText = nil
        }
    }

    func unlock() {
        lastAuthError = nil
        let policy = activePolicy
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        var error: NSError?

        if ctx.canEvaluatePolicy(policy, error: &error) {
            ctx.evaluatePolicy(policy, localizedReason: "Unlock SSH Client") { [weak self] success, authError in
                Task { @MainActor in
                    guard let self else { return }
                    if success {
                        self.isLocked = false
                        self.lastActivityDate = Date()
                        self.lastAuthError = nil
                    } else {
                        self.isLocked = true
                        self.lastAuthError = authError?.localizedDescription ?? "Authentication canceled."
                    }
                }
            }
        } else {
            self.isLocked = true
            lastAuthError = error?.localizedDescription ?? "Required authentication method is unavailable."
        }
    }

    func authenticate(reason: String) async -> (success: Bool, errorMessage: String?) {
        let policy = activePolicy
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        var error: NSError?

        guard ctx.canEvaluatePolicy(policy, error: &error) else {
            return (false, error?.localizedDescription ?? "Required authentication method is unavailable.")
        }

        return await withCheckedContinuation { continuation in
            ctx.evaluatePolicy(policy, localizedReason: reason) { success, authError in
                let message = success ? nil : (authError?.localizedDescription ?? "Authentication canceled.")
                continuation.resume(returning: (success, message))
            }
        }
    }

    private func installActivityMonitor() {
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.recordActivity()
            }
            return event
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

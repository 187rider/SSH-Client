import AppKit
import SwiftUI

final class SSHClientAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        AppStore.shared.data.settings.quitOnLastWindowClosed
    }
}

@main
struct SSHClientApp: App {
    @NSApplicationDelegateAdaptor(SSHClientAppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore.shared
    @StateObject private var workspace = WorkspaceManager.shared
    @StateObject private var tunnels = TunnelManager.shared
    @StateObject private var trustService = HostKeyTrustService.shared
    @StateObject private var lockService = SecurityLockService.shared
    @StateObject private var syncService = SyncService.shared

    var body: some Scene {
        WindowGroup("SSHClient") {
            MainWindowView()
                .environmentObject(store)
                .environmentObject(workspace)
                .environmentObject(tunnels)
                .environmentObject(trustService)
                .environmentObject(lockService)
                .environmentObject(syncService)
                .frame(minWidth: 1000, minHeight: 650)
                .onAppear {
                    NSApplication.shared.setActivationPolicy(.regular)
                    if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
                       let icon = NSImage(contentsOf: iconURL) {
                        NSApplication.shared.applicationIconImage = icon
                    }
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    lockService.applyLaunchLockIfNeeded(settings: store.data.settings)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Local Terminal") {
                    workspace.openLocalDesktopSession()
                }
                .keyboardShortcut("t", modifiers: .command)

                Button("Toggle Host Sidebar") {
                    store.data.settings.showHostSidebar.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .control])

                Button("Close Active Session") {
                    if let ds = workspace.activeDesktopSession {
                        workspace.closeDesktopSession(ds)
                    }
                }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(workspace.activeDesktopSession == nil)

                Divider()

                Button("Lock App") {
                    lockService.lockNow()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            }

            CommandMenu("Terminal") {
                Button("Split Horizontally") {
                    workspace.splitFocusedPane(axis: .horizontal)
                }
                .keyboardShortcut("d", modifiers: .command)

                Button("Split Vertically") {
                    workspace.splitFocusedPane(axis: .vertical)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Divider()

                Button("Find in Scrollback") {
                    workspace.showSearchBar.toggle()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("Clear Scrollback") {
                    workspace.focusedSession?.clearScreenAndScrollback()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Toggle Broadcast Input") {
                    workspace.broadcastEnabled.toggle()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Divider()

                Button("Increase Font Size") {
                    store.data.settings.fontSize = min(28, store.data.settings.fontSize + 1)
                }
                .keyboardShortcut("+", modifiers: .command)

                Button("Decrease Font Size") {
                    store.data.settings.fontSize = max(9, store.data.settings.fontSize - 1)
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Reset Font Size") {
                    store.data.settings.fontSize = 13
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                ForEach(1..<10) { idx in
                    Button("Select Tab \(idx)") {
                        workspace.selectTab(at: idx - 1)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(idx)")), modifiers: .command)
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(store)
                .environmentObject(workspace)
                .environmentObject(lockService)
                .environmentObject(syncService)
        }
        .windowResizability(.contentSize)
    }
}
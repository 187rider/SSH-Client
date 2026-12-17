import AppKit
import Darwin
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @EnvironmentObject var lockService: SecurityLockService
    @EnvironmentObject var syncService: SyncService
    @Environment(\.colorScheme) private var scheme

    enum Category: String, CaseIterable, Identifiable {
        case keychain = "Keychain"
        case ssh = "SSH"
        case backup = "Backup"
        case restore = "Restore"
        case terminal = "Terminal"
        case shell = "Shell"
        case sftp = "SFTP"
        case status = "Status"
        case dns = "DNS"
        case proxy = "Proxy"
        case ip = "IP"
        case window = "Window"
        case desktop = "Desktop"
        case about = "About"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .keychain: return "key.viewfinder"
            case .ssh: return "gearshape.2.fill"
            case .backup: return "internaldrive.fill"
            case .restore: return "clock.arrow.circlepath"
            case .terminal: return "terminal.fill"
            case .shell: return "curlybraces"
            case .sftp: return "folder.fill"
            case .status: return "gauge.with.dots.needle.33percent"
            case .dns: return "globe"
            case .proxy: return "network"
            case .ip: return "info.square.fill"
            case .window: return "macwindow"
            case .desktop: return "desktopcomputer"
            case .about: return "info.circle.fill"
            }
        }

        var color: Color {
            switch self {
            case .keychain: return .red
            case .ssh: return .red
            case .backup: return .blue
            case .restore: return .blue
            case .terminal: return .blue
            case .shell: return .gray
            case .sftp: return .blue
            case .status: return .blue
            case .dns: return .green
            case .proxy: return .green
            case .ip: return .green
            case .window: return .gray
            case .desktop: return .blue
            case .about: return .blue
            }
        }
    }

    @State private var selectedCategory: Category = .terminal
    @State private var showSidebar = true

    // Keychain state
    @State private var showAddKeychainEntrySheet = false
    @State private var editingKeychainEntry: KeychainEntry? = nil
    @State private var keychainAuthError: String? = nil
    @State private var showKeyGeneratorSheet = false

    // SSH Trace sheet
    @State private var showLogAnalysisSheet = false

    // Backup & Restore state
    @State private var backupSnapshots: [BackupSnapshotItem] = []
    @State private var selectedSnapshot: BackupSnapshotItem? = nil
    @State private var statusBanner: String? = nil
    @State private var revealedRecoveryKey: String? = nil
    @State private var showImportRecoveryKeySheet = false
    @State private var showExportBackupSheet = false
    @State private var pendingRestoreUnlock: PendingRestoreUnlock? = nil

    // Shell snippets
    @State private var showAddSnippetSheet = false
    @State private var editingSnippet: CommandSnippet? = nil

    // Proxy state
    @State private var globalProxyPassword = ""
    @State private var globalProxyPort = "1080"
    @State private var isTestingProxy = false
    @State private var proxyTestStatus: String? = nil

    private let terminalMethods = ["Xterm", "xterm-256color", "xterm", "vt100"]

    private var availableMonoFonts: [String] {
        var result = ["System Font", "SF Mono", "Menlo", "Monaco", "Courier New"]
        let installed = NSFontManager.shared.availableFontFamilies
            .filter { fam in
                guard !result.contains(fam),
                      let f = NSFontManager.shared.font(withFamily: fam, traits: [], weight: 5, size: 12)
                else { return false }
                return f.isFixedPitch || f.fontDescriptor.symbolicTraits.contains(.monoSpace)
            }
            .sorted()
        result.append(contentsOf: installed)
        let current = store.data.settings.fontName
        if !current.isEmpty && !result.contains(current) {
            result.append(current)
        }
        return result
    }
    private let dnsMethods = ["DOH", "DOT", "System"]
    private let dnsProviders = ["Google", "Cloudflare", "Quad9", "Custom"]

    private var preferredScheme: ColorScheme? {
        switch store.data.settings.appearance {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if showSidebar {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Category.allCases) { cat in
                            Button {
                                selectedCategory = cat
                                statusBanner = nil
                                if cat == .restore {
                                    refreshSnapshots()
                                }
                            } label: {
                                HStack(spacing: 9) {
                                    SettingsBadgeIcon(symbol: cat.symbol, color: cat.color)
                                    Text(cat.rawValue)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(selectedCategory == cat ? AppPalette.accent : Color.clear)
                                .foregroundStyle(selectedCategory == cat ? .white : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                }
                .frame(width: 190)
                .background(AppPalette.sidebar(scheme))

                Rectangle().fill(AppPalette.border(scheme)).frame(width: 1)
            }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showSidebar.toggle()
                        }
                    } label: {
                        Image(systemName: "sidebar.leading")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Toggle Sidebar")

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Settings — SSH Client")
                            .font(.headline)
                        Text(selectedCategory.rawValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    WindowDragArea()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if selectedCategory == .keychain {
                        Button {
                            showAddKeychainEntrySheet = true
                        } label: {
                            Label("Add Key", systemImage: "key.viewfinder")
                        }
                        .buttonStyle(.bordered)
                    } else if selectedCategory == .shell {
                        Button {
                            showAddSnippetSheet = true
                        } label: {
                            Label("Add Command", systemImage: "plus")
                        }
                        .buttonStyle(.bordered)
                    }

                    Button("Done") { dismiss() }
                        .buttonStyle(.bordered)
                }
                .frame(height: 52)
                .padding(.horizontal, 18)

                Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        categoryBody
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .toggleStyle(.switch)
                }
                .id(selectedCategory)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(AppPalette.canvas(scheme))
        }
        .frame(width: 800, height: 600)
        .preferredColorScheme(preferredScheme)
        .onAppear {
            globalProxyPort = String(store.data.settings.globalProxy.port)
            globalProxyPassword = KeychainService.shared.loadProxyPassword(key: "global") ?? ""
            refreshSnapshots()
        }
        .onChange(of: store.data.settings) { _, newSettings in
            workspace.applySettingsToAllSessions(newSettings)
        }
        .onChange(of: lockService.isLocked) { _, locked in
            if locked {
                showAddKeychainEntrySheet = false
                editingKeychainEntry = nil
                showKeyGeneratorSheet = false
                showLogAnalysisSheet = false
                showAddSnippetSheet = false
                editingSnippet = nil
                revealedRecoveryKey = nil
                showImportRecoveryKeySheet = false
                showExportBackupSheet = false
                pendingRestoreUnlock = nil
            }
        }
        .sheet(isPresented: $showAddKeychainEntrySheet) {
            KeychainEntryEditorSheet(existingEntry: nil)
        }
        .sheet(item: $editingKeychainEntry) { entry in
            KeychainEntryEditorSheet(existingEntry: entry)
        }
        .sheet(isPresented: $showKeyGeneratorSheet) {
            KeyGeneratorSheet()
        }
        .sheet(isPresented: $showLogAnalysisSheet) {
            SSHLogAnalysisSheet()
        }
        .sheet(isPresented: $showAddSnippetSheet) {
            ShellSnippetEditorSheet(existing: nil)
        }
        .sheet(item: $editingSnippet) { snippet in
            ShellSnippetEditorSheet(existing: snippet)
        }
        .sheet(isPresented: $showExportBackupSheet) {
            EncryptedBackupExportSheet { msg in
                statusBanner = msg
            }
        }
        .sheet(isPresented: $showImportRecoveryKeySheet) {
            RecoveryKeyImportSheet { msg in
                revealedRecoveryKey = nil
                statusBanner = msg
            }
        }
        .sheet(item: $pendingRestoreUnlock) { req in
            BackupUnlockRestoreSheet(request: req) { msg in
                workspace.applySettingsToAllSessions(store.data.settings)
                statusBanner = msg
            }
        }
    }

    @ViewBuilder
    private var categoryBody: some View {
        switch selectedCategory {
        case .keychain:
            keychainCategory
        case .ssh:
            sshCategory
        case .backup:
            backupCategory
        case .restore:
            restoreCategory
        case .terminal:
            terminalCategory
        case .shell:
            shellCategory
        case .sftp:
            sftpCategory
        case .status:
            statusCategory
        case .dns:
            dnsCategory
        case .proxy:
            proxyCategory
        case .ip:
            ipCategory
        case .window:
            windowCategory
        case .desktop:
            desktopCategory
        case .about:
            aboutCategory
        }
    }

    // MARK: - 1. Keychain

    private var keychainCategory: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let keychainAuthError {
                bannerView(keychainAuthError, color: .orange, symbol: "exclamationmark.triangle.fill") {
                    self.keychainAuthError = nil
                }
            }

            if store.data.keychainEntries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "key.viewfinder")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text("No Keychain Credentials")
                        .font(.headline)
                    Text(KeychainService.shared.isUsingDataProtectionKeychain
                         ? "Store reusable passwords and SSH keys in macOS Data Protection Keychain with user-presence protection."
                         : "Store reusable passwords and SSH keys in your macOS Login Keychain, gated by App Lock and authentication prompts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        showAddKeychainEntrySheet = true
                    } label: {
                        Label("Add Key", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(AppPalette.card(scheme))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.border(scheme), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                groupedCard {
                    ForEach(Array(store.data.keychainEntries.enumerated()), id: \.element.id) { idx, entry in
                        if idx > 0 { cardDivider }
                        Button {
                            unlockAndOpenKeychainEntry(entry)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "key.viewfinder")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                                Text(entry.name)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(entry.authKind.rawValue)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.15))
                                    .clipShape(Capsule())
                                if !entry.username.isEmpty {
                                    Text(entry.username)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "lock.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary.opacity(0.8))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("View / Edit…") { unlockAndOpenKeychainEntry(entry) }
                            Button("Delete", role: .destructive) { store.deleteKeychainEntry(entry) }
                        }
                    }
                }
            }

            groupedCard {
                row("Require Lock on Launch") {
                    Toggle("", isOn: $store.data.settings.requireBiometricLock).labelsHidden()
                }
                cardDivider
                row("Touch ID Only (Disallow Password Fallback)") {
                    Toggle("", isOn: $store.data.settings.biometricsOnlyLock).labelsHidden()
                }
                cardDivider
                row("Auto-Lock After Inactivity") {
                    Picker("", selection: $store.data.settings.autoLockMinutes) {
                        Text("Never").tag(0)
                        Text("1 minute").tag(1)
                        Text("5 minutes").tag(5)
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                    }
                    .labelsHidden()
                    .frame(maxWidth: 160)
                }
                cardDivider
                HStack {
                    Button("Lock App Now") { lockService.lockNow() }
                    Spacer()
                    Button("Generate SSH Key Pair…") { showKeyGeneratorSheet = true }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - 3. SSH (Screenshot 1)

    private var sshCategory: some View {
        VStack(alignment: .leading, spacing: 14) {
            groupedCard {
                row("SSH Banner") {
                    TextField("SSH-2.0-SSHClient_1.0", text: $store.data.settings.sshBanner)
                        .textFieldStyle(.plain)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }

            Text("Trace").font(.subheadline.bold())
            groupedCard {
                HStack {
                    Button {
                        showLogAnalysisSheet = true
                    } label: {
                        Label("Analyze Logs", systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                cardDivider
                row("Key Exchange") { Toggle("", isOn: $store.data.settings.traceKeyExchange).labelsHidden() }
                cardDivider
                row("Authentication") { Toggle("", isOn: $store.data.settings.traceAuth).labelsHidden() }
                cardDivider
                row("Connection") { Toggle("", isOn: $store.data.settings.traceConnection).labelsHidden() }
                cardDivider
                row("SCP") { Toggle("", isOn: $store.data.settings.traceSCP).labelsHidden() }
                cardDivider
                row("SFTP") { Toggle("", isOn: $store.data.settings.traceSFTP).labelsHidden() }
                cardDivider
                row("Error") { Toggle("", isOn: $store.data.settings.traceError).labelsHidden() }
                cardDivider
                row("Public Key") { Toggle("", isOn: $store.data.settings.tracePublicKey).labelsHidden() }
                cardDivider
                row("Socket") { Toggle("", isOn: $store.data.settings.traceSocket).labelsHidden() }
            }

            Text("Known Hosts (\(store.data.knownHosts.count))").font(.subheadline.bold())
            groupedCard {
                if store.data.knownHosts.isEmpty {
                    HStack {
                        Text("No trusted host fingerprints recorded yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(14)
                } else {
                    ForEach(Array(store.data.knownHosts.enumerated()), id: \.element.id) { idx, entry in
                        if idx > 0 { cardDivider }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.hostPort).font(.callout.bold())
                                Text("\(entry.keyType) · \(entry.fingerprint)")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("Revoke", role: .destructive) {
                                store.removeKnownHost(entry)
                            }
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }
                }
                cardDivider
                HStack {
                    Button("Import Hosts from ~/.ssh/config") {
                        let count = store.importSSHConfig()
                        statusBanner = "Imported \(count) host(s) from ~/.ssh/config."
                    }
                    .controlSize(.small)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            if let statusBanner {
                Text(statusBanner).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 4. Backup (Local Only, AES-256-GCM Encrypted)

    private var backupCategory: some View {
        VStack(alignment: .leading, spacing: 14) {
            groupedCard {
                HStack {
                    Button {
                        createLocalSnapshot()
                    } label: {
                        Label("Create Encrypted Snapshot", systemImage: "lock.shield.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accent)
                    .controlSize(.small)
                    Spacer()
                    Button("Export Encrypted Backup…") {
                        showExportBackupSheet = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                cardDivider

                infoRow("Encryption", value: "AES-256-GCM Binary Envelope (.sshcbak)")

                cardDivider

                infoRow("Backups Folder", value: BackupSnapshotService.localBackupsDirectory().path)
            }

            Text("Portable Device Recovery Key")
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            groupedCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Local snapshots are encrypted automatically with this Mac's Keychain Recovery Key. Save this key to restore your encrypted backups on another Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let keyId = BackupCryptoService.currentRecoveryKeyIdHex() {
                        Text("Active Key ID: \(keyId)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if let revealedRecoveryKey {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(revealedRecoveryKey)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.black.opacity(scheme == .dark ? 0.28 : 0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 6))

                            HStack(spacing: 8) {
                                Button("Copy Recovery Key") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(revealedRecoveryKey, forType: .string)
                                    statusBanner = "Recovery Key copied to clipboard."
                                }
                                .controlSize(.small)

                                Button("Hide") {
                                    self.revealedRecoveryKey = nil
                                }
                                .controlSize(.small)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            revealRecoveryKeyWithAuth()
                        } label: {
                            Label(revealedRecoveryKey == nil ? "Reveal Recovery Key" : "Re-authenticate", systemImage: "key.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Import Recovery Key…") {
                            showImportRecoveryKeySheet = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(14)
            }

            if let statusBanner {
                Text(statusBanner).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 5. Restore (Local Only)

    private var restoreCategory: some View {
        VStack(alignment: .leading, spacing: 12) {
            groupedCard {
                HStack {
                    Text("Date")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Size")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(scheme == .dark ? 0.03 : 0.0))

                cardDivider

                if backupSnapshots.isEmpty {
                    HStack {
                        Spacer()
                        Text("No local snapshots yet. Create an encrypted snapshot in Backup or restore a local .sshcbak file below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 40)
                } else {
                    ForEach(Array(backupSnapshots.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { cardDivider }
                        let isSelected = selectedSnapshot?.id == item.id
                        Button {
                            selectedSnapshot = item
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.isEncrypted ? "lock.fill" : "doc.text")
                                    .font(.caption)
                                    .foregroundStyle(item.isEncrypted ? AppPalette.accent : .secondary)
                                Text(item.date.formatted(date: .abbreviated, time: .standard))
                                    .font(.callout)
                                Text(item.isEncrypted ? "Encrypted" : "Legacy JSON")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.14))
                                    .clipShape(Capsule())
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 72, alignment: .trailing)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(isSelected ? AppPalette.accent.opacity(0.22) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Restore Snapshot") { restoreSnapshot(item) }
                            Button("Delete Snapshot", role: .destructive) {
                                BackupSnapshotService.deleteBackup(item)
                                refreshSnapshots()
                            }
                        }
                    }
                }
            }

            if let statusBanner {
                Text(statusBanner).font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Spacer()
                if let selected = selectedSnapshot {
                    Button("Restore Selected") {
                        restoreSnapshot(selected)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accent)
                    .controlSize(.small)
                }
                Button {
                    importBackup()
                } label: {
                    Label("Local File…", systemImage: "externaldrive.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
            }
            .padding(.top, 4)
        }
    }

    // MARK: - 6. Terminal (Screenshot 4)

    private var terminalCategory: some View {
        let activeTheme = TerminalTheme.builtInThemes.first(where: { $0.id == store.data.settings.themeId }) ?? TerminalTheme.builtInThemes[0]

        return VStack(alignment: .leading, spacing: 14) {
            groupedCard {
                row("Method") {
                    Picker("", selection: $store.data.settings.terminalMethod) {
                        ForEach(terminalMethods, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 160)
                }
                cardDivider
                row("Use Meta") {
                    Toggle("", isOn: $store.data.settings.optionAsMetaKey).labelsHidden()
                }
            }

            groupedCard {
                row("Font") {
                    Picker("", selection: $store.data.settings.fontName) {
                        ForEach(availableMonoFonts, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 180)
                }
                cardDivider
                row("Font Size") {
                    HStack(spacing: 6) {
                        Text("\(Int(store.data.settings.fontSize))")
                            .font(.system(.body, design: .monospaced))
                            .frame(minWidth: 28, alignment: .trailing)
                        Stepper("", value: $store.data.settings.fontSize, in: 9...28, step: 1).labelsHidden()
                    }
                }
            }

            groupedCard {
                row("Cursor Style") {
                    Picker("", selection: $store.data.settings.cursorStyle) {
                        ForEach(TerminalCursorStyleSetting.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                }
                cardDivider
                row("Blink Cursor") {
                    Toggle("", isOn: $store.data.settings.blinkCursor).labelsHidden()
                }
            }

            groupedCard {
                row("Scrollback") {
                    HStack(spacing: 6) {
                        Text("\(store.data.settings.scrollbackLines)")
                            .font(.system(.body, design: .monospaced))
                            .frame(minWidth: 56, alignment: .trailing)
                        Stepper("", value: $store.data.settings.scrollbackLines, in: 1000...50_000, step: 1000).labelsHidden()
                    }
                }
            }

            Picker("", selection: $store.data.settings.appearance) {
                Text("Light Theme").tag(AppAppearance.light)
                Text("Dark Theme").tag(AppAppearance.dark)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: 240)

            HStack {
                Menu {
                    ForEach(TerminalTheme.builtInThemes) { theme in
                        Button(theme.name) {
                            store.data.settings.themeId = theme.id
                            store.data.settings.customForegroundHex = ""
                            store.data.settings.customBackgroundHex = ""
                            store.data.settings.customCursorHex = ""
                            store.data.settings.customAnsiOverrides = [:]
                        }
                    }
                } label: {
                    Label("Theme: \(activeTheme.name)", systemImage: "paintpalette.fill")
                }
                .menuStyle(.borderedButton)
                .fixedSize()
                Spacer()
                if !store.data.settings.customForegroundHex.isEmpty
                    || !store.data.settings.customBackgroundHex.isEmpty
                    || !store.data.settings.customCursorHex.isEmpty
                    || !store.data.settings.customAnsiOverrides.isEmpty {
                    Button("Reset Colors") {
                        store.data.settings.customForegroundHex = ""
                        store.data.settings.customBackgroundHex = ""
                        store.data.settings.customCursorHex = ""
                        store.data.settings.customAnsiOverrides = [:]
                    }
                    .controlSize(.small)
                }
            }

            groupedCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        colorSwatchChip(
                            "Foreground",
                            hex: store.data.settings.customForegroundHex.isEmpty ? activeTheme.foregroundHex : store.data.settings.customForegroundHex
                        ) { newHex in
                            store.data.settings.customForegroundHex = newHex
                        }
                        colorSwatchChip(
                            "Background",
                            hex: store.data.settings.customBackgroundHex.isEmpty ? activeTheme.backgroundHex : store.data.settings.customBackgroundHex
                        ) { newHex in
                            store.data.settings.customBackgroundHex = newHex
                        }
                        Spacer()
                    }
                    HStack(spacing: 16) {
                        colorSwatchChip(
                            "Cursor",
                            hex: store.data.settings.customCursorHex.isEmpty ? activeTheme.cursorHex : store.data.settings.customCursorHex
                        ) { newHex in
                            store.data.settings.customCursorHex = newHex
                        }
                        Spacer()
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ansiSwatchRow("Black", normalIdx: 0, brightIdx: 8, theme: activeTheme)
                        ansiSwatchRow("Red", normalIdx: 1, brightIdx: 9, theme: activeTheme)
                        ansiSwatchRow("Green", normalIdx: 2, brightIdx: 10, theme: activeTheme)
                        ansiSwatchRow("Yellow", normalIdx: 3, brightIdx: 11, theme: activeTheme)
                        ansiSwatchRow("Blue", normalIdx: 4, brightIdx: 12, theme: activeTheme)
                        ansiSwatchRow("Magenta", normalIdx: 5, brightIdx: 13, theme: activeTheme)
                        ansiSwatchRow("Cyan", normalIdx: 6, brightIdx: 14, theme: activeTheme)
                        ansiSwatchRow("White", normalIdx: 7, brightIdx: 15, theme: activeTheme)
                    }
                }
                .padding(14)
            }
        }
    }

    // MARK: - 7. Shell (Screenshot 5)

    private var shellCategory: some View {
        VStack(alignment: .leading, spacing: 12) {
            groupedCard {
                HStack {
                    Text("Name")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 170, alignment: .leading)
                    Text("Shell")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(scheme == .dark ? 0.03 : 0.0))

                cardDivider

                if store.data.snippets.isEmpty {
                    HStack {
                        Spacer()
                        Text("No saved shell commands yet. Click Add Command above.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 32)
                } else {
                    ForEach(Array(store.data.snippets.enumerated()), id: \.element.id) { idx, snippet in
                        if idx > 0 { cardDivider }
                        Button {
                            editingSnippet = snippet
                        } label: {
                            HStack(spacing: 12) {
                                Text(snippet.name)
                                    .font(.callout)
                                    .lineLimit(1)
                                    .frame(width: 170, alignment: .leading)
                                Text(snippet.command)
                                    .font(.system(.callout, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Edit…") { editingSnippet = snippet }
                            Button("Copy Command") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(snippet.command, forType: .string)
                            }
                            Button("Delete", role: .destructive) {
                                store.data.snippets.removeAll { $0.id == snippet.id }
                            }
                        }
                    }
                }
            }

            if let statusBanner {
                Text(statusBanner).font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Button { exportSnippets() } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button { importSnippets() } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - 8. SFTP (Screenshot 6)

    private var sftpCategory: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SFTP").font(.subheadline.bold())
            groupedCard {
                row("List Style") {
                    Picker("", selection: $store.data.settings.sftpListStyle) {
                        Text("Card").tag("Card")
                        Text("Table").tag("Table")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 160)
                    .onChange(of: store.data.settings.sftpListStyle) { _, newStyle in
                        let targetMode: SFTPViewMode = (newStyle == "Card") ? .grid : .list
                        for ds in workspace.desktopSessions {
                            ds.sftp?.viewMode = targetMode
                        }
                    }
                }
                cardDivider
                row("Auto-start uploads/downloads") {
                    Toggle("", isOn: $store.data.settings.sftpAutoStartTransfers).labelsHidden()
                }
                cardDivider
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("External Editor")
                        Spacer()
                        if !store.data.settings.externalEditorPath.isEmpty {
                            Button("Clear") {
                                store.data.settings.externalEditorPath = ""
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .contentShape(Rectangle())
                        }
                        Button("Choose") { pickExternalEditor() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    if !store.data.settings.externalEditorPath.isEmpty {
                        Text(store.data.settings.externalEditorPath)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - 9. Status (Screenshot 7)

    private var statusCategory: some View {
        groupedCard {
            row("Interval (sec)") {
                HStack(spacing: 6) {
                    Text("\(store.data.settings.statusIntervalSeconds)")
                        .font(.system(.body, design: .monospaced))
                        .frame(minWidth: 28, alignment: .trailing)
                    Stepper("", value: $store.data.settings.statusIntervalSeconds, in: 1...30, step: 1).labelsHidden()
                }
            }
            cardDivider
            row("Temperature") {
                Picker("", selection: $store.data.settings.temperatureUnit) {
                    Text("°C").tag("C")
                    Text("°F").tag("F")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 110)
            }
            cardDivider
            row("Show Right Telemetry Inspector") {
                Toggle("", isOn: $store.data.settings.showRightInspector).labelsHidden()
            }
            cardDivider
            row("Show Bottom Status Bar") {
                Toggle("", isOn: $store.data.settings.showStatusBar).labelsHidden()
            }
        }
    }

    // MARK: - 10. DNS (Screenshot 8)

    private var dnsCategory: some View {
        let info = dnsPresetInfo(for: store.data.settings.dnsProvider)

        return VStack(alignment: .leading, spacing: 14) {
            groupedCard {
                row("Enable") {
                    Toggle("", isOn: $store.data.settings.dnsEnabled).labelsHidden()
                }
            }

            groupedCard {
                row("Method") {
                    Picker("", selection: $store.data.settings.dnsMethod) {
                        ForEach(dnsMethods, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 140)
                }
                cardDivider
                row("Provider") {
                    Picker("", selection: $store.data.settings.dnsProvider) {
                        ForEach(dnsProviders, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 160)
                }
            }

            Text("IP").font(.subheadline.bold())
            groupedCard {
                if store.data.settings.dnsProvider == "Custom" {
                    TextEditor(text: $store.data.settings.dnsCustomIPs)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(height: 86)
                        .padding(10)
                } else {
                    ForEach(Array(info.ips.enumerated()), id: \.offset) { idx, ip in
                        if idx > 0 { cardDivider }
                        HStack {
                            Text(ip)
                                .font(.system(.callout, design: .monospaced))
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }
                }
            }

            Text("Host").font(.subheadline.bold())
            groupedCard {
                if store.data.settings.dnsProvider == "Custom" {
                    row("Endpoint") {
                        TextField("https://dns.example.com/dns-query", text: $store.data.settings.dnsCustomHost)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                    }
                } else {
                    ForEach(Array(info.hosts.enumerated()), id: \.offset) { idx, hostLine in
                        if idx > 0 { cardDivider }
                        HStack {
                            Text(hostLine)
                                .font(.callout)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }
                }
            }
        }
    }

    // MARK: - 11. Proxy (Screenshot 9)

    private var proxyCategory: some View {
        VStack(alignment: .leading, spacing: 14) {
            groupedCard {
                row("Enable") {
                    Toggle("", isOn: $store.data.settings.proxyEnabled).labelsHidden()
                }
                cardDivider
                HStack {
                    Text("Only SSH connections use proxy")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            groupedCard {
                row("Method") {
                    Picker("", selection: $store.data.settings.globalProxy.type) {
                        Text("HTTP").tag(ProxyType.httpConnect)
                        Text("SOCKS5").tag(ProxyType.socks5)
                        Text("None").tag(ProxyType.none)
                    }
                    .labelsHidden()
                    .frame(maxWidth: 160)
                }
            }

            groupedCard {
                row("Host") {
                    TextField("127.0.0.1", text: $store.data.settings.globalProxy.host)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                cardDivider
                row("Port") {
                    TextField("1080", text: $globalProxyPort)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .onChange(of: globalProxyPort) { _, newVal in
                            if let p = Int(newVal) { store.data.settings.globalProxy.port = p }
                        }
                }
            }

            groupedCard {
                row("Username") {
                    TextField("Optional", text: $store.data.settings.globalProxy.username)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                cardDivider
                row("Password") {
                    SecureField("Optional", text: $globalProxyPassword)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .onChange(of: globalProxyPassword) { _, newVal in
                            KeychainService.shared.saveProxyPassword(newVal, key: "global")
                        }
                }
            }

            groupedCard {
                HStack {
                    if let proxyTestStatus {
                        Text(proxyTestStatus)
                            .font(.caption)
                            .foregroundStyle(proxyTestStatus.contains("Reachable") ? .green : .red)
                    }
                    Spacer()
                    Button {
                        testGlobalProxy()
                    } label: {
                        Label(isTestingProxy ? "Testing…" : "Test", systemImage: "globe")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isTestingProxy || store.data.settings.globalProxy.host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - 12. IP (Screenshot 10)

    private var ipCategory: some View {
        let lanCount = store.data.hosts.filter { IPClassifier.classify($0.host).isLocal }.count
        let pubCount = max(0, store.data.hosts.count - lanCount)

        return groupedCard {
            infoRow("Classifier Engine", value: "Native RFC1918 / RFC4193")
            cardDivider
            infoRow("IP Version", value: "IPv4 / IPv6")
            cardDivider
            infoRow("Classified LAN Hosts", value: "\(lanCount)")
            cardDivider
            infoRow("Classified Public Hosts", value: "\(pubCount)")
        }
    }

    // MARK: - 13. Window (Screenshot 11)

    private var windowCategory: some View {
        VStack(alignment: .leading, spacing: 14) {
            groupedCard {
                row("Quit after closing last window") {
                    Toggle("", isOn: $store.data.settings.quitOnLastWindowClosed).labelsHidden()
                }
                cardDivider
                row("Translucent") {
                    Toggle("", isOn: $store.data.settings.translucentWindow).labelsHidden()
                }
                cardDivider
                row("Mute") {
                    Toggle("", isOn: Binding(
                        get: { !store.data.settings.soundEffectsEnabled },
                        set: { store.data.settings.soundEffectsEnabled = !$0 }
                    )).labelsHidden()
                }
            }

            groupedCard {
                row("Show IP Groups") {
                    Toggle("", isOn: $store.data.settings.showIPGroups).labelsHidden()
                }
            }

            groupedCard {
                row("Appearance") {
                    Picker("", selection: $store.data.settings.appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 240)
                }
                cardDivider
                row("Mesh Gradient Backdrop") {
                    Toggle("", isOn: $store.data.settings.useMeshBackdrop).labelsHidden()
                }
                if store.data.settings.useMeshBackdrop {
                    cardDivider
                    row("Mesh Preset") {
                        Picker("", selection: $store.data.settings.meshPreset) {
                            ForEach(MeshPreset.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 160)
                    }
                }
                cardDivider
                row("Terminal Opacity") {
                    HStack(spacing: 8) {
                        Slider(value: $store.data.settings.backgroundOpacity, in: 0.45...1.0, step: 0.05)
                            .frame(width: 150)
                        Text("\(Int(store.data.settings.backgroundOpacity * 100))%")
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
    }

    // MARK: - 14. Desktop (Screenshot 12)

    private var desktopCategory: some View {
        groupedCard {
            row("Split") {
                HStack(spacing: 4) {
                    ForEach(DesktopSplitLayout.allCases) { layout in
                        let selected = store.data.settings.desktopLayout == layout
                        Button {
                            store.data.settings.desktopLayout = layout
                        } label: {
                            Image(systemName: iconForDesktopLayout(layout))
                                .font(.system(size: 13))
                                .frame(width: 34, height: 26)
                                .background(selected ? AppPalette.accent.opacity(0.24) : Color.clear)
                                .foregroundStyle(selected ? AppPalette.accent : .secondary)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(layout.rawValue)
                    }
                }
                .padding(3)
                .background(Color.black.opacity(scheme == .dark ? 0.25 : 0.06))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(AppPalette.border(scheme), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            cardDivider
            paneRoleRow(title: "Primary", selection: $store.data.settings.primaryPaneRole, enabled: true)
            cardDivider
            paneRoleRow(title: "Secondary", selection: $store.data.settings.secondaryPaneRole, enabled: true)
            cardDivider
            paneRoleRow(
                title: "Tertiary",
                selection: $store.data.settings.tertiaryPaneRole,
                enabled: [.threeColumns, .topTwoBottom, .grid2x2].contains(store.data.settings.desktopLayout)
            )
            cardDivider
            paneRoleRow(
                title: "Quaternary",
                selection: $store.data.settings.quaternaryPaneRole,
                enabled: store.data.settings.desktopLayout == .grid2x2
            )
        }
    }

    // MARK: - 15. About (Screenshot 13)

    private var aboutCategory: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.08, green: 0.13, blue: 0.24), Color(red: 0.04, green: 0.06, blue: 0.12)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 88, height: 88)
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))

                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white)
                            .frame(width: 14, height: 26)
                        HStack(spacing: 4) {
                            Circle().fill(Color.red).frame(width: 8, height: 8)
                            Circle().fill(Color.yellow).frame(width: 8, height: 8)
                            Circle().fill(Color.green).frame(width: 8, height: 8)
                        }
                        .padding(.top, 14)
                    }
                }

                Text("Welcome to SSH Client")
                    .font(.title2.bold())
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.3") (Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "4")) · Native macOS")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)

            Text("SDK Version").font(.subheadline.bold())
            groupedCard {
                sdkLinkRow("SwiftTerm (1.99.5)", url: "https://github.com/migueldeicaza/SwiftTerm")
                cardDivider
                sdkLinkRow("Citadel (0.12.1)", url: "https://github.com/orlandos-nl/Citadel")
                cardDivider
                sdkLinkRow("swift-nio-ssh (0.3.7)", url: "https://github.com/apple/swift-nio-ssh")
                cardDivider
                sdkLinkRow("swift-crypto (3.15.1)", url: "https://github.com/apple/swift-crypto")
            }

            Text("Support & Information").font(.subheadline.bold())
            groupedCard {
                infoRow("Shortcuts", value: "Cmd+T · Cmd+D · Cmd+F · Cmd+K · Cmd+Shift+L")
                cardDivider
                infoRow("Data Directory", value: "~/Library/Application Support/SSHClient")
            }
        }
    }

    // MARK: - Card & Row Helpers

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(AppPalette.card(scheme))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.border(scheme), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var cardDivider: some View {
        Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)
    }

    private func row<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
            Spacer()
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func infoRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func sdkLinkRow(_ name: String, url: String) -> some View {
        HStack {
            Text(name)
                .font(.callout)
            Spacer()
            if let linkURL = URL(string: url) {
                Link(url, destination: linkURL)
                    .font(.caption)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func colorSwatchChip(_ title: String, hex: String, onChange: @escaping (String) -> Void) -> some View {
        let binding = Binding<Color>(
            get: { Color(nsColor: NSColor(hex: hex) ?? .gray) },
            set: { newColor in
                if let newHex = NSColor(newColor).toHexString() {
                    onChange(newHex)
                }
            }
        )
        return HStack(spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            ColorPicker("", selection: binding, supportsOpacity: false)
                .labelsHidden()
        }
    }

    private func ansiSwatchRow(_ name: String, normalIdx: Int, brightIdx: Int, theme: TerminalTheme) -> some View {
        let normalHex = store.data.settings.customAnsiOverrides[normalIdx] ?? theme.ansiHex[normalIdx]
        let brightHex = store.data.settings.customAnsiOverrides[brightIdx] ?? theme.ansiHex[brightIdx]
        let normalBinding = Binding<Color>(
            get: { Color(nsColor: NSColor(hex: normalHex) ?? .gray) },
            set: { c in
                if let h = NSColor(c).toHexString() {
                    store.data.settings.customAnsiOverrides[normalIdx] = h
                }
            }
        )
        let brightBinding = Binding<Color>(
            get: { Color(nsColor: NSColor(hex: brightHex) ?? .gray) },
            set: { c in
                if let h = NSColor(c).toHexString() {
                    store.data.settings.customAnsiOverrides[brightIdx] = h
                }
            }
        )
        return HStack(spacing: 8) {
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            ColorPicker("", selection: normalBinding, supportsOpacity: false)
                .labelsHidden()
            Text("Bright \(name)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            ColorPicker("", selection: brightBinding, supportsOpacity: false)
                .labelsHidden()
        }
    }

    private func bannerView(_ text: String, color: Color, symbol: String, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(.caption)
            Spacer()
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .contentShape(Rectangle())
        }
        .padding(10)
        .background(color.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func paneRoleRow(title: String, selection: Binding<DesktopPaneRole>, enabled: Bool) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(enabled ? .primary : .tertiary)
            Spacer()
            Picker("", selection: selection) {
                ForEach(DesktopPaneRole.allCases) { role in
                    Text(role.rawValue).tag(role)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 170)
            .disabled(!enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func iconForDesktopLayout(_ layout: DesktopSplitLayout) -> String {
        switch layout {
        case .topBottom: return "rectangle.split.1x2"
        case .leftRight: return "rectangle.split.2x1"
        case .threeColumns: return "rectangle.split.3x1"
        case .topTwoBottom: return "rectangle.split.2x2"
        case .grid2x2: return "square.grid.2x2"
        }
    }

    private func dnsPresetInfo(for provider: String) -> (ips: [String], hosts: [String]) {
        switch provider {
        case "Cloudflare":
            return (
                ["2606:4700:4700::1111", "2606:4700:4700::1001", "1.1.1.1", "1.0.0.1"],
                ["https://cloudflare-dns.com/dns-query", "cloudflare-dns.com"]
            )
        case "Quad9":
            return (
                ["2620:fe::fe", "2620:fe::9", "9.9.9.9", "149.112.112.112"],
                ["https://dns.quad9.net/dns-query", "dns.quad9.net"]
            )
        default: // Google
            return (
                ["2001:4860:4860::8888", "2001:4860:4860::8844", "8.8.8.8", "8.8.4.4"],
                ["https://dns.google/dns-query", "dns.google"]
            )
        }
    }

    // MARK: - Actions

    private func unlockAndOpenKeychainEntry(_ entry: KeychainEntry) {
        keychainAuthError = nil
        Task {
            let res = await lockService.authenticate(reason: "View Key \"\(entry.name)\"")
            if res.success {
                editingKeychainEntry = entry
            } else if let msg = res.errorMessage {
                keychainAuthError = msg
            }
        }
    }

    private func refreshSnapshots() {
        backupSnapshots = BackupSnapshotService.listLocalBackups()
    }

    private func revealRecoveryKeyWithAuth() {
        Task {
            let res = await lockService.authenticate(reason: "Reveal Backup Recovery Key")
            if res.success {
                do {
                    revealedRecoveryKey = try BackupCryptoService.loadRecoveryKeyFormatted()
                    statusBanner = nil
                } catch {
                    statusBanner = error.localizedDescription
                }
            } else if let msg = res.errorMessage {
                statusBanner = msg
            }
        }
    }

    private func createLocalSnapshot() {
        do {
            let item = try BackupSnapshotService.createLocalBackup(store: store)
            refreshSnapshots()
            statusBanner = "Saved encrypted snapshot (\(item.url.lastPathComponent))."
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    private func restoreSnapshot(_ item: BackupSnapshotItem) {
        attemptRestore(from: item.url, label: "snapshot from \(item.date.formatted(date: .abbreviated, time: .shortened))")
    }

    private func attemptRestore(from url: URL, label: String) {
        do {
            try store.importBackup(from: url)
            workspace.applySettingsToAllSessions(store.data.settings)
            statusBanner = "Restored \(label)."
        } catch BackupCryptoError.needsRecoveryKey(let expectedKeyIdHex) {
            pendingRestoreUnlock = PendingRestoreUnlock(
                url: url,
                mode: .recoveryKey,
                expectedKeyIdHex: expectedKeyIdHex
            )
        } catch BackupCryptoError.needsPassphrase {
            pendingRestoreUnlock = PendingRestoreUnlock(
                url: url,
                mode: .passphrase,
                expectedKeyIdHex: nil
            )
        } catch {
            statusBanner = "Restore failed: \(error.localizedDescription)"
        }
    }

    private func pickSyncFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            store.data.settings.syncFolderPath = url.path
        }
    }

    private func pickExternalEditor() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            store.data.settings.externalEditorPath = url.path
        }
    }

    private func importBackup() {
        if let url = NSSaveOpenBackupPanel() {
            attemptRestore(from: url, label: url.lastPathComponent)
        }
    }

    private func NSSaveOpenBackupPanel() -> URL? {
        let panel = NSOpenPanel()
        var types: [UTType] = [.json]
        if let bakType = UTType(filenameExtension: "sshcbak") {
            types.insert(bakType, at: 0)
        }
        panel.allowedContentTypes = types
        panel.allowsOtherFileTypes = true
        panel.canChooseFiles = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func exportSnippets() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SSHClient-Shell-Commands.json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted]
                let data = try enc.encode(store.data.snippets)
                try data.write(to: url, options: .atomic)
                statusBanner = "Exported \(store.data.snippets.count) command(s)."
            } catch {
                statusBanner = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    private func importSnippets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let raw = try Data(contentsOf: url)
                let decoded = try JSONDecoder().decode([CommandSnippet].self, from: raw)
                store.data.snippets.append(contentsOf: decoded)
                statusBanner = "Imported \(decoded.count) command(s)."
            } catch {
                statusBanner = "Import failed: \(error.localizedDescription)"
            }
        }
    }

    private func testGlobalProxy() {
        let host = store.data.settings.globalProxy.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(globalProxyPort) ?? store.data.settings.globalProxy.port
        guard !host.isEmpty, port > 0, port <= 65535 else {
            proxyTestStatus = "Invalid host or port."
            return
        }
        isTestingProxy = true
        proxyTestStatus = nil

        Task.detached(priority: .userInitiated) {
            let start = Date()
            let result = Self.checkTCPReachability(host: host, port: port, timeoutSeconds: 4)
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            await MainActor.run {
                isTestingProxy = false
                switch result {
                case .success:
                    proxyTestStatus = "Reachable (\(elapsedMs) ms)"
                case .failure(let err):
                    proxyTestStatus = "Failed: \(err.localizedDescription)"
                }
            }
        }
    }

    private nonisolated static func checkTCPReachability(host: String, port: Int, timeoutSeconds: Int) -> Result<Void, Error> {
        var hints = addrinfo(
            ai_flags: 0,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var resPtr: UnsafeMutablePointer<addrinfo>?
        let gai = getaddrinfo(host, String(port), &hints, &resPtr)
        guard gai == 0, let firstInfo = resPtr else {
            let msg = gai == 0 ? "No address found" : String(cString: gai_strerror(gai))
            return .failure(NSError(domain: "ProxyTest", code: Int(gai), userInfo: [NSLocalizedDescriptionKey: msg]))
        }
        defer { freeaddrinfo(resPtr) }

        var lastErrno: Int32 = ECONNREFUSED
        var ptr: UnsafeMutablePointer<addrinfo>? = firstInfo
        while let current = ptr {
            let info = current.pointee
            let sock = Darwin.socket(info.ai_family, info.ai_socktype, info.ai_protocol)
            if sock >= 0 {
                let flags = fcntl(sock, F_GETFL, 0)
                _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
                let rc = Darwin.connect(sock, info.ai_addr, info.ai_addrlen)
                if rc == 0 {
                    Darwin.close(sock)
                    return .success(())
                }
                if errno == EINPROGRESS {
                    var writeSet = fd_set()
                    let fdIndex = Int(sock)
                    if fdIndex < Int(FD_SETSIZE) {
                        memset(&writeSet, 0, MemoryLayout<fd_set>.size)
                        withUnsafeMutablePointer(to: &writeSet) { ptrSet in
                            let raw = UnsafeMutableRawPointer(ptrSet).assumingMemoryBound(to: Int32.self)
                            raw[fdIndex / 32] |= (1 << (fdIndex % 32))
                        }
                        var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
                        let sel = select(sock + 1, nil, &writeSet, nil, &tv)
                        if sel > 0 {
                            var soError: Int32 = 0
                            var len = socklen_t(MemoryLayout<Int32>.size)
                            getsockopt(sock, SOL_SOCKET, SO_ERROR, &soError, &len)
                            if soError == 0 {
                                Darwin.close(sock)
                                return .success(())
                            }
                            lastErrno = soError
                        } else if sel == 0 {
                            lastErrno = ETIMEDOUT
                        } else {
                            lastErrno = errno
                        }
                    }
                } else {
                    lastErrno = errno
                }
                Darwin.close(sock)
            }
            ptr = info.ai_next
        }
        return .failure(NSError(domain: NSPOSIXErrorDomain, code: Int(lastErrno), userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(lastErrno))]))
    }
}

// MARK: - SSH Log Analysis Sheet

private struct SSHLogAnalysisSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var traceLog = SSHTraceLogService.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Log Analysis")
                    .font(.headline)
                Spacer()
                Button("Copy") {
                    let all = traceLog.entries
                        .map { "[\($0.timestamp.formatted(date: .omitted, time: .standard))] [\($0.category.rawValue)] \($0.message)" }
                        .joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(all, forType: .string)
                }
                .controlSize(.small)
                .disabled(traceLog.entries.isEmpty)

                Button("Clear") { traceLog.clear() }
                    .controlSize(.small)
                    .disabled(traceLog.entries.isEmpty)

                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

            HStack {
                Text("Message")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.white.opacity(scheme == .dark ? 0.03 : 0.0))

            Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

            if traceLog.entries.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text("No Trace Messages Yet")
                        .font(.callout.bold())
                        .foregroundStyle(.secondary)
                    Text("Enable trace categories in Settings → SSH and connect to a host to capture events.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(traceLog.entries) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(entry.category.rawValue)
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(AppPalette.accent.opacity(0.18))
                            .clipShape(Capsule())
                        Text(entry.message)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(width: 620, height: 420)
        .background(AppPalette.canvas(scheme))
    }
}

// MARK: - Shell Snippet Editor Sheet

private struct ShellSnippetEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme

    let existing: CommandSnippet?

    @State private var name = ""
    @State private var command = ""
    @State private var category = "General"
    @State private var autoExecute = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(existing == nil ? "Add Shell Command" : "Edit Shell Command")
                    .font(.title3.bold())
                Spacer()
                if let existing {
                    Button("Delete", role: .destructive) {
                        store.data.snippets.removeAll { $0.id == existing.id }
                        dismiss()
                    }
                }
            }

            VStack(spacing: 0) {
                HStack {
                    Text("Name")
                    Spacer()
                    TextField("Command name", text: $name)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                HStack {
                    Text("Shell")
                    Spacer()
                    TextField("e.g. uname -a", text: $command)
                        .textFieldStyle(.plain)
                        .font(.system(.body, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                HStack {
                    Text("Auto Execute")
                    Spacer()
                    Toggle("", isOn: $autoExecute).labelsHidden()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .background(AppPalette.card(scheme))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.border(scheme), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Done") {
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let existing, let idx = store.data.snippets.firstIndex(where: { $0.id == existing.id }) {
                        store.data.snippets[idx].name = cleanName
                        store.data.snippets[idx].command = cleanCmd
                        store.data.snippets[idx].category = category
                        store.data.snippets[idx].autoExecute = autoExecute
                    } else {
                        store.data.snippets.append(
                            CommandSnippet(name: cleanName, command: cleanCmd, category: category, autoExecute: autoExecute)
                        )
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(AppPalette.accent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 440)
        .background(AppPalette.canvas(scheme))
        .onAppear {
            if let existing {
                name = existing.name
                command = existing.command
                category = existing.category
                autoExecute = existing.autoExecute
            }
        }
    }
}

// MARK: - Keychain Entry Editor Sheet

struct KeychainEntryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme

    let existingEntry: KeychainEntry?
    var onSaved: ((KeychainEntry) -> Void)? = nil

    @State private var name = ""
    @State private var username = ""
    @State private var authKind: KeychainAuthKind = .password
    @State private var password = ""
    @State private var showPassword = false
    @State private var passphrase = ""
    @State private var privateKeyText = ""
    @State private var publicKeyText = ""
    @State private var fingerprint = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(existingEntry == nil ? "Add Keychain Item" : "Edit Keychain Item")
                    .font(.title3.bold())
                Spacer()
                if existingEntry != nil {
                    Button("Delete", role: .destructive) {
                        if let existingEntry {
                            store.deleteKeychainEntry(existingEntry)
                        }
                        dismiss()
                    }
                }
            }

            VStack(spacing: 0) {
                HStack {
                    Text("Name")
                    Spacer()
                    TextField("e.g. Prod Root Key", text: $name)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                HStack {
                    Text("Username")
                    Spacer()
                    TextField("Optional (uses host username if blank)", text: $username)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                HStack {
                    Text("Method")
                    Spacer()
                    Picker("", selection: $authKind) {
                        ForEach(KeychainAuthKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 210)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                if authKind != .publicKey {
                    Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)
                    HStack(spacing: 8) {
                        Text("Password")
                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye" : "eye.slash")
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Group {
                            if showPassword {
                                TextField("Password", text: $password)
                            } else {
                                SecureField("Password", text: $password)
                            }
                        }
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }
            }
            .background(AppPalette.card(scheme))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.border(scheme), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if authKind == .publicKey {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Passphrase")
                            Spacer()
                            SecureField("Optional passphrase", text: $passphrase)
                                .textFieldStyle(.plain)
                                .multilineTextAlignment(.trailing)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)

                        Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("SSH Private Key").font(.caption.bold())
                                Spacer()
                                Button { pickPrivateKeyFile() } label: {
                                    Label("Select File", systemImage: "key.fill")
                                }
                                Button {
                                    if let clip = NSPasteboard.general.string(forType: .string) {
                                        privateKeyText = clip
                                    }
                                } label: {
                                    Label("Paste", systemImage: "doc.on.clipboard")
                                }
                                Button { generateEd25519() } label: {
                                    Label("Generate Ed25519", systemImage: "sparkles")
                                }
                            }
                            .controlSize(.small)

                            TextEditor(text: $privateKeyText)
                                .font(.system(size: 11, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .frame(height: 110)
                                .background(Color.black.opacity(scheme == .dark ? 0.25 : 0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .padding(12)

                        Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("SSH Public Key").font(.caption.bold())
                                if !fingerprint.isEmpty {
                                    Text(fingerprint)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(publicKeyText, forType: .string)
                                } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                                .disabled(publicKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            .controlSize(.small)

                            TextEditor(text: $publicKeyText)
                                .font(.system(size: 11, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .frame(height: 60)
                                .background(Color.black.opacity(scheme == .dark ? 0.25 : 0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .padding(12)
                    }
                    .background(AppPalette.card(scheme))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppPalette.border(scheme), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button(isSaving ? "Saving…" : "Done") { save() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accent)
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 540)
        .background(AppPalette.canvas(scheme))
        .onAppear(perform: loadExisting)
    }

    private func loadExisting() {
        guard let existingEntry else { return }
        name = existingEntry.name
        username = existingEntry.username
        authKind = existingEntry.authKind
        publicKeyText = existingEntry.publicKey
        fingerprint = existingEntry.fingerprint
        let secrets = KeychainService.shared.loadKeychainEntrySecrets(for: existingEntry.id)
        password = secrets.password ?? ""
        privateKeyText = secrets.privateKey ?? ""
        if let storedPub = secrets.publicKey, !storedPub.isEmpty {
            publicKeyText = storedPub
        }
        passphrase = secrets.passphrase ?? ""
    }

    private func pickPrivateKeyFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            privateKeyText = content
            if let pub = try? String(contentsOfFile: url.path + ".pub", encoding: .utf8) {
                publicKeyText = pub
            }
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                name = url.lastPathComponent
            }
        }
    }

    private func generateEd25519() {
        errorMessage = nil
        Task {
            do {
                let pair = try await SSHKeyService.generateKeyPair(
                    algorithm: .ed25519,
                    comment: "\(NSUserName())@mac",
                    passphrase: passphrase
                )
                privateKeyText = pair.privateKey
                publicKeyText = pair.publicKey
                fingerprint = pair.fingerprint
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func save() {
        isSaving = true
        errorMessage = nil
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let normPriv = privateKeyText.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var normPub = publicKeyText.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var fp = fingerprint
        let entryId = existingEntry?.id ?? UUID()
        let createdAt = existingEntry?.createdAt ?? Date()

        Task {
            if authKind == .publicKey && !normPriv.isEmpty && (normPub.isEmpty || fp.isEmpty) {
                if let info = try? await SSHKeyService.inspectPrivateKey(
                    rawPrivateKey: normPriv,
                    passphrase: passphrase.isEmpty ? nil : passphrase
                ) {
                    if normPub.isEmpty { normPub = info.publicKey }
                    if fp.isEmpty { fp = info.fingerprint }
                }
            }

            let entry = KeychainEntry(
                id: entryId,
                name: cleanName,
                username: cleanUser,
                authKind: authKind,
                publicKey: normPub,
                fingerprint: fp,
                hasPassphrase: !passphrase.isEmpty,
                createdAt: createdAt
            )
            let pwToSave = authKind == .publicKey ? nil : password
            let privToSave = authKind == .publicKey ? normPriv : nil
            let passToSave = (authKind == .publicKey && !passphrase.isEmpty) ? passphrase : nil

            let saved: Bool
            if existingEntry == nil {
                saved = store.addKeychainEntry(entry, password: pwToSave, privateKey: privToSave, passphrase: passToSave)
            } else {
                saved = store.updateKeychainEntry(entry, password: pwToSave, privateKey: privToSave, passphrase: passToSave)
            }
            guard saved else {
                errorMessage = "Could not save credentials to Keychain (app may be locked)."
                isSaving = false
                return
            }
            onSaved?(entry)
            dismiss()
        }
    }
}


// MARK: - Encrypted Backup Sheets (Export / Recovery Key Import / Cross-Device Unlock)

private struct PendingRestoreUnlock: Identifiable {
    let id = UUID()
    let url: URL
    let mode: BackupEncryptionMode
    let expectedKeyIdHex: String?
}

private struct EncryptedBackupExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme

    let onComplete: (String) -> Void

    @State private var usePassphrase = true
    @State private var passphrase = ""
    @State private var confirmPassphrase = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export Encrypted Backup")
                .font(.title3.bold())

            Text("Backups are encrypted as an opaque AES-256-GCM binary archive (.sshcbak) with zero readable structure on disk.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("Protection", selection: $usePassphrase) {
                Text("Passphrase (portable to any Mac)").tag(true)
                Text("Device Recovery Key (automatic on this Mac)").tag(false)
            }
            .pickerStyle(.radioGroup)

            if usePassphrase {
                VStack(alignment: .leading, spacing: 8) {
                    SecureField("Passphrase (min 8 characters)", text: $passphrase)
                        .textFieldStyle(.roundedBorder)
                    SecureField("Confirm Passphrase", text: $confirmPassphrase)
                        .textFieldStyle(.roundedBorder)
                }
            } else {
                Text("Uses this Mac's Keychain Recovery Key. To restore on another Mac, copy your Recovery Key from Settings → Backup.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Export…") { performExport() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accent)
            }
        }
        .padding(18)
        .frame(width: 460)
        .background(AppPalette.canvas(scheme))
    }

    private func performExport() {
        errorMessage = nil
        if usePassphrase {
            guard passphrase.count >= 8 else {
                errorMessage = "Passphrase must be at least 8 characters."
                return
            }
            guard passphrase == confirmPassphrase else {
                errorMessage = "Passphrases do not match."
                return
            }
        }

        let panel = NSSavePanel()
        if let bakType = UTType(filenameExtension: "sshcbak") {
            panel.allowedContentTypes = [bakType]
        }
        panel.nameFieldStringValue = "SSHClient-Backup.sshcbak"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try store.exportBackup(to: url, passphrase: usePassphrase ? passphrase : nil)
                onComplete("Encrypted backup exported to \(url.lastPathComponent).")
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct RecoveryKeyImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let onImported: (String) -> Void

    @State private var keyInput = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import Device Recovery Key")
                .font(.title3.bold())

            Text("Paste the 64-character Recovery Key from another Mac to replace this device's active Backup Recovery Key in Keychain.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("XXXXXXXX-XXXXXXXX-…", text: $keyInput)
                .font(.system(.callout, design: .monospaced))
                .textFieldStyle(.roundedBorder)

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save to Keychain") {
                    errorMessage = nil
                    do {
                        _ = try BackupCryptoService.importRecoveryKey(keyInput)
                        onImported("Imported Backup Recovery Key into Keychain.")
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppPalette.accent)
                .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 480)
        .background(AppPalette.canvas(scheme))
    }
}

private struct BackupUnlockRestoreSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme

    let request: PendingRestoreUnlock
    let onRestored: (String) -> Void

    @State private var secretInput = ""
    @State private var saveKeyToKeychain = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.mode == .passphrase ? "Enter Backup Passphrase" : "Enter Backup Recovery Key")
                .font(.title3.bold())

            if request.mode == .passphrase {
                Text("Enter the passphrase used when exporting \(request.url.lastPathComponent).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                SecureField("Backup Passphrase", text: $secretInput)
                    .textFieldStyle(.roundedBorder)
            } else {
                Text("This backup (\(request.url.lastPathComponent)) was encrypted on another device (Key ID: \(request.expectedKeyIdHex ?? "unknown")). Enter its Recovery Key to decrypt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("XXXXXXXX-XXXXXXXX-…", text: $secretInput)
                    .font(.system(.callout, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                Toggle("Save this Recovery Key as this Mac's active key", isOn: $saveKeyToKeychain)
                    .font(.caption)
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Decrypt & Restore") {
                    errorMessage = nil
                    do {
                        try store.importBackup(from: request.url, secret: secretInput)
                        if request.mode == .recoveryKey && saveKeyToKeychain {
                            _ = try? BackupCryptoService.importRecoveryKey(secretInput)
                        }
                        onRestored("Decrypted and restored \(request.url.lastPathComponent).")
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppPalette.accent)
                .disabled(secretInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 480)
        .background(AppPalette.canvas(scheme))
    }
}

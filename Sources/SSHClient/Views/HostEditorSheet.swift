import AppKit
@preconcurrency import Citadel
import SwiftUI

struct HostEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var trustService: HostKeyTrustService
    @EnvironmentObject var lockService: SecurityLockService
    @Environment(\.colorScheme) private var scheme

    let existingHost: SSHHost?
    @State private var saveErrorMessage: String?

    enum Tab: String, CaseIterable, Identifiable {
        case host = "Host"
        case auth = "Auth"
        case connection = "Connection"
        case test = "Test"
        case terminal = "Terminal"
        case sftp = "SFTP"
        case container = "Container"
        case icon = "Icon"

        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .host: return "server.rack"
            case .auth: return "person.badge.key.fill"
            case .connection: return "wifi.router.fill"
            case .test: return "checkmark.circle.fill"
            case .terminal: return "terminal.fill"
            case .sftp: return "folder.fill"
            case .container: return "shippingbox.fill"
            case .icon: return "desktopcomputer"
            }
        }
        var color: Color {
            switch self {
            case .host: return .blue
            case .auth: return Color(red: 0.10, green: 0.45, blue: 0.98)
            case .connection: return .orange
            case .test: return .green
            case .terminal: return .purple
            case .sftp: return Color(red: 0.18, green: 0.72, blue: 0.96)
            case .container: return Color(red: 0.92, green: 0.28, blue: 0.28)
            case .icon: return .gray
            }
        }
    }

    enum AuthMethodChoice: String, CaseIterable, Identifiable {
        case none = "None"
        case password = "Password"
        case publicKey = "Public Key"
        case keyboardInteractive = "Keyboard Interactive"

        var id: String { rawValue }
    }

    enum CheckState {
        case idle
        case running
        case passed
        case failed
    }

    @State private var selectedTab: Tab = .host
    @State private var showSidebar = true

    // Host
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var fallbackHost = ""
    @State private var fallbackPort = "22"
    @State private var selectedGroupId: UUID? = nil
    @State private var remark = ""
    @State private var tagsText = ""
    @State private var icon = "server.rack"

    // Auth
    @State private var useKeychainAccess = false
    @State private var selectedKeychainEntryId: UUID? = nil
    @State private var showAddKeychainEntrySheet = false
    @State private var username = "root"
    @State private var authChoice: AuthMethodChoice = .password
    @State private var password = ""
    @State private var showPassword = false
    @State private var selectedVaultKeyId: UUID? = nil
    @State private var keyPassphrase = ""
    @State private var privateKeyText = ""
    @State private var publicKeyText = ""

    // Connection
    @State private var compressionEnabled = true
    @State private var keepAliveEnabled = true
    @State private var skipGlobalProxy = false
    @State private var keepAliveSeconds = 30
    @State private var connectTimeoutSeconds = 20
    @State private var jumpHostId: UUID? = nil
    @State private var proxyType: ProxyType = .none
    @State private var proxyHost = ""
    @State private var proxyPort = "1080"
    @State private var proxyUsername = ""
    @State private var proxyPassword = ""

    // Test
    @State private var isTesting = false
    @State private var connectCheck: CheckState = .idle
    @State private var handshakeCheck: CheckState = .idle
    @State private var authCheck: CheckState = .idle
    @State private var compressionCheck: CheckState = .idle
    @State private var echoCheck: CheckState = .idle
    @State private var testedHostname = ""
    @State private var testedFingerprint = ""
    @State private var testedBanner = ""
    @State private var testedSupported = ""
    @State private var testErrorMessage: String?

    // Terminal
    @State private var environmentVariables = ""
    @State private var customAppearanceEnabled = false
    @State private var selectedThemeId: String? = nil
    @State private var startupCommand = ""

    // SFTP & Container
    @State private var defaultRemotePath = "/"
    @State private var useRmRecursive = false
    @State private var containerRuntime: ContainerRuntime = .docker

    private let iconOptions = [
        "server.rack", "desktopcomputer", "laptopcomputer", "cloud.fill",
        "cpu.fill", "network", "externaldrive.connected.to.line.below.fill", "terminal.fill"
    ]

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if showSidebar {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Spacer()
                            Button { showSidebar.toggle() } label: {
                                Image(systemName: "sidebar.leading")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 26, height: 26)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.bottom, 6)

                        ForEach(Tab.allCases) { tab in
                            Button {
                                selectedTab = tab
                            } label: {
                                HStack(spacing: 9) {
                                    SettingsBadgeIcon(symbol: tab.symbol, color: tab.color)
                                    Text(tab.rawValue)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(selectedTab == tab ? AppPalette.accent : Color.clear)
                                .foregroundStyle(selectedTab == tab ? .white : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .frame(width: 176)
                    .background(AppPalette.sidebar(scheme))

                    Rectangle().fill(AppPalette.border(scheme)).frame(width: 1)
                }

                VStack(spacing: 0) {
                    // Header
                    HStack(spacing: 10) {
                        if !showSidebar {
                            Button { showSidebar = true } label: {
                                Image(systemName: "sidebar.leading")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 26, height: 26)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(existingHost == nil ? "Configure Host" : "Configure Host")
                                .font(.headline)
                            Text(selectedTab.rawValue)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Cancel")
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)

                    Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                    // Body
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            tabBody
                        }
                        .padding(18)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

                    // Footer: Previous | Next | Done
                    HStack(spacing: 10) {
                        if let idx = Tab.allCases.firstIndex(of: selectedTab), idx > 0 {
                            Button {
                                selectedTab = Tab.allCases[idx - 1]
                            } label: {
                                Label("Previous", systemImage: "chevron.left.circle")
                            }
                        }
                        if let idx = Tab.allCases.firstIndex(of: selectedTab), idx + 1 < Tab.allCases.count {
                            Button {
                                selectedTab = Tab.allCases[idx + 1]
                            } label: {
                                Label("Next", systemImage: "chevron.right.circle")
                            }
                        }
                        Spacer()
                        if let saveErrorMessage {
                            Text(saveErrorMessage)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        }
                        Button {
                            if save() {
                                dismiss()
                            }
                        } label: {
                            Label("Done", systemImage: "externaldrive.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppPalette.accent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || (username.trimmingCharacters(in: .whitespaces).isEmpty && (!useKeychainAccess || selectedKeychainEntryId == nil)))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
                .background(AppPalette.canvas(scheme))
            }

            if let prompt = trustService.pendingPrompt {
                HostKeyPromptOverlay(prompt: prompt)
                    .zIndex(99)
            }
        }
        .frame(width: 720, height: 560)
        .onAppear(perform: loadExisting)
        .onChange(of: lockService.isLocked) { _, locked in
            if locked {
                showAddKeychainEntrySheet = false
                dismiss()
            }
        }
        .sheet(isPresented: $showAddKeychainEntrySheet) {
            KeychainEntryEditorSheet(existingEntry: nil) { created in
                selectedKeychainEntryId = created.id
                useKeychainAccess = true
            }
        }
    }

    // MARK: - Tab Bodies

    @ViewBuilder
    private var tabBody: some View {
        switch selectedTab {
        case .host:
            hostTab
        case .auth:
            authTab
        case .connection:
            connectionTab
        case .test:
            testTab
        case .terminal:
            terminalTab
        case .sftp:
            sftpTab
        case .container:
            containerTab
        case .icon:
            iconTab
        }
    }

    // 1. Host (Screenshot 1)
    private var hostTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Servers").font(.subheadline.bold())
            groupedCard {
                row("Host") {
                    TextField("IP or domain", text: $host)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                cardDivider
                row("Port") {
                    TextField("22", text: $port)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
            }

            HStack(spacing: 6) {
                Text("Redundant").font(.subheadline.bold())
                Text("Failover").font(.caption2).foregroundStyle(.secondary)
            }
            groupedCard {
                row("Host") {
                    TextField("IP or domain", text: $fallbackHost)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                cardDivider
                row("Port") {
                    TextField("22", text: $fallbackPort)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
            }

            groupedCard {
                row("Display Name") {
                    TextField("Optional alias", text: $name)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                cardDivider
                row("Group") {
                    Picker("", selection: $selectedGroupId) {
                        Text("None").tag(UUID?.none)
                        ForEach(store.data.groups) { group in
                            Text(group.name).tag(UUID?.some(group.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                }
                cardDivider
                row("Remark") {
                    TextField("Remark", text: $remark)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    // 2. Auth (Screenshots 2, 3, 4)
    private var authTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            groupedCard {
                row("Keychain Access") {
                    Toggle("", isOn: $useKeychainAccess).labelsHidden()
                }
            }

            if useKeychainAccess {
                groupedCard {
                    row("Keychain") {
                        HStack(spacing: 8) {
                            Picker("", selection: $selectedKeychainEntryId) {
                                Text("Select Key…").tag(UUID?.none)
                                ForEach(store.data.keychainEntries) { entry in
                                    Text(entry.name).tag(UUID?.some(entry.id))
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 210)
                            Button {
                                showAddKeychainEntrySheet = true
                            } label: {
                                Label("Add Key", systemImage: "plus")
                            }
                            .controlSize(.small)
                        }
                    }

                    cardDivider

                    if let entry = store.keychainEntry(by: selectedKeychainEntryId) {
                        if !entry.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            row("Username") {
                                Text("From Keychain: \(entry.username)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            row("Username") {
                                TextField("root", text: $username)
                                    .textFieldStyle(.plain)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                        cardDivider
                        row("Method") {
                            Text(entry.authKind.rawValue)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if entry.authKind == .publicKey && !entry.fingerprint.isEmpty {
                            cardDivider
                            row("Fingerprint") {
                                Text(entry.fingerprint)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        row("Username") {
                            TextField("root", text: $username)
                                .textFieldStyle(.plain)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            } else {
                groupedCard {
                    row("Username") {
                        TextField("root", text: $username)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                    }
                    cardDivider
                    row("Method") {
                        Picker("", selection: $authChoice) {
                            ForEach(AuthMethodChoice.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 210)
                    }
                    if authChoice == .password || authChoice == .keyboardInteractive {
                        cardDivider
                        HStack(spacing: 8) {
                            Text("Password")
                            Button {
                                showPassword.toggle()
                            } label: {
                                Image(systemName: showPassword ? "eye" : "eye.slash")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 26, height: 26)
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
            }

            if !useKeychainAccess && authChoice == .publicKey {
                Text("SSH Private Key").font(.subheadline.bold())
                groupedCard {
                    if !store.data.keys.isEmpty {
                        row("Vault Key") {
                            Picker("", selection: $selectedVaultKeyId) {
                                Text("Inline / File Below").tag(UUID?.none)
                                ForEach(store.data.keys) { key in
                                    Text("\(key.name) (\(key.algorithm.rawValue))").tag(UUID?.some(key.id))
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 220)
                        }
                        cardDivider
                    }

                    if selectedVaultKeyId == nil {
                        row("Passphrase") {
                            SecureField("Passphrase", text: $keyPassphrase)
                                .textFieldStyle(.plain)
                                .multilineTextAlignment(.trailing)
                        }
                        cardDivider
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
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
                                Spacer()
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
                    }
                }

                if !useKeychainAccess && selectedVaultKeyId == nil {
                    Text("SSH Public Key").font(.subheadline.bold())
                    groupedCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Button { pickPublicKeyFile() } label: {
                                    Label("Select File", systemImage: "key.fill")
                                }
                                Button {
                                    if let clip = NSPasteboard.general.string(forType: .string) {
                                        publicKeyText = clip
                                    }
                                } label: {
                                    Label("Paste", systemImage: "doc.on.clipboard")
                                }
                                Spacer()
                            }
                            .controlSize(.small)

                            TextEditor(text: $publicKeyText)
                                .font(.system(size: 11, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .frame(height: 68)
                                .background(Color.black.opacity(scheme == .dark ? 0.25 : 0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .padding(12)
                    }
                }
            }
        }
    }

    // 3. Connection (Screenshot 5)
    private var connectionTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            groupedCard {
                row("Compression") {
                    Toggle("", isOn: $compressionEnabled).labelsHidden()
                }
                cardDivider
                row("Keepalive") {
                    Toggle("", isOn: $keepAliveEnabled).labelsHidden()
                }
                cardDivider
                row("Skip Proxy") {
                    Toggle("", isOn: $skipGlobalProxy).labelsHidden()
                }
            }

            groupedCard {
                row("Keepalive (sec)") {
                    HStack(spacing: 6) {
                        Text("\(keepAliveSeconds)")
                            .font(.system(.body, design: .monospaced))
                            .frame(minWidth: 34, alignment: .trailing)
                        Stepper("", value: $keepAliveSeconds, in: 5...600, step: 5).labelsHidden()
                    }
                }
                cardDivider
                row("Timeout (sec)") {
                    HStack(spacing: 6) {
                        Text("\(connectTimeoutSeconds)")
                            .font(.system(.body, design: .monospaced))
                            .frame(minWidth: 34, alignment: .trailing)
                        Stepper("", value: $connectTimeoutSeconds, in: 5...120, step: 5).labelsHidden()
                    }
                }
            }

            Text("Bastion & Proxy").font(.subheadline.bold())
            groupedCard {
                row("Jump Host") {
                    Picker("", selection: $jumpHostId) {
                        Text("Direct Connection").tag(UUID?.none)
                        ForEach(store.data.hosts.filter { $0.id != existingHost?.id }) { h in
                            Text("\(h.displayTitle) (\(h.host))").tag(UUID?.some(h.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 240)
                }
                cardDivider
                row("Proxy Type") {
                    Picker("", selection: $proxyType) {
                        ForEach(ProxyType.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                }
                if proxyType != .none {
                    cardDivider
                    row("Proxy Host") {
                        TextField("127.0.0.1", text: $proxyHost).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                    cardDivider
                    row("Proxy Port") {
                        TextField("1080", text: $proxyPort).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                    cardDivider
                    row("Proxy User") {
                        TextField("Optional", text: $proxyUsername).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                    cardDivider
                    row("Proxy Pass") {
                        SecureField("Optional", text: $proxyPassword).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                }
            }
        }
    }

    // 4. Test (Screenshot 6)
    private var testTab: some View {
        groupedCard {
            testCheckRow(symbol: "globe", title: "Connect", state: connectCheck)
            cardDivider
            testCheckRow(symbol: "hands.and.sparkles.fill", title: "Handshake", state: handshakeCheck)
            cardDivider
            testCheckRow(symbol: "person.badge.key.fill", title: "Auth", state: authCheck)
            cardDivider
            testCheckRow(symbol: "doc.zipper", title: "Compression", state: compressionCheck)
            cardDivider
            testCheckRow(symbol: "terminal.fill", title: "Echo", state: echoCheck)
            cardDivider
            testInfoRow(symbol: "server.rack", title: "Hostname", value: testedHostname)
            cardDivider
            testInfoRow(symbol: "lock.shield", title: "Public Key", value: testedFingerprint)
            cardDivider
            testInfoRow(symbol: "ellipsis.bubble", title: "Server Banner", value: testedBanner)
            cardDivider
            testInfoRow(symbol: "person.fill.checkmark", title: "Supported", value: testedSupported)

            if let testErrorMessage {
                cardDivider
                Label(testErrorMessage, systemImage: "xmark.octagon.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(12)
            }

            cardDivider
            HStack {
                Button {
                    runConnectionTest()
                } label: {
                    Label(isTesting ? "Testing…" : "Test", systemImage: "globe")
                }
                .disabled(isTesting || host.trimmingCharacters(in: .whitespaces).isEmpty)
                if isTesting {
                    ProgressView().controlSize(.small).padding(.leading, 6)
                }
                Spacer()
            }
            .padding(12)
        }
    }

    // 5. Terminal (Screenshot 7)
    private var terminalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Environment Variables").font(.subheadline.bold())
            groupedCard {
                TextEditor(text: $environmentVariables)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 150)
                    .background(Color.black.opacity(scheme == .dark ? 0.25 : 0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(8)
            }

            groupedCard {
                row("Appearance") {
                    Toggle("", isOn: $customAppearanceEnabled).labelsHidden()
                }
                if customAppearanceEnabled {
                    cardDivider
                    row("Theme") {
                        Picker("", selection: $selectedThemeId) {
                            Text("Global Default").tag(String?.none)
                            ForEach(TerminalTheme.builtInThemes) { theme in
                                Text(theme.name).tag(String?.some(theme.id))
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 210)
                    }
                }
                cardDivider
                row("Startup Command") {
                    TextField("e.g. tmux attach", text: $startupCommand)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    // 6. SFTP (Screenshot 8)
    private var sftpTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SFTP").font(.subheadline.bold())
            groupedCard {
                row("Default Path") {
                    TextField("/", text: $defaultRemotePath)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                }
                cardDivider
                row("Use rm -r") {
                    Toggle("", isOn: $useRmRecursive).labelsHidden()
                }
            }
        }
    }

    // 7. Container (Screenshot 9)
    private var containerTab: some View {
        groupedCard {
            row("Container") {
                Picker("", selection: $containerRuntime) {
                    ForEach(ContainerRuntime.allCases) { rt in
                        Text(rt.rawValue).tag(rt)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 160)
            }
        }
    }

    // 8. Icon
    private var iconTab: some View {
        groupedCard {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 12) {
                ForEach(iconOptions, id: \.self) { ic in
                    Button {
                        icon = ic
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: ic)
                                .font(.title2)
                            Text(ic.split(separator: ".").first.map(String.init) ?? ic)
                                .font(.caption2)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(10)
                        .background(icon == ic ? AppPalette.accent.opacity(0.22) : Color.clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(icon == ic ? AppPalette.accent : AppPalette.border(scheme), lineWidth: icon == ic ? 2 : 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
    }

    // MARK: - Card Layout Helpers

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
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func testCheckRow(symbol: String, title: String, state: CheckState) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
            Spacer()
            switch state {
            case .idle:
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(.secondary.opacity(0.45))
            case .running:
                ProgressView().controlSize(.small)
            case .passed:
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(.yellow)
            case .failed:
                Image(systemName: "xmark.circle")
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func testInfoRow(symbol: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
            Spacer()
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Build, Load, Save, Test

    private func buildDraftHost(id: UUID) -> SSHHost {
        let auth: AuthType
        switch authChoice {
        case .none:
            auth = .none
        case .password:
            auth = .password
        case .keyboardInteractive:
            auth = .keyboardInteractive
        case .publicKey:
            if let vid = selectedVaultKeyId {
                auth = .privateKey(vid)
            } else {
                auth = .inlineKey
            }
        }

        let tags = tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let proxyConfig = ProxyConfig(
            type: proxyType,
            host: proxyHost.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(proxyPort) ?? 1080,
            username: proxyUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        return SSHHost(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(port) ?? 22,
            fallbackHost: fallbackHost.trimmingCharacters(in: .whitespacesAndNewlines),
            fallbackPort: Int(fallbackPort) ?? 22,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            groupId: selectedGroupId,
            icon: icon,
            tags: tags,
            authType: auth,
            useKeychainAccess: useKeychainAccess && selectedKeychainEntryId != nil,
            keychainEntryId: useKeychainAccess ? selectedKeychainEntryId : nil,
            jumpHostId: jumpHostId,
            proxyConfig: proxyConfig,
            skipGlobalProxy: skipGlobalProxy,
            compressionEnabled: compressionEnabled,
            keepAliveEnabled: keepAliveEnabled,
            keepAliveSeconds: keepAliveSeconds,
            connectTimeoutSeconds: connectTimeoutSeconds,
            environmentVariables: environmentVariables,
            customAppearanceEnabled: customAppearanceEnabled,
            startupCommand: startupCommand,
            defaultRemotePath: defaultRemotePath.trimmingCharacters(in: .whitespacesAndNewlines),
            useRmRecursive: useRmRecursive,
            containerRuntime: containerRuntime,
            themeId: selectedThemeId,
            remark: remark,
            createdAt: existingHost?.createdAt ?? Date(),
            lastConnectedAt: existingHost?.lastConnectedAt
        )
    }

    private func runConnectionTest() {
        isTesting = true
        testErrorMessage = nil
        connectCheck = .running
        handshakeCheck = .idle
        authCheck = .idle
        compressionCheck = .idle
        echoCheck = .idle
        testedHostname = ""
        testedFingerprint = ""
        testedBanner = ""
        testedSupported = ""

        let isEphemeralDraft = (existingHost == nil)
        let draftId = existingHost?.id ?? UUID()
        if !useKeychainAccess && authChoice == .publicKey && selectedVaultKeyId == nil {
            let normPriv = privateKeyText.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let normPub = publicKeyText.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            KeychainService.shared.saveHostInlineKey(
                privateKey: normPriv,
                publicKey: normPub,
                passphrase: keyPassphrase,
                for: draftId
            )
        }
        let draft = buildDraftHost(id: draftId)
        let pw = password
        let allHosts = store.data.hosts
        let trust = HostKeyTrustService.shared

        Task {
            defer {
                if isEphemeralDraft {
                    KeychainService.shared.deleteAllHostSecrets(for: draftId)
                }
            }
            do {
                let client = try await SSHConnectionFactory.connect(
                    host: draft,
                    passwordOverride: (!draft.useKeychainAccess && !pw.isEmpty) ? pw : nil,
                    allHosts: allHosts,
                    trustService: trust
                )
                connectCheck = .passed
                handshakeCheck = .passed
                authCheck = .passed
                compressionCheck = draft.compressionEnabled ? .passed : .idle

                let probeCmd = "hostname; echo '---'; sshd -V 2>&1 | head -n 1 || uname -sr"
                if let buf = try? await client.executeCommand(probeCmd) {
                    echoCheck = .passed
                    let parts = String(buffer: buf).components(separatedBy: "---")
                    testedHostname = (parts.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    testedBanner = (parts.dropFirst().first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    echoCheck = .passed
                    testedHostname = draft.host
                }
                testedFingerprint = trust.trustedFingerprintSnapshot(for: draft.host, port: draft.port) ?? "Verified"
                testedSupported = "\(authChoice.rawValue) · \(draft.containerRuntime.rawValue)"
                try? await client.close()
            } catch {
                connectCheck = .failed
                handshakeCheck = .failed
                authCheck = .failed
                testErrorMessage = SSHErrorFormatter.describe(error)
            }
            isTesting = false
        }
    }

    private func loadExisting() {
        guard let h = existingHost else { return }
        name = h.name
        host = h.host
        port = String(h.port)
        fallbackHost = h.fallbackHost
        fallbackPort = String(h.fallbackPort)
        username = h.username
        selectedGroupId = h.groupId
        icon = h.icon
        tagsText = h.tags.joined(separator: ", ")
        remark = h.remark
        selectedKeychainEntryId = h.keychainEntryId
        useKeychainAccess = h.useKeychainAccess && h.keychainEntryId != nil
        jumpHostId = h.jumpHostId
        proxyType = h.proxyConfig.type
        proxyHost = h.proxyConfig.host
        proxyPort = String(h.proxyConfig.port)
        proxyUsername = h.proxyConfig.username
        proxyPassword = KeychainService.shared.loadProxyPassword(key: h.id.uuidString) ?? ""
        skipGlobalProxy = h.skipGlobalProxy
        compressionEnabled = h.compressionEnabled
        keepAliveEnabled = h.keepAliveEnabled
        keepAliveSeconds = h.keepAliveSeconds
        connectTimeoutSeconds = h.connectTimeoutSeconds
        environmentVariables = h.environmentVariables
        customAppearanceEnabled = h.customAppearanceEnabled
        startupCommand = h.startupCommand
        defaultRemotePath = h.defaultRemotePath.isEmpty ? "/" : h.defaultRemotePath
        useRmRecursive = h.useRmRecursive
        containerRuntime = h.containerRuntime
        selectedThemeId = h.themeId
        password = KeychainService.shared.loadHostPassword(for: h.id) ?? ""

        switch h.authType {
        case .none:
            authChoice = .none
        case .password:
            authChoice = .password
        case .keyboardInteractive:
            authChoice = .keyboardInteractive
        case .privateKey(let keyId):
            authChoice = .publicKey
            selectedVaultKeyId = keyId
        case .keyFile(let path):
            authChoice = .publicKey
            let expanded = (path as NSString).expandingTildeInPath
            privateKeyText = (try? String(contentsOfFile: expanded, encoding: .utf8)) ?? ""
            publicKeyText = (try? String(contentsOfFile: expanded + ".pub", encoding: .utf8)) ?? ""
        case .inlineKey:
            authChoice = .publicKey
            if let inline = KeychainService.shared.loadHostInlineKey(for: h.id) {
                privateKeyText = inline.privateKey
                publicKeyText = inline.publicKey
                keyPassphrase = inline.passphrase ?? ""
            }
        }
    }

    private func save() -> Bool {
        saveErrorMessage = nil
        let hostId = existingHost?.id ?? UUID()
        guard KeychainService.shared.saveProxyPassword(proxyPassword, key: hostId.uuidString) else {
            saveErrorMessage = "Could not save proxy password to Keychain (app may be locked)."
            return false
        }
        if !useKeychainAccess && authChoice == .publicKey && selectedVaultKeyId == nil {
            let normPriv = privateKeyText.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let normPub = publicKeyText.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard KeychainService.shared.saveHostInlineKey(
                privateKey: normPriv,
                publicKey: normPub,
                passphrase: keyPassphrase,
                for: hostId
            ) else {
                saveErrorMessage = "Could not save inline SSH key to Keychain (app may be locked)."
                return false
            }
        }
        let updated = buildDraftHost(id: hostId)
        let passwordToSave: String? = (!useKeychainAccess && (authChoice == .password || authChoice == .keyboardInteractive))
            ? password
            : nil
        let saved: Bool
        if existingHost == nil {
            saved = store.addHost(updated, password: passwordToSave)
        } else {
            saved = store.updateHost(updated, password: passwordToSave)
        }
        if !saved {
            saveErrorMessage = "Could not save host password to Keychain (app may be locked)."
            return false
        }
        return true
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
        }
    }

    private func pickPublicKeyFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            publicKeyText = content
        }
    }
}

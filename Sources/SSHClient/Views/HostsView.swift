import SwiftUI

struct HostsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @EnvironmentObject var lockService: SecurityLockService
    @Environment(\.colorScheme) private var scheme

    @Binding var showQuickConnect: Bool

    @State private var searchText: String = ""
    @State private var editingHost: SSHHost? = nil
    @State private var isPresentingNewHost = false
    @State private var showNewGroupAlert = false
    @State private var newGroupName = ""
    @State private var importResultMessage: String?

    private var filteredHosts: [SSHHost] {
        store.data.hosts
            .filter { host in
                if let gid = workspace.selectedGroupFilter, host.groupId != gid { return false }
                if !searchText.isEmpty {
                    let q = searchText
                    return host.displayTitle.localizedCaseInsensitiveContains(q)
                        || host.host.localizedCaseInsensitiveContains(q)
                        || host.username.localizedCaseInsensitiveContains(q)
                        || host.tags.contains(where: { $0.localizedCaseInsensitiveContains(q) })
                }
                return true
            }
            .sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Inline Quick-Connect Bar + Actions
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    QuickConnectToolbarView()

                    Spacer(minLength: 8)

                    Picker("View Style", selection: $store.data.settings.hostViewStyle) {
                        Image(systemName: "square.grid.2x2").tag(HostViewStyle.card)
                        Image(systemName: "list.bullet").tag(HostViewStyle.list)
                        Image(systemName: "tablecells").tag(HostViewStyle.table)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 108)
                    .help("Host Layout Style")

                    Button {
                        let count = store.importSSHConfig()
                        importResultMessage = count > 0
                            ? "Imported \(count) host(s) from ~/.ssh/config."
                            : "No new hosts found in ~/.ssh/config."
                    } label: {
                        Label("Import", systemImage: "square.and.arrow.down")
                    }
                    .help("Import from ~/.ssh/config")

                    Button {
                        isPresentingNewHost = true
                    } label: {
                        Label("Add Host", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.accent)
                }

                // Search + Group Filter Pills
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        TextField("Filter hosts, IPs, users, tags…", text: $searchText)
                            .textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AppPalette.card(scheme))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppPalette.border(scheme), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: 270)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            GroupPill(
                                title: "All (\(store.data.hosts.count))",
                                icon: "tray.full",
                                selected: workspace.selectedGroupFilter == nil
                            ) {
                                workspace.selectedGroupFilter = nil
                            }
                            ForEach(store.data.groups) { group in
                                let count = store.data.hosts.filter { $0.groupId == group.id }.count
                                GroupPill(
                                    title: "\(group.name) (\(count))",
                                    icon: group.icon,
                                    selected: workspace.selectedGroupFilter == group.id
                                ) {
                                    workspace.selectedGroupFilter = group.id
                                }
                            }
                            Button {
                                newGroupName = ""
                                showNewGroupAlert = true
                            } label: {
                                Image(systemName: "folder.badge.plus")
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(AppPalette.card(scheme))
                                    .clipShape(Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("New Group")
                        }
                    }
                }
            }
            .padding(14)

            Rectangle()
                .fill(AppPalette.border(scheme))
                .frame(height: 1)

            if filteredHosts.isEmpty {
                ContentUnavailableView {
                    Label("No Hosts Configured", systemImage: "server.rack")
                } description: {
                    Text("Use the Quick Connect bar above, add a server, or import ~/.ssh/config.")
                } actions: {
                    Button("Add Host") { isPresentingNewHost = true }
                        .buttonStyle(.borderedProminent)
                    Button("Import ~/.ssh/config") {
                        let count = store.importSSHConfig()
                        importResultMessage = "Imported \(count) host(s)."
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch store.data.settings.hostViewStyle {
                case .card:
                    cardGrid
                case .list:
                    listLayout
                case .table:
                    tableLayout
                }
            }
        }
        .sheet(isPresented: $isPresentingNewHost) {
            HostEditorSheet(existingHost: nil)
        }
        .sheet(item: $editingHost) { host in
            HostEditorSheet(existingHost: host)
        }
        .onChange(of: lockService.isLocked) { _, locked in
            if locked {
                isPresentingNewHost = false
                editingHost = nil
                showNewGroupAlert = false
            }
        }
        .alert("New Host Group", isPresented: $showNewGroupAlert) {
            TextField("Group Name", text: $newGroupName)
            Button("Create") {
                let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    store.addGroup(HostGroup(name: trimmed))
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("SSH Config Import", isPresented: Binding(
            get: { importResultMessage != nil },
            set: { if !$0 { importResultMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importResultMessage ?? "")
        }
    }

    private var cardGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 275, maximum: 370), spacing: 14)], spacing: 14) {
                ForEach(filteredHosts) { host in
                    let group = store.data.groups.first(where: { $0.id == host.groupId })
                    HostCard(
                        host: host,
                        group: group,
                        onConnect: { workspace.openTerminal(for: host) },
                        onSFTP: { workspace.openSFTP(for: host) },
                        onMonitor: { workspace.openMonitor(for: host) },
                        onDocker: { workspace.openDocker(for: host) },
                        onEdit: { editingHost = host },
                        onDuplicate: { duplicateHost(host) },
                        onDelete: { deleteHost(host) }
                    )
                }
            }
            .padding(16)
        }
    }

    private var listLayout: some View {
        List {
            ForEach(filteredHosts) { host in
                let ipInfo = IPClassifier.classify(host.host)
                HStack(spacing: 12) {
                    Image(systemName: host.icon)
                        .font(.title3)
                        .foregroundStyle(AppPalette.accent)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(host.displayTitle).font(.headline)
                            Text(ipInfo.badge)
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.14))
                                .clipShape(Capsule())
                            if host.proxyConfig.isConfigured {
                                Text(host.proxyConfig.type.rawValue)
                                    .font(.caption2)
                                    .foregroundStyle(.cyan)
                            }
                        }
                        Text("\(host.username)@\(host.host):\(host.port)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let last = host.lastConnectedAt {
                        Text(last.formatted(.relative(presentation: .named)))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    HStack(spacing: 6) {
                        Button("Terminal") { workspace.openTerminal(for: host) }
                            .buttonStyle(.borderedProminent)
                        Button { workspace.openSFTP(for: host) } label: { Image(systemName: "folder") }
                        Button { workspace.openMonitor(for: host) } label: { Image(systemName: "waveform.path.ecg") }
                        Button { editingHost = host } label: { Image(systemName: "pencil") }
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { workspace.openTerminal(for: host) }
                .contextMenu { hostMenu(host) }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var tableLayout: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Name").frame(width: 170, alignment: .leading)
                Text("Address").frame(width: 190, alignment: .leading)
                Text("User").frame(width: 90, alignment: .leading)
                Text("Network").frame(width: 95, alignment: .leading)
                Text("Group").frame(width: 100, alignment: .leading)
                Spacer()
                Text("Actions").frame(width: 150, alignment: .trailing)
            }
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(AppPalette.tabbar(scheme))
            Divider()

            List {
                ForEach(filteredHosts) { host in
                    let groupName = store.data.groups.first(where: { $0.id == host.groupId })?.name ?? "—"
                    let ipInfo = IPClassifier.classify(host.host)
                    HStack(spacing: 10) {
                        Label(host.displayTitle, systemImage: host.icon)
                            .lineLimit(1)
                            .frame(width: 170, alignment: .leading)
                        Text("\(host.host):\(host.port)")
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(1)
                            .frame(width: 190, alignment: .leading)
                        Text(host.username)
                            .font(.caption)
                            .frame(width: 90, alignment: .leading)
                        Text(ipInfo.badge)
                            .font(.caption2)
                            .frame(width: 95, alignment: .leading)
                        Text(groupName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 100, alignment: .leading)
                        Spacer()
                        HStack(spacing: 5) {
                            Button("Connect") { workspace.openTerminal(for: host) }
                                .buttonStyle(.borderedProminent)
                            Button { workspace.openSFTP(for: host) } label: { Image(systemName: "folder") }
                            Button { editingHost = host } label: { Image(systemName: "pencil") }
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .frame(width: 150, alignment: .trailing)
                    }
                    .onTapGesture(count: 2) { workspace.openTerminal(for: host) }
                    .contextMenu { hostMenu(host) }
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private func hostMenu(_ host: SSHHost) -> some View {
        Button("Connect Terminal") { workspace.openTerminal(for: host) }
        Button("Open SFTP") { workspace.openSFTP(for: host) }
        Button("Open Monitor") { workspace.openMonitor(for: host) }
        Button("Open Docker") { workspace.openDocker(for: host) }
        Divider()
        Button("Edit") { editingHost = host }
        Button("Duplicate") { duplicateHost(host) }
        Divider()
        Button("Delete", role: .destructive) { deleteHost(host) }
    }

    private func duplicateHost(_ host: SSHHost) {
        var copy = host
        copy.id = UUID()
        copy.name = host.displayTitle + " Copy"
        copy.lastConnectedAt = nil
        let pw = KeychainService.shared.loadHostPassword(for: host.id)
        store.addHost(copy, password: pw)
    }

    private func deleteHost(_ host: SSHHost) {
        store.deleteHost(host)
        SoundFeedbackService.play(.delete)
    }
}

// MARK: - Inline QuickConnect Toolbar

private struct QuickConnectToolbarView: View {
    @EnvironmentObject var workspace: WorkspaceManager
    @Environment(\.colorScheme) private var scheme

    @State private var input = ""
    @State private var password = ""
    @State private var showPasswordField = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.horizontal.fill")
                .font(.caption)
                .foregroundStyle(AppPalette.accent)

            TextField("user@host:port — press Enter to connect", text: $input)
                .textFieldStyle(.plain)
                .font(.system(.callout, design: .monospaced))
                .onSubmit { connectNow() }

            if showPasswordField {
                SecureField("Password", text: $password)
                    .textFieldStyle(.plain)
                    .frame(width: 110)
                    .onSubmit { connectNow() }
            }

            Button {
                showPasswordField.toggle()
            } label: {
                Image(systemName: showPasswordField ? "key.fill" : "key")
                    .font(.caption)
                    .foregroundStyle(showPasswordField ? AppPalette.accent : .secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Toggle inline password")

            Button("Connect") {
                connectNow()
            }
            .buttonStyle(.borderedProminent)
            .tint(AppPalette.accent)
            .controlSize(.small)
            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppPalette.card(scheme))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(AppPalette.border(scheme), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .frame(maxWidth: 460)
    }

    private func connectNow() {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var user = NSUserName()
        var rest = trimmed
        if let at = rest.firstIndex(of: "@") {
            let u = String(rest[..<at])
            if !u.isEmpty { user = u }
            rest = String(rest[rest.index(after: at)...])
        }

        var hostStr = rest
        var port = 22
        if let colon = rest.lastIndex(of: ":") {
            hostStr = String(rest[..<colon])
            if let p = Int(rest[rest.index(after: colon)...]) { port = p }
        }
        guard !hostStr.isEmpty else { return }

        let target = SSHHost(name: hostStr, host: hostStr, port: port, username: user, authType: .password)
        workspace.openTerminal(for: target, passwordOverride: password)
    }
}

private struct GroupPill: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(selected ? AppPalette.accent : AppPalette.card(scheme))
                .foregroundStyle(selected ? .white : .primary)
                .overlay(Capsule().stroke(AppPalette.border(scheme), lineWidth: selected ? 0 : 1))
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct HostCard: View {
    @Environment(\.colorScheme) private var scheme

    let host: SSHHost
    let group: HostGroup?
    let onConnect: () -> Void
    let onSFTP: () -> Void
    let onMonitor: () -> Void
    let onDocker: () -> Void
    let onEdit: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        let ipInfo = IPClassifier.classify(host.host)
        let accentColor = group.flatMap { NSColor(hex: $0.colorHex) }.map(Color.init(nsColor:)) ?? AppPalette.accent

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: host.icon)
                    .font(.title3)
                    .foregroundStyle(accentColor)
                    .frame(width: 38, height: 38)
                    .background(accentColor.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 9))

                VStack(alignment: .leading, spacing: 2) {
                    Text(host.displayTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(host.username)@\(host.host):\(host.port)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    if let group {
                        Text(group.name)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(0.18))
                            .clipShape(Capsule())
                    }
                    Text(ipInfo.badge)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                if host.proxyConfig.isConfigured {
                    Label(host.proxyConfig.type.rawValue, systemImage: "network.badge.shield.half.filled")
                        .font(.caption2)
                        .foregroundStyle(.cyan)
                }
                if host.jumpHostId != nil {
                    Label("Jump", systemImage: "arrow.triangle.branch")
                        .font(.caption2)
                        .foregroundStyle(.purple)
                }
                ForEach(host.tags.prefix(3), id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Spacer()
                if let last = host.lastConnectedAt {
                    Text(last.formatted(.relative(presentation: .named)))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Rectangle()
                .fill(AppPalette.border(scheme))
                .frame(height: 1)

            HStack(spacing: 6) {
                Button(action: onConnect) {
                    Label("Terminal", systemImage: "terminal")
                        .font(.caption.bold())
                }
                .buttonStyle(.borderedProminent)
                .tint(AppPalette.accent)
                .controlSize(.small)

                Button(action: onSFTP) { Image(systemName: "folder") }
                    .help("SFTP File Browser")
                Button(action: onMonitor) { Image(systemName: "waveform.path.ecg") }
                    .help("Server Monitor")
                Button(action: onDocker) { Image(systemName: "shippingbox") }
                    .help("Docker Manager")

                Spacer()

                Button(action: onEdit) { Image(systemName: "pencil") }
                    .help("Edit Host")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(13)
        .background(isHovered ? AppPalette.cardHover(scheme) : AppPalette.card(scheme))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isHovered ? accentColor.opacity(0.65) : AppPalette.border(scheme), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2, perform: onConnect)
        .contextMenu {
            Button("Connect Terminal", action: onConnect)
            Button("Open SFTP", action: onSFTP)
            Button("Open Monitor", action: onMonitor)
            Button("Open Docker", action: onDocker)
            Divider()
            Button("Edit", action: onEdit)
            Button("Duplicate", action: onDuplicate)
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

import AppKit
import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @EnvironmentObject var tunnels: TunnelManager
    @EnvironmentObject var trustService: HostKeyTrustService
    @EnvironmentObject var lockService: SecurityLockService

    @Environment(\.colorScheme) private var scheme

    @State private var showAddHostSheet = false
    @State private var editingHost: SSHHost? = nil
    @State private var showToolsSheet = false
    @State private var showQuickConnect = false
    @State private var showCloseAllAlert = false
    @State private var hostSearch = ""

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // Permanent Top Titlebar + Controls (never hides on sidebar collapse or tab open)
                HStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Spacer().frame(width: 82)

                        Button {
                            store.data.settings.showHostSidebar.toggle()
                        } label: {
                            Image(systemName: "sidebar.leading")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Toggle Host Sidebar")

                        if store.data.settings.showHostSidebar {
                            Spacer(minLength: 4)
                        }

                        Menu {
                            Button("New Host…") { showAddHostSheet = true }
                            Button("Quick Connect…") { showQuickConnect = true }
                            Button("Local Shell") { workspace.openLocalDesktopSession() }
                        } label: {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 28)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.leading, store.data.settings.showHostSidebar ? 0 : 4)
                        .padding(.trailing, store.data.settings.showHostSidebar ? 10 : 6)
                    }
                    .frame(width: store.data.settings.showHostSidebar ? 266 : nil, height: 38)
                    .background(
                        (store.data.settings.showHostSidebar ? AppPalette.sidebar(scheme) : AppPalette.tabbar(scheme))
                            .opacity(store.data.settings.translucentWindow ? 0.55 : 1.0),
                        ignoresSafeAreaEdges: []
                    )

                    if store.data.settings.showHostSidebar {
                        Rectangle()
                            .fill(AppPalette.border(scheme))
                            .frame(width: 1)
                    }

                    HStack(spacing: 0) {
                        Text(workspace.railMode.rawValue)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .fixedSize()
                            .padding(.leading, store.data.settings.showHostSidebar ? 12 : 6)

                        WindowDragArea()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        HStack(spacing: 4) {
                            if workspace.railMode == .desktop {
                                Menu {
                                    ForEach(DesktopSplitLayout.allCases) { layout in
                                        Button {
                                            store.data.settings.desktopLayout = layout
                                        } label: {
                                            HStack {
                                                Text(layout.rawValue)
                                                if store.data.settings.desktopLayout == layout {
                                                    Image(systemName: "checkmark")
                                                }
                                            }
                                        }
                                    }
                                } label: {
                                    Image(systemName: "rectangle.split.1x2")
                                        .frame(width: 26, height: 26)
                                        .contentShape(Rectangle())
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .help("Desktop Split Layout")
                            }

                            Button { showQuickConnect = true } label: {
                                Image(systemName: "bolt.horizontal")
                                    .frame(width: 26, height: 26)
                                    .contentShape(Rectangle())
                            }
                            .help("Quick Connect")

                            Button { workspace.openLocalDesktopSession() } label: {
                                Image(systemName: "plus")
                                    .frame(width: 26, height: 26)
                                    .contentShape(Rectangle())
                            }
                            .help("New Local Shell (Cmd+T)")

                            Button {
                                store.data.settings.showRightInspector.toggle()
                            } label: {
                                Image(systemName: "sidebar.trailing")
                                    .foregroundStyle(store.data.settings.showRightInspector ? AppPalette.accent : .secondary)
                                    .frame(width: 26, height: 26)
                                    .contentShape(Rectangle())
                            }
                            .help("Toggle Telemetry Inspector")
                        }
                        .buttonStyle(.borderless)
                        .fixedSize()
                        .padding(.trailing, 10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppPalette.tabbar(scheme), ignoresSafeAreaEdges: [])
                }
                .frame(height: 38)
                .zIndex(10)

                HStack(spacing: 0) {
                    // Unified Left Sidebar (Icon Rail + Collapsible Host Tree)
                    if store.data.settings.showHostSidebar {
                        HStack(spacing: 0) {
                            // Far-Left 46pt Icon Rail
                            LeftIconRailView(
                                showAddHostSheet: $showAddHostSheet,
                                showToolsSheet: $showToolsSheet
                            )
                            .frame(width: 46)

                            // Collapsible Host Tree Sidebar (unified with rail, no divider cutting traffic lights)
                            HostTreeSidebarView(
                                searchText: $hostSearch,
                                showAddHostSheet: $showAddHostSheet,
                                editingHost: $editingHost,
                                showQuickConnect: $showQuickConnect
                            )
                            .frame(width: 220)
                            .clipped()
                        }
                        .frame(width: 266)
                        .background(
                            AppPalette.sidebar(scheme).opacity(store.data.settings.translucentWindow ? 0.55 : 1.0),
                            ignoresSafeAreaEdges: []
                        )

                        Rectangle()
                            .fill(AppPalette.border(scheme))
                            .frame(width: 1)
                    }

                    // Column 3: Center Workspace (Desktop / Terminal / SFTP / Docker)
                    CenterWorkspaceView(
                        showAddHostSheet: $showAddHostSheet,
                        showQuickConnect: $showQuickConnect,
                        showCloseAllAlert: $showCloseAllAlert
                    )
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()

                    // Column 4: Collapsible Right Telemetry Inspector
                    if store.data.settings.showRightInspector, let ds = workspace.activeDesktopSession {
                        Rectangle().fill(AppPalette.border(scheme)).frame(width: 1)
                        RightTelemetryInspectorView(desktopSession: ds)
                            .frame(width: 262)
                            .clipped()
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }
            .background(
                ZStack {
                    if store.data.settings.translucentWindow {
                        VisualEffectBackdrop()
                    }
                    AppPalette.canvas(scheme).opacity(store.data.settings.translucentWindow ? 0.65 : 1.0)
                }
            )
            .background(WindowChromeConfigurator(translucent: store.data.settings.translucentWindow))
            .ignoresSafeArea(.container, edges: .top)
            .opacity(lockService.isLocked ? 0 : 1)
            .allowsHitTesting(!lockService.isLocked)
            .accessibilityHidden(lockService.isLocked)

            if lockService.isLocked {
                AppLockOverlayView()
                    .transition(.opacity)
                    .zIndex(99)
            }

            if let prompt = trustService.pendingPrompt {
                HostKeyPromptOverlay(prompt: prompt)
                    .zIndex(98)
            }
        }
        .preferredColorScheme(preferredScheme)
        .onChange(of: store.data.settings) { _, newSettings in
            workspace.applySettingsToAllSessions(newSettings)
        }
        .onChange(of: lockService.isLocked) { _, locked in
            if locked {
                showAddHostSheet = false
                editingHost = nil
                showToolsSheet = false
                showQuickConnect = false
            }
        }
        .simultaneousGesture(TapGesture().onEnded { lockService.recordActivity() })
        .sheet(isPresented: $showAddHostSheet) {
            HostEditorSheet(existingHost: nil)
        }
        .sheet(item: $editingHost) { host in
            HostEditorSheet(existingHost: host)
        }
        .sheet(isPresented: $showToolsSheet) {
            ToolsHubSheet()
        }
        .sheet(isPresented: $showQuickConnect) {
            QuickConnectSheet()
        }
        .alert("Close All Sessions?", isPresented: $showCloseAllAlert) {
            Button("Close All", role: .destructive) { workspace.closeAllDesktopSessions() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All active SSH terminals, SFTP sessions, and monitors will be disconnected.")
        }
    }

    private var preferredScheme: ColorScheme? {
        switch store.data.settings.appearance {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

// MARK: - Column 1: Far-Left Icon Rail

private struct LeftIconRailView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openSettings) private var openSettings

    @Binding var showAddHostSheet: Bool
    @Binding var showToolsSheet: Bool

    var body: some View {
        VStack(spacing: 10) {
            Spacer().frame(height: 4)

            ForEach(RailMode.allCases) { mode in
                let active = workspace.railMode == mode
                Button {
                    workspace.railMode = mode
                    if mode == .docker {
                        workspace.activeDesktopSession?.startDockerIfNeeded()
                    }
                } label: {
                    Image(systemName: mode.icon)
                        .font(.system(size: 16))
                        .frame(width: 36, height: 34)
                        .background(active ? AppPalette.accent.opacity(0.20) : Color.clear)
                        .foregroundStyle(active ? AppPalette.accent : .secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(mode.rawValue)
            }

            Spacer()

            Button { showAddHostSheet = true } label: {
                Image(systemName: "externaldrive.badge.plus")
                    .font(.system(size: 15))
                    .frame(width: 36, height: 34)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New Host")

            Button { showToolsSheet = true } label: {
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 14.5))
                    .frame(width: 36, height: 34)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Tools, Keys, Tunnels & Snippets")

            Button {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15.5))
                    .frame(width: 36, height: 34)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings (Cmd+,)")
            .padding(.bottom, 10)
        }
    }
}

// MARK: - Column 2: Collapsible Host Tree Sidebar

private struct HostTreeSidebarView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @ObservedObject private var geo = CountryGeoService.shared
    @Environment(\.colorScheme) private var scheme

    @Binding var searchText: String
    @Binding var showAddHostSheet: Bool
    @Binding var editingHost: SSHHost?
    @Binding var showQuickConnect: Bool

    @State private var expandAll = false
    @State private var expandLAN = true
    @State private var expandPublic = true
    @State private var expandedGroups: Set<UUID> = []
    @State private var collapsedCountries: Set<String> = []

    private struct CountryBucket: Identifiable {
        var id: String { info.countryCode }
        let info: CountryGeoInfo
        let hosts: [SSHHost]
    }

    private var matchingHosts: [SSHHost] {
        store.data.hosts.filter { h in
            if searchText.isEmpty { return true }
            return h.displayTitle.localizedCaseInsensitiveContains(searchText)
                || h.host.localizedCaseInsensitiveContains(searchText)
                || h.remark.localizedCaseInsensitiveContains(searchText)
                || h.username.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var lanHosts: [SSHHost] {
        matchingHosts.filter { $0.groupId == nil && IPClassifier.classify($0.host).isLocal }
    }

    private var publicHosts: [SSHHost] {
        matchingHosts.filter { $0.groupId == nil && !IPClassifier.classify($0.host).isLocal }
    }

    private var countryBuckets: [CountryBucket] {
        var map: [String: (info: CountryGeoInfo, hosts: [SSHHost])] = [:]
        for host in publicHosts {
            guard let info = geo.info(for: host.host) else { continue }
            if var existing = map[info.countryCode] {
                existing.hosts.append(host)
                map[info.countryCode] = existing
            } else {
                map[info.countryCode] = (info, [host])
            }
        }
        return map.values
            .map { CountryBucket(info: $0.info, hosts: $0.hosts) }
            .sorted { lhs, rhs in
                if lhs.hosts.count != rhs.hosts.count {
                    return lhs.hosts.count > rhs.hosts.count
                }
                return lhs.info.localizedName.localizedStandardCompare(rhs.info.localizedName) == .orderedAscending
            }
    }

    private var unresolvedPublicHosts: [SSHHost] {
        publicHosts.filter { geo.info(for: $0.host) == nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Search Field
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white.opacity(scheme == .dark ? 0.06 : 0.6))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(AppPalette.border(scheme), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    // All
                    SidebarTreeGroupHeader(
                        title: "All",
                        icon: "server.rack",
                        iconColor: AppPalette.accent,
                        count: matchingHosts.count,
                        isExpanded: $expandAll
                    ) {
                        ForEach(matchingHosts) { host in
                            SidebarHostRow(host: host, editingHost: $editingHost)
                        }
                    }

                    // LAN
                    if store.data.settings.showIPGroups && !lanHosts.isEmpty {
                        SidebarTreeGroupHeader(
                            title: "LAN",
                            icon: "network",
                            iconColor: .cyan,
                            count: lanHosts.count,
                            isExpanded: $expandLAN
                        ) {
                            ForEach(lanHosts) { host in
                                SidebarHostRow(host: host, editingHost: $editingHost)
                            }
                        }
                    }

                    // User Groups
                    ForEach(store.data.groups) { group in
                        let groupHosts = matchingHosts.filter { $0.groupId == group.id }
                        let color = NSColor(hex: group.colorHex).map(Color.init(nsColor:)) ?? AppPalette.accent
                        SidebarTreeGroupHeader(
                            title: group.name,
                            icon: group.icon,
                            iconColor: color,
                            count: groupHosts.count,
                            isExpanded: Binding(
                                get: { !expandedGroups.contains(group.id) },
                                set: { isOpen in
                                    if isOpen { expandedGroups.remove(group.id) } else { expandedGroups.insert(group.id) }
                                }
                            )
                        ) {
                            ForEach(groupHosts) { host in
                                SidebarHostRow(host: host, editingHost: $editingHost)
                            }
                        }
                    }

                    // Public hosts grouped by Country with Flag icons
                    if store.data.settings.showIPGroups {
                        ForEach(countryBuckets) { bucket in
                            SidebarTreeGroupHeader(
                                title: bucket.info.localizedName,
                                icon: "globe",
                                iconColor: .green,
                                flagEmoji: bucket.info.flagEmoji,
                                count: bucket.hosts.count,
                                isExpanded: Binding(
                                    get: { !collapsedCountries.contains(bucket.info.countryCode) },
                                    set: { isOpen in
                                        if isOpen {
                                            collapsedCountries.remove(bucket.info.countryCode)
                                        } else {
                                            collapsedCountries.insert(bucket.info.countryCode)
                                        }
                                    }
                                )
                            ) {
                                ForEach(bucket.hosts) { host in
                                    SidebarHostRow(host: host, editingHost: $editingHost)
                                }
                            }
                        }

                        if !unresolvedPublicHosts.isEmpty {
                            SidebarTreeGroupHeader(
                                title: "Public",
                                icon: "globe",
                                iconColor: .green,
                                count: unresolvedPublicHosts.count,
                                isExpanded: $expandPublic
                            ) {
                                ForEach(unresolvedPublicHosts) { host in
                                    SidebarHostRow(host: host, editingHost: $editingHost)
                                }
                            }
                        }
                    } else {
                        ForEach(matchingHosts.filter { $0.groupId == nil }) { host in
                            SidebarHostRow(host: host, editingHost: $editingHost)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 12)
            }
        }
        .onAppear {
            geo.resolveIfNeeded(for: store.data.hosts)
        }
        .onChange(of: store.data.hosts.map(\.host)) { _, _ in
            geo.resolveIfNeeded(for: store.data.hosts)
        }
    }
}

private struct SidebarTreeGroupHeader<Content: View>: View {
    let title: String
    let icon: String
    let iconColor: Color
    var flagEmoji: String? = nil
    let count: Int
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    if let flagEmoji {
                        Text(flagEmoji)
                            .font(.system(size: 14))
                            .frame(width: 18, alignment: .center)
                    } else {
                        Image(systemName: icon)
                            .font(.caption)
                            .foregroundStyle(iconColor)
                            .frame(width: 18, alignment: .center)
                    }
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer()
                    Text("\(count)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    content()
                }
                .padding(.leading, 14)
            }
        }
    }
}

private struct SidebarHostRow: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @Environment(\.colorScheme) private var scheme

    let host: SSHHost
    @Binding var editingHost: SSHHost?

    @State private var isHovered = false

    private var isSelected: Bool {
        workspace.activeDesktopSession?.host?.id == host.id
    }

    private var isConnected: Bool {
        workspace.isHostConnected(host.id)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: host.icon)
                .font(.system(size: 14))
                .foregroundStyle(isConnected ? AppPalette.accent : .secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(host.displayTitle)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AppPalette.accent : .primary)
                    .lineLimit(1)
                Text(host.remark.isEmpty ? "\(host.username)@\(host.host)" : host.remark)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            isSelected
                ? AppPalette.accent.opacity(0.14)
                : (isHovered ? Color.white.opacity(scheme == .dark ? 0.05 : 0.4) : Color.clear)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            workspace.openDesktopSession(for: host)
        }
        .contextMenu {
            Button("Connect Desktop") { workspace.openDesktopSession(for: host) }
            Button("Open SFTP") { workspace.openSFTP(for: host) }
            Button("Open Docker") { workspace.openDocker(for: host) }
            Divider()
            Button("Edit Host…") { editingHost = host }
            Button("Duplicate") {
                var copy = host
                copy.id = UUID()
                copy.name = host.displayTitle + " Copy"
                copy.lastConnectedAt = nil
                let pw = KeychainService.shared.loadHostPassword(for: host.id)
                store.addHost(copy, password: pw)
            }
            Divider()
            Button("Delete", role: .destructive) {
                store.deleteHost(host)
                SoundFeedbackService.play(.delete)
            }
        }
    }
}

// MARK: - Column 3: Center Workspace

private struct CenterWorkspaceView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @Environment(\.colorScheme) private var scheme

    @Binding var showAddHostSheet: Bool
    @Binding var showQuickConnect: Bool
    @Binding var showCloseAllAlert: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Open Host Session Tab Strip
            if !workspace.desktopSessions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(workspace.desktopSessions) { ds in
                            let selected = workspace.activeDesktopSession?.id == ds.id
                            DesktopSessionTabPill(
                                desktop: ds,
                                isSelected: selected,
                                onSelect: { workspace.selectDesktopSession(ds) },
                                onClose: { workspace.closeDesktopSession(ds) },
                                onCloseOthers: { workspace.closeOtherDesktopSessions(keeping: ds) },
                                onCloseAll: { showCloseAllAlert = true }
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }
                .background(AppPalette.tabbar(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }

            Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

            // Main Workspace Content
            if let ds = workspace.activeDesktopSession {
                ActiveDesktopBody(desktop: ds)
                    .id(ds.id)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            } else {
                EmptyWorkspaceView(
                    showAddHostSheet: $showAddHostSheet,
                    showQuickConnect: $showQuickConnect
                )
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
    }
}

private struct DesktopSessionTabPill: View {
    @ObservedObject var desktop: DesktopHostSession
    @EnvironmentObject var workspace: WorkspaceManager
    @Environment(\.colorScheme) private var scheme

    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onCloseOthers: () -> Void
    let onCloseAll: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: desktop.isLocal ? "apple.terminal.fill" : (desktop.host?.icon ?? "server.rack"))
                .font(.caption2)
                .foregroundStyle(isSelected ? AppPalette.accent : .secondary)
            Text(desktop.title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? AppPalette.accent : .primary)
                .lineLimit(1)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .opacity(isHovered || isSelected ? 1 : 0.4)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(isSelected ? AppPalette.card(scheme) : (isHovered ? AppPalette.card(scheme).opacity(0.6) : Color.clear))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isSelected ? AppPalette.border(scheme) : Color.clear, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Close Tab", action: onClose)
            Button("Close Other Tabs", action: onCloseOthers)
            Divider()
            Button("Close All Tabs", role: .destructive, action: onCloseAll)
        }
    }
}

private struct ActiveDesktopBody: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @ObservedObject var desktop: DesktopHostSession

    var body: some View {
        switch workspace.railMode {
        case .desktop:
            desktopLayoutView
        case .terminal:
            terminalPaneWithActionBar
        case .sftp:
            if let sftp = desktop.sftp {
                SFTPBrowserView(controller: sftp)
            } else {
                ContentUnavailableView("No SFTP Session", systemImage: "folder", description: Text("Local shell does not have a remote SFTP connection."))
            }
        case .docker:
            if let docker = desktop.docker {
                DockerView(controller: docker)
                    .onAppear { desktop.startDockerIfNeeded() }
            } else {
                ContentUnavailableView("No Docker Host", systemImage: "shippingbox", description: Text("Connect to a remote Linux host to manage Docker."))
            }
        }
    }

    @ViewBuilder
    private var desktopLayoutView: some View {
        let settings = store.data.settings
        if desktop.sftp == nil {
            terminalPaneWithActionBar
        } else {
            switch settings.desktopLayout {
            case .topBottom:
                ResizableSplitView(axis: .vertical, initialFraction: 0.56) {
                    paneView(for: settings.primaryPaneRole, useSecondaryTerminal: false)
                } second: {
                    paneView(for: settings.secondaryPaneRole, useSecondaryTerminal: true)
                }

            case .leftRight:
                ResizableSplitView(axis: .horizontal, initialFraction: 0.52) {
                    paneView(for: settings.primaryPaneRole, useSecondaryTerminal: false)
                } second: {
                    paneView(for: settings.secondaryPaneRole, useSecondaryTerminal: true)
                }

            case .threeColumns:
                ResizableSplitView(axis: .horizontal, initialFraction: 0.34) {
                    paneView(for: settings.primaryPaneRole, useSecondaryTerminal: false)
                } second: {
                    ResizableSplitView(axis: .horizontal, initialFraction: 0.5) {
                        paneView(for: settings.secondaryPaneRole, useSecondaryTerminal: true)
                    } second: {
                        paneView(for: settings.tertiaryPaneRole, useSecondaryTerminal: true)
                    }
                }

            case .topTwoBottom:
                ResizableSplitView(axis: .vertical, initialFraction: 0.52) {
                    paneView(for: settings.primaryPaneRole, useSecondaryTerminal: false)
                } second: {
                    ResizableSplitView(axis: .horizontal, initialFraction: 0.5) {
                        paneView(for: settings.secondaryPaneRole, useSecondaryTerminal: true)
                    } second: {
                        paneView(for: settings.tertiaryPaneRole, useSecondaryTerminal: true)
                    }
                }

            case .grid2x2:
                ResizableSplitView(axis: .vertical, initialFraction: 0.5) {
                    ResizableSplitView(axis: .horizontal, initialFraction: 0.5) {
                        paneView(for: settings.primaryPaneRole, useSecondaryTerminal: false)
                    } second: {
                        paneView(for: settings.secondaryPaneRole, useSecondaryTerminal: true)
                    }
                } second: {
                    ResizableSplitView(axis: .horizontal, initialFraction: 0.5) {
                        paneView(for: settings.tertiaryPaneRole, useSecondaryTerminal: true)
                    } second: {
                        paneView(for: settings.quaternaryPaneRole, useSecondaryTerminal: true)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func paneView(for role: DesktopPaneRole, useSecondaryTerminal: Bool) -> some View {
        switch role {
        case .terminal:
            if useSecondaryTerminal, let secId = desktop.secondaryTerminalId, let secSession = workspace.sessions[secId] {
                TerminalPaneView(tabId: desktop.id, session: secSession, showPaneHeader: false)
                    .onAppear {
                        if secSession.state == .idle { secSession.start() }
                    }
            } else {
                terminalPaneWithActionBar
            }
        case .sftp:
            if let sftp = desktop.sftp {
                SFTPBrowserView(controller: sftp)
            } else {
                terminalPaneWithActionBar
            }
        }
    }

    private var terminalPaneWithActionBar: some View {
        VStack(spacing: 0) {
            TerminalTabView(tabId: desktop.id, rootNode: desktop.terminalNode)
            TerminalActionTelemetryBar(desktop: desktop)
        }
    }
}

// MARK: - Mid Strip Below Terminal (Matches Screenshot 3)

private struct TerminalActionTelemetryBar: View {
    @EnvironmentObject var workspace: WorkspaceManager
    @ObservedObject var desktop: DesktopHostSession
    @Environment(\.colorScheme) private var scheme
    @State private var showShellPopover = false

    var body: some View {
        let session = workspace.focusedSession

        HStack(spacing: 10) {
            if let monitor = desktop.monitor {
                MonitorBannerStatsView(monitor: monitor, host: desktop.host)
            } else if let session {
                LocalShellDimensionsLabel(session: session)
            } else {
                Text("Local Shell")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button {
                    FloatingHoverTooltipController.shared.hide()
                    showShellPopover.toggle()
                } label: {
                    Image(systemName: "curlybraces")
                        .foregroundStyle(showShellPopover ? AppPalette.accent : .secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .hoverDescription(
                    "Shell Commands",
                    description: "Open quick shell commands and saved command snippets.",
                    suppressed: showShellPopover
                )
                .popover(isPresented: $showShellPopover, arrowEdge: .top) {
                    ShellQuickPopoverView(isPresented: $showShellPopover)
                }

                Button {
                    workspace.splitFocusedPane(axis: .horizontal)
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .hoverDescription(
                    "Split Terminal",
                    description: "Split the focused terminal pane side by side.",
                    shortcut: "⌘D"
                )

                Button {
                    workspace.showSearchBar.toggle()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .hoverDescription(
                    "Find in Terminal",
                    description: "Search output and scrollback history in this terminal.",
                    shortcut: "⌘F"
                )

                Button {
                    workspace.broadcastEnabled.toggle()
                } label: {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .foregroundStyle(workspace.broadcastEnabled ? .orange : .secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .hoverDescription(
                    "Broadcast Input",
                    description: workspace.broadcastEnabled
                        ? "Active: keystrokes and snippets are sent to all panes in this tab. Click to turn off."
                        : "Send keystrokes and snippets simultaneously to all split panes in this tab.",
                    shortcut: "⇧⌘B"
                )

                Button {
                    session?.clearScreenAndScrollback()
                } label: {
                    Image(systemName: "eraser")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .hoverDescription(
                    "Clear Scrollback",
                    description: "Clear the terminal screen and erase scrollback history.",
                    shortcut: "⌘K"
                )

                Button {
                    session?.reconnect()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .hoverDescription(
                    "Reconnect Terminal",
                    description: "Close and re-establish the current terminal session."
                )

                Button {
                    SecurityLockService.shared.lockNow()
                } label: {
                    Image(systemName: "lock")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .hoverDescription(
                    "Lock SSH Client",
                    description: "Immediately lock the app, blank workspaces, and require authentication.",
                    shortcut: "⇧⌘L"
                )

                if let host = desktop.host {
                    let country = CountryGeoService.shared.info(for: host.host)
                    let badgeText = country.map { "\($0.flagEmoji) \($0.countryCode)" } ?? IPClassifier.classify(host.host).badge
                    let regionTitle = country.map { "\($0.flagEmoji) \($0.localizedName)" } ?? IPClassifier.classify(host.host).badge
                    Text(badgeText)
                        .font(.system(size: 10, weight: .semibold))
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppPalette.accent.opacity(0.18))
                        .foregroundStyle(AppPalette.accent)
                        .clipShape(Capsule())
                        .hoverDescription(
                            regionTitle,
                            description: "Detected network region for \(host.host)."
                        )
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(AppPalette.tabbar(scheme))
        .overlay(alignment: .top) {
            Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)
        }
    }
}

private struct ShellQuickPopoverView: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var workspace = WorkspaceManager.shared
    @Environment(\.colorScheme) private var scheme
    @Binding var isPresented: Bool

    @State private var searchText = ""
    @State private var isEditing = false
    @State private var editingId: UUID? = nil
    @State private var draftName = ""
    @State private var draftCommand = ""
    @State private var draftAutoExecute = true

    private var filteredSnippets: [CommandSnippet] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return store.data.snippets }
        return store.data.snippets.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.command.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Text("Shell")
                .font(.headline)
                .frame(maxWidth: .infinity)

            if isEditing {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Name", text: $draftName)
                        .textFieldStyle(.roundedBorder)

                    TextEditor(text: $draftCommand)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(height: 150)
                        .background(Color.black.opacity(scheme == .dark ? 0.28 : 0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 7))

                    Toggle("Auto Execute", isOn: $draftAutoExecute)
                        .font(.subheadline)

                    Spacer()

                    HStack {
                        Button("Cancel") {
                            isEditing = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        Button("Save") {
                            let cleanName = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let cleanCmd = draftCommand.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !cleanName.isEmpty, !cleanCmd.isEmpty else { return }
                            if let editingId, let idx = store.data.snippets.firstIndex(where: { $0.id == editingId }) {
                                store.data.snippets[idx].name = cleanName
                                store.data.snippets[idx].command = cleanCmd
                                store.data.snippets[idx].autoExecute = draftAutoExecute
                            } else {
                                store.data.snippets.append(
                                    CommandSnippet(name: cleanName, command: cleanCmd, category: "Shell", autoExecute: draftAutoExecute)
                                )
                            }
                            isEditing = false
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppPalette.accent)
                        .controlSize(.small)
                        .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draftCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                TextField("Search", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)

                ScrollView {
                    VStack(spacing: 6) {
                        if filteredSnippets.isEmpty {
                            Text("No shell commands")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 24)
                        } else {
                            ForEach(filteredSnippets) { snippet in
                                Button {
                                    workspace.runSnippet(snippet)
                                    isPresented = false
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "curlybraces")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                        Text(snippet.name)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(snippet.command.utf8.count), countStyle: .file))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color.black.opacity(scheme == .dark ? 0.28 : 0.06))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Run") {
                                        workspace.runSnippet(snippet)
                                        isPresented = false
                                    }
                                    Button("Edit") {
                                        editingId = snippet.id
                                        draftName = snippet.name
                                        draftCommand = snippet.command
                                        draftAutoExecute = snippet.autoExecute
                                        isEditing = true
                                    }
                                    Button("Delete", role: .destructive) {
                                        store.data.snippets.removeAll { $0.id == snippet.id }
                                    }
                                }
                            }
                        }
                    }
                }

                HStack {
                    Button {
                        isPresented = false
                    } label: {
                        Label("Close", systemImage: "xmark.circle.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button {
                        editingId = nil
                        draftName = ""
                        draftCommand = ""
                        draftAutoExecute = true
                        isEditing = true
                    } label: {
                        Label("New", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(16)
        .frame(width: 340, height: 380)
        .background(AppPalette.card(scheme))
    }
}

private struct LocalShellDimensionsLabel: View {
    @ObservedObject var session: TerminalSession

    var body: some View {
        Text("Local Shell · \(session.cols)×\(session.rows)")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
    }
}

private struct MonitorBannerStatsView: View {
    @ObservedObject var monitor: ServerMonitorController
    let host: SSHHost?

    var body: some View {
        let snap = monitor.snapshot
        HStack(spacing: 10) {
            if let host {
                Text("\(snap.sshBanner) · \(host.username)@\(host.host)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text("↑ \(shortBytes(snap.txBytesPerSec))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize()
            Text("↓ \(shortBytes(snap.rxBytesPerSec))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    private func shortBytes(_ bps: Double) -> String {
        if bps < 1024 { return "\(Int(bps)) B" }
        if bps < 1024 * 1024 { return "\(Int(bps / 1024)) KB" }
        return String(format: "%.1f MB", bps / (1024 * 1024))
    }
}

private struct EmptyWorkspaceView: View {
    @EnvironmentObject var workspace: WorkspaceManager
    @Environment(\.colorScheme) private var scheme
    @Binding var showAddHostSheet: Bool
    @Binding var showQuickConnect: Bool

    @State private var isHovering = false
    @State private var normX: CGFloat = 0
    @State private var normY: CGFloat = 0
    @State private var isPressed = false
    @State private var tapCount = 0
    @State private var lastTapTime: Date = .distantPast
    @State private var showVersionModal = false

    private let iconSize: CGFloat = 112

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                // Base dark navy-charcoal squircle
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.06, green: 0.09, blue: 0.16),
                                Color(red: 0.03, green: 0.05, blue: 0.10),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // Dynamic cursor-tracking specular sheen
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(isHovering ? 0.18 : 0.05),
                                Color.clear,
                            ],
                            center: UnitPoint(
                                x: 0.5 + Double(normX) * 0.42,
                                y: 0.5 + Double(normY) * 0.42
                            ),
                            startRadius: 4,
                            endRadius: 88
                        )
                    )

                // Floating inner emblem (parallax depth layer)
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 18, height: 34)
                        .shadow(color: .black.opacity(0.45), radius: 3, x: -normX * 2, y: 2 - normY * 2)

                    HStack(spacing: 5) {
                        Circle().fill(Color(red: 1.0, green: 0.36, blue: 0.34)).frame(width: 10, height: 10)
                        Circle().fill(Color(red: 1.0, green: 0.78, blue: 0.24)).frame(width: 10, height: 10)
                        Circle().fill(Color(red: 0.22, green: 0.84, blue: 0.42)).frame(width: 10, height: 10)
                    }
                    .padding(.top, 18)
                    .shadow(color: .black.opacity(0.4), radius: 2, x: -normX * 2.5, y: 2 - normY * 2.5)
                }
                .offset(x: normX * 7, y: normY * 7)

                // Crisp subtle rim highlight
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHovering ? 0.26 : 0.12),
                                Color.white.opacity(0.04),
                            ],
                            startPoint: UnitPoint(x: 0.5 + Double(normX) * 0.5, y: 0.5 + Double(normY) * 0.5),
                            endPoint: UnitPoint(x: 0.5 - Double(normX) * 0.5, y: 0.5 - Double(normY) * 0.5)
                        ),
                        lineWidth: 1
                    )
            }
            .frame(width: iconSize, height: iconSize)
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.55 : 0.22),
                radius: isHovering ? 22 : 14,
                x: -normX * 10,
                y: (isHovering ? 12 : 8) - normY * 8
            )
            .scaleEffect(isPressed ? 0.95 : (isHovering ? 1.04 : 1.0))
            .rotation3DEffect(.degrees(-Double(normY) * 18), axis: (x: 1, y: 0, z: 0), perspective: 0.48)
            .rotation3DEffect(.degrees(Double(normX) * 18), axis: (x: 0, y: 1, z: 0), perspective: 0.48)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: normX)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: normY)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isHovering)
            .animation(.spring(response: 0.16, dampingFraction: 0.65), value: isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    isHovering = true
                    let nx = ((location.x / iconSize) - 0.5) * 2.0
                    let ny = ((location.y / iconSize) - 0.5) * 2.0
                    normX = max(-1, min(1, nx))
                    normY = max(-1, min(1, ny))
                case .ended:
                    isHovering = false
                    normX = 0
                    normY = 0
                }
            }
            .onTapGesture {
                handleIconClick()
            }

            Text("Welcome to SSH Client")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.primary.opacity(0.92))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showVersionModal) {
            VersionInfoModalView()
        }
    }

    private func handleIconClick() {
        isPressed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
            isPressed = false
        }

        let now = Date()
        if now.timeIntervalSince(lastTapTime) > 3.5 {
            tapCount = 1
        } else {
            tapCount += 1
        }
        lastTapTime = now

        if tapCount >= 7 {
            tapCount = 0
            showVersionModal = true
        }
    }
}

private struct VersionInfoModalView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var shortVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
    }

    private var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }

    private var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.187rider.ssh-client"
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.06, green: 0.09, blue: 0.16),
                                Color(red: 0.03, green: 0.05, blue: 0.10),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 68, height: 68)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )

                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 11, height: 21)
                    HStack(spacing: 3.5) {
                        Circle().fill(Color(red: 1.0, green: 0.36, blue: 0.34)).frame(width: 6.5, height: 6.5)
                        Circle().fill(Color(red: 1.0, green: 0.78, blue: 0.24)).frame(width: 6.5, height: 6.5)
                        Circle().fill(Color(red: 0.22, green: 0.84, blue: 0.42)).frame(width: 6.5, height: 6.5)
                    }
                    .padding(.top, 11)
                }
            }

            VStack(spacing: 4) {
                Text("SSH Client")
                    .font(.title3.bold())
                Text("Version \(shortVersion) (\(buildNumber))")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(bundleIdentifier)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Button("OK") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .tint(AppPalette.accent)
            .keyboardShortcut(.defaultAction)
            .frame(minWidth: 96)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 300)
        .background(AppPalette.canvas(scheme))
    }
}

// MARK: - Quick Connect Sheet

struct QuickConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager

    @State private var target = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = "root"
    @State private var password = ""
    @State private var saveHost = false
    @State private var displayName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quick Connect")
                .font(.title3.bold())

            TextField("Paste user@host:port (optional shortcut)", text: $target)
                .textFieldStyle(.roundedBorder)
                .onChange(of: target) { _, newValue in
                    parseShortcut(newValue)
                }

            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Host:")
                    TextField("192.168.1.10 or example.com", text: $host)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Port:")
                    TextField("22", text: $port)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Username:")
                    TextField("root", text: $username)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Password:")
                    SecureField("Password (optional)", text: $password)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Toggle("Save to Hosts", isOn: $saveHost)
            if saveHost {
                TextField("Display Name", text: $displayName)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Connect") {
                    let p = Int(port) ?? 22
                    let newHost = SSHHost(
                        name: displayName.isEmpty ? host : displayName,
                        host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                        port: p,
                        username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                        authType: .password
                    )
                    if saveHost {
                        store.addHost(newHost, password: password)
                    }
                    workspace.openDesktopSession(for: newHost, passwordOverride: password)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || username.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 430)
    }

    private func parseShortcut(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var rest = trimmed
        if let at = rest.firstIndex(of: "@") {
            username = String(rest[..<at])
            rest = String(rest[rest.index(after: at)...])
        }
        if let colon = rest.lastIndex(of: ":") {
            host = String(rest[..<colon])
            let pStr = String(rest[rest.index(after: colon)...])
            if !pStr.isEmpty { port = pStr }
        } else {
            host = rest
        }
    }
}

// MARK: - Host Key Trust Overlay

struct HostKeyPromptOverlay: View {
    let prompt: PendingHostKeyPrompt

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: prompt.previousFingerprint == nil ? "shield.lefthalf.filled" : "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(prompt.previousFingerprint == nil ? Color.accentColor : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(prompt.previousFingerprint == nil ? "Verify Server Fingerprint" : "WARNING: Host Key Changed!")
                            .font(.headline)
                        Text(prompt.hostPort)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if let oldFP = prompt.previousFingerprint {
                    Text("The host key presented by \(prompt.hostPort) does not match the previously trusted key.")
                        .font(.callout)
                        .foregroundStyle(.red)
                    Text("Previous: \(oldFP)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else {
                    Text("The authenticity of host '\(prompt.hostPort)' cannot be established automatically.")
                        .font(.callout)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Key Type: \(prompt.keyType)")
                        .font(.caption.bold())
                    Text(prompt.fingerprint)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                HStack {
                    Button("Reject", role: .destructive) { prompt.resolve(.reject) }
                    Spacer()
                    Button("Trust Once") { prompt.resolve(.trustOnce) }
                    Button("Trust & Save") { prompt.resolve(.trustAndSave) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 480)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(radius: 24)
        }
    }
}

// MARK: - App Lock Overlay

struct AppLockOverlayView: View {
    @EnvironmentObject var lockService: SecurityLockService
    @EnvironmentObject var store: AppStore

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: store.data.settings.biometricsOnlyLock ? "touchid" : "lock.shield.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(AppPalette.accent)

                Text("SSH Client Locked")
                    .font(.title2.bold())

                Text(store.data.settings.biometricsOnlyLock
                     ? "Authenticate with Touch ID to unlock SSH Client."
                     : "Authenticate with Touch ID or your macOS password to unlock SSH Client.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)

                if let err = lockService.lastAuthError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Button("Unlock") { lockService.unlock() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(32)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.92))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .shadow(radius: 20)
        }
    }
}

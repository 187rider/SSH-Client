import AppKit
import SwiftTerm
import SwiftUI

struct TerminalTabView: View {
    @EnvironmentObject var workspace: WorkspaceManager
    @EnvironmentObject var store: AppStore

    let tabId: UUID
    let rootNode: SplitNode

    @State private var searchQuery = ""
    @State private var caseSensitive = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if workspace.showSearchBar {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Find in terminal scrollback…", text: $searchQuery)
                                .textFieldStyle(.plain)
                                .onSubmit {
                                    _ = workspace.focusedSession?.findNext(searchQuery, caseSensitive: caseSensitive)
                                }
                            Toggle("Aa", isOn: $caseSensitive)
                                .toggleStyle(.button)
                                .controlSize(.small)
                            Button {
                                _ = workspace.focusedSession?.findPrevious(searchQuery, caseSensitive: caseSensitive)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            Button {
                                _ = workspace.focusedSession?.findNext(searchQuery, caseSensitive: caseSensitive)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            Button {
                                workspace.focusedSession?.clearSearch()
                                workspace.showSearchBar = false
                            } label: {
                                Image(systemName: "xmark")
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                        }
                        .buttonStyle(.borderless)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.bar)
                        Divider()
                    }

                    if workspace.broadcastEnabled {
                        HStack(spacing: 6) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                            Text("Broadcast Mode Active — keystrokes are sent to all panes in this tab")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Button("Disable") { workspace.broadcastEnabled = false }
                                .buttonStyle(.borderless)
                                .font(.caption.bold())
                                .contentShape(Rectangle())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.2))
                        .foregroundStyle(.orange)
                    }

                    ZStack {
                        if store.data.settings.useMeshBackdrop {
                            MeshBackdropView(preset: store.data.settings.meshPreset)
                        }
                        SplitNodeView(
                            tabId: tabId,
                            node: rootNode,
                            showPaneHeader: rootNode.allSessionIds.count > 1
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if workspace.showSnippetsDrawer {
                    Divider()
                    SnippetsDrawerView()
                        .frame(width: 245)
                }
            }
        }
    }
}

private struct TerminalStatusBar: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @ObservedObject var session: TerminalSession

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                Text(statusLabel)
                    .font(.caption2.weight(.medium))
            }

            if let host = session.host {
                Text("\(host.username)@\(host.host):\(host.port)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)

                Text(authBadge(for: host.authType))
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.14))
                    .clipShape(Capsule())

                if host.proxyConfig.isConfigured || (!host.skipGlobalProxy && store.data.settings.globalProxy.isConfigured) {
                    Label("Proxy", systemImage: "network.badge.shield.half.filled")
                        .font(.caption2)
                        .foregroundStyle(.cyan)
                }
            } else {
                Text("Local PTY")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("\(session.cols)×\(session.rows)")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)

            Menu {
                ForEach(TerminalTheme.builtInThemes) { theme in
                    Button {
                        store.data.settings.themeId = theme.id
                        workspace.applySettingsToAllSessions(store.data.settings)
                    } label: {
                        HStack {
                            Text(theme.name)
                            if store.data.settings.themeId == theme.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label(TerminalTheme.byId(session.host?.themeId ?? store.data.settings.themeId).name, systemImage: "paintpalette")
                    .font(.caption2)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Text("\(Int(store.data.settings.fontSize))pt")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(.bar)
    }

    private var statusColor: SwiftUI.Color {
        switch session.state {
        case .connected: return .green
        case .connecting: return .yellow
        case .failed: return .red
        case .disconnected, .idle: return .gray
        }
    }

    private var statusLabel: String {
        switch session.state {
        case .connected: return "Connected"
        case .connecting: return "Connecting"
        case .failed: return "Error"
        case .disconnected: return "Disconnected"
        case .idle: return "Idle"
        }
    }

    private func authBadge(for auth: AuthType) -> String {
        switch auth {
        case .none: return "None"
        case .password: return "Password"
        case .privateKey: return "Vault Key"
        case .keyFile: return "Key File"
        case .inlineKey: return "Public Key"
        case .keyboardInteractive: return "Interactive"
        }
    }
}

private struct SplitNodeView: View {
    let tabId: UUID
    let node: SplitNode
    let showPaneHeader: Bool

    var body: some View {
        switch node {
        case .leaf(_, let sessionId):
            TerminalPaneHost(tabId: tabId, sessionId: sessionId, showPaneHeader: showPaneHeader)
        case .split(_, let axis, let first, let second):
            ResizableSplitView(axis: axis) {
                SplitNodeView(tabId: tabId, node: first, showPaneHeader: showPaneHeader)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } second: {
                SplitNodeView(tabId: tabId, node: second, showPaneHeader: showPaneHeader)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct TerminalPaneHost: View {
    @EnvironmentObject var workspace: WorkspaceManager
    let tabId: UUID
    let sessionId: UUID
    let showPaneHeader: Bool

    var body: some View {
        if let session = workspace.sessions[sessionId] {
            TerminalPaneView(tabId: tabId, session: session, showPaneHeader: showPaneHeader)
        } else {
            Text("Session unavailable")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct TerminalPaneView: View {
    @EnvironmentObject var workspace: WorkspaceManager
    let tabId: UUID
    @ObservedObject var session: TerminalSession
    let showPaneHeader: Bool

    private var isFocused: Bool {
        workspace.focusedSessionId == session.id
    }

    var body: some View {
        VStack(spacing: 0) {
            if showPaneHeader {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(session.title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Spacer()
                    Button {
                        workspace.focusedSessionId = session.id
                        workspace.splitFocusedPane(axis: .horizontal)
                    } label: {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.caption)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    Button {
                        workspace.closePane(sessionId: session.id, in: tabId)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.bold())
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(isFocused ? SwiftUI.Color.accentColor.opacity(0.14) : SwiftUI.Color.secondary.opacity(0.08))
            }

            if case .connecting = session.state {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connecting to \(session.host?.host ?? "shell")…")
                        .font(.caption)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(SwiftUI.Color.accentColor.opacity(0.15))
            } else if case .failed(let msg) = session.state {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(msg)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    if msg.contains("Local Network") {
                        Button("Local Network Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button("Reconnect") { session.reconnect() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(SwiftUI.Color.red.opacity(0.14))
            } else if case .disconnected = session.state {
                HStack {
                    Text("Session disconnected.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reconnect") { session.reconnect() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(SwiftUI.Color.secondary.opacity(0.12))
            }

            TerminalRepresentable(terminalView: session.terminalView) {
                workspace.focusedSessionId = session.id
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(
            Rectangle()
                .stroke(showPaneHeader && isFocused ? SwiftUI.Color.accentColor.opacity(0.75) : SwiftUI.Color.clear, lineWidth: 1.5)
        )
        .contextMenu {
            Button("Copy") { session.terminalView.copy(session.terminalView) }
            Button("Paste") { session.terminalView.paste(session.terminalView) }
            Divider()
            Button("Clear Scrollback") { session.clearScreenAndScrollback() }
            Button("Scroll to Top") { session.scrollToTop() }
            Button("Scroll to Bottom") { session.scrollToBottom() }
            Divider()
            Button("Split Right") {
                workspace.focusedSessionId = session.id
                workspace.splitFocusedPane(axis: .horizontal)
            }
            Button("Split Down") {
                workspace.focusedSessionId = session.id
                workspace.splitFocusedPane(axis: .vertical)
            }
            Button("Reconnect") { session.reconnect() }
        }
    }

    private var statusColor: SwiftUI.Color {
        switch session.state {
        case .connected: return .green
        case .connecting: return .yellow
        case .failed: return .red
        case .disconnected, .idle: return .gray
        }
    }
}

// MARK: - SwiftTerm NSView Wrapper

struct TerminalRepresentable: NSViewRepresentable {
    let terminalView: TerminalView
    let onFocus: () -> Void

    func makeNSView(context: Context) -> NSView {
        if terminalView.superview != nil {
            terminalView.removeFromSuperview()
        }
        let container = FocusAwareTerminalContainer(terminalView: terminalView, onFocus: onFocus)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let container = nsView as? FocusAwareTerminalContainer {
            container.onFocus = onFocus
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 400, height: 300))
    }
}

final class FocusAwareTerminalContainer: NSView {
    private let terminalView: TerminalView
    var onFocus: () -> Void

    init(terminalView: TerminalView, onFocus: @escaping () -> Void) {
        self.terminalView = terminalView
        self.onFocus = onFocus
        super.init(frame: .zero)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        terminalView.setContentHuggingPriority(.defaultLow, for: .vertical)
        terminalView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        terminalView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor),
            terminalView.topAnchor.constraint(equalTo: topAnchor),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        onFocus()
        window?.makeFirstResponder(terminalView)
        super.mouseDown(with: event)
    }

    override func layout() {
        super.layout()
        if bounds.size.width > 0, bounds.size.height > 0, terminalView.frame != bounds {
            terminalView.frame = bounds
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            needsLayout = true
            window?.makeFirstResponder(terminalView)
        }
    }
}

// MARK: - Snippets Drawer & Animated Mesh Backdrop

struct SnippetsDrawerView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @State private var filter = ""

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Snippets")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            TextField("Filter snippets…", text: $filter)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 10)

            List {
                ForEach(store.data.snippets.filter {
                    filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || $0.command.localizedCaseInsensitiveContains(filter)
                }) { snippet in
                    Button {
                        workspace.runSnippet(snippet)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(snippet.name)
                                .font(.subheadline.weight(.medium))
                            Text(snippet.command)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                }
            }
        }
        .background(.bar)
    }
}

struct MeshBackdropView: View {
    let preset: MeshPreset

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate * 0.35
            let dx = Float(0.08 * sin(t))
            let dy = Float(0.08 * cos(t * 0.8))

            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                    [0.0, 0.5], [0.5 + dx, 0.5 + dy], [1.0, 0.5],
                    [0.0, 1.0], [0.5, 1.0], [1.0, 1.0],
                ],
                colors: colors(for: preset)
            )
            .ignoresSafeArea()
        }
    }

    private func colors(for preset: MeshPreset) -> [SwiftUI.Color] {
        switch preset {
        case .aurora:
            return [
                .init(red: 0.05, green: 0.14, blue: 0.25), .init(red: 0.07, green: 0.26, blue: 0.32), .init(red: 0.11, green: 0.15, blue: 0.32),
                .init(red: 0.06, green: 0.20, blue: 0.28), .init(red: 0.14, green: 0.36, blue: 0.42), .init(red: 0.18, green: 0.12, blue: 0.34),
                .init(red: 0.04, green: 0.09, blue: 0.18), .init(red: 0.08, green: 0.18, blue: 0.28), .init(red: 0.10, green: 0.08, blue: 0.22),
            ]
        case .oceanic:
            return [
                .init(red: 0.04, green: 0.11, blue: 0.24), .init(red: 0.06, green: 0.22, blue: 0.40), .init(red: 0.05, green: 0.16, blue: 0.30),
                .init(red: 0.05, green: 0.18, blue: 0.34), .init(red: 0.09, green: 0.32, blue: 0.48), .init(red: 0.06, green: 0.24, blue: 0.38),
                .init(red: 0.03, green: 0.08, blue: 0.16), .init(red: 0.04, green: 0.14, blue: 0.26), .init(red: 0.04, green: 0.10, blue: 0.20),
            ]
        case .sunsetNeon:
            return [
                .init(red: 0.22, green: 0.08, blue: 0.22), .init(red: 0.36, green: 0.12, blue: 0.26), .init(red: 0.18, green: 0.09, blue: 0.28),
                .init(red: 0.28, green: 0.10, blue: 0.22), .init(red: 0.42, green: 0.18, blue: 0.24), .init(red: 0.20, green: 0.11, blue: 0.30),
                .init(red: 0.10, green: 0.06, blue: 0.16), .init(red: 0.18, green: 0.08, blue: 0.20), .init(red: 0.12, green: 0.06, blue: 0.18),
            ]
        case .emeraldVoid:
            return [
                .init(red: 0.04, green: 0.14, blue: 0.11), .init(red: 0.06, green: 0.24, blue: 0.18), .init(red: 0.05, green: 0.16, blue: 0.14),
                .init(red: 0.04, green: 0.18, blue: 0.14), .init(red: 0.09, green: 0.30, blue: 0.22), .init(red: 0.05, green: 0.20, blue: 0.18),
                .init(red: 0.03, green: 0.08, blue: 0.07), .init(red: 0.04, green: 0.14, blue: 0.11), .init(red: 0.03, green: 0.09, blue: 0.08),
            ]
        case .violetPulse:
            return [
                .init(red: 0.14, green: 0.08, blue: 0.26), .init(red: 0.24, green: 0.12, blue: 0.38), .init(red: 0.16, green: 0.09, blue: 0.30),
                .init(red: 0.18, green: 0.10, blue: 0.32), .init(red: 0.30, green: 0.16, blue: 0.46), .init(red: 0.20, green: 0.12, blue: 0.36),
                .init(red: 0.08, green: 0.05, blue: 0.16), .init(red: 0.12, green: 0.07, blue: 0.22), .init(red: 0.09, green: 0.05, blue: 0.18),
            ]
        case .obsidian:
            return [
                .init(red: 0.07, green: 0.08, blue: 0.10), .init(red: 0.11, green: 0.13, blue: 0.16), .init(red: 0.08, green: 0.09, blue: 0.12),
                .init(red: 0.09, green: 0.10, blue: 0.13), .init(red: 0.14, green: 0.16, blue: 0.20), .init(red: 0.09, green: 0.10, blue: 0.14),
                .init(red: 0.05, green: 0.06, blue: 0.08), .init(red: 0.07, green: 0.08, blue: 0.10), .init(red: 0.06, green: 0.07, blue: 0.09),
            ]
        }
    }
}

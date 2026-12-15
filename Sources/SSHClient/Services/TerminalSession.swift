import AppKit
@preconcurrency import Citadel
import Foundation
import NIOCore
@preconcurrency import NIOSSH
import SwiftTerm

@MainActor
final class TerminalSession: ObservableObject, Identifiable, TerminalViewDelegate, LocalProcessDelegate {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        case disconnected
        case failed(String)
    }

    let id = UUID()
    let host: SSHHost?
    let isLocal: Bool
    let passwordOverride: String?
    let initialCommand: String?

    @Published var title: String
    @Published var state: State = .idle
    @Published var currentDirectory: String?
    @Published var searchMatchCount: String = ""
    @Published var cols: Int = 100
    @Published var rows: Int = 30

    nonisolated(unsafe) let terminalView: TerminalView
    nonisolated(unsafe) private var sshClient: SSHClient?
    nonisolated(unsafe) private var stdinWriter: TTYStdinWriter?
    nonisolated(unsafe) private var localProcess: LocalProcess?
    nonisolated(unsafe) private var cachedWindowSize = winsize(ws_row: 30, ws_col: 100, ws_xpixel: 800, ws_ypixel: 600)

    private var ownsClient = true
    private var sessionTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?
    private var didRunStartupCommand = false
    private var pendingShellReady: (@MainActor () -> Void)?

    /// Called when the user types into this terminal view. Used by WorkspaceManager to support Broadcast Mode.
    var onUserInput: (([UInt8]) -> Void)?
    var onTitleChanged: ((String) -> Void)?
    var onRequestReconnect: (() -> Void)?

    init(
        host: SSHHost?,
        isLocal: Bool = false,
        passwordOverride: String? = nil,
        initialCommand: String? = nil,
        settings: TerminalSettings
    ) {
        self.host = host
        self.isLocal = isLocal
        self.passwordOverride = passwordOverride
        self.initialCommand = initialCommand
        self.title = isLocal ? "Local Shell" : (host?.displayTitle ?? "Terminal")

        let options = TerminalOptions(
            cols: 100,
            rows: 30,
            termName: Self.resolvedTermName(for: settings.terminalMethod),
            scrollback: max(500, settings.scrollbackLines)
        )
        let tv = TerminalView(frame: .zero, options: options)
        self.terminalView = tv
        tv.terminalDelegate = self
        tv.configureNativeColors()
        applySettings(settings)
    }

    deinit {
        sessionTask?.cancel()
        keepAliveTask?.cancel()
    }

    // MARK: - Appearance & Settings

    static func resolvedTermName(for method: String) -> String {
        switch method {
        case "vt100": return "vt100"
        case "xterm": return "xterm"
        case "Xterm", "xterm-256color": return "xterm-256color"
        default: return method.isEmpty ? "xterm-256color" : method
        }
    }

    static func resolveFont(named fontName: String, size: CGFloat) -> NSFont {
        let trimmed = fontName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "System Font" || trimmed == "SF Mono" {
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
        return NSFontManager.shared.font(withFamily: trimmed, traits: [], weight: 5, size: size)
            ?? NSFont(name: trimmed, size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func applySettings(_ settings: TerminalSettings) {
        let effectiveThemeId = (host?.customAppearanceEnabled == true ? host?.themeId : nil) ?? settings.themeId
        let theme = TerminalTheme.byId(effectiveThemeId)

        let alpha = CGFloat(min(1.0, max(0.35, settings.backgroundOpacity)))
        let fgHex = settings.customForegroundHex.isEmpty ? theme.foregroundHex : settings.customForegroundHex
        let bgHex = settings.customBackgroundHex.isEmpty ? theme.backgroundHex : settings.customBackgroundHex
        let cursorHex = settings.customCursorHex.isEmpty ? theme.cursorHex : settings.customCursorHex

        let fgColor = NSColor(hex: fgHex) ?? theme.foregroundColor
        let bgColor = (NSColor(hex: bgHex) ?? theme.backgroundColor).withAlphaComponent(alpha)
        let cursorColor = NSColor(hex: cursorHex) ?? theme.cursorColor

        terminalView.nativeForegroundColor = fgColor
        terminalView.nativeBackgroundColor = bgColor
        terminalView.caretColor = cursorColor
        terminalView.selectedTextBackgroundColor = theme.selectionColor
        terminalView.selectedTextForegroundColor = fgColor

        let effectiveAnsiHex = theme.ansiHex.enumerated().map { idx, baseHex in
            settings.customAnsiOverrides[idx] ?? baseHex
        }
        let palette = effectiveAnsiHex.compactMap { SwiftTerm.Color(hex: $0) }
        if palette.count == 16 {
            terminalView.installColors(palette)
        }

        let fontSize = CGFloat(max(9, min(32, settings.fontSize)))
        let resolvedFont = Self.resolveFont(named: settings.fontName, size: fontSize)
        terminalView.font = resolvedFont
        terminalView.needsLayout = true
        terminalView.needsDisplay = true
        terminalView.layoutSubtreeIfNeeded()

        let cursor: CursorStyle
        switch (settings.cursorStyle, settings.blinkCursor) {
        case (.block, true): cursor = .blinkBlock
        case (.block, false): cursor = .steadyBlock
        case (.bar, true): cursor = .blinkBar
        case (.bar, false): cursor = .steadyBar
        case (.underline, true): cursor = .blinkUnderline
        case (.underline, false): cursor = .steadyUnderline
        }
        terminalView.setCursorStyle(cursor)
        terminalView.allowMouseReporting = settings.allowMouseReporting
        terminalView.optionAsMetaKey = settings.optionAsMetaKey
        terminalView.bellStyle = settings.bellEnabled ? .sound : .none
    }

    // MARK: - Lifecycle

    func start() {
        if isLocal {
            startLocalShell()
        } else {
            startSSH()
        }
    }

    func attach(sharedClient: SSHClient, onShellReady: (@MainActor @Sendable () -> Void)? = nil) {
        guard let host else {
            state = .failed("Missing host configuration.")
            return
        }
        sessionTask?.cancel()
        keepAliveTask?.cancel()
        ownsClient = false
        sshClient = sharedClient
        state = .connected
        startKeepAliveLoop(host: host, client: sharedClient)

        let dims = readTerminalDimensions()
        let termName = Self.resolvedTermName(for: AppStore.shared.data.settings.terminalMethod)
        self.pendingShellReady = onShellReady

        sessionTask = Task.detached { [weak self] in
            guard let self else { return }
            do {
                try await self.runTTY(
                    client: sharedClient,
                    host: host,
                    cols: dims.cols,
                    rows: dims.rows,
                    termName: termName,
                    hasReadyCallback: onShellReady != nil
                )
            } catch is CancellationError {
                // ignore
            } catch {
                await MainActor.run {
                    self.fireShellReadyOnce()
                    self.state = .failed(SSHErrorFormatter.describe(error))
                    SoundFeedbackService.play(.error)
                }
            }
        }
    }

    func markConnecting() {
        state = .connecting
    }

    func markFailed(_ message: String) {
        state = .failed(message)
    }

    func reconnect() {
        if let onRequestReconnect, !isLocal {
            disconnect()
            didRunStartupCommand = false
            onRequestReconnect()
            return
        }
        disconnect()
        didRunStartupCommand = false
        start()
    }

    func disconnect() {
        sessionTask?.cancel()
        sessionTask = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil

        if let client = sshClient {
            sshClient = nil
            stdinWriter = nil
            if ownsClient {
                Task { try? await client.close() }
            }
        }
        if let proc = localProcess {
            proc.terminate()
            localProcess = nil
        }
        if case .failed = state {
            // keep error visible until reconnect
        } else {
            state = .disconnected
        }
    }

    private func startLocalShell() {
        state = .connecting
        let dims = readTerminalDimensions()
        let frame = terminalView.frame
        cachedWindowSize = winsize(
            ws_row: UInt16(max(1, dims.rows)),
            ws_col: UInt16(max(1, dims.cols)),
            ws_xpixel: UInt16(max(0, Int(frame.width))),
            ws_ypixel: UInt16(max(0, Int(frame.height)))
        )
        let proc = LocalProcess(delegate: self, dispatchQueue: .main)
        self.localProcess = proc
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let termName = Self.resolvedTermName(for: AppStore.shared.data.settings.terminalMethod)
        let env = Terminal.getEnvironmentVariables(termName: termName)
        proc.startProcess(executable: shell, args: ["-l"], environment: env, currentDirectory: home)
        state = .connected

        // Sync PTY size once initial SwiftUI/AppKit layout completes.
        DispatchQueue.main.async { [weak self] in
            self?.syncCurrentWindowSizeToPTY()
        }

        if let cmd = initialCommand, !cmd.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.sendText(cmd + "\n")
            }
        }
    }

    private func syncCurrentWindowSizeToPTY() {
        let dims = readTerminalDimensions()
        let frame = terminalView.frame
        var ws = winsize(
            ws_row: UInt16(max(1, dims.rows)),
            ws_col: UInt16(max(1, dims.cols)),
            ws_xpixel: UInt16(max(0, Int(frame.width))),
            ws_ypixel: UInt16(max(0, Int(frame.height)))
        )
        cachedWindowSize = ws
        _ = localProcess?.updateWindowSize(&ws)
    }

    private func startSSH() {
        guard let host else {
            state = .failed("Missing host configuration.")
            return
        }
        state = .connecting
        let allHosts = AppStore.shared.data.hosts
        let trustService = HostKeyTrustService.shared
        let pwOverride = passwordOverride
        let dims = readTerminalDimensions()
        let termName = Self.resolvedTermName(for: AppStore.shared.data.settings.terminalMethod)

        sessionTask = Task.detached { [weak self] in
            guard let self else { return }
            do {
                let client = try await SSHConnectionFactory.connect(
                    host: host,
                    passwordOverride: pwOverride,
                    allHosts: allHosts,
                    trustService: trustService
                )
                self.sshClient = client
                await MainActor.run {
                    self.state = .connected
                    AppStore.shared.markConnected(hostId: host.id)
                    SoundFeedbackService.play(.success)
                    self.startKeepAliveLoop(host: host, client: client)
                }
                try await self.runTTY(
                    client: client,
                    host: host,
                    cols: dims.cols,
                    rows: dims.rows,
                    termName: termName,
                    hasReadyCallback: false
                )
            } catch is CancellationError {
                // ignore cancellation
            } catch {
                self.sshClient = nil
                await MainActor.run {
                    self.state = .failed(SSHErrorFormatter.describe(error))
                    SoundFeedbackService.play(.error)
                }
            }
        }
    }

    private func startKeepAliveLoop(host: SSHHost, client: SSHClient) {
        keepAliveTask?.cancel()
        guard host.keepAliveEnabled else { return }
        let interval = host.keepAliveSeconds
        guard interval > 0 else { return }
        keepAliveTask = Task.detached { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, client.isConnected else { break }
                _ = try? await client.executeCommand(":")
            }
            _ = self
        }
    }

    private func readTerminalDimensions() -> (cols: Int, rows: Int) {
        let dims = terminalView.getTerminalDimensions()
        cols = dims.cols
        rows = dims.rows
        return dims
    }

    private func feedOutput(_ bytes: [UInt8]) {
        terminalView.feed(byteArray: ArraySlice(bytes))
    }

    private func fireShellReadyOnce() {
        let cb = pendingShellReady
        pendingShellReady = nil
        cb?()
    }

    nonisolated private func runTTY(
        client: SSHClient,
        host: SSHHost,
        cols: Int,
        rows: Int,
        termName: String,
        hasReadyCallback: Bool
    ) async throws {
        let envRequests: [SSHChannelRequestEvent.EnvironmentRequest] = host.environmentVariables
            .components(separatedBy: .newlines)
            .compactMap { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#"),
                      let eq = trimmed.firstIndex(of: "=") else { return nil }
                let name = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
                let val = String(trimmed[trimmed.index(after: eq)...])
                guard !name.isEmpty else { return nil }
                return SSHChannelRequestEvent.EnvironmentRequest(wantReply: false, name: name, value: val)
            }
        let ptyRequest = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true,
            term: termName,
            terminalCharacterWidth: max(20, cols),
            terminalRowHeight: max(5, rows),
            terminalPixelWidth: 0,
            terminalPixelHeight: 0,
            terminalModes: SSHTerminalModes([:])
        )
        try await client.withPTY(ptyRequest, environment: envRequests) { [weak self] inbound, outbound in
            guard let self else { return }
            self.stdinWriter = outbound

            // Sync live terminal dimensions in case the view resized while SSH was connecting.
            let liveSize = await MainActor.run { () -> (cols: Int, rows: Int, width: Int, height: Int) in
                let d = self.readTerminalDimensions()
                let f = self.terminalView.frame
                return (max(1, d.cols), max(1, d.rows), max(0, Int(f.width)), max(0, Int(f.height)))
            }
            if liveSize.cols != cols || liveSize.rows != rows {
                try? await outbound.changeSize(
                    cols: liveSize.cols,
                    rows: liveSize.rows,
                    pixelWidth: liveSize.width,
                    pixelHeight: liveSize.height
                )
            }

            var readyFired = false
            let fallbackReadyTask: Task<Void, Never>? = hasReadyCallback ? Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                self?.fireShellReadyOnce()
            } : nil

            await MainActor.run {
                self.runInitialCommandsIfNeeded(host: host)
            }

            for try await output in inbound {
                if Task.isCancelled { break }
                let shouldFireReady = hasReadyCallback && !readyFired
                if shouldFireReady {
                    readyFired = true
                    fallbackReadyTask?.cancel()
                }
                switch output {
                case .stdout(let buffer), .stderr(let buffer):
                    let bytes = Array(buffer.readableBytesView)
                    await MainActor.run {
                        self.feedOutput(bytes)
                        if shouldFireReady {
                            self.fireShellReadyOnce()
                        }
                    }
                }
            }

            fallbackReadyTask?.cancel()
            if hasReadyCallback && !readyFired {
                await MainActor.run {
                    self.fireShellReadyOnce()
                }
            }

            self.stdinWriter = nil
            await MainActor.run {
                self.keepAliveTask?.cancel()
                if case .connected = self.state {
                    self.state = .disconnected
                }
            }
        }
    }

    private func runInitialCommandsIfNeeded(host: SSHHost) {
        guard !didRunStartupCommand else { return }
        didRunStartupCommand = true
        let cmd = initialCommand?.isEmpty == false ? initialCommand : (host.startupCommand.isEmpty ? nil : host.startupCommand)
        if let cmd {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.sendText(cmd + "\n")
            }
        }
    }

    // MARK: - Actions

    func sendBytes(_ bytes: [UInt8]) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        if isLocal {
            localProcess?.send(data: ArraySlice(bytes))
            return
        }
        guard let writer = stdinWriter else { return }
        Task {
            try? await writer.write(ByteBuffer(bytes: bytes))
        }
    }

    func sendText(_ text: String) {
        sendBytes(Array(text.utf8))
    }

    func clearScreenAndScrollback() {
        terminalView.clearScrollback()
        sendBytes([0x0C]) // Ctrl+L
    }

    func scrollToTop() {
        terminalView.scroll(toPosition: 0.0)
    }

    func scrollToBottom() {
        terminalView.scroll(toPosition: 1.0)
    }

    func findNext(_ query: String, caseSensitive: Bool = false) -> Bool {
        guard !query.isEmpty else {
            terminalView.clearSearch()
            return false
        }
        return terminalView.findNext(query, options: SearchOptions(caseSensitive: caseSensitive))
    }

    func findPrevious(_ query: String, caseSensitive: Bool = false) -> Bool {
        guard !query.isEmpty else {
            terminalView.clearSearch()
            return false
        }
        return terminalView.findPrevious(query, options: SearchOptions(caseSensitive: caseSensitive))
    }

    func clearSearch() {
        terminalView.clearSearch()
    }

    func openSSHClientForAuxiliary() async throws -> SSHClient {
        if let sshClient, sshClient.isConnected {
            return sshClient
        }
        guard let host else { throw SSHKeyServiceError.keyNotFound("No remote host") }
        return try await SSHConnectionFactory.connect(
            host: host,
            passwordOverride: passwordOverride,
            allHosts: AppStore.shared.data.hosts,
            trustService: HostKeyTrustService.shared
        )
    }

    // MARK: - TerminalViewDelegate

    nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let onUserInput = self.onUserInput {
                onUserInput(bytes)
            } else {
                self.sendBytes(bytes)
            }
        }
    }

    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        let clampedCols = max(1, newCols)
        let clampedRows = max(1, newRows)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.cols = clampedCols
            self.rows = clampedRows
            let frame = self.terminalView.frame
            let pxW = max(0, Int(frame.width))
            let pxH = max(0, Int(frame.height))
            var ws = winsize(
                ws_row: UInt16(clampedRows),
                ws_col: UInt16(clampedCols),
                ws_xpixel: UInt16(pxW),
                ws_ypixel: UInt16(pxH)
            )
            self.cachedWindowSize = ws
            _ = self.localProcess?.updateWindowSize(&ws)

            if let writer = self.stdinWriter {
                Task {
                    try? await writer.changeSize(cols: clampedCols, rows: clampedRows, pixelWidth: pxW, pixelHeight: pxH)
                }
            }
        }
    }

    nonisolated func setTerminalTitle(source: TerminalView, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { @MainActor [weak self] in
            self?.title = trimmed
            self?.onTitleChanged?(trimmed)
        }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        Task { @MainActor [weak self] in
            self?.currentDirectory = directory
        }
    }

    nonisolated func scrolled(source: TerminalView, position: Double) {}
    nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    // MARK: - LocalProcessDelegate

    nonisolated func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        Task { @MainActor [weak self] in
            self?.state = .disconnected
        }
    }

    nonisolated func processFailedToStart(_ source: LocalProcess, error: LocalProcessError) {
        Task { @MainActor [weak self] in
            self?.state = .failed(error.localizedDescription)
        }
    }

    nonisolated func dataReceived(slice: ArraySlice<UInt8>) {
        let bytes = Array(slice)
        Task { @MainActor [weak self] in
            self?.terminalView.feed(byteArray: ArraySlice(bytes))
        }
    }

    nonisolated func getWindowSize() -> winsize {
        cachedWindowSize
    }
}

private extension TerminalView {
    func getTerminalDimensions() -> (cols: Int, rows: Int) {
        let dims = terminalDimensions
        return (dims.cols, dims.rows)
    }
}

import AppKit
import SwiftUI

// MARK: - Charcoal macOS Dark Design System (Matching SSH Term.app)

enum AppPalette {
    static func rail(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.102, green: 0.102, blue: 0.106) : Color(red: 0.910, green: 0.918, blue: 0.935)
    }

    static func sidebar(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.129, green: 0.129, blue: 0.133) : Color(red: 0.935, green: 0.942, blue: 0.958)
    }

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.118, green: 0.118, blue: 0.122) : Color(red: 0.965, green: 0.970, blue: 0.980)
    }

    static func tabbar(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.118, green: 0.118, blue: 0.122) : Color(red: 0.945, green: 0.950, blue: 0.965)
    }

    static func inspector(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.114, green: 0.114, blue: 0.118) : Color(red: 0.940, green: 0.945, blue: 0.960)
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.153, green: 0.153, blue: 0.160) : .white
    }

    static func cardHover(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.188, green: 0.188, blue: 0.196) : Color(red: 0.975, green: 0.980, blue: 0.992)
    }

    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.09)
    }

    static let accent = Color(red: 0.039, green: 0.518, blue: 1.0) // #0A84FF
}

// MARK: - Window Chrome & Titlebar Drag Helpers

struct WindowChromeConfigurator: NSViewRepresentable {
    var translucent: Bool = false

    func makeNSView(context: Context) -> NSView {
        ChromeObserverView(translucent: translucent)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let view = nsView as? ChromeObserverView {
            view.translucent = translucent
            view.applyWindowStyle()
        }
    }

    private final class ChromeObserverView: NSView {
        var translucent: Bool

        init(translucent: Bool) {
            self.translucent = translucent
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            self.translucent = false
            super.init(coder: coder)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyWindowStyle()
        }

        func applyWindowStyle() {
            guard let window else { return }
            if window.toolbar == nil {
                window.toolbar = NSToolbar(identifier: "SSHClientMainToolbar")
            }
            window.toolbarStyle = .unifiedCompact
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert([.resizable, .fullSizeContentView])
            window.minSize = NSSize(width: 360, height: 260)
            window.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            window.isMovableByWindowBackground = false
            window.isOpaque = !translucent
            window.backgroundColor = translucent ? .clear : .windowBackgroundColor
        }
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .hudWindow
        nsView.blendingMode = .behindWindow
        nsView.state = .active
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DragHandleNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragHandleNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.zoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

// MARK: - macOS Settings Colorful Rounded-Square Badge Icon

struct SettingsBadgeIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(color.gradient)
            .frame(width: 21, height: 21)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }
}

// MARK: - Circular Gauges (Single + Concentric 3-Ring Activity Gauge)

struct CircularGaugeView: View {
    let progress: Double
    let centerText: String
    let label: String
    let tint: Color

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppPalette.border(scheme), lineWidth: 5.5)
            Circle()
                .trim(from: 0, to: min(1.0, max(0.0, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.35), value: progress)

            Text(centerText)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 54, height: 54)
    }
}

struct TripleActivityRingsView: View {
    let cpu: Double     // 0...1
    let memory: Double  // 0...1
    let disk: Double    // 0...1

    var body: some View {
        ZStack {
            ring(progress: cpu, color: Color(red: 0.98, green: 0.23, blue: 0.34), size: 54, width: 5.2)
            ring(progress: memory, color: Color(red: 0.56, green: 0.93, blue: 0.18), size: 40, width: 5.2)
            ring(progress: disk, color: Color(red: 0.18, green: 0.85, blue: 0.94), size: 26, width: 5.2)
        }
        .frame(width: 56, height: 56)
    }

    private func ring(progress: Double, color: Color, size: CGFloat, width: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.18), lineWidth: width)
            Circle()
                .trim(from: 0, to: min(1.0, max(0.02, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.35), value: progress)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - CPU Core Sparkline Card (Matches Right Inspector Grid)

struct CoreSparklineCard: View {
    let title: String
    let percentText: String
    let subtitleLeft: String
    let values: [Double]
    let tint: Color

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text(percentText)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            ZStack(alignment: .bottomLeading) {
                Canvas { context, size in
                    // Subtle grid background matching SSH Term inspector
                    let cols = 12
                    let rows = 4
                    var grid = Path()
                    for c in 1..<cols {
                        let x = size.width * CGFloat(c) / CGFloat(cols)
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for r in 1..<rows {
                        let y = size.height * CGFloat(r) / CGFloat(rows)
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(grid, with: .color(tint.opacity(0.10)), lineWidth: 0.5)

                    guard values.count >= 2 else { return }
                    var stroke = Path()
                    var fill = Path()
                    for (idx, v) in values.enumerated() {
                        let x = size.width * CGFloat(idx) / CGFloat(max(1, values.count - 1))
                        let y = size.height * (1.0 - CGFloat(min(1.0, max(0.0, v))))
                        if idx == 0 {
                            stroke.move(to: CGPoint(x: x, y: y))
                            fill.move(to: CGPoint(x: x, y: size.height))
                            fill.addLine(to: CGPoint(x: x, y: y))
                        } else {
                            stroke.addLine(to: CGPoint(x: x, y: y))
                            fill.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    fill.addLine(to: CGPoint(x: size.width, y: size.height))
                    fill.closeSubpath()
                    context.fill(fill, with: .color(tint.opacity(0.22)))
                    context.stroke(stroke, with: .color(tint), lineWidth: 1.4)
                }
                .frame(height: 52)
                .background(tint.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 4))

                if !subtitleLeft.isEmpty {
                    Text(subtitleLeft)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
            }
        }
        .padding(8)
        .background(AppPalette.card(scheme))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppPalette.border(scheme), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Gradient Area Sparkline

struct AreaSparklineView: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count >= 2 else { return }
            var strokePath = Path()
            var fillPath = Path()

            for (idx, raw) in values.enumerated() {
                let x = size.width * CGFloat(idx) / CGFloat(max(1, values.count - 1))
                let clamped = min(1.0, max(0.0, raw))
                let y = size.height * (1.0 - CGFloat(clamped))
                let pt = CGPoint(x: x, y: y)
                if idx == 0 {
                    strokePath.move(to: pt)
                    fillPath.move(to: CGPoint(x: x, y: size.height))
                    fillPath.addLine(to: pt)
                } else {
                    strokePath.addLine(to: pt)
                    fillPath.addLine(to: pt)
                }
            }
            fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
            fillPath.closeSubpath()

            context.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.28), color.opacity(0.02)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            context.stroke(strokePath, with: .color(color), lineWidth: 2)
        }
        .background(color.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Custom Hairline Resizable Split View

struct ResizableSplitView<First: View, Second: View>: View {
    let axis: SplitAxis
    let initialFraction: CGFloat
    @ViewBuilder let first: () -> First
    @ViewBuilder let second: () -> Second

    @State private var fraction: CGFloat
    @State private var isHoveringDivider = false
    @State private var dragStartFraction: CGFloat?

    @Environment(\.colorScheme) private var scheme

    init(
        axis: SplitAxis,
        initialFraction: CGFloat = 0.5,
        @ViewBuilder first: @escaping () -> First,
        @ViewBuilder second: @escaping () -> Second
    ) {
        self.axis = axis
        self.initialFraction = initialFraction
        self._fraction = State(initialValue: initialFraction)
        self.first = first
        self.second = second
    }

    var body: some View {
        GeometryReader { geo in
            let total = axis == .horizontal ? geo.size.width : geo.size.height
            let dividerThickness: CGFloat = 1
            let usable = max(1, total - dividerThickness)
            let firstSize = max(90, min(usable - 90, usable * fraction))
            let secondSize = max(90, usable - firstSize)

            if axis == .horizontal {
                HStack(spacing: 0) {
                    first()
                        .frame(width: firstSize, height: geo.size.height)
                    dividerHandle(total: usable, isHorizontal: true)
                    second()
                        .frame(width: secondSize, height: geo.size.height)
                }
            } else {
                VStack(spacing: 0) {
                    first()
                        .frame(width: geo.size.width, height: firstSize)
                    dividerHandle(total: usable, isHorizontal: false)
                    second()
                        .frame(width: geo.size.width, height: secondSize)
                }
            }
        }
    }

    private func dividerHandle(total: CGFloat, isHorizontal: Bool) -> some View {
        ZStack {
            Rectangle()
                .fill(isHoveringDivider ? AppPalette.accent : AppPalette.border(scheme))
                .frame(width: isHorizontal ? (isHoveringDivider ? 2 : 1) : nil,
                       height: isHorizontal ? nil : (isHoveringDivider ? 2 : 1))
            Color.clear
                .frame(width: isHorizontal ? 7 : nil, height: isHorizontal ? nil : 7)
                .contentShape(Rectangle())
        }
        .onHover { hovering in
            isHoveringDivider = hovering
            if hovering {
                (isHorizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let base = dragStartFraction ?? fraction
                    if dragStartFraction == nil { dragStartFraction = fraction }
                    let delta = isHorizontal ? value.translation.width : value.translation.height
                    fraction = min(0.85, max(0.15, base + delta / max(1, total)))
                }
                .onEnded { _ in
                    dragStartFraction = nil
                }
        )
    }
}

// MARK: - Floating Hover Description Popup (Non-Activating)

@MainActor
final class FloatingHoverTooltipController {
    static let shared = FloatingHoverTooltipController()

    private var panel: NSPanel?
    private var activeToken: UUID?
    private var pendingToken: UUID?
    private var pendingTask: Task<Void, Never>?
    private var resignObserver: NSObjectProtocol?

    private init() {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.hide()
            }
        }
    }

    func scheduleShow(
        token: UUID,
        title: String,
        description: String,
        shortcut: String?,
        anchorView: NSView?
    ) {
        pendingTask?.cancel()
        pendingToken = token
        guard !SecurityLockService.isCurrentlyLocked else {
            hide()
            return
        }
        let alreadyVisible = panel?.isVisible == true
        let delayMs: UInt64 = alreadyVisible ? 70 : 380

        pendingTask = Task { @MainActor [weak self, weak anchorView] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self, self.pendingToken == token, let anchorView, let window = anchorView.window else { return }
            guard !SecurityLockService.isCurrentlyLocked else {
                self.hide()
                return
            }
            self.pendingToken = nil
            self.showNow(
                token: token,
                title: title,
                description: description,
                shortcut: shortcut,
                anchorView: anchorView,
                window: window,
                animateFade: !alreadyVisible
            )
        }
    }

    func hide(token: UUID? = nil) {
        if let token {
            if pendingToken == token {
                pendingTask?.cancel()
                pendingTask = nil
                pendingToken = nil
            }
            if activeToken == token {
                activeToken = nil
                panel?.orderOut(nil)
            }
        } else {
            pendingTask?.cancel()
            pendingTask = nil
            pendingToken = nil
            activeToken = nil
            panel?.orderOut(nil)
        }
    }

    private func showNow(
        token: UUID,
        title: String,
        description: String,
        shortcut: String?,
        anchorView: NSView,
        window: NSWindow,
        animateFade: Bool
    ) {
        let tipPanel: NSPanel
        if let existing = panel {
            tipPanel = existing
        } else {
            let created = NSPanel(
                contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.ignoresMouseEvents = true
            created.level = .floating
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            created.hidesOnDeactivate = true
            panel = created
            tipPanel = created
        }

        let hosting = NSHostingView(
            rootView: HoverTooltipCardView(title: title, description: description, shortcut: shortcut)
        )
        hosting.appearance = window.effectiveAppearance
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        tipPanel.contentView = hosting
        tipPanel.appearance = window.effectiveAppearance

        let rectInWindow = anchorView.convert(anchorView.bounds, to: nil)
        let anchorScreen = window.convertToScreen(rectInWindow)

        var originX = anchorScreen.midX - size.width / 2
        var originY = anchorScreen.maxY + 8

        if let vis = (window.screen ?? NSScreen.main)?.visibleFrame.insetBy(dx: 8, dy: 8) {
            originX = min(max(originX, vis.minX), vis.maxX - size.width)
            if originY + size.height > vis.maxY {
                originY = max(vis.minY, anchorScreen.minY - size.height - 8)
            }
        }

        activeToken = token
        tipPanel.setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true)

        if animateFade {
            tipPanel.alphaValue = 0
            tipPanel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                tipPanel.animator().alphaValue = 1
            }
        } else {
            tipPanel.alphaValue = 1
            tipPanel.orderFront(nil)
        }
    }
}

private struct HoverTooltipCardView: View {
    let title: String
    let description: String
    let shortcut: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let shortcut, !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.09))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
            }
            Text(description)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: 226, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.96))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private final class HoverAnchorBox: ObservableObject {
    weak var view: NSView?
}

private struct HoverAnchorProbe: NSViewRepresentable {
    let box: HoverAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = PassThroughAnchorView(frame: .zero)
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }

    private final class PassThroughAnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct HoverDescriptionModifier: ViewModifier {
    let title: String
    let description: String
    let shortcut: String?
    let suppressed: Bool

    @State private var token = UUID()
    @StateObject private var anchorBox = HoverAnchorBox()

    func body(content: Content) -> some View {
        content
            .background(HoverAnchorProbe(box: anchorBox))
            .onHover { hovering in
                if hovering && !suppressed {
                    FloatingHoverTooltipController.shared.scheduleShow(
                        token: token,
                        title: title,
                        description: description,
                        shortcut: shortcut,
                        anchorView: anchorBox.view
                    )
                } else {
                    FloatingHoverTooltipController.shared.hide(token: token)
                }
            }
            .onChange(of: suppressed) { _, isSuppressed in
                if isSuppressed {
                    FloatingHoverTooltipController.shared.hide(token: token)
                }
            }
            .simultaneousGesture(
                TapGesture().onEnded {
                    FloatingHoverTooltipController.shared.hide()
                }
            )
            .onDisappear {
                FloatingHoverTooltipController.shared.hide(token: token)
            }
            .accessibilityLabel(title)
            .accessibilityHint(description)
    }
}

extension View {
    func hoverDescription(
        _ title: String,
        description: String,
        shortcut: String? = nil,
        suppressed: Bool = false
    ) -> some View {
        modifier(
            HoverDescriptionModifier(
                title: title,
                description: description,
                shortcut: shortcut,
                suppressed: suppressed
            )
        )
    }
}

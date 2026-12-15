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

import SwiftUI

struct ServerMonitorView: View {
    @ObservedObject var controller: ServerMonitorController
    @State private var processFilter = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header Bar
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(controller.snapshot.hostname.isEmpty ? controller.host.displayTitle : controller.snapshot.hostname)
                            .font(.title3.bold())
                        Text("\(controller.snapshot.kernel) · Uptime \(formatUptime(controller.snapshot.uptimeSeconds))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Picker("Poll", selection: $controller.pollingInterval) {
                        Text("1s").tag(1.0)
                        Text("2s").tag(2.0)
                        Text("5s").tag(5.0)
                        Text("10s").tag(10.0)
                    }
                    .frame(width: 110)

                    if controller.isRunning {
                        Button("Stop") { controller.stop() }
                            .buttonStyle(.bordered)
                    } else {
                        Button("Start") { controller.start() }
                            .buttonStyle(.borderedProminent)
                    }
                }

                if let err = controller.errorMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        Text(err).font(.caption)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                // Top Metric Cards with Circular Gauges + Area Sparklines
                HStack(spacing: 12) {
                    MetricCard(
                        title: "CPU Usage",
                        value: String(format: "%.1f%%", controller.snapshot.cpuPercent),
                        subtitle: String(format: "Load: %.2f  %.2f  %.2f", controller.snapshot.load1, controller.snapshot.load5, controller.snapshot.load15),
                        color: .blue
                    ) {
                        HStack(spacing: 12) {
                            CircularGaugeView(
                                progress: controller.snapshot.cpuPercent / 100.0,
                                centerText: String(format: "%.0f%%", controller.snapshot.cpuPercent),
                                label: "CPU",
                                tint: .blue
                            )
                            AreaSparklineView(values: controller.history.map { $0.cpuPercent / 100.0 }, color: .blue)
                                .frame(height: 62)
                        }
                    }

                    let memRatio = controller.snapshot.memTotalKB > 0
                        ? Double(controller.snapshot.memUsedKB) / Double(controller.snapshot.memTotalKB)
                        : 0
                    MetricCard(
                        title: "Memory",
                        value: formatKB(controller.snapshot.memUsedKB) + " / " + formatKB(controller.snapshot.memTotalKB),
                        subtitle: "Swap: \(formatKB(controller.snapshot.swapUsedKB)) / \(formatKB(controller.snapshot.swapTotalKB))",
                        color: .purple
                    ) {
                        HStack(spacing: 12) {
                            CircularGaugeView(
                                progress: memRatio,
                                centerText: String(format: "%.0f%%", memRatio * 100.0),
                                label: "RAM",
                                tint: .purple
                            )
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: min(1, max(0, memRatio)))
                                    .tint(.purple)
                                Text("Buffers: \(formatKB(controller.snapshot.memBuffersKB)) · Cached: \(formatKB(controller.snapshot.memCachedKB))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    MetricCard(
                        title: "Network",
                        value: "↓ \(formatRate(controller.snapshot.rxBytesPerSec))",
                        subtitle: "↑ \(formatRate(controller.snapshot.txBytesPerSec))",
                        color: .green
                    ) {
                        let maxVal = max(1024.0, controller.history.map { max($0.rxBytesPerSec, $0.txBytesPerSec) }.max() ?? 1024.0)
                        AreaSparklineView(values: controller.history.map { $0.rxBytesPerSec / maxVal }, color: .green)
                            .frame(height: 68)
                    }
                }

                // Disk Usage
                GroupBox("Storage Mounts") {
                    VStack(spacing: 8) {
                        if controller.snapshot.disks.isEmpty {
                            Text(controller.isConnecting ? "Collecting metrics…" : "No mount points reported.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(controller.snapshot.disks) { disk in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(disk.mountPoint)
                                            .font(.system(.caption, design: .monospaced).bold())
                                        Text("(\(disk.filesystem))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text("\(ByteCountFormatter.string(fromByteCount: Int64(disk.usedBytes), countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: Int64(disk.totalBytes), countStyle: .file)) (\(Int(disk.usedPercent * 100))%)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    ProgressView(value: min(1, max(0, disk.usedPercent)))
                                        .tint(disk.usedPercent > 0.85 ? .red : .accentColor)
                                }
                            }
                        }
                    }
                    .padding(6)
                }

                // Processes Table
                GroupBox {
                    VStack(spacing: 8) {
                        HStack {
                            Text("Top Processes")
                                .font(.headline)
                            Spacer()
                            TextField("Filter processes…", text: $processFilter)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 220)
                        }

                        ForEach(controller.snapshot.processes.filter {
                            processFilter.isEmpty
                                || $0.command.localizedCaseInsensitiveContains(processFilter)
                                || $0.user.localizedCaseInsensitiveContains(processFilter)
                                || String($0.pid).contains(processFilter)
                        }) { proc in
                            HStack(spacing: 10) {
                                Text("\(proc.pid)")
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(width: 55, alignment: .trailing)
                                Text(proc.user)
                                    .font(.caption)
                                    .frame(width: 75, alignment: .leading)
                                Text(String(format: "%.1f%%", proc.cpuPercent))
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(width: 52, alignment: .trailing)
                                Text(String(format: "%.1f%%", proc.memPercent))
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(width: 52, alignment: .trailing)
                                Text(proc.command)
                                    .font(.system(.caption, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                Button("Kill", role: .destructive) {
                                    controller.killProcess(pid: proc.pid)
                                }
                                .controlSize(.mini)
                                .buttonStyle(.bordered)
                            }
                            .padding(.vertical, 2)
                            Divider()
                        }
                    }
                    .padding(6)
                }
            }
            .padding(16)
        }
    }

    private func formatUptime(_ seconds: Double) -> String {
        let total = Int(seconds)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h \(mins)m" }
        return "\(hours)h \(mins)m"
    }

    private func formatKB(_ kb: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(kb) * 1024, countStyle: .memory)
    }

    private func formatRate(_ bps: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bps), countStyle: .file) + "/s"
    }
}

private struct MetricCard<Content: View>: View {
    let title: String
    let value: String
    let subtitle: String
    let color: Color
    @ViewBuilder let extra: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold())
                .foregroundStyle(color)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            extra()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct SparklineCanvas: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count >= 2 else { return }
            var path = Path()
            for (idx, raw) in values.enumerated() {
                let x = size.width * CGFloat(idx) / CGFloat(max(1, values.count - 1))
                let clamped = min(1.0, max(0.0, raw))
                let y = size.height * (1.0 - CGFloat(clamped))
                if idx == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(path, with: .color(color), lineWidth: 2)
        }
        .background(color.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

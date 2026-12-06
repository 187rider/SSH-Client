import SwiftUI

struct RightTelemetryInspectorView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager
    @Environment(\.colorScheme) private var scheme

    @ObservedObject var desktopSession: DesktopHostSession

    @State private var inspectorMode: Int = 0 // 0 = Monitor, 1 = Snippets
    @State private var subTab: InspectorSubTab = .cpu
    @State private var procFilter = ""

    enum InspectorSubTab: String, CaseIterable, Identifiable {
        case cpu, memory, disk, network, processes, docker, info

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .cpu: return "cpu"
            case .memory: return "memorychip"
            case .disk: return "internaldrive"
            case .network: return "network"
            case .processes: return "list.bullet.rectangle"
            case .docker: return "shippingbox"
            case .info: return "info.circle"
            }
        }
        var label: String {
            switch self {
            case .cpu: return "CPU"
            case .memory: return "Memory"
            case .disk: return "Disk"
            case .network: return "Network"
            case .processes: return "Processes"
            case .docker: return "Docker"
            case .info: return "System Info"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Inspector Bar
            HStack(spacing: 4) {
                Button { inspectorMode = 0 } label: {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .foregroundStyle(inspectorMode == 0 ? AppPalette.accent : .secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .help("Live Telemetry")

                Button { inspectorMode = 1 } label: {
                    Image(systemName: "text.insert")
                        .foregroundStyle(inspectorMode == 1 ? AppPalette.accent : .secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .help("Snippets")

                Spacer()

                if let monitor = desktopSession.monitor {
                    Button {
                        if monitor.isRunning { monitor.stop() } else { monitor.start() }
                    } label: {
                        Image(systemName: monitor.isRunning ? "pause.circle" : "play.circle")
                            .foregroundStyle(monitor.isRunning ? .green : .secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .help(monitor.isRunning ? "Pause Polling" : "Resume Polling")
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .frame(height: 36)

            Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

            if inspectorMode == 1 {
                SnippetsDrawerView()
            } else if let monitor = desktopSession.monitor {
                TelemetryBody(
                    monitor: monitor,
                    docker: desktopSession.docker,
                    desktopSession: desktopSession,
                    subTab: $subTab,
                    procFilter: $procFilter
                )
            } else {
                ContentUnavailableView {
                    Label("Local Shell", systemImage: "apple.terminal")
                } description: {
                    Text("Connect to a Linux host to view live CPU, memory, disk, network, and Docker telemetry.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(AppPalette.inspector(scheme).opacity(store.data.settings.translucentWindow ? 0.55 : 1.0))
    }
}

private struct TelemetryBody: View {
    @ObservedObject var monitor: ServerMonitorController
    let docker: DockerController?
    let desktopSession: DesktopHostSession
    @Binding var subTab: RightTelemetryInspectorView.InspectorSubTab
    @Binding var procFilter: String

    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let snap = monitor.snapshot
        VStack(spacing: 0) {
            // Top 3 Circular Gauges Row
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 5) {
                    CircularGaugeView(
                        progress: snap.cpuPercent / 100.0,
                        centerText: String(format: "%.2f%%", snap.cpuPercent),
                        label: "CPU",
                        tint: Color(red: 0.98, green: 0.27, blue: 0.36)
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text("R \(shortBytes(snap.diskReadBytesPerSec))")
                            .foregroundStyle(Color(red: 0.95, green: 0.35, blue: 0.35))
                        Text("W \(shortBytes(snap.diskWriteBytesPerSec))")
                            .foregroundStyle(.green)
                    }
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 5) {
                    let diskMax = snap.disks.map(\.usedPercent).max() ?? 0
                    TripleActivityRingsView(
                        cpu: snap.cpuPercent / 100.0,
                        memory: snap.memPercent / 100.0,
                        disk: diskMax
                    )
                    Text(formattedTemperature(snap.cpuTempCelsius))
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(formatUptime(snap.uptimeSeconds))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 5) {
                    CircularGaugeView(
                        progress: snap.memPercent / 100.0,
                        centerText: String(format: "%.2f%%", snap.memPercent),
                        label: "RAM",
                        tint: AppPalette.accent
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(shortBytes(snap.txBytesPerSec)) ▲")
                            .foregroundStyle(Color(red: 0.95, green: 0.35, blue: 0.35))
                        Text("\(shortBytes(snap.rxBytesPerSec)) ▼")
                            .foregroundStyle(.green)
                    }
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 8)

            // 4 Metric Columns (Running | Blocked | Load | Processes)
            HStack(spacing: 4) {
                statCol(label: "Running", value: "\(snap.runningProcs)")
                statCol(label: "Blocked", value: "\(snap.blockedProcs)")
                statCol(label: "Load", value: String(format: "%.2f", snap.load1))
                statCol(label: "Procs", value: "\(snap.totalProcs)")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)

            Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

            // Sub-tab Icon Bar
            HStack(spacing: 2) {
                ForEach(RightTelemetryInspectorView.InspectorSubTab.allCases) { item in
                    Button {
                        subTab = item
                        if item == .docker {
                            desktopSession.startDockerIfNeeded()
                        }
                    } label: {
                        Image(systemName: item.icon)
                            .font(.system(size: 11.5))
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .background(subTab == item ? AppPalette.card(scheme) : Color.clear)
                            .foregroundStyle(subTab == item ? AppPalette.accent : .secondary)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.label)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)

            Rectangle().fill(AppPalette.border(scheme)).frame(height: 1)

            // Detail Scroll Body
            ScrollView {
                VStack(spacing: 8) {
                    if let err = monitor.errorMessage {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }

                    switch subTab {
                    case .cpu:
                        cpuDetail(snap)
                    case .memory:
                        memoryDetail(snap)
                    case .disk:
                        diskDetail(snap)
                    case .network:
                        networkDetail(snap)
                    case .processes:
                        processesDetail(snap)
                    case .docker:
                        if let docker {
                            InspectorDockerMiniView(controller: docker, host: desktopSession.host)
                        }
                    case .info:
                        infoDetail(snap)
                    }
                }
                .padding(8)
            }
        }
    }

    private func formattedTemperature(_ celsius: Double?) -> String {
        let useFahrenheit = store.data.settings.temperatureUnit == "F"
        guard let c = celsius else {
            return useFahrenheit ? "— °F" : "— °C"
        }
        if useFahrenheit {
            let f = c * 9.0 / 5.0 + 32.0
            return String(format: "%.0f °F", f)
        }
        return String(format: "%.0f °C", c)
    }

    private func statCol(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func cpuDetail(_ snap: ServerMetricsSnapshot) -> some View {
        let modelTitle = snap.cpuModel.isEmpty ? "CPU Total" : snap.cpuModel
        CoreSparklineCard(
            title: modelTitle,
            percentText: String(format: "%.2f%%", snap.cpuPercent),
            subtitleLeft: String(format: "Load %.2f %.2f %.2f", snap.load1, snap.load5, snap.load15),
            values: monitor.history.map { $0.cpuPercent / 100.0 },
            tint: Color(red: 0.92, green: 0.30, blue: 0.30)
        )

        ForEach(snap.cores) { core in
            CoreSparklineCard(
                title: core.name,
                percentText: String(format: "%.2f%%", core.percent),
                subtitleLeft: core.mhz,
                values: core.history,
                tint: Color(red: 0.92, green: 0.30, blue: 0.30)
            )
        }
    }

    @ViewBuilder
    private func memoryDetail(_ snap: ServerMetricsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            metricRow("Total RAM", formatKB(snap.memTotalKB))
            metricRow("Used", formatKB(snap.memUsedKB))
            metricRow("Available", formatKB(snap.memAvailableKB))
            metricRow("Buffers", formatKB(snap.memBuffersKB))
            metricRow("Cached", formatKB(snap.memCachedKB))
            Divider()
            metricRow("Swap Total", formatKB(snap.swapTotalKB))
            metricRow("Swap Used", formatKB(snap.swapUsedKB))
        }
        .padding(10)
        .background(AppPalette.card(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func diskDetail(_ snap: ServerMetricsSnapshot) -> some View {
        ForEach(snap.disks) { disk in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(disk.mountPoint)
                        .font(.system(.caption, design: .monospaced).bold())
                        .lineLimit(1)
                    Spacer()
                    Text("\(Int(disk.usedPercent * 100))%")
                        .font(.caption2.monospacedDigit())
                }
                ProgressView(value: min(1, max(0, disk.usedPercent)))
                    .tint(disk.usedPercent > 0.85 ? .red : AppPalette.accent)
                Text("\(ByteCountFormatter.string(fromByteCount: Int64(disk.usedBytes), countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: Int64(disk.totalBytes), countStyle: .file))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .background(AppPalette.card(scheme))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func networkDetail(_ snap: ServerMetricsSnapshot) -> some View {
        let maxVal = max(1024.0, monitor.history.map { max($0.rxBytesPerSec, $0.txBytesPerSec) }.max() ?? 1024.0)
        CoreSparklineCard(
            title: "RX Ingress",
            percentText: shortBytes(snap.rxBytesPerSec) + "/s",
            subtitleLeft: "",
            values: monitor.history.map { $0.rxBytesPerSec / maxVal },
            tint: .green
        )
        CoreSparklineCard(
            title: "TX Egress",
            percentText: shortBytes(snap.txBytesPerSec) + "/s",
            subtitleLeft: "",
            values: monitor.history.map { $0.txBytesPerSec / maxVal },
            tint: Color(red: 0.95, green: 0.35, blue: 0.35)
        )
    }

    @ViewBuilder
    private func processesDetail(_ snap: ServerMetricsSnapshot) -> some View {
        TextField("Filter PID / command…", text: $procFilter)
            .textFieldStyle(.roundedBorder)

        ForEach(snap.processes.filter {
            procFilter.isEmpty || $0.command.localizedCaseInsensitiveContains(procFilter) || String($0.pid).contains(procFilter)
        }.prefix(25)) { p in
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.command)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(1)
                    Text("PID \(p.pid) · \(p.user) · CPU \(String(format: "%.1f%%", p.cpuPercent))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    monitor.killProcess(pid: p.pid)
                } label: {
                    Image(systemName: "xmark.circle")
                        .foregroundStyle(.red)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Send SIGTERM")
            }
            .padding(6)
            .background(AppPalette.card(scheme))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    @ViewBuilder
    private func infoDetail(_ snap: ServerMetricsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            metricRow("Hostname", snap.hostname)
            metricRow("Kernel", snap.kernel)
            metricRow("Host", "\(monitor.host.host):\(monitor.host.port)")
            metricRow("User", monitor.host.username)
            metricRow("Network", IPClassifier.classify(monitor.host.host).badge)
            metricRow("Uptime", formatUptime(snap.uptimeSeconds))
        }
        .padding(10)
        .background(AppPalette.card(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func metricRow(_ label: String, _ val: String) -> some View {
        HStack {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Spacer()
            Text(val).font(.system(.caption2, design: .monospaced)).lineLimit(1)
        }
    }

    private func formatKB(_ kb: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(kb) * 1024, countStyle: .memory)
    }

    private func shortBytes(_ bps: Double) -> String {
        if bps < 1024 { return "\(Int(bps)) B" }
        if bps < 1024 * 1024 { return "\(Int(bps / 1024)) KB" }
        return String(format: "%.1f MB", bps / (1024 * 1024))
    }

    private func formatUptime(_ seconds: Double) -> String {
        let total = Int(seconds)
        let d = total / 86400
        let h = (total % 86400) / 3600
        let m = (total % 3600) / 60
        if d > 0 { return "\(d)d \(h)h \(m)m" }
        return "\(h)h \(m)m"
    }
}

private struct InspectorDockerMiniView: View {
    @ObservedObject var controller: DockerController
    let host: SSHHost?
    @EnvironmentObject var workspace: WorkspaceManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Containers (\(controller.containers.count))")
                    .font(.caption.bold())
                Spacer()
                Button { controller.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if controller.isLoading {
                ProgressView().controlSize(.small)
            }

            ForEach(controller.containers) { c in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Circle()
                            .fill(c.isRunning ? Color.green : Color.gray)
                            .frame(width: 7, height: 7)
                        Text(c.name)
                            .font(.caption.bold())
                            .lineLimit(1)
                        Spacer()
                        if c.isRunning {
                            Button {
                                guard !SecurityLockService.isCurrentlyLocked,
                                      let host,
                                      let cmd = DockerController.execCommand(runtime: host.containerRuntime, containerId: c.id) else {
                                    controller.errorMessage = "Rejected unsafe container identifier or app is locked."
                                    return
                                }
                                workspace.openDesktopSession(
                                    for: host,
                                    initialCommand: cmd
                                )
                            } label: {
                                Image(systemName: "terminal")
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button { controller.performAction("stop", containerId: c.id) } label: {
                                Image(systemName: "stop.fill")
                                    .foregroundStyle(.red)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button { controller.performAction("start", containerId: c.id) } label: {
                                Image(systemName: "play.fill")
                                    .foregroundStyle(.green)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(c.image)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(7)
                .background(AppPalette.card(scheme))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}

@preconcurrency import Citadel
import Foundation
import NIOCore

struct MonitorSample: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let cpuPercent: Double
    let rxBytesPerSec: Double
    let txBytesPerSec: Double
}

struct CoreCPUUsage: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let percent: Double
    let mhz: String
    let history: [Double]
}

struct DiskUsageInfo: Identifiable, Sendable {
    var id: String { mountPoint }
    let filesystem: String
    let mountPoint: String
    let totalBytes: UInt64
    let usedBytes: UInt64
    let availableBytes: UInt64
    var usedPercent: Double {
        totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0
    }
}

struct RemoteProcessInfo: Identifiable, Sendable {
    var id: Int { pid }
    let user: String
    let pid: Int
    let cpuPercent: Double
    let memPercent: Double
    let rssKB: UInt64
    let command: String
}

struct ServerMetricsSnapshot: Sendable {
    var hostname: String = ""
    var kernel: String = ""
    var sshBanner: String = "SSH-2.0"
    var cpuModel: String = ""
    var uptimeSeconds: Double = 0
    var load1: Double = 0
    var load5: Double = 0
    var load15: Double = 0
    var cpuPercent: Double = 0
    var cpuTempCelsius: Double? = nil
    var runningProcs: Int = 0
    var blockedProcs: Int = 0
    var totalProcs: Int = 0
    var memTotalKB: UInt64 = 0
    var memAvailableKB: UInt64 = 0
    var memBuffersKB: UInt64 = 0
    var memCachedKB: UInt64 = 0
    var swapTotalKB: UInt64 = 0
    var swapFreeKB: UInt64 = 0
    var rxBytesPerSec: Double = 0
    var txBytesPerSec: Double = 0
    var diskReadBytesPerSec: Double = 0
    var diskWriteBytesPerSec: Double = 0
    var cores: [CoreCPUUsage] = []
    var disks: [DiskUsageInfo] = []
    var processes: [RemoteProcessInfo] = []

    var memUsedKB: UInt64 {
        memTotalKB >= memAvailableKB ? (memTotalKB - memAvailableKB) : 0
    }

    var memPercent: Double {
        memTotalKB > 0 ? (Double(memUsedKB) / Double(memTotalKB)) * 100.0 : 0
    }

    var swapUsedKB: UInt64 {
        swapTotalKB >= swapFreeKB ? (swapTotalKB - swapFreeKB) : 0
    }
}

@MainActor
final class ServerMonitorController: ObservableObject, Identifiable {
    let id = UUID()
    let host: SSHHost
    let passwordOverride: String?

    @Published var isConnecting = false
    @Published var isRunning = false
    @Published var errorMessage: String?
    @Published var pollingInterval: TimeInterval = 2.0
    @Published var snapshot = ServerMetricsSnapshot()
    @Published var history: [MonitorSample] = []

    nonisolated(unsafe) private var sshClient: SSHClient?
    private var pollTask: Task<Void, Never>?
    private var ownsClient = true

    private var prevCPUByCore: [String: (total: UInt64, idle: UInt64)] = [:]
    private var coreHistory: [String: [Double]] = [:]
    private var prevNet: (rx: UInt64, tx: UInt64, date: Date)?
    private var prevDiskIO: (readBytes: UInt64, writeBytes: UInt64, date: Date)?

    init(host: SSHHost, passwordOverride: String? = nil) {
        self.host = host
        self.passwordOverride = passwordOverride
    }

    func attach(sharedClient: SSHClient) {
        stop()
        ownsClient = false
        sshClient = sharedClient
        isConnecting = false
        isRunning = true
        errorMessage = nil

        pollTask = Task.detached { [weak self] in
            guard let self else { return }
            var consecutiveFailures = 0
            while !Task.isCancelled && sharedClient.isConnected {
                let ok = await self.pollOnce(client: sharedClient)
                if ok {
                    consecutiveFailures = 0
                } else {
                    consecutiveFailures += 1
                    if consecutiveFailures >= 2 {
                        await MainActor.run { self.isRunning = false }
                        break
                    }
                }
                let interval = await MainActor.run {
                    Double(max(1, AppStore.shared.data.settings.statusIntervalSeconds))
                }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func start() {
        stop()
        ownsClient = true
        isConnecting = true
        errorMessage = nil

        let host = self.host
        let pwOverride = self.passwordOverride
        let allHosts = AppStore.shared.data.hosts
        let trustService = HostKeyTrustService.shared

        pollTask = Task.detached { [weak self] in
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
                    self.isConnecting = false
                    self.isRunning = true
                }

                while !Task.isCancelled && client.isConnected {
                    await self.pollOnce(client: client)
                    let interval = await MainActor.run {
                        Double(max(1, AppStore.shared.data.settings.statusIntervalSeconds))
                    }
                    try? await Task.sleep(for: .seconds(interval))
                }
            } catch is CancellationError {
                // ignore
            } catch {
                await MainActor.run {
                    self.isConnecting = false
                    self.isRunning = false
                    self.errorMessage = SSHErrorFormatter.describe(error)
                }
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        isRunning = false
        let client = sshClient
        let shouldClose = ownsClient
        sshClient = nil
        if shouldClose, let client {
            Task { try? await client.close() }
        }
    }

    func killProcess(pid: Int) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        Task.detached { [weak self] in
            guard !SecurityLockService.isCurrentlyLocked, let client = self?.sshClient else { return }
            _ = try? await client.executeCommand("kill -TERM \(pid)")
        }
    }

    @discardableResult
    nonisolated private func pollOnce(client: SSHClient) async -> Bool {
        guard !SecurityLockService.isCurrentlyLocked else { return true }
        let script = """
        echo "===HOST==="; hostname; uname -srm; sshd -V 2>&1 | head -n 1 || true
        echo "===CPUINFO==="; grep -m1 'model name' /proc/cpuinfo 2>/dev/null || grep -m1 'Model' /proc/cpuinfo 2>/dev/null || uname -m; grep -E 'cpu MHz' /proc/cpuinfo 2>/dev/null | head -n 16 || true
        echo "===STAT==="; grep -E '^cpu|^procs_' /proc/stat 2>/dev/null || true
        echo "===MEM==="; cat /proc/meminfo 2>/dev/null || true
        echo "===LOAD==="; cat /proc/loadavg 2>/dev/null || true; cat /proc/uptime 2>/dev/null || true
        echo "===NET==="; cat /proc/net/dev 2>/dev/null || true
        echo "===DISKIO==="; cat /proc/diskstats 2>/dev/null | awk '$3 ~ /^(sd|vd|nvme|xvd)[a-z0-9]+$/ {r+=$6; w+=$10} END {print r*512, w*512}' || true
        echo "===TEMP==="; cat /sys/class/thermal/thermal_zone*/temp /sys/class/hwmon/hwmon*/temp*_input 2>/dev/null | head -n 4 || true
        echo "===DF==="; df -P -k 2>/dev/null || true
        echo "===PS==="; ps aux --sort=-%cpu 2>/dev/null | head -n 45 || ps aux | head -n 45; echo "===PCOUNT==="; ps -e --no-headers 2>/dev/null | wc -l || true
        """
        do {
            let buf = try await client.executeCommand(script)
            let raw = String(buffer: buf)
            await MainActor.run {
                self.parseMetrics(raw)
            }
            return true
        } catch {
            let msg = SSHErrorFormatter.describe(error)
            await MainActor.run {
                self.errorMessage = msg
            }
            return false
        }
    }

    func parseMetrics(_ raw: String) {
        let sections = Self.splitSections(raw)
        var next = ServerMetricsSnapshot()
        let now = Date()

        // Host & kernel
        let hostLines = (sections["HOST"] ?? "").components(separatedBy: .newlines).filter { !$0.isEmpty }
        next.hostname = hostLines.first ?? host.host
        next.kernel = hostLines.dropFirst().first ?? "Linux"
        if hostLines.count >= 3, !hostLines[2].isEmpty {
            next.sshBanner = hostLines[2].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Temperature (/sys/class/thermal or hwmon in millidegrees Celsius)
        for line in (sections["TEMP"] ?? "").components(separatedBy: .newlines) {
            if let rawTemp = Double(line.trimmingCharacters(in: .whitespacesAndNewlines)), rawTemp > 0 {
                let celsius = rawTemp > 1000 ? rawTemp / 1000.0 : rawTemp
                if (1...150).contains(celsius) {
                    next.cpuTempCelsius = celsius
                    break
                }
            }
        }

        // CPU Model & MHz
        let cpuInfoLines = (sections["CPUINFO"] ?? "").components(separatedBy: .newlines).filter { !$0.isEmpty }
        if let modelLine = cpuInfoLines.first {
            if let colon = modelLine.firstIndex(of: ":") {
                next.cpuModel = String(modelLine[modelLine.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            } else {
                next.cpuModel = modelLine
            }
        }
        var mhzList: [String] = []
        for line in cpuInfoLines.dropFirst() {
            if let colon = line.firstIndex(of: ":"),
               let val = Double(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)) {
                mhzList.append(String(format: "%.2f GHz", val / 1000.0))
            }
        }

        // /proc/stat (total CPU + per-core + procs_running / procs_blocked)
        var parsedCores: [CoreCPUUsage] = []
        for line in (sections["STAT"] ?? "").components(separatedBy: .newlines) {
            let parts = line.split(separator: " ")
            guard parts.count >= 2 else { continue }
            let key = String(parts[0])
            if key == "procs_running" {
                next.runningProcs = Int(parts[1]) ?? 0
                continue
            }
            if key == "procs_blocked" {
                next.blockedProcs = Int(parts[1]) ?? 0
                continue
            }
            if key.hasPrefix("cpu") {
                let nums = parts.dropFirst().compactMap { UInt64($0) }
                guard nums.count >= 4 else { continue }
                let idle = nums[3] + (nums.count > 4 ? nums[4] : 0)
                let total = nums.reduce(0, +)
                var pct = 0.0
                if let prev = prevCPUByCore[key], total > prev.total {
                    let dTotal = Double(total - prev.total)
                    let dIdle = Double(idle >= prev.idle ? idle - prev.idle : 0)
                    pct = max(0, min(100, (1.0 - dIdle / dTotal) * 100.0))
                }
                prevCPUByCore[key] = (total, idle)

                if key == "cpu" {
                    next.cpuPercent = pct
                } else {
                    var h = coreHistory[key] ?? []
                    h.append(pct / 100.0)
                    if h.count > 30 { h.removeFirst(h.count - 30) }
                    coreHistory[key] = h
                    let coreIdx = Int(key.dropFirst(3)) ?? parsedCores.count
                    let freq = coreIdx < mhzList.count ? mhzList[coreIdx] : ""
                    parsedCores.append(CoreCPUUsage(name: key, percent: pct, mhz: freq, history: h))
                }
            }
        }
        next.cores = parsedCores

        // Memory
        for line in (sections["MEM"] ?? "").components(separatedBy: .newlines) {
            let parts = line.split(separator: ":")
            guard parts.count == 2 else { continue }
            let key = String(parts[0])
            let val = UInt64(parts[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "") ?? 0
            switch key {
            case "MemTotal": next.memTotalKB = val
            case "MemAvailable": next.memAvailableKB = val
            case "Buffers": next.memBuffersKB = val
            case "Cached": next.memCachedKB = val
            case "SwapTotal": next.swapTotalKB = val
            case "SwapFree": next.swapFreeKB = val
            default: break
            }
        }

        // Load & uptime
        let loadLines = (sections["LOAD"] ?? "").components(separatedBy: .newlines).filter { !$0.isEmpty }
        if let first = loadLines.first {
            let p = first.split(separator: " ")
            if p.count >= 3 {
                next.load1 = Double(p[0]) ?? 0
                next.load5 = Double(p[1]) ?? 0
                next.load15 = Double(p[2]) ?? 0
            }
        }
        if loadLines.count >= 2 {
            next.uptimeSeconds = Double(loadLines[1].split(separator: " ").first ?? "") ?? 0
        }

        // Network RX/TX
        var rxTotal: UInt64 = 0
        var txTotal: UInt64 = 0
        for line in (sections["NET"] ?? "").components(separatedBy: .newlines) {
            guard line.contains(":") else { continue }
            let parts = line.split(separator: ":", maxSplits: 1)
            let iface = parts[0].trimmingCharacters(in: .whitespaces)
            if iface == "lo" { continue }
            let nums = parts[1].split(separator: " ").compactMap { UInt64($0) }
            if nums.count >= 9 {
                rxTotal += nums[0]
                txTotal += nums[8]
            }
        }
        if let prev = prevNet {
            let dt = now.timeIntervalSince(prev.date)
            if dt > 0.1 {
                next.rxBytesPerSec = rxTotal >= prev.rx ? Double(rxTotal - prev.rx) / dt : 0
                next.txBytesPerSec = txTotal >= prev.tx ? Double(txTotal - prev.tx) / dt : 0
            }
        }
        prevNet = (rxTotal, txTotal, now)

        // Disk I/O
        let diskIOParts = (sections["DISKIO"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        if diskIOParts.count >= 2,
           let rBytes = UInt64(diskIOParts[0]),
           let wBytes = UInt64(diskIOParts[1]) {
            if let prev = prevDiskIO {
                let dt = now.timeIntervalSince(prev.date)
                if dt > 0.1 {
                    next.diskReadBytesPerSec = rBytes >= prev.readBytes ? Double(rBytes - prev.readBytes) / dt : 0
                    next.diskWriteBytesPerSec = wBytes >= prev.writeBytes ? Double(wBytes - prev.writeBytes) / dt : 0
                }
            }
            prevDiskIO = (rBytes, wBytes, now)
        }

        // Disks (`df -P -k`)
        for line in (sections["DF"] ?? "").components(separatedBy: .newlines).dropFirst() {
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard cols.count >= 6,
                  let totalKB = UInt64(cols[1]),
                  let usedKB = UInt64(cols[2]),
                  let availKB = UInt64(cols[3]),
                  totalKB > 0 else { continue }
            let fs = String(cols[0])
            if fs == "tmpfs" || fs == "devtmpfs" || fs == "udev" { continue }
            let mount = cols[5...].joined(separator: " ")
            next.disks.append(
                DiskUsageInfo(
                    filesystem: fs,
                    mountPoint: mount,
                    totalBytes: totalKB * 1024,
                    usedBytes: usedKB * 1024,
                    availableBytes: availKB * 1024
                )
            )
        }

        // Processes (`ps aux`)
        for line in (sections["PS"] ?? "").components(separatedBy: .newlines).dropFirst() {
            let cols = line.split(maxSplits: 10, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard cols.count >= 11, let pid = Int(cols[1]) else { continue }
            next.processes.append(
                RemoteProcessInfo(
                    user: String(cols[0]),
                    pid: pid,
                    cpuPercent: Double(cols[2]) ?? 0,
                    memPercent: Double(cols[3]) ?? 0,
                    rssKB: UInt64(cols[5]) ?? 0,
                    command: String(cols[10])
                )
            )
        }

        let pcountStr = (sections["PCOUNT"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        next.totalProcs = Int(pcountStr) ?? next.processes.count

        snapshot = next
        history.append(
            MonitorSample(
                timestamp: now,
                cpuPercent: next.cpuPercent,
                rxBytesPerSec: next.rxBytesPerSec,
                txBytesPerSec: next.txBytesPerSec
            )
        )
        if history.count > 60 {
            history.removeFirst(history.count - 60)
        }
    }

    nonisolated static func splitSections(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        var currentKey: String?
        var buffer: [String] = []

        for line in raw.components(separatedBy: .newlines) {
            if line.hasPrefix("===") && line.hasSuffix("===") {
                if let key = currentKey {
                    result[key] = buffer.joined(separator: "\n")
                }
                currentKey = String(line.dropFirst(3).dropLast(3))
                buffer.removeAll()
            } else {
                buffer.append(line)
            }
        }
        if let key = currentKey {
            result[key] = buffer.joined(separator: "\n")
        }
        return result
    }
}

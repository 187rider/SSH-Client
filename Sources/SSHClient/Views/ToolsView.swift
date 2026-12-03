import SwiftUI

struct ToolsView: View {
    @State private var selectedTool = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Network & Key Tools")
                    .font(.title2.bold())
                Spacer()
                Picker("Tool", selection: $selectedTool) {
                    Text("Ping").tag(0)
                    Text("Wake on LAN").tag(1)
                    Text("IP / DNS Lookup").tag(2)
                    Text("Key Generator").tag(3)
                }
                .pickerStyle(.segmented)
                .frame(width: 440)
            }
            .padding(14)

            Divider()

            switch selectedTool {
            case 0: PingToolView()
            case 1: WakeOnLANToolView()
            case 2: IPLookupToolView()
            default: InlineKeyGenToolView()
            }
        }
    }
}

private struct PingToolView: View {
    @StateObject private var runner = PingRunner()
    @State private var host = "1.1.1.1"
    @State private var count = "10"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Host or IP", text: $host)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                    .onSubmit { startPing() }
                TextField("Count", text: $count)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                if runner.isRunning {
                    Button("Stop") { runner.stop() }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                } else {
                    Button("Ping") { startPing() }
                        .buttonStyle(.borderedProminent)
                        .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Spacer()
                if let last = runner.rttSamples.last {
                    let avg = runner.rttSamples.reduce(0, +) / Double(runner.rttSamples.count)
                    Text(String(format: "Last: %.1f ms · Avg: %.1f ms", last, avg))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if !runner.rttSamples.isEmpty {
                let maxRTT = max(10.0, runner.rttSamples.max() ?? 10.0)
                AreaSparklineView(values: runner.rttSamples.map { $0 / maxRTT }, color: .green)
                    .frame(height: 66)
            }

            ScrollView {
                Text(runner.lines.joined(separator: "\n"))
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(16)
    }

    private func startPing() {
        runner.start(host: host.trimmingCharacters(in: .whitespacesAndNewlines), count: Int(count) ?? 10)
    }
}

private struct WakeOnLANToolView: View {
    @EnvironmentObject var store: AppStore

    @State private var name = ""
    @State private var mac = ""
    @State private var broadcastIP = "255.255.255.255"
    @State private var port = "9"
    @State private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("Send Magic Packet") {
                HStack(spacing: 8) {
                    TextField("Device Name", text: $name)
                    TextField("MAC (AA:BB:CC:DD:EE:FF)", text: $mac)
                    TextField("Broadcast IP", text: $broadcastIP).frame(width: 140)
                    TextField("Port", text: $port).frame(width: 60)
                    Button("Send & Save") {
                        send(save: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(mac.isEmpty)
                }
                .textFieldStyle(.roundedBorder)
                .padding(6)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(statusMessage.contains("Failed") ? .red : .green)
            }

            List {
                ForEach(store.data.wolDevices) { dev in
                    HStack {
                        Image(systemName: "power.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading) {
                            Text(dev.name).font(.headline)
                            Text("\(dev.macAddress) · \(dev.broadcastIP):\(dev.port)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Wake Up") {
                            do {
                                try WakeOnLANService.sendMagicPacket(macAddress: dev.macAddress, broadcastIP: dev.broadcastIP, port: dev.port)
                                statusMessage = "Broadcast sent to \(dev.macAddress)"
                                SoundFeedbackService.play(.success)
                            } catch {
                                statusMessage = "Failed: \(error.localizedDescription)"
                                SoundFeedbackService.play(.error)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Delete", role: .destructive) {
                            store.data.wolDevices.removeAll { $0.id == dev.id }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(16)
    }

    private func send(save: Bool) {
        let p = Int(port) ?? 9
        do {
            try WakeOnLANService.sendMagicPacket(macAddress: mac, broadcastIP: broadcastIP, port: p)
            statusMessage = "Magic packet broadcast sent to \(mac)."
            if save {
                store.data.wolDevices.append(
                    WoLDevice(name: name.isEmpty ? mac : name, macAddress: mac, broadcastIP: broadcastIP, port: p)
                )
            }
        } catch {
            statusMessage = "Failed: \(error.localizedDescription)"
        }
    }
}

private struct IPLookupToolView: View {
    @State private var query = ""
    @State private var result: IPLookupResult?
    @State private var geoText: String?
    @State private var isLoading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("Enter domain or IP address…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 340)
                    .onSubmit { lookupDNS() }
                Button("Resolve DNS") { lookupDNS() }
                    .buttonStyle(.borderedProminent)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Lookup GeoIP (External API)") { lookupGeo() }
                    .disabled((result?.resolvedIPs.first ?? query).isEmpty)
                if isLoading { ProgressView().controlSize(.small) }
            }

            if let result {
                GroupBox("DNS Results for \(result.query)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("IP Addresses: \(result.resolvedIPs.isEmpty ? "None" : result.resolvedIPs.joined(separator: ", "))")
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                        ForEach(result.resolvedIPs, id: \.self) { ip in
                            let cls = IPClassifier.classify(ip)
                            Text("\(ip): \(cls.badge) — \(cls.detail)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !result.reverseHostnames.isEmpty {
                            Text("Reverse Hostnames: \(result.reverseHostnames.joined(separator: ", "))")
                                .font(.system(.caption, design: .monospaced))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
            }

            if let geoText {
                GroupBox("GeoIP Info") {
                    Text(geoText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
            }

            Spacer()
        }
        .padding(16)
    }

    private func lookupDNS() {
        isLoading = true
        geoText = nil
        Task {
            result = await IPLookupService.resolveDNS(query: query)
            isLoading = false
        }
    }

    private func lookupGeo() {
        let target = result?.resolvedIPs.first ?? query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        isLoading = true
        Task {
            do {
                geoText = try await IPLookupService.fetchGeoIP(ip: target)
            } catch {
                geoText = "Lookup error: \(error.localizedDescription)"
            }
            isLoading = false
        }
    }
}

private struct InlineKeyGenToolView: View {
    @EnvironmentObject var store: AppStore
    @State private var showSheet = false

    var body: some View {
        VStack(spacing: 14) {
            ContentUnavailableView {
                Label("SSH Key Generator", systemImage: "key.radiowaves.forward.fill")
            } description: {
                Text("Generate Ed25519, ECDSA P-256, or RSA key pairs directly into your Key Vault.")
            } actions: {
                Button("Generate New Key Pair") { showSheet = true }
                    .buttonStyle(.borderedProminent)
            }
        }
        .sheet(isPresented: $showSheet) {
            KeyGeneratorSheet()
        }
    }
}

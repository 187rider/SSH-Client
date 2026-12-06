import SwiftUI

struct TunnelsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var tunnels: TunnelManager
    @EnvironmentObject var lockService: SecurityLockService

    @State private var showEditor = false
    @State private var editingRule: PortForwardRule?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("SSH Port Forwarding Tunnels")
                    .font(.title2.bold())
                Spacer()
                Button {
                    editingRule = nil
                    showEditor = true
                } label: {
                    Label("New Tunnel", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)

            Divider()

            if store.data.portForwards.isEmpty {
                ContentUnavailableView {
                    Label("No Port Forward Rules", systemImage: "arrow.left.arrow.right.circle")
                } description: {
                    Text("Create Local (-L), Remote (-R), or Dynamic SOCKS5 (-D) tunnels routed through any saved SSH host.")
                } actions: {
                    Button("New Tunnel") {
                        editingRule = nil
                        showEditor = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.data.portForwards) { rule in
                        let status = tunnels.status(for: rule.id)
                        let hostName = store.host(by: rule.hostId)?.displayTitle ?? "Missing Host"
                        let isExposedBind = !TunnelManager.isLoopbackBind(rule.bindHost)
                        HStack(spacing: 12) {
                            Circle()
                                .fill(statusColor(status))
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(rule.name).font(.headline)
                                    Text(rule.kind.rawValue)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15))
                                        .clipShape(Capsule())
                                    if isExposedBind {
                                        Label("Network Bind", systemImage: "exclamationmark.triangle.fill")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.orange.opacity(0.18))
                                            .foregroundStyle(.orange)
                                            .clipShape(Capsule())
                                    }
                                    if rule.kind == .dynamicSOCKS5 && !rule.socksAuthUsername.isEmpty {
                                        Label("Auth", systemImage: "lock.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(ruleSummary(rule, hostName: hostName))
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                if rule.kind == .remote {
                                    Text("Remote peers reaching \(rule.bindHost):\(rule.bindPort) can connect to local \(rule.targetHost):\(rule.targetPort).")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                if case .failed(let msg) = status {
                                    Text(msg).font(.caption2).foregroundStyle(.red)
                                }
                            }
                            Spacer()
                            if case .running = status {
                                Text("\(tunnels.activeConnections(for: rule.id)) active")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Button(isRunning(status) ? "Stop" : "Start") {
                                tunnels.toggle(rule: rule, hosts: store.data.hosts)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(isRunning(status) ? .red : .accentColor)

                            Button("Edit") {
                                editingRule = rule
                                showEditor = true
                            }
                            Button("Delete", role: .destructive) {
                                tunnels.stop(ruleId: rule.id)
                                KeychainService.shared.delete(account: "tunnel-socks-pass-\(rule.id.uuidString)")
                                store.data.portForwards.removeAll { $0.id == rule.id }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            TunnelEditorSheet(existing: editingRule)
        }
        .onChange(of: lockService.isLocked) { _, locked in
            if locked {
                showEditor = false
                editingRule = nil
            }
        }
    }

    private func isRunning(_ status: TunnelManager.TunnelStatus) -> Bool {
        switch status {
        case .running, .starting: return true
        default: return false
        }
    }

    private func statusColor(_ status: TunnelManager.TunnelStatus) -> Color {
        switch status {
        case .running: return .green
        case .starting: return .yellow
        case .failed: return .red
        case .stopped: return .gray
        }
    }

    private func ruleSummary(_ rule: PortForwardRule, hostName: String) -> String {
        switch rule.kind {
        case .local:
            return "\(rule.bindHost):\(rule.bindPort) → via \(hostName) → \(rule.targetHost):\(rule.targetPort)"
        case .remote:
            return "\(hostName) \(rule.bindHost):\(rule.bindPort) → local \(rule.targetHost):\(rule.targetPort)"
        case .dynamicSOCKS5:
            return "SOCKS5 \(rule.bindHost):\(rule.bindPort) → via \(hostName)"
        }
    }
}

private struct TunnelEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore

    let existing: PortForwardRule?

    @State private var name = ""
    @State private var hostId: UUID?
    @State private var kind: PortForwardKind = .local
    @State private var bindHost = "127.0.0.1"
    @State private var bindPort = "8080"
    @State private var targetHost = "127.0.0.1"
    @State private var targetPort = "80"
    @State private var allowNonLoopbackBind = false
    @State private var allowPrivateDestinations = false
    @State private var socksUsername = ""
    @State private var socksPassword = ""
    @State private var saveError: String?

    private var isNonLoopback: Bool {
        !TunnelManager.isLoopbackBind(bindHost)
    }

    private var requiresBindOptIn: Bool {
        isNonLoopback && !allowNonLoopbackBind
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "New Port Forward" : "Edit Port Forward")
                .font(.title3.bold())

            Form {
                TextField("Rule Name", text: $name)
                Picker("SSH Server", selection: $hostId) {
                    Text("Select Host…").tag(UUID?.none)
                    ForEach(store.data.hosts) { h in
                        Text("\(h.displayTitle) (\(h.host))").tag(UUID?.some(h.id))
                    }
                }
                Picker("Mode", selection: $kind) {
                    ForEach(PortForwardKind.allCases) { k in
                        Text(k.rawValue).tag(k)
                    }
                }
                HStack {
                    TextField("Bind Host", text: $bindHost)
                    TextField("Bind Port", text: $bindPort).frame(width: 90)
                }
                if isNonLoopback {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(
                            kind == .dynamicSOCKS5
                                ? "Non-loopback SOCKS5 bind exposes an SSH relay on your network."
                                : kind == .remote
                                    ? "Non-loopback remote bind exposes your local target to remote network peers."
                                    : "Non-loopback local bind exposes this forwarded port on your network.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                        Toggle("Allow non-loopback bind", isOn: $allowNonLoopbackBind)
                    }
                }
                if kind != .dynamicSOCKS5 {
                    HStack {
                        TextField("Target Host", text: $targetHost)
                        TextField("Target Port", text: $targetPort).frame(width: 90)
                    }
                    if kind == .remote {
                        Text("Warning: remote peers reaching \(bindHost):\(bindPort) on the SSH server will be forwarded to \(targetHost):\(targetPort) on your machine.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Toggle("Allow private / loopback remote destinations", isOn: $allowPrivateDestinations)
                    TextField("SOCKS5 Username (optional)", text: $socksUsername)
                    SecureField("SOCKS5 Password (optional)", text: $socksPassword)
                }
            }
            .formStyle(.grouped)

            if let saveError {
                Text(saveError).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    saveError = nil
                    guard let hostId, let bPort = Int(bindPort) else { return }
                    let ruleId = existing?.id ?? UUID()
                    let cleanSocksUser = socksUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                    if kind == .dynamicSOCKS5 && !cleanSocksUser.isEmpty && !socksPassword.isEmpty {
                        guard KeychainService.shared.save(secret: socksPassword, account: "tunnel-socks-pass-\(ruleId.uuidString)") else {
                            saveError = "Failed to save SOCKS5 password to Keychain (app may be locked)."
                            return
                        }
                    } else if kind == .dynamicSOCKS5 && (cleanSocksUser.isEmpty || socksPassword.isEmpty) {
                        KeychainService.shared.delete(account: "tunnel-socks-pass-\(ruleId.uuidString)")
                    }
                    let tPort = Int(targetPort) ?? 80
                    let item = PortForwardRule(
                        id: ruleId,
                        name: name.isEmpty ? "Tunnel \(bPort)" : name,
                        hostId: hostId,
                        kind: kind,
                        bindHost: bindHost.trimmingCharacters(in: .whitespacesAndNewlines),
                        bindPort: bPort,
                        targetHost: targetHost.trimmingCharacters(in: .whitespacesAndNewlines),
                        targetPort: tPort,
                        allowNonLoopbackBind: allowNonLoopbackBind,
                        allowPrivateDestinations: allowPrivateDestinations,
                        socksAuthUsername: cleanSocksUser
                    )
                    if let idx = store.data.portForwards.firstIndex(where: { $0.id == item.id }) {
                        store.data.portForwards[idx] = item
                    } else {
                        store.data.portForwards.append(item)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(hostId == nil || Int(bindPort) == nil || requiresBindOptIn)
            }
        }
        .padding(18)
        .frame(width: 500)
        .onAppear {
            if let existing {
                name = existing.name
                hostId = existing.hostId
                kind = existing.kind
                bindHost = existing.bindHost
                bindPort = String(existing.bindPort)
                targetHost = existing.targetHost
                targetPort = String(existing.targetPort)
                allowNonLoopbackBind = existing.allowNonLoopbackBind
                allowPrivateDestinations = existing.allowPrivateDestinations
                socksUsername = existing.socksAuthUsername
                socksPassword = KeychainService.shared.load(account: "tunnel-socks-pass-\(existing.id.uuidString)") ?? ""
            } else {
                hostId = store.data.hosts.first?.id
            }
        }
    }
}

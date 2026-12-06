import SwiftUI

struct DockerView: View {
    @EnvironmentObject var workspace: WorkspaceManager
    @ObservedObject var controller: DockerController

    @State private var selectedSegment = 0
    @State private var searchText = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("View", selection: $selectedSegment) {
                    Text("Containers (\(controller.containers.count))").tag(0)
                    Text("Images (\(controller.images.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 280)

                TextField("Search…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)

                Spacer()

                if controller.isLoading {
                    ProgressView().controlSize(.small)
                }

                Button {
                    controller.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .padding(12)
            .background(.bar)

            if let err = controller.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(err).font(.caption)
                    Spacer()
                }
                .padding(8)
                .background(Color.red.opacity(0.12))
            }

            Divider()

            if selectedSegment == 0 {
                List(controller.containers.filter {
                    searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText) || $0.image.localizedCaseInsensitiveContains(searchText)
                }) { container in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(container.isRunning ? Color.green : Color.gray)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(container.name)
                                .font(.headline)
                            Text("\(container.image) · \(container.status)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !container.ports.isEmpty {
                                Text(container.ports)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()

                        HStack(spacing: 6) {
                            if container.isRunning {
                                Button("Exec") {
                                    guard !SecurityLockService.isCurrentlyLocked,
                                          let cmd = DockerController.execCommand(
                                            runtime: controller.host.containerRuntime,
                                            containerId: container.id
                                          ) else {
                                        controller.errorMessage = "Rejected unsafe container identifier or app is locked."
                                        return
                                    }
                                    workspace.openTerminal(
                                        for: controller.host,
                                        passwordOverride: controller.passwordOverride,
                                        initialCommand: cmd,
                                        titleOverride: "Exec · \(container.name)"
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Stop") { controller.performAction("stop", containerId: container.id) }
                                Button("Restart") { controller.performAction("restart", containerId: container.id) }
                            } else {
                                Button("Start") { controller.performAction("start", containerId: container.id) }
                                    .buttonStyle(.borderedProminent)
                            }
                            Button("Logs") { controller.fetchLogs(for: container) }
                            Button("Inspect") { controller.inspectContainer(container) }
                            Button("Remove", role: .destructive) { controller.performAction("rm -f", containerId: container.id) }
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 4)
                }
            } else {
                List(controller.images.filter {
                    searchText.isEmpty || $0.repository.localizedCaseInsensitiveContains(searchText) || $0.tag.localizedCaseInsensitiveContains(searchText)
                }) { image in
                    HStack {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(image.repository):\(image.tag)")
                                .font(.headline)
                            Text("\(image.imageId) · \(image.createdSince)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(image.size)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { controller.logsText != nil },
            set: { if !$0 { controller.logsText = nil } }
        )) {
            VStack(spacing: 0) {
                HStack {
                    Text(controller.logsTitle)
                        .font(.headline)
                    Spacer()
                    Button("Close") { controller.logsText = nil }
                }
                .padding(12)
                Divider()
                ScrollView {
                    Text(controller.logsText ?? "")
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            }
            .frame(minWidth: 680, minHeight: 460)
        }
    }
}

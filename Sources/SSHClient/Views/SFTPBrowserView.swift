import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SFTPBrowserView: View {
    @ObservedObject var controller: SFTPController

    @State private var pathInput = "/"
    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var showNewFileAlert = false
    @State private var newFileName = ""
    @State private var renamingEntry: RemoteFileEntry?
    @State private var renameText = ""
    @State private var chmodEntry: RemoteFileEntry?
    @State private var chmodText = ""
    @State private var isDropTargeted = false
    @State private var showDualPane = false

    private var breadcrumbs: [(title: String, path: String)] {
        let trimmed = controller.currentPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty { return [("/", "/")] }
        var result: [(String, String)] = [("/", "/")]
        var acc = ""
        for part in trimmed.split(separator: "/") {
            acc += "/\(part)"
            result.append((String(part), acc))
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 4) {
                toolbarIconButton("chevron.left", disabled: !controller.canGoBack, help: "Back") {
                    controller.goBack()
                }
                toolbarIconButton("chevron.right", disabled: !controller.canGoForward, help: "Forward") {
                    controller.goForward()
                }
                toolbarIconButton("arrow.up", help: "Parent Directory") {
                    controller.goUp()
                }
                toolbarIconButton("arrow.clockwise", help: "Refresh") {
                    controller.refresh()
                }

                TextField("Path", text: $pathInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minWidth: 48, maxWidth: .infinity)
                    .layoutPriority(1)
                    .onSubmit { controller.navigate(to: pathInput) }

                TextField("Filter", text: $controller.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .frame(minWidth: 48, idealWidth: 76, maxWidth: 100)

                toolbarToggleButton("rectangle.split.2x1", isOn: $showDualPane, help: "Toggle Local / Remote Dual Pane")
                toolbarToggleButton("eye", isOn: $controller.showHidden, help: "Show Hidden Files")

                HStack(spacing: 1) {
                    viewModeButton(.list, symbol: "list.bullet", help: "List View")
                    viewModeButton(.grid, symbol: "square.grid.2x2", help: "Grid View")
                    viewModeButton(.tree, symbol: "list.bullet.indent", help: "Tree View")
                }
                .padding(2)
                .background(Color.secondary.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                Menu {
                    Button("New Folder…") {
                        newFolderName = ""
                        showNewFolderAlert = true
                    }
                    Button("New Empty File…") {
                        newFileName = ""
                        showNewFileAlert = true
                    }
                    Divider()
                    Button("Upload Files…") { pickUploadFiles() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("SFTP Actions")
            }
            .controlSize(.small)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minWidth: 0, maxWidth: .infinity)
            .background(.bar)
            .clipped()

            // Clickable Breadcrumb Bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }
                        Button(crumb.title) {
                            controller.navigate(to: crumb.path)
                        }
                        .buttonStyle(.plain)
                        .font(.system(.caption, design: .monospaced).weight(idx == breadcrumbs.count - 1 ? .semibold : .regular))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(idx == breadcrumbs.count - 1 ? Color.accentColor.opacity(0.14) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
            }
            .background(Color.secondary.opacity(0.05))

            if let ext = controller.externalEditTempFile {
                HStack {
                    Image(systemName: "doc.badge.gearshape")
                    Text("Editing externally: \(ext.remotePath)")
                        .font(.caption)
                    Spacer()
                    Button("Upload Saved Changes") {
                        controller.uploadExternalEditedFile()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("Dismiss") { controller.externalEditTempFile = nil }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .contentShape(Rectangle())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.14))
            }

            if let err = controller.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(err).font(.caption)
                    Spacer()
                    Button("Reconnect") { controller.connect() }
                        .controlSize(.small)
                }
                .padding(8)
                .background(Color.red.opacity(0.12))
            }

            Divider()

            if controller.isConnecting {
                ProgressView("Connecting SFTP to \(controller.host.displayTitle)…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let remotePane = Group {
                    switch controller.viewMode {
                    case .list:
                        listView
                    case .grid:
                        gridView
                    case .tree:
                        treeView
                    }
                }
                .overlay {
                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                            .background(Color.accentColor.opacity(0.08))
                            .padding(8)
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDrop(providers)
                }

                if showDualPane {
                    ResizableSplitView(axis: .horizontal) {
                        LocalFilePaneView(onUpload: { url in
                            controller.uploadFiles(urls: [url])
                        })
                    } second: {
                        remotePane
                    }
                } else {
                    remotePane
                }
            }

            if !controller.transfers.isEmpty {
                Divider()
                TransferQueueBar(
                    transfers: controller.transfers,
                    onStart: { controller.startTransfer(id: $0) },
                    onStartAll: { controller.startAllPendingTransfers() }
                )
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onChange(of: controller.currentPath) { _, newPath in
            pathInput = newPath
        }
        .onAppear { pathInput = controller.currentPath }
        .sheet(isPresented: Binding(
            get: { controller.editingFile != nil },
            set: { if !$0 { controller.editingFile = nil } }
        )) {
            if let file = controller.editingFile {
                RemoteEditorSheet(
                    remotePath: file.path,
                    initialContent: file.content,
                    onSave: { newContent in
                        controller.saveInlineEdit(path: file.path, content: newContent)
                    }
                )
            }
        }
        .alert("New Folder", isPresented: $showNewFolderAlert) {
            TextField("Folder Name", text: $newFolderName)
            Button("Create") {
                if !newFolderName.isEmpty { controller.createDirectory(name: newFolderName) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("New File", isPresented: $showNewFileAlert) {
            TextField("File Name", text: $newFileName)
            Button("Create") {
                if !newFileName.isEmpty { controller.createEmptyFile(name: newFileName) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(
            get: { renamingEntry != nil },
            set: { if !$0 { renamingEntry = nil } }
        )) {
            TextField("New Name", text: $renameText)
            Button("Rename") {
                if let e = renamingEntry, !renameText.isEmpty {
                    controller.rename(entry: e, newName: renameText)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Change Permissions (chmod)", isPresented: Binding(
            get: { chmodEntry != nil },
            set: { if !$0 { chmodEntry = nil } }
        )) {
            TextField("Octal (e.g. 755 or 644)", text: $chmodText)
            Button("Apply") {
                if let e = chmodEntry {
                    controller.chmod(entry: e, octal: chmodText)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func toolbarIconButton(_ symbol: String, disabled: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.primary.opacity(0.85))
                .frame(width: 22, height: 22)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    private func toolbarToggleButton(_ symbol: String, isOn: Binding<Bool>, help: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isOn.wrappedValue ? AppPalette.accent : Color.primary.opacity(0.85))
                .frame(width: 22, height: 22)
                .background(isOn.wrappedValue ? AppPalette.accent.opacity(0.22) : Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func viewModeButton(_ mode: SFTPViewMode, symbol: String, help: String) -> some View {
        let active = controller.viewMode == mode
        return Button {
            controller.viewMode = mode
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(active ? .white : Color.secondary)
                .frame(width: 22, height: 20)
                .background(active ? AppPalette.accent : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var listView: some View {
        List {
            ForEach(controller.displayedEntries) { entry in
                HStack(spacing: 8) {
                    Image(systemName: entry.iconName)
                        .foregroundStyle(entry.iconColor)
                        .frame(width: 18)
                    Text(entry.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: 72, alignment: .leading)
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    Text(entry.permissionsString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: 74, alignment: .leading)
                    Text(entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: 54, alignment: .trailing)
                    Text(entry.modifiedAt.map { $0.formatted(date: .numeric, time: .shortened) } ?? "")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: 102, alignment: .trailing)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { openEntry(entry) }
                .contextMenu { entryContextMenu(entry) }
            }
        }
    }

    private var gridView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 115, maximum: 140), spacing: 12)], spacing: 14) {
                ForEach(controller.displayedEntries) { entry in
                    VStack(spacing: 6) {
                        Image(systemName: entry.iconName)
                            .font(.system(size: 34))
                            .foregroundStyle(entry.iconColor)
                        Text(entry.name)
                            .font(.caption)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(Color.secondary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .onTapGesture(count: 2) { openEntry(entry) }
                    .contextMenu { entryContextMenu(entry) }
                }
            }
            .padding(14)
        }
    }

    private var treeView: some View {
        List {
            ForEach(controller.displayedEntries) { entry in
                SFTPTreeRow(
                    entry: entry,
                    controller: controller,
                    onOpen: { openEntry($0) },
                    contextMenuBuilder: { AnyView(entryContextMenu($0)) }
                )
            }
        }
    }

    @ViewBuilder
    private func entryContextMenu(_ entry: RemoteFileEntry) -> some View {
        if entry.isDirectory {
            Button("Open Folder") { controller.navigate(to: entry.fullPath) }
        } else {
            Button("Edit Inline") { controller.openInlineEditor(for: entry) }
            Button("Open in External Editor") { controller.openInExternalEditor(for: entry) }
            Button("Download…") { downloadEntry(entry) }
        }
        Divider()
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.fullPath, forType: .string)
        }
        Button("Rename…") {
            renameText = entry.name
            renamingEntry = entry
        }
        Button("Permissions (chmod)…") {
            chmodText = entry.octalPermissions
            chmodEntry = entry
        }
        Divider()
        Button("Compress (.tar.gz)") { controller.compress(entry: entry) }
        if entry.name.hasSuffix(".tar.gz") || entry.name.hasSuffix(".tgz") || entry.name.hasSuffix(".zip") || entry.name.hasSuffix(".tar") {
            Button("Extract Archive") { controller.decompress(entry: entry) }
        }
        Divider()
        Button("Delete", role: .destructive) {
            controller.delete(entry: entry, recursive: entry.isDirectory && controller.host.useRmRecursive)
        }
    }

    private func openEntry(_ entry: RemoteFileEntry) {
        if entry.isDirectory {
            controller.navigate(to: entry.fullPath)
        } else {
            controller.openInlineEditor(for: entry)
        }
    }

    private func pickUploadFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            controller.uploadFiles(urls: panel.urls)
        }
    }

    private func downloadEntry(_ entry: RemoteFileEntry) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = entry.name
        if panel.runModal() == .OK, let url = panel.url {
            controller.download(entry: entry, to: url)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handled = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    controller.uploadFiles(urls: [url])
                }
            }
        }
        return handled
    }
}

private struct SFTPTreeRow: View {
    let entry: RemoteFileEntry
    @ObservedObject var controller: SFTPController
    let onOpen: (RemoteFileEntry) -> Void
    let contextMenuBuilder: (RemoteFileEntry) -> AnyView

    @State private var isExpanded = false

    var body: some View {
        if entry.isDirectory {
            DisclosureGroup(isExpanded: $isExpanded) {
                if let children = controller.treeChildren[entry.fullPath] {
                    ForEach(controller.filteredSorted(children)) { child in
                        SFTPTreeRow(
                            entry: child,
                            controller: controller,
                            onOpen: onOpen,
                            contextMenuBuilder: contextMenuBuilder
                        )
                    }
                } else {
                    Text("Loading…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } label: {
                rowLabel
            }
            .onChange(of: isExpanded) { _, expanded in
                if expanded {
                    controller.loadTreeChildren(for: entry.fullPath)
                }
            }
            .contextMenu { contextMenuBuilder(entry) }
        } else {
            rowLabel
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onOpen(entry) }
                .contextMenu { contextMenuBuilder(entry) }
        }
    }

    private var rowLabel: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.iconName)
                .foregroundStyle(entry.iconColor)
            Text(entry.name)
                .lineLimit(1)
            Spacer()
            if !entry.isDirectory {
                Text(ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct TransferQueueBar: View {
    let transfers: [TransferItem]
    let onStart: (UUID) -> Void
    let onStartAll: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                if transfers.contains(where: { $0.status == .paused }) {
                    Button("Start All") {
                        onStartAll()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
                ForEach(transfers.prefix(6)) { t in
                    HStack(spacing: 6) {
                        Image(systemName: t.direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                            .foregroundStyle(t.status == .completed ? .green : Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                            switch t.status {
                            case .paused:
                                HStack(spacing: 6) {
                                    Text("Queued").font(.caption2).foregroundStyle(.secondary)
                                    Button("Start") { onStart(t.id) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                }
                            case .running:
                                ProgressView(value: t.progress)
                                    .frame(width: 90)
                            case .completed:
                                Text("Done").font(.caption2).foregroundStyle(.secondary)
                            case .failed(let msg):
                                Text(msg).font(.caption2).foregroundStyle(.red).lineLimit(1)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }
}

// MARK: - Local File Pane (Dual-Pane SFTP)

private struct LocalFilePaneView: View {
    let onUpload: (URL) -> Void

    @State private var currentDir: URL = FileManager.default.homeDirectoryForCurrentUser
    @State private var items: [URL] = []
    @State private var showHidden = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("LOCAL")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.14))
                    .clipShape(Capsule())

                Button {
                    currentDir = currentDir.deletingLastPathComponent()
                    reload()
                } label: {
                    Image(systemName: "arrow.up")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)

                Text(currentDir.path)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)

                Spacer()

                Toggle(isOn: $showHidden) {
                    Image(systemName: "eye")
                }
                .toggleStyle(.button)
                .controlSize(.mini)
                .onChange(of: showHidden) { _, _ in reload() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)

            Divider()

            List {
                ForEach(items, id: \.self) { url in
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    HStack(spacing: 8) {
                        Image(systemName: isDir ? "folder.fill" : "doc.fill")
                            .foregroundStyle(isDir ? .blue : .secondary)
                        Text(url.lastPathComponent)
                            .lineLimit(1)
                        Spacer()
                        if !isDir {
                            Button("Upload →") {
                                onUpload(url)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if isDir {
                            currentDir = url
                            reload()
                        } else {
                            onUpload(url)
                        }
                    }
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        let raw = (try? FileManager.default.contentsOfDirectory(
            at: currentDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: showHidden ? [] : [.skipsHiddenFiles]
        )) ?? []
        items = raw.sorted { a, b in
            let aDir = (try? a.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let bDir = (try? b.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if aDir != bDir { return aDir }
            return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
        }
    }
}

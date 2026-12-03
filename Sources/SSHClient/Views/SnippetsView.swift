import SwiftUI

struct SnippetsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var workspace: WorkspaceManager

    @State private var searchText = ""
    @State private var showEditor = false
    @State private var editingSnippet: CommandSnippet?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Command Snippets")
                    .font(.title2.bold())
                Spacer()
                TextField("Search snippets…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                Button {
                    editingSnippet = nil
                    showEditor = true
                } label: {
                    Label("New Snippet", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)

            Divider()

            List {
                ForEach(store.data.snippets.filter {
                    searchText.isEmpty
                        || $0.name.localizedCaseInsensitiveContains(searchText)
                        || $0.command.localizedCaseInsensitiveContains(searchText)
                        || $0.category.localizedCaseInsensitiveContains(searchText)
                }) { snippet in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(snippet.name).font(.headline)
                                Text(snippet.category)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                            Text(snippet.command)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Run in Terminal") {
                            workspace.runSnippet(snippet)
                            workspace.isShowingHome = false
                        }
                        .disabled(workspace.focusedSession == nil)

                        Button("Edit") {
                            editingSnippet = snippet
                            showEditor = true
                        }
                        Button("Delete", role: .destructive) {
                            store.data.snippets.removeAll { $0.id == snippet.id }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            SnippetEditorSheet(existing: editingSnippet)
        }
    }
}

private struct SnippetEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore

    let existing: CommandSnippet?

    @State private var name = ""
    @State private var category = "General"
    @State private var command = ""
    @State private var autoExecute = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "New Snippet" : "Edit Snippet")
                .font(.title3.bold())
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            TextField("Category", text: $category).textFieldStyle(.roundedBorder)
            TextEditor(text: $command)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
            Toggle("Press Enter automatically when run", isOn: $autoExecute)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    let item = CommandSnippet(
                        id: existing?.id ?? UUID(),
                        name: name,
                        command: command,
                        category: category.isEmpty ? "General" : category,
                        autoExecute: autoExecute
                    )
                    if let idx = store.data.snippets.firstIndex(where: { $0.id == item.id }) {
                        store.data.snippets[idx] = item
                    } else {
                        store.data.snippets.append(item)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.isEmpty || command.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 440)
        .onAppear {
            if let existing {
                name = existing.name
                category = existing.category
                command = existing.command
                autoExecute = existing.autoExecute
            }
        }
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct KeysView: View {
    @EnvironmentObject var store: AppStore

    @State private var showGenerateSheet = false
    @State private var showImportSheet = false
    @State private var viewingKey: SSHKeyItem?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("SSH Key Vault")
                    .font(.title2.bold())
                Spacer()
                Button {
                    showImportSheet = true
                } label: {
                    Label("Import Private Key", systemImage: "square.and.arrow.down")
                }
                Button {
                    showGenerateSheet = true
                } label: {
                    Label("Generate Key Pair", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)

            Divider()

            if store.data.keys.isEmpty {
                ContentUnavailableView {
                    Label("No SSH Keys", systemImage: "key.fill")
                } description: {
                    Text("Generate an Ed25519, ECDSA, or RSA key pair, or import an existing private key into your Keychain Vault.")
                } actions: {
                    Button("Generate Key Pair") { showGenerateSheet = true }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.data.keys) { key in
                        HStack(spacing: 12) {
                            Image(systemName: "key.horizontal.fill")
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(key.name).font(.headline)
                                    Text(key.algorithm.rawValue)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15))
                                        .clipShape(Capsule())
                                    if key.hasPassphrase {
                                        Image(systemName: "lock.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(key.fingerprint)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Copy Public Key") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(key.publicKey, forType: .string)
                            }
                            Button("View") { viewingKey = key }
                            Button("Delete", role: .destructive) {
                                store.deleteKey(key)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .sheet(isPresented: $showGenerateSheet) {
            KeyGeneratorSheet()
        }
        .sheet(isPresented: $showImportSheet) {
            ImportKeySheet()
        }
        .sheet(item: $viewingKey) { key in
            KeyDetailSheet(key: key)
        }
    }
}

struct KeyGeneratorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore

    @State private var name = "My SSH Key"
    @State private var algorithm: SSHKeyAlgorithm = .ed25519
    @State private var comment = "\(NSUserName())@mac"
    @State private var passphrase = ""
    @State private var isGenerating = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Generate SSH Key Pair")
                .font(.title3.bold())

            Form {
                TextField("Key Name", text: $name)
                Picker("Algorithm", selection: $algorithm) {
                    ForEach(SSHKeyAlgorithm.allCases) { algo in
                        Text(algo.rawValue).tag(algo)
                    }
                }
                TextField("Comment", text: $comment)
                SecureField("Passphrase (optional)", text: $passphrase)
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button(isGenerating ? "Generating…" : "Generate & Save") {
                    generate()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isGenerating || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 440)
    }

    private func generate() {
        isGenerating = true
        errorMessage = nil
        Task {
            do {
                let pair = try await SSHKeyService.generateKeyPair(
                    algorithm: algorithm,
                    comment: comment,
                    passphrase: passphrase
                )
                let item = SSHKeyItem(
                    name: name.trimmingCharacters(in: .whitespaces),
                    algorithm: algorithm,
                    comment: comment,
                    publicKey: pair.publicKey,
                    fingerprint: pair.fingerprint,
                    hasPassphrase: !passphrase.isEmpty
                )
                store.addKey(item, privateKey: pair.privateKey, passphrase: passphrase.isEmpty ? nil : passphrase)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isGenerating = false
            }
        }
    }
}

private struct ImportKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: AppStore

    @State private var name = "Imported Key"
    @State private var privateKeyText = ""
    @State private var passphrase = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Import Private Key")
                    .font(.title3.bold())
                Spacer()
                Button("Choose File…") { pickFile() }
            }

            TextField("Key Name", text: $name)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $privateKeyText)
                .font(.system(size: 11, design: .monospaced))
                .frame(height: 180)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

            SecureField("Passphrase (if encrypted)", text: $passphrase)
                .textFieldStyle(.roundedBorder)

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Import") { performImport() }
                    .buttonStyle(.borderedProminent)
                    .disabled(privateKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 500)
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            privateKeyText = content
            if name == "Imported Key" {
                name = url.lastPathComponent
            }
        }
    }

    private func performImport() {
        errorMessage = nil
        Task {
            do {
                let info = try await SSHKeyService.inspectPrivateKey(
                    rawPrivateKey: privateKeyText,
                    passphrase: passphrase.isEmpty ? nil : passphrase
                )
                let item = SSHKeyItem(
                    name: name.trimmingCharacters(in: .whitespaces),
                    algorithm: info.algorithm,
                    comment: "",
                    publicKey: info.publicKey,
                    fingerprint: info.fingerprint,
                    hasPassphrase: !passphrase.isEmpty
                )
                store.addKey(item, privateKey: privateKeyText, passphrase: passphrase.isEmpty ? nil : passphrase)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct KeyDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let key: SSHKeyItem

    private var privateKeyText: String {
        KeychainService.shared.loadPrivateKey(for: key.id)?.privateKey ?? "(Unavailable)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(key.name).font(.title3.bold())
                Spacer()
                Button("Close") { dismiss() }
            }
            Text("Fingerprint: \(key.fingerprint)")
                .font(.system(.caption, design: .monospaced))

            Text("Public Key").font(.caption.bold())
            Text(key.publicKey)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            Text("Private Key (Stored locally in Keychain)").font(.caption.bold())
            ScrollView {
                Text(privateKeyText)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .background(Color.secondary.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .frame(height: 180)
        }
        .padding(18)
        .frame(width: 540)
    }
}

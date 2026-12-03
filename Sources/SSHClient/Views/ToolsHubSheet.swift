import SwiftUI

struct ToolsHubSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSection = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Tools & Utilities")
                    .font(.headline)
                Spacer()
                Picker("", selection: $selectedSection) {
                    Text("Network Tools").tag(0)
                    Text("SSH Keys").tag(1)
                    Text("Port Tunnels").tag(2)
                    Text("Snippets").tag(3)
                }
                .pickerStyle(.segmented)
                .frame(width: 430)
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding(12)
            .background(.bar)

            Divider()

            Group {
                switch selectedSection {
                case 0: ToolsView()
                case 1: KeysView()
                case 2: TunnelsView()
                default: SnippetsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, minHeight: 560)
    }
}

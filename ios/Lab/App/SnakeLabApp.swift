import AppMatch
import SwiftUI

@main
struct SnakeLabApp: App {
    @State private var model = LabModel()

    var body: some Scene {
        WindowGroup { LabView(model: model) }
    }
}

struct LabView: View {
    @Bindable var model: LabModel
    @State private var askRemove = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Filter", selection: $model.mode) {
                        ForEach(LabMode.allCases, id: \.self) { Text($0.title) }
                    }
                    .disabled(model.running)
                    Button(model.running ? "Stop" : "Start") {
                        Task { if model.running { await model.stop() } else { await model.start() } }
                    }
                } footer: {
                    Text(model.message.isEmpty
                        ? "Turn the real Snake off first: only one VPN runs at a time. Start clears the last results."
                        : model.message)
                }
                Section {
                    Button("Open 20 Test Connections") { Task { await model.burst(withSafari: false) } }
                    Button("The Same, with Safari") { Task { await model.burst(withSafari: true) } }
                } footer: {
                    Text("To \(LabModel.site). Then use your other apps for a few minutes.")
                }
                .disabled(!model.running)
                Section("Results") {
                    Text(model.text).font(.footnote.monospaced()).textSelection(.enabled)
                    ShareLink("Share Results", item: model.text)
                }
                Section {
                    Button("Remove from This iPhone", role: .destructive) { askRemove = true }
                } footer: {
                    Text("The results name apps, but no sites. The list of sites stays on this iPhone and goes with the app.")
                }
            }
            .disabled(model.busy)
            .navigationTitle("Snake Lab")
            .confirmationDialog("Remove the test filter and VPN?", isPresented: $askRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { Task { await model.remove() } }
            }
            .task {
                await model.load()
                while !Task.isCancelled {
                    model.refresh()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
    }
}

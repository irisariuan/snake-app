import SnakeMobile
import SwiftUI

/// Asks DNS about a name, and shows what the core reported lately.
struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var log = HelperLog()
    /// Why the log cannot be read.
    @State private var problem: String?

    var body: some View {
        Form {
            LookupSections()
            Section {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else if log.lines.isEmpty {
                    Text("Nothing yet.").foregroundStyle(.secondary)
                }
                ForEach(log.lines.reversed()) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.text).font(.callout).textSelection(.enabled)
                        Text(line.time, format: .dateTime.month().day().hour().minute().second())
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Log")
            } footer: {
                if model.computer == nil {
                    Text("What Snake did since the VPN was turned on, the newest first. It can name your tunnels and servers, but never the sites you visit. It is kept in memory only.")
                } else {
                    Text("What the helper did lately, the newest first. It can name your tunnels and servers, but never the sites you visit. It is kept in memory only.")
                }
            }
        }
        .navigationTitle(model.title(tr("Diagnostics")))
        .navigationBarTitleDisplayMode(.inline)
        .reads(.settings, of: model)
        .toolbar {
            ToolbarItem {
                ShareLink(item: log.text) { Label("Share Log", systemImage: "square.and.arrow.up") }
                    .disabled(log.lines.isEmpty)
            }
        }
        .polling { await read() }
    }

    private func read() async {
        do {
            let new = try await model.helper.logs(after: log.last)
            log.add(new)
            problem = nil
        } catch {
            // Leaving the page is no failure.
            if !Task.isCancelled { problem = model.reason(error) }
        }
    }
}

/// The question for DNS and its answer.
private struct LookupSections: View {
    @Environment(AppModel.self) private var model
    @State private var question = LookupQuestion()
    @State private var answer: LookupAnswer?
    @State private var complaint: String?
    @State private var working = false
    /// Counts the questions: only the newest one's answer is shown.
    @State private var asked = 0

    var body: some View {
        Section {
            TextField("Name or address", text: $question.name, prompt: Text("example.com"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.search)
                .onSubmit { run() }
            Picker("Type", selection: $question.type) {
                ForEach(LookupQuestion.types, id: \.self) { Text(verbatim: $0).tag($0) }
            }
            Picker("Send It", selection: $question.via) {
                Text("Where Your Policies Say").tag("")
                Text("Directly").tag(LookupQuestion.direct)
                ForEach(model.config.tunnels) { t in Text("Through “\(t.label)”").tag(t.id) }
            }
            TextField("DNS Server (Automatic)", text: $question.server)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.numbersAndPunctuation)
                .onSubmit { run() }
            Button {
                run()
            } label: {
                HStack {
                    Text("Look Up")
                    Spacer()
                    if working { ProgressView() }
                }
            }
            .disabled(question.trimmed.name.isEmpty || working)
        } header: {
            Text("Look Up a Name")
        } footer: {
            if question.via == LookupQuestion.direct {
                Text("Sent past your tunnels: the network and its DNS server see the name.")
            } else {
                Text("An address gives the name it belongs to. The DNS server is an address; left empty, it is the network’s, or through a tunnel the tunnel’s.")
            }
        }
        // An answer is about what was asked.
        .onChange(of: question) {
            asked += 1
            (answer, complaint, working) = (nil, nil, false)
        }
        if let complaint {
            Section { Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        }
        if let answer {
            Section {
                if let problem = answer.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                }
                ForEach(Array(answer.records.enumerated()), id: \.offset) { _, r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(r.type)  \(r.data)").textSelection(.enabled)
                        Text(verbatim: "\(r.name) · \(r.keep)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Answer")
            } footer: {
                Text(answer.way(tunnelName: model.tunnelName))
            }
        }
    }

    private func run() {
        let q = question.trimmed
        guard !q.name.isEmpty, !working else { return }
        asked += 1
        let mine = asked
        (answer, complaint, working) = (nil, nil, true)
        Task {
            do {
                let got = try await model.helper.lookup(q)
                guard mine == asked else { return }
                answer = got
            } catch {
                guard mine == asked else { return }
                complaint = model.reason(error).sentence
            }
            working = false
        }
    }
}

#if canImport(SwiftUI)
import SwiftUI

// The lists of encrypted DNS servers (DNSLists.swift), the same on the Mac and
// the iPhone.

extension DNSLists.Kind {
    var title: String {
        switch self {
        case .names: tr("Server Names")
        case .addresses: tr("Server Addresses")
        case .canary: tr("Turn-Off Names")
        }
    }

    var note: String {
        switch self {
        case .names: tr("Host names of DNS over HTTPS servers, one per line. Names below them count too.")
        case .addresses: tr("Addresses and ranges of servers that answer DNS over HTTPS, one per line, such as 1.1.1.1 or 9.9.9.0/24. Do not add addresses that websites use as well: they would stop working.")
        case .canary: tr("Browsers and systems turn their own encrypted DNS off when these names do not exist. They are answered “no such name” while that switch is on. One per line.")
        }
    }
}

/// What the switch about Firefox and iCloud Private Relay answers.
public struct CanaryNote: View {
    private let names: [String]

    public init(_ c: ClientConfig) {
        names = c.dnsLists?.canaryDomains?.filter { !$0.hasPrefix("#") } ?? EncryptedDNS.canaryNames
    }

    public var body: some View {
        if names.isEmpty {
            Text("The list of these names is empty, so this does nothing.")
        } else {
            Text("Answers \(names.prefix(4).joined(separator: ", ") + (names.count > 4 ? "…" : "")) with \"no such name\".")
        }
    }
}

/// Opens the lists, in a section about encrypted DNS.
public struct DNSListsButton: View {
    private let host: any FollowHost
    /// Wraps the sheet (the iPhone's holds alerts back).
    private let sheet: (AnyView) -> AnyView
    @State private var open = false

    public init(host: any FollowHost, sheet: @escaping (AnyView) -> AnyView = { $0 }) {
        self.host = host
        self.sheet = sheet
    }

    public var body: some View {
        let known = host.status?.knows("dns_lists") ?? true
        VStack(alignment: .leading, spacing: 4) {
            Button("Edit Blocked DNS Servers…") { open = true }.disabled(!known)
            if !known {
                Text(verbatim: tr("The Snake that runs the policies is older and would not keep this. Update it first."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $open) { sheet(AnyView(DNSListsEditor(host: host))) }
    }
}

struct DNSListsEditor: View {
    let host: any FollowHost
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DNSListsDraft?
    @State private var kind = DNSLists.Kind.names
    @State private var complaint: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                if draft != nil {
                    Section {
                        Picker("List", selection: $kind) {
                            ForEach(DNSLists.Kind.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        TextEditor(text: Binding(get: { draft?.texts[kind] ?? "" }, set: { draft?.texts[kind] = $0 }))
                            .font(.body.monospaced())
                            .frame(minHeight: 260)
                            .asTyped()
                            .accessibilityLabel(kind.title)
                            // Its own box for each list, so that undo does not mix them.
                            .id(kind)
                        HStack {
                            Text(verbatim: state).foregroundStyle(.secondary)
                            Spacer()
                            Button("Use Built-In List") { draft?.usePreset(kind) }.disabled(draft?.isPreset(kind) != false)
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: kind.note)
                            Text("A line that starts with # is off. The built-in list is updated with Snake; a list you changed stays as you wrote it.")
                        }
                    }
                } else if complaint == nil {
                    ProgressView()
                }
                if let complaint {
                    Section { Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
            }
            .navigationTitle("Blocked DNS Servers")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(draft == nil || saving) }
            }
            .asSheet()
        }
        .task {
            guard draft == nil else { return }
            do { draft = DNSListsDraft(host.config.dnsLists, preset: try await host.helper.presetDNSLists()) } catch { complaint = error.localizedDescription }
        }
    }

    private var state: String {
        guard let draft else { return "" }
        let n = draft.count(kind)
        return draft.isPreset(kind) ? tr("Built-in list. Entries: \(n)") : tr("Your own list. Entries: \(n)")
    }

    private func save() {
        guard let changed = draft?.changed else { return dismiss() }
        (saving, complaint) = (true, nil)
        let host = host, helper = host.helper
        Task {
            defer { saving = false }
            do {
                // The helper on this device says at once what is wrong with a
                // line, while it can still be corrected here.
                let checked = try await helper.checkDNSLists(changed)
                host.change(tr("Saving the blocked DNS servers")) { DNSListsDraft.put(checked, of: changed, in: &$0) }
                dismiss()
            } catch {
                complaint = error.localizedDescription
            }
        }
    }
}
#endif

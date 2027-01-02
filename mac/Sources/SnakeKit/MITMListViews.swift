#if canImport(SwiftUI)
import SwiftUI

// MITM rule lists (MITMLists.swift), the same on the Mac and the iPhone.

extension MITMList {
    /// Its name for the screen: other devices may have written it.
    var shownName: String { String(name.prefix(100)).escapingControls }
}

/// The MITM lists on the Rule Lists page, as rows among the other lists. The
/// page shows the editor.
public struct MITMListRows: View {
    private let host: any FollowHost
    private let checks: MITMListChecks
    /// A sheet or a question of these rows is open.
    @Binding private var open: Bool
    /// Wraps the sheet about a new version (the iPhone's holds alerts back).
    private let sheet: (AnyView) -> AnyView
    private let edit: (MITMListDraft) -> Void

    public init(host: any FollowHost, checks: MITMListChecks, open: Binding<Bool>, sheet: @escaping (AnyView) -> AnyView = { $0 }, edit: @escaping (MITMListDraft) -> Void) {
        self.host = host
        self.checks = checks
        _open = open
        self.sheet = sheet
        self.edit = edit
    }

    public var body: some View {
        ForEach(host.config.mitmLists, id: \.name) { l in
            MITMListRow(host: host, checks: checks, list: l, open: $open, sheet: sheet) { edit(MITMListDraft(list: l, old: l.name)) }
        }
        .disabled(!host.takesMITMLists)
    }
}

/// What there is to know about the MITM lists, below all lists.
public struct MITMListsNote: View {
    private let host: any FollowHost
    public init(host: any FollowHost) { self.host = host }

    public var body: some View {
        if !host.config.mitmLists.isEmpty {
            if !host.knowsMITMLists {
                Text("The Snake that runs the policies is older and would not keep changes of lists for the MITM tab. Update it first.")
            } else if !host.takesMITMLists {
                Text("Lists for the MITM tab can be changed only on \(host.here) itself.")
            }
            Text("A list for the MITM tab with a web address is looked at about once a day while this app is open. A new version waits for your yes, unless you accept incoming MITM rules in the settings.")
        }
    }
}

extension FollowHost {
    var knowsMITMLists: Bool { status?.knows("mitm_lists") ?? true }
    /// MITM lists can be added and changed: another computer takes them only
    /// from itself.
    public var takesMITMLists: Bool { knowsMITMLists && !isElsewhere }
}

/// In the editor of a new list: the tab of a policy that it is for.
public struct ListKindRow: View {
    private let isMITM: Bool
    private let change: () -> String?
    @State private var refused: String?
    /// Drawn anew after each refusal, or the picker keeps what was chosen.
    @State private var asked = 0

    /// - Parameter change: answers why it stays as it is; nil: it changed.
    public init(isMITM: Bool, change: @escaping () -> String?) {
        self.isMITM = isMITM
        self.change = change
    }

    public var body: some View {
        Picker(selection: Binding(get: { isMITM }, set: { if $0 != isMITM { (refused, asked) = (change(), asked + 1) } })) {
            Text("Rules Tab").tag(false)
            Text("MITM Tab").tag(true)
        } label: {
            Text("Used In")
            Text("The tab of a policy where you choose this list.")
        }
        .id(asked)
        if let refused {
            Label(refused, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
        }
    }
}

/// A list. Each has its own sheet and question: a row that is scrolled away
/// cannot show one for the others.
private struct MITMListRow: View {
    let host: any FollowHost
    let checks: MITMListChecks
    let list: MITMList
    @Binding var open: Bool
    let sheet: (AnyView) -> AnyView
    let edit: () -> Void
    @State private var reviewing = false
    @State private var deleting = false
    @State private var asked: KeepHereQuestion?

    private var unused: Bool { host.config.policies(usingMITMList: list.name).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button(action: edit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: list.shownName)
                        Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
                        if let words = checks.words(for: list) { Text(verbatim: words).font(.caption).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if checks.working.contains(list.name) { ProgressView().controlSize(.small) }
                Menu("More", systemImage: "ellipsis.circle") { actions }
                    .labelStyle(.iconOnly)
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
            if list.waiting != nil {
                HStack {
                    Label(tr("A new version waits for your yes."), systemImage: "hand.raised").font(.callout)
                    Spacer()
                    Button("Review…") { reviewing = true }.buttonStyle(.bordered)
                }
            }
        }
        .contextMenu { actions }
        .sheet(isPresented: $reviewing) { sheet(AnyView(MITMUpdateReview(host: host, list: list))) }
        .confirmationDialog("Delete the rule list “\(list.shownName)”?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        }
        .asksToKeepHere($asked, host: host)
        .onChange(of: reviewing || deleting || asked != nil) { open = reviewing || deleting || asked != nil }
        // The list was deleted elsewhere meanwhile.
        .onDisappear { if reviewing || deleting || asked != nil { open = false } }
    }

    @ViewBuilder private var actions: some View {
        Button("Edit…", action: edit)
        if list.source != nil {
            Button("Refresh") {
                let (host, checks, list) = (host, checks, list)
                Task { await checks.look(at: list, host) }
            }
            .disabled(checks.working.contains(list.name))
        }
        KeepHereButton(host: host, item: list.synced, name: list.shownName, asked: $asked)
        Divider()
        Button("Delete…", role: .destructive) { deleting = true }.disabled(!unused)
    }

    private var detail: String {
        let users = host.config.policies(usingMITMList: list.name)
        var parts = [list.count == 1 ? tr("1 MITM rule") : tr("\(list.count) MITM rules")]
        switch users.count {
        case 0: parts.append(tr("no policy uses it"))
        case 1: parts.append(tr("used by “\(users[0].name)”"))
        default: parts.append(tr("used by \(users.count) policies"))
        }
        if let site = list.site { parts.append(tr("from \(site)")) }
        if let tag = host.keepsHere(list.synced) { parts.append(tag) }
        return parts.joined(separator: " · ")
    }

    private func delete() {
        guard unused else {
            host.listRefused(tr("A policy uses the rule list “\(list.name)” now, so it stays."))
            return
        }
        checks.said[list.name] = nil
        host.change(tr("Deleting the rule list “\(list.name)”")) { _ = $0.removeMITMList(list.name) }
    }
}

/// What a new version of a list changes, for the person's yes.
struct MITMUpdateReview: View {
    let host: any FollowHost
    let list: MITMList
    @Environment(\.dismiss) private var dismiss
    private let changes: MITMChanges
    /// How many lines of each kind show.
    @State private var most = 300

    init(host: any FollowHost, list: MITMList) {
        self.host = host
        self.list = list
        changes = list.changes
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Snake uses the version you have until you choose. The rules decide whose secure traffic Snake can read and change.")
                    if changes.opened > 0 {
                        Label(tr("It no longer leaves everything alone that your version does: see the removed lines with !."), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    if changes.reordered { Text("The order of the rules is different, or how often one is there: see the whole new version below.") }
                    HStack {
                        Button("Use New Version") { answer(true) }.buttonStyle(.borderedProminent)
                        Button("Keep Mine") { answer(false) }.buttonStyle(.bordered)
                    }
                }
                lines(tr("Added Lines"), changes.added, "plus.circle.fill", .green)
                lines(tr("Removed Lines"), changes.removed, "minus.circle.fill", .red)
                if changes.reordered { lines(tr("Rules"), list.waiting?.lines ?? [], "circle.fill", .secondary) }
            }
            .navigationTitle(list.shownName)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .asSheet()
        }
    }

    @ViewBuilder private func lines(_ title: String, _ lines: [String], _ symbol: String, _ color: Color) -> some View {
        if !lines.isEmpty {
            Section("\(title) (\(lines.count))") {
                ForEach(0..<min(lines.count, most), id: \.self) { i in
                    // Whole, however long: this is what the person says yes to.
                    Label { Text(verbatim: lines[i].escapingControls).font(.callout.monospaced()) } icon: {
                        Image(systemName: symbol).foregroundStyle(color)
                    }
                }
                if lines.count > most { Button("Show All (\(lines.count))") { most = .max } }
            }
        }
    }

    private func answer(_ yes: Bool) {
        let (name, mark) = (list.name, list.waiting?.mark ?? "")
        // Only to what is on the screen: another version may wait by now.
        var c = host.config
        if c.answerMITMList(name, mark: mark, yes: yes) {
            host.change(tr("Saving the rule list “\(name)”")) { _ = $0.answerMITMList(name, mark: mark, yes: yes) }
        } else {
            host.listRefused(tr("The list was changed meanwhile. Look at it again."))
        }
        dismiss()
    }
}

/// A list's name, address and rules. `editor` is the app's box for MITM rules.
public struct MITMListEditor<Editor: View>: View {
    @Environment(\.dismiss) private var dismiss
    private let host: any FollowHost
    private let editor: (Binding<String>) -> Editor
    @State private var draft: MITMListDraft
    @State private var rules: String
    @State private var complaint: String?
    /// The configuration the draft was made from.
    @State private var base: ClientConfig?
    @State private var keep = KeepHere()
    private let long: Bool
    /// The rules of a long list show.
    @State private var all = false
    /// Makes a new list one of the other kind (OpenList.change).
    private let change: ((_ name: String, _ source: String?, _ text: String?) -> String?)?

    public init(host: any FollowHost, draft: MITMListDraft, change: ((String, String?, String?) -> String?)? = nil, @ViewBuilder editor: @escaping (Binding<String>) -> Editor) {
        self.host = host
        self.editor = editor
        self.change = change
        _draft = State(initialValue: draft)
        long = draft.list.tooLongToEdit
        _rules = State(initialValue: draft.list.tooLongToEdit ? "" : draft.list.text)
    }

    public var body: some View {
        NavigationStack {
            Form {
                if let change {
                    Section { ListKindRow(isMITM: true) { change(draft.list.name, draft.list.source, long ? nil : rules) } }
                }
                Section {
                    TextField("Name", text: $draft.list.name)
                    TextField("Web Address (Optional)", text: Binding(get: { draft.list.source ?? "" }, set: { draft.list.source = $0 })).asTyped()
                } footer: {
                    Text("With a web address, Snake looks for a new version about once a day. It waits for your yes, unless you accept incoming MITM rules in the settings.")
                }
                KeepHereSection(host: host, item: draft.old.map(SyncedItem.mitmList), name: draft.old ?? "", mark: $draft.list.onlyHere, keep: $keep)
                Section {
                    if long {
                        Text("This list has \(draft.list.count) rules, too many to edit here.").foregroundStyle(.secondary)
                        // Still to be seen before the yes.
                        if all {
                            // Rows of the form, which are made as they are scrolled to.
                            ForEach(draft.list.lines.indices, id: \.self) { i in
                                Text(verbatim: draft.list.lines[i].escapingControls).font(.callout.monospaced())
                            }
                        } else {
                            Button("Show the Rules") { all = true }
                        }
                    } else {
                        editor($rules)
                    }
                    if let note = draft.note {
                        Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Rules")
                } footer: {
                    Text("One rule per line, as in the MITM tab of a policy. !name leaves a site alone in every policy that uses this list. Read a list from the web before you save it: its rules decide whose secure traffic Snake can read and change.")
                }
                if let complaint {
                    Section { Label(complaint, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
            }
            .navigationTitle(draft.old == nil ? tr("New Rule List") : tr("Rule List"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(draft.list.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .asSheet()
        }
        .asksToKeepHere($keep, mark: $draft.list.onlyHere, host: host) { save() }
        .onAppear { if base == nil { base = host.editorBase() } }
    }

    private func save() {
        guard keep.isAnswered(host, draft.old.map(SyncedItem.mitmList), name: draft.old ?? "", mark: draft.list.onlyHere) else { return }
        if keep.takes {
            host.settle(.take, of: draft.old.map(SyncedItem.mitmList))
            return dismiss()
        }
        var typed = draft
        if !long { typed.list.lines = Lines.split(rules) }
        if let old = draft.old, let changed = host.changedElsewhere(&base, { c in
            var part = ClientConfig()
            // What waits is not edited here.
            part.mitmLists = c.mitmLists.filter { $0.name == old }.map {
                var l = $0
                (l.waiting, l.skipped) = (nil, nil)
                return l
            }
            return part
        }) {
            complaint = changed
            return
        }
        var c = host.config
        if let problem = c.saveMITMList(typed.list, replacing: draft.old) {
            complaint = problem
            return
        }
        // Shown at once; a refusal is undone with an alert.
        host.save(c, mitmList: typed, base: base)
        host.settle(keep.choice, of: draft.old.map(SyncedItem.mitmList), now: .mitmList(typed.list.name.trimmingCharacters(in: .whitespacesAndNewlines)))
        dismiss()
    }
}

/// The lists of a policy, in its MITM tab.
struct MITMListPicks: View {
    @Binding var policy: Policy
    let lists: [MITMList]
    let known: Bool

    var body: some View {
        // One that is gone still shows, to be switched off.
        let names = lists.map(\.name) + policy.mitmLists.filter { n in !lists.contains { $0.name == n } }
        Section {
            ForEach(names, id: \.self) { name in
                Toggle(isOn: Binding(get: { policy.mitmLists.contains(name) }, set: { policy.use($0, mitmList: name) })) {
                    Text(verbatim: MITMList(name: name).shownName)
                    if lists.first(where: { $0.name == name })?.waiting != nil { Text("A new version waits for your yes on the Rule Lists page.") }
                }
            }
            .disabled(!known)
        } header: {
            Text("MITM Rule Lists")
        } footer: {
            Text(!known ? tr("The Snake that runs the policies is older and would not keep this. Update it first.")
                : names.isEmpty ? tr("Rules that several policies share, or that follow a web address. Make one on the Rule Lists page.")
                : tr("Their rules count here like the ones above. Edit them on the Rule Lists page."))
        }
    }
}
#endif

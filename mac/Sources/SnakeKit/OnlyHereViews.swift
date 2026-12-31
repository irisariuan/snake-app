#if canImport(SwiftUI)
import SwiftUI
#if os(iOS)
import UIKit
#endif

// What the Mac and the iPhone show of things that are kept on this device
// (OnlyHere.swift).

/// What this device is called in these texts.
public enum ThisDevice {
    #if os(iOS)
    @MainActor private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    @MainActor static var only: String { isPad ? tr("Only on This iPad") : tr("Only on This iPhone") }
    @MainActor static var tag: String { isPad ? tr("only on this iPad") : tr("only on this iPhone") }
    #else
    @MainActor static var only: String { tr("Only on This Mac") }
    @MainActor static var tag: String { tr("only on this Mac") }
    #endif
}

/// What the person chose for the version that the other devices have.
public struct KeepHere: Equatable {
    /// `shareRest`: a folder, without what the others never had of what is in it.
    public enum Choice: Equatable { case keep, remove, share, shareRest, take, both }
    public var choice: Choice?
    /// What the editor asks now, and whether it saves after the answer.
    var asked: KeepHereQuestion?
    var saves = false

    public init() {}

    /// It becomes as the others have it: an editor saves nothing else then.
    public var takes: Bool { choice == .take }

    /// Whether an editor can save. Not when the draft came back with a mark and
    /// without its answer (a refused save), or a folder brings the mark: then it
    /// asks, and saves after that.
    /// - Parameters:
    ///   - item: nil: it is new.
    ///   - mark: the draft's own.
    ///   - folder: the one it is in now.
    @MainActor public mutating func isAnswered(_ host: any FollowHost, _ item: SyncedItem?, name: String, mark: Bool?, folder: String? = nil) -> Bool {
        guard choice == nil, host.canKeepHere, let item, host.config.isOwn(item), let sync = host.sync, !sync.isTaking(item) else { return true }
        let on = mark == true || host.keptFolder(folder) != nil
        guard on != host.config.isOnlyHere(item), let q = host.asks(item, name, on: on) else { return true }
        (asked, saves) = (q, true)
        return false
    }
}

/// Something to ask about before its place changes.
public struct KeepHereQuestion: Identifiable, Equatable {
    enum Kind: Equatable {
        /// It is to be only here, and the others have it.
        case keep
        /// It is to be on all devices, and is not the same there.
        case which
        /// It is a folder with these in it, which the others never had.
        case inside
    }

    public let id = UUID()
    let item: SyncedItem
    let name: String
    let kind: Kind
    /// What only this device has in the folder.
    let alone: [String]
}

extension SyncedItem {
    /// It can be there twice.
    fileprivate var canBeTwo: Bool {
        switch self {
        case .policy, .profile: true
        default: false
        }
    }
}

extension FollowHost {
    /// These devices sync, and things can be kept out of that.
    var showsKeepHere: Bool { sync?.isOn == true && sync?.sharesByExit == true }
    var canKeepHere: Bool { sync?.canKeepHere(status) == true }

    /// What a row says of it: only here, or how many of its rules are.
    public func keepsHere(_ item: SyncedItem?) -> String? {
        guard showsKeepHere, let item, let sync, config.isOwn(item) else { return nil }
        if sync.isOnlyHere(item, in: config) { return ThisDevice.tag }
        guard case .policy(let uid) = item, let p = config.policies.first(where: { $0.uid == uid }) else { return nil }
        if !sync.problems(ofSaved: p, in: config).isEmpty { return tr("changes not in iCloud") }
        let n = p.here.count
        return n == 0 ? nil : tr("+\(n) only here")
    }

    /// The folder that keeps all in it here.
    func keptFolder(_ folder: String?) -> String? { config.folderChain(folder).first { $0.onlyHere == true && $0.from == nil }?.name }

    /// The question before it is only here (or on all devices again); nil: there
    /// is none.
    func asks(_ item: SyncedItem, _ name: String, on: Bool) -> KeepHereQuestion? {
        guard let sync else { return nil }
        let all = config.within(item)
        if on { return all.contains(where: sync.isThere) ? KeepHereQuestion(item: item, name: name, kind: .keep, alone: []) : nil }
        let alone = all.filter { $0 != item && !sync.isThere($0) }.map(config.name)
        if sync.differs(item, in: config) { return KeepHereQuestion(item: item, name: name, kind: .which, alone: alone) }
        return alone.isEmpty ? nil : KeepHereQuestion(item: item, name: name, kind: .inside, alone: alone)
    }

    /// From a menu: does it, or gives the question to ask first.
    public func keepHere(_ item: SyncedItem, name: String) -> KeepHereQuestion? {
        let on = sync?.isOnlyHere(item, in: config) != true
        if let q = asks(item, name, on: on) { return q }
        keepHere(item, name: name, on ? .keep : .share)
        return nil
    }

    func keepHere(_ item: SyncedItem, name: String, _ choice: KeepHere.Choice) {
        if choice != .take {
            change(tr("Changing where “\(name)” is synced")) { c in
                if choice == .both { c.makeTwin(item) }
                else { mark(item, choice, in: &c) }
            }
        }
        settle(choice, of: item)
    }

    /// Marks it as chosen, with all that is in it.
    public func mark(_ item: SyncedItem, _ choice: KeepHere.Choice, in c: inout ClientConfig) {
        if choice == .shareRest, case .folder(let n) = item {
            c.share(folder: n) { sync?.isThere($0) == true }
        } else {
            c.setOnlyHere(item, choice == .keep || choice == .remove)
        }
    }

    /// Once an editor saved the item with its mark.
    /// - Parameters:
    ///   - was: what it was called before; nil: it is new.
    ///   - now: what it is called now, when that can change.
    public func settle(_ choice: KeepHere.Choice?, of was: SyncedItem?, now: SyncedItem? = nil) {
        guard let was, let choice, let sync else { return }
        let item = now ?? was
        switch choice {
        case .keep, .remove: sync.kept(item, was: was, in: config, removing: choice == .remove)
        case .take: sync.take(was, in: config)
        case .share, .shareRest: sync.shared(item, was: was, in: config)
        case .both: break
        }
    }
}

extension ClientConfig {
    /// The version here becomes a thing of its own, on all devices.
    mutating func makeTwin(_ item: SyncedItem) {
        switch item {
        case .policy(let u):
            for i in policies.indices where policies[i].uid == u { policies[i].makeTwin() }
        case .profile(let u):
            for i in profiles.indices where profiles[i].uid == u { profiles[i].makeTwin() }
        default: break
        }
    }
}

extension Policy {
    public mutating func makeTwin() { (uid, name, onlyHere) = (UUID().uuidString.lowercased(), tr("\(name) (other version)"), nil) }
}

extension Profile {
    public mutating func makeTwin() { (uid, name, onlyHere) = (UUID().uuidString.lowercased(), tr("\(name) (other version)"), nil) }
}

/// In an editor: whether the thing goes to the other devices.
public struct KeepHereSection: View {
    private let host: any FollowHost
    private let item: SyncedItem?
    private let name: String
    private let folder: String?
    @Binding private var mark: Bool?
    @Binding private var keep: KeepHere

    /// - Parameters:
    ///   - item: nil: it is new.
    ///   - folder: the one it is in.
    ///   - mark: the draft's own.
    ///   - keep: for `settle` after the save.
    public init(host: any FollowHost, item: SyncedItem?, name: String, folder: String? = nil, mark: Binding<Bool?>, keep: Binding<KeepHere>) {
        self.host = host
        self.item = item
        self.name = name
        self.folder = folder
        _mark = mark
        _keep = keep
    }

    private var outer: String? { host.keptFolder(folder) }
    /// Its version in iCloud is on its way here.
    private var waits: Bool { keep.choice == nil && item.map { host.sync?.isTaking($0) == true } ?? false }
    private var on: Bool { (mark == true || outer != nil) && !keep.takes && !waits }

    public var body: some View {
        if host.showsKeepHere, item.map(host.config.isOwn) ?? true {
            Section {
                Picker("Sync", selection: Binding(get: { on }, set: choose)) {
                    Text("All Devices").tag(false)
                    Text(verbatim: ThisDevice.only).tag(true)
                }
                .disabled(!host.canKeepHere || outer != nil)
                held
            } footer: {
                if !host.canKeepHere {
                    Text("The Snake that runs the policies is older and would not keep this. Update it first.")
                } else if let outer {
                    Text("Its folder “\(outer)” is kept on this device, with all in it.")
                } else if keep.takes {
                    Text("Once you save, this device takes the version in iCloud. Other changes made here are not kept.")
                } else if waits {
                    Text("This device takes the version in iCloud at the next sync. What you change here until then is not kept.")
                } else if on {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("It is not in iCloud. Your other devices do not see it, and a new device does not get it.")
                        if let item, host.sync?.isThere(item) == true {
                            Text("They go on with a version of their own. If you delete this one, theirs comes here.")
                        }
                        if isScript { Text("What it stores in iCloud still goes there, when you allowed it that.") }
                    }
                }
            }
        }
    }

    /// Why the others do not get its changes.
    @ViewBuilder private var held: some View {
        if !on, case .policy(let uid)? = item, let p = host.config.policies.first(where: { $0.uid == uid }), let sync = host.sync {
            ForEach(sync.problems(of: p, in: host.config), id: \.self) { problem in
                Label(problem.text, systemImage: "exclamationmark.icloud").foregroundStyle(.orange)
                if case .uses(let used, let name) = problem {
                    Button("Sync “\(name)” Too") { host.keepHere(used, name: name, .share) }
                }
            }
        }
    }

    private var isScript: Bool { if case .script? = item { true } else { false } }

    private func choose(_ new: Bool) {
        guard new != on else { return }
        // Back to what is saved: nothing changes.
        if let item, !waits, keep.choice != nil, new == host.config.isOnlyHere(item) {
            keep.choice = nil
            mark = new ? true : nil
        } else if let item, let q = host.asks(item, name, on: new) {
            (keep.asked, keep.saves) = (q, false)
        } else {
            keep.set(new ? .keep : .share, &mark)
        }
    }
}

extension KeepHere {
    mutating func set(_ new: Choice, _ mark: inout Bool?) {
        choice = new
        mark = switch new {
        case .keep, .remove, .take: true
        case .share, .shareRest, .both: nil
        }
    }
}

extension SyncProblem {
    public var text: String {
        switch self {
        case .uses(_, let name): tr("“\(name)” is only on this device, and this policy uses it. Your other devices keep the version of the policy that they have.")
        case .broader(.allSites): tr("Without the rules that are only on this device, the policy would take every site of its apps. Your other devices keep the version of the policy that they have.")
        case .broader(.allApps): tr("Without the apps that are only on this device, the policy would count for every app. Your other devices keep the version of the policy that they have.")
        case .broader(.mitm): tr("Without the rules that are only on this device, the MITM rules of the policy would count for traffic that no policy takes. Your other devices keep the version of the policy that they have.")
        case .broader(.tag(let name)): tr("A rule uses the app name “\(name)”, and the app with that name is only on this device. Your other devices keep the version of the policy that they have.")
        }
    }
}

extension Policy.Broader {
    /// Why an editor does not save it.
    var refusal: String {
        switch self {
        case .allSites: tr("On your other devices, this policy would take every site of its apps. Keep at least one site rule for all devices, or keep the whole policy only here.")
        case .allApps: tr("On your other devices, this policy would count for every app. Keep at least one app for all devices, or keep the whole policy only here.")
        case .mitm: tr("On your other devices, the MITM rules of this policy would count for traffic that no policy takes. Keep at least one site or app for all devices, or keep the whole policy only here.")
        case .tag(let name): tr("A rule for all devices uses the app name “\(name)”, and the app with that name is only on this device. Put that app above too, or keep the whole policy only here.")
        }
    }
}

extension FollowHost {
    /// Whether an editor shows boxes for rules that only this device has. With
    /// rules in them always: they count.
    public func showsRulesHere(_ p: Policy, _ here: RulesHereText) -> Bool {
        guard p.from == nil else { return false }
        return !here.isUnused || canKeepHere && p.onlyHere != true && keptFolder(p.folder) == nil
    }

    /// What such a box is called. Another computer's rules are that one's.
    public var rulesHereTitle: String { sync == nil ? tr("Only on \(here)") : ThisDevice.only }

    /// What keeps the rules of these boxes from being saved with `p`, which has
    /// those of the others.
    public func complaint(about here: RulesHereText, in p: Policy, was: Policy) -> String? {
        if Hiss.isHiss(p.domains), here.lines != here.lines.fitting {
            return tr("Rules in version 2 count together, so single ones cannot be only on this device. Take them out of that box, or keep the whole policy only here.")
        }
        if let problem = PolicyRules.problems(here.appLines).first ?? PolicyRules.problems(here.ruleLines).first { return "\(rulesHereTitle), \(problem)" }
        if here.goesOn(from: p) { return tr("The first rule that is only on this device reads as more of the last rule above it. Let it begin with a command of its own, such as if: or route:.") }
        guard canKeepHere, p.onlyHere != true, keptFolder(p.folder) == nil else { return nil }
        return here.added(to: p, was: was).broaderElsewhere(in: config)?.refusal
    }
}

/// Under a box of a policy's rules: the one for those of this device alone.
public struct RulesHereBox<Editor: View>: View {
    private let host: any FollowHost
    private let text: String
    private let editor: () -> Editor
    @State private var isOpen: Bool

    public init(host: any FollowHost, _ text: String, @ViewBuilder editor: @escaping () -> Editor) {
        self.host = host
        self.text = text
        self.editor = editor
        _isOpen = State(initialValue: !text.isEmpty)
    }

    public var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            editor()
            Text(verbatim: host.sync == nil ? tr("Added to the rules above on \(host.here) only.") : tr("Added to the rules above on this device. Your other devices do not get them."))
                .font(.caption)
                .foregroundStyle(.secondary)
        } label: {
            let n = RulesHereText.count(text)
            LabeledContent { Text(verbatim: n == 0 ? tr("None") : n == 1 ? tr("1 rule") : tr("\(n) rules")) } label: { Text(verbatim: host.rulesHereTitle) }
        }
    }
}

/// The same in a menu.
public struct KeepHereButton: View {
    private let host: any FollowHost
    private let item: SyncedItem?
    private let name: String
    @Binding private var asked: KeepHereQuestion?

    public init(host: any FollowHost, item: SyncedItem?, name: String, asked: Binding<KeepHereQuestion?>) {
        self.host = host
        self.item = item
        self.name = name
        _asked = asked
    }

    public var body: some View {
        if let title = host.keepHereTitle(item), let item {
            Button(title, systemImage: host.sync?.isOnlyHere(item, in: host.config) == true ? "icloud" : "icloud.slash") { asked = host.keepHere(item, name: name) }
        }
    }
}

extension FollowHost {
    /// What the menu's command is called; nil: there is none.
    public func keepHereTitle(_ item: SyncedItem?) -> String? {
        guard let item, canKeepHere, let sync, config.isOwn(item) else { return nil }
        guard sync.isOnlyHere(item, in: config) else { return ThisDevice.only }
        // With its folder.
        let outer: String? = switch item {
        case .policy(let u): config.policies.first { $0.uid == u }?.folder
        case .folder(let n): config.folders.first { $0.name == n }?.parent
        default: nil
        }
        return config.folderChain(outer).contains { $0.onlyHere == true } ? nil : tr("Sync on All Devices")
    }
}

private struct AsksToKeepHere: ViewModifier {
    @Binding var asked: KeepHereQuestion?
    let host: any FollowHost
    let answer: (KeepHereQuestion, KeepHere.Choice) -> Void

    private var title: String {
        guard let q = asked else { return "" }
        return switch q.kind {
        case .keep: tr("Keep “\(q.name)” only on this device?")
        case .which: tr("Which “\(q.name)” should all devices have?")
        case .inside: tr("Sync all that is in “\(q.name)” too?")
        }
    }

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }),
                                   titleVisibility: .visible, presenting: asked) { q in
            buttons(q)
            Button("Cancel", role: .cancel) {}
        } message: { Text(verbatim: message($0)) }
    }

    @ViewBuilder private func buttons(_ q: KeepHereQuestion) -> some View {
        switch q.kind {
        case .keep:
            Button("Keep It There Too") { answer(q, .keep) }
            if used(q).isEmpty { Button("Remove It There", role: .destructive) { answer(q, .remove) } }
        case .which:
            Button("Use This Device’s Everywhere") { answer(q, q.alone.isEmpty ? .share : .shareRest) }
            Button("Use the One in iCloud") { answer(q, .take) }
            if q.item.canBeTwo { Button("Keep Both") { answer(q, .both) } }
        case .inside:
            Button("Sync Them Too") { answer(q, .share) }
            Button("Keep Them Only Here") { answer(q, .shareRest) }
        }
    }

    private func used(_ q: KeepHereQuestion) -> [String] { host.sync?.usedThere(q.item) ?? [] }

    private func message(_ q: KeepHereQuestion) -> String {
        let names = (q.kind == .keep ? used(q) : q.alone).map { "“\($0)”" }.formatted(.list(type: .and))
        switch q.kind {
        case .keep:
            let there = tr("Your other devices have it too. They can keep their version and go on sharing it, and what you change here stays here.")
            return names.isEmpty ? there : there + "\n\n" + tr("It cannot be removed there: \(names) use it.")
        case .which:
            let differs = tr("It is not the same here and in iCloud.")
            return names.isEmpty ? differs : differs + "\n\n" + tr("Only this device has \(names). That stays so.")
        case .inside:
            return tr("Only this device has \(names).")
        }
    }
}

extension View {
    /// The question of a menu before the thing is kept here, or synced again.
    public func asksToKeepHere(_ asked: Binding<KeepHereQuestion?>, host: any FollowHost) -> some View {
        modifier(AsksToKeepHere(asked: asked, host: host) { q, choice in host.keepHere(q.item, name: q.name, choice) })
    }

    /// The same for an editor with a KeepHereSection.
    /// - Parameter save: saves, when it was asked at a save.
    public func asksToKeepHere(_ keep: Binding<KeepHere>, mark: Binding<Bool?>, host: any FollowHost, save: @escaping () -> Void) -> some View {
        modifier(AsksToKeepHere(asked: keep.asked, host: host) { _, choice in
            keep.wrappedValue.set(choice, &mark.wrappedValue)
            if keep.wrappedValue.saves { save() }
        })
    }

    /// Before a policy is saved that uses something only this device has.
    /// - Parameter answer: true: that goes to the others too; false: the policy
    ///   stays here as well.
    public func asksWhatItUses(_ problems: Binding<[SyncProblem]>, name: String, answer: @escaping (Bool) -> Void) -> some View {
        confirmationDialog(tr("“\(name)” uses something that is only on this device"), isPresented: Binding(
            get: { !problems.wrappedValue.isEmpty }, set: { if !$0 { problems.wrappedValue = [] } }),
                           titleVisibility: .visible, presenting: problems.wrappedValue) { list in
            Button("Sync \(list.usedNames) Too") { answer(true) }
            Button("Keep the Policy Here Too") { answer(false) }
            Button("Cancel", role: .cancel) {}
        } message: { list in
            Text("Your other devices do not have \(list.usedNames), so the policy would not work there.")
        }
    }
}

extension [SyncProblem] {
    var usedNames: String {
        compactMap { if case .uses(_, let name) = $0 { "“\(name)”" } else { nil } }.formatted(.list(type: .and))
    }
}

extension FollowHost {
    /// What to ask before the policy is saved: what it uses is only here.
    public func usesOnlyHere(_ p: Policy, in c: ClientConfig) -> [SyncProblem] {
        guard canKeepHere, let sync else { return [] }
        return sync.problems(of: p, in: c).filter { if case .uses = $0 { true } else { false } }
    }
}

extension ClientConfig {
    /// What `usesOnlyHere` found goes to the other devices too.
    public mutating func share(_ problems: [SyncProblem]) {
        for case .uses(let item, _) in problems { setOnlyHere(item, false) }
    }
}
#endif

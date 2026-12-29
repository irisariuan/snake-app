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
    public enum Choice: Equatable { case keep, remove, share, take, both }
    public var choice: Choice?

    public init() {}

    /// It becomes as the others have it: an editor saves nothing else then.
    public var takes: Bool { choice == .take }
}

/// Something to ask about before its place changes.
public struct KeepHereQuestion: Identifiable {
    public let id = UUID()
    let item: SyncedItem
    let name: String
    /// To be only here from now on.
    let on: Bool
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
        if !sync.problems(of: p, in: config).isEmpty { return tr("changes not in iCloud") }
        let n = p.here.count
        return n == 0 ? nil : tr("+\(n) only here")
    }

    /// The question before it is only here (or on all devices again); nil: there
    /// is none.
    func asks(_ item: SyncedItem, _ name: String, on: Bool) -> KeepHereQuestion? {
        guard let sync, on ? config.within(item).contains(where: sync.isThere) : sync.differs(item, in: config) else { return nil }
        return KeepHereQuestion(item: item, name: name, on: on)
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
                else { c.setOnlyHere(item, choice == .keep || choice == .remove) }
            }
        }
        settle(choice, of: item)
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
        case .share: sync.shared(item, was: was, in: config)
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
    @State private var asked: KeepHereQuestion?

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

    private var outer: String? { host.config.folderChain(folder).first { $0.onlyHere == true && $0.from == nil }?.name }
    private var on: Bool { (mark == true || outer != nil) && !keep.takes && item.map { host.sync?.isTaking($0) != true } ?? true }

    public var body: some View {
        if host.showsKeepHere, item.map(host.config.isOwn) ?? true {
            Section {
                Picker("Sync", selection: Binding(get: { on }, set: choose)) {
                    Text("All Devices").tag(false)
                    Text(verbatim: ThisDevice.only).tag(true)
                }
                .disabled(!host.canKeepHere || outer != nil)
                .asksToKeepHere($asked, host: host) { set($0) }
                held
            } footer: {
                if !host.canKeepHere {
                    Text("The Snake that runs the policies is older and would not keep this. Update it first.")
                } else if let outer {
                    Text("Its folder “\(outer)” is kept on this device, with all in it.")
                } else if keep.takes {
                    Text("Once you save, this device takes the version in iCloud. Other changes made here are not kept.")
                } else if on {
                    Text("It is not in iCloud. Your other devices do not see it, and a new device does not get it.")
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

    private func choose(_ new: Bool) {
        guard new != on else { return }
        if let item, let q = host.asks(item, name, on: new) { asked = q } else { set(new ? .keep : .share) }
    }

    private func set(_ choice: KeepHere.Choice) {
        keep.choice = choice
        mark = choice == .share || choice == .both ? nil : true
    }
}

extension SyncProblem {
    public var text: String {
        switch self {
        case .uses(_, let name): tr("“\(name)” is only on this device, and this policy uses it. Your other devices keep the version of the policy that they have.")
        case .broader(.allSites): tr("Without the rules that are only on this device, the policy would take every site of its apps. Your other devices keep the version of the policy that they have.")
        case .broader(.allApps): tr("Without the apps that are only on this device, the policy would count for every app. Your other devices keep the version of the policy that they have.")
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

extension View {
    /// The question before the thing is kept here, or synced again.
    /// - Parameter answer: nil: does it at once.
    public func asksToKeepHere(_ asked: Binding<KeepHereQuestion?>, host: any FollowHost, answer: ((KeepHere.Choice) -> Void)? = nil) -> some View {
        confirmationDialog(asked.wrappedValue.map { q in q.on ? tr("Keep “\(q.name)” only on this device?") : tr("Which “\(q.name)” should all devices have?") } ?? "",
                           isPresented: Binding(get: { asked.wrappedValue != nil }, set: { if !$0 { asked.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: asked.wrappedValue) { q in
            let done = answer ?? { host.keepHere(q.item, name: q.name, $0) }
            if q.on {
                Button("Keep It There Too") { done(.keep) }
                if host.sync?.usedThere(q.item).isEmpty != false { Button("Remove It There", role: .destructive) { done(.remove) } }
            } else {
                Button("Use This Device’s Everywhere") { done(.share) }
                Button("Use the One in iCloud") { done(.take) }
                if q.item.canBeTwo { Button("Keep Both") { done(.both) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { q in
            if q.on {
                let used = host.sync?.usedThere(q.item).map { "“\($0)”" } ?? []
                let there = tr("Your other devices have it too. They can keep their version and go on sharing it, and what you change here stays here.")
                Text(verbatim: used.isEmpty ? there : there + "\n\n" + tr("It cannot be removed there: \(used.formatted(.list(type: .and))) use it."))
            } else {
                Text("It is not the same here and in iCloud.")
            }
        }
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

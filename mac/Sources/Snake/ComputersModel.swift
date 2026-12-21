import Foundation
import SnakeKit

/// A page opened on the Computers page.
enum ComputerPlace: Hashable {
    /// A computer, by its id, and its Server page.
    case computer(String), server(String)

    var id: String {
        switch self {
        case .computer(let id), .server(let id): id
        }
    }
}

/// The computers this Mac manages, and the devices that manage this Mac.
/// Each computer has a model of its own on this Mac's helper, which makes
/// the calls there; so its pages are the ones this Mac has.
extension AppModel {
    /// The computer the model is about, inside a sentence and at its start or
    /// in a title.
    var here: String { computer.map { "“\($0.name)”" } ?? "this Mac" }
    var hereFirst: String { computer == nil ? "This Mac" : here }

    func refreshComputers() async {
        do {
            try await computersLine.refresh()
            computersProblem = nil
        } catch {
            computersProblem = error.localizedDescription
        }
        await refreshControl()
    }

    func refreshControl() async {
        do {
            try await controlLine.refresh()
            controlProblem = nil
        } catch {
            // Just turned on, and not there yet (see refreshServer).
            let why = error.localizedDescription
            controlProblem = why.contains("routing is stopped") ? nil : why
        }
    }

    /// Puts the list on screen; its computers' models follow.
    func show(computers list: [Computer]?) {
        if computers != list { computers = list }
        guard let list else { return }
        for c in list where remotes[c.id]?.computer != c { remotes[c.id]?.computer = c }
        if computerPath.contains(where: { p in !list.contains { $0.id == p.id } }) { computerPath = [] }
    }

    /// The model of a computer in the list.
    func model(of id: String) -> AppModel? {
        guard let computer = computers?.first(where: { $0.id == id }) else { return nil }
        if let m = remotes[id] { return m }
        guard let there = helper.remote(id) else { return nil }
        let m = AppModel(helper: there, demo: demo)
        m.computer = computer
        m.parent = self
        remotes[id] = m
        return m
    }

    func showServer(of id: String) {
        page = .computers
        computerPath = [.computer(id), .server(id)]
    }

    /// Just paired: on the list at once.
    func added(_ c: Computer) {
        computersLine.took((computers ?? []).filter { $0.id != c.id } + [c])
    }

    func change(_ c: Computer) {
        computersLine.add({ list in
            if let i = list.firstIndex(where: { $0.id == c.id }) { list[i] = c }
        }, send: { [helper] in try await helper.changeComputer(c.id, name: c.name, addr: c.addr) },
        refused: { [weak self] in self?.undone("Changing “\(c.name)”", $0) })
    }

    func remove(_ c: Computer) {
        computersLine.add({ $0.removeAll { $0.id == c.id } },
                          send: { [helper] in try await helper.removeComputer(c.id) },
                          refused: { [weak self] in self?.undone("Removing “\(c.name)”", $0) })
    }

    func setControl(_ on: Bool) {
        controlLine.add({ $0.on = on }, send: { [helper] in try await helper.setControl(on: on) },
                        refused: { [weak self] in self?.undone("Turning management \(on ? "on" : "off")", $0) })
    }

    func remove(_ c: ControlView.Controller) {
        controlLine.add({ $0.controllers.removeAll { $0.pin == c.pin } },
                        send: { [helper] in try await helper.removeController(c.name) },
                        refused: { [weak self] in self?.undone("Removing “\(c.name)”", $0) })
    }

    /// Switches a policy of the computer this model is about.
    func setPolicySwitch(_ p: PolicySwitch, on: Bool) {
        policyLine.add({ list in
            if let i = list.firstIndex(where: { $0.id == p.id }) { list[i].on = on }
        }, send: { [helper] in try await helper.setPolicy(p.id, on: on) },
        refused: { [weak self] in self?.undone("Turning “\(p.name)” \(on ? "on" : "off")", $0) })
    }

    private func undone(_ what: String, _ error: Error) {
        tell("\(what) was undone. \(ServerView.sentence(error.localizedDescription))")
    }

    // MARK: Quit and restart

    /// This model, or a computer's, that holds a new client's profile
    /// that is not saved yet.
    var profileHolder: AppModel? {
        ([self] + remotes.values).first { $0.newClient.map { !$0.saved } ?? false }
    }

    /// Changes besides the settings that no helper has answered yet.
    var othersWaiting: Bool {
        serverEdits.waiting > 0 || computersLine.waiting > 0 || controlLine.waiting > 0 || policyLine.waiting > 0
            || remotes.values.contains { $0.othersWaiting }
    }

    func waitForOthers() async {
        await serverEdits.last?.value
        await computersLine.last?.value
        await controlLine.last?.value
        await policyLine.last?.value
        for m in remotes.values { await m.waitForOthers() }
    }

    /// Quitting, while the main thread is held (see saveShownAndWait).
    func sendOthersHeld(until end: DispatchTime) -> QuitSave {
        var all = serverEdits.saveHeld(until: end, helper: helper)
            .and(controlLine.sendHeld(until: end))
            .and(computersLine.sendHeld(until: end))
            .and(policyLine.sendHeld(until: end))
        for m in remotes.values { all = all.and(m.sendOthersHeld(until: end)) }
        return all
    }
}

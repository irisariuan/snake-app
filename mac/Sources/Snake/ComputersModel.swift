import Foundation
import SnakeKit

/// A page opened on the Devices page.
enum ComputerPlace: Hashable {
    /// A device, by its card's id; a page of a computer, by the computer's id;
    /// and a page of this Mac.
    case card(String), page(String, Page), here(Page)
    /// This Mac as the home device of Windows and Android devices.
    case syncHome
}

/// The computers this Mac manages, and the devices that manage this Mac.
/// Each computer has a model of its own on this Mac's helper, which makes
/// the calls there; so its pages are the ones this Mac has.
extension AppModel {
    /// The computer the model is about, inside a sentence and at its start or
    /// in a title.
    var here: String { computer.map { "“\($0.name)”" } ?? tr("this Mac") }
    var hereFirst: String { computer == nil ? tr("This Mac") : here }
    /// The way of a policy's, an exit's or a tunnel's connections.
    func pathSheet(_ shown: ShownPath) -> PathSheet {
        PathSheet(shown, device: computer?.name ?? tr("This Mac"), symbol: computer == nil ? "laptopcomputer" : "desktopcomputer") { [helper] in
            try await helper.path(of: $0)
        }
    }
    /// The title of one of its pages.
    func title(_ page: Page) -> String { computer.map { tr("\(page.title) on \($0.name)") } ?? page.title }
    /// What a server calls it, until the person writes something else.
    var deviceName: String { computer?.name ?? Host.current().localizedName ?? "Mac" }
    /// The settings and activity can be reached: on another computer only
    /// a newer Snake lets this Mac do so.
    var fullAccess: Bool { computer == nil || status?.configRevision != nil }
    /// The page of this computer that is open, if any.
    var shownPage: Page? {
        guard let parent, parent.page == .computers, case .page(let id, let page)? = parent.computerPath.last, id == computer?.id else { return nil }
        return page
    }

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
            controlProblem = HelperError.notRouting(error) ? nil : error.localizedDescription
        }
    }

    /// Puts the list on screen; its computers' models follow.
    func show(computers list: [Computer]?) {
        if computers != list { computers = list }
        guard let list else { return }
        for c in list where remotes[c.id]?.computer != c { remotes[c.id]?.computer = c }
        // A removed computer's keys and activity are not kept.
        for (id, m) in remotes where !list.contains(where: { $0.id == id }) && !m.othersWaiting && m.newClient == nil {
            remotes[id] = nil
        }
        if computerPath.contains(where: { p in if case .page(let id, _) = p { !list.contains { $0.id == id } } else { false } }) { computerPath = [] }
    }

    /// The model of a computer in the list.
    func model(of id: String) -> AppModel? {
        let computer = computers?.first { $0.id == id }
        // A list that could not be read says nothing about it.
        if computers != nil, computer == nil { return nil }
        if let m = remotes[id] { return m }
        guard let computer, let there = helper.remote(id) else { return nil }
        let m = AppModel(helper: there, demo: demo)
        m.computer = computer
        m.parent = self
        remotes[id] = m
        return m
    }

    func show(_ page: Page, of id: String) {
        self.page = .computers
        computerPath = [.card(DeviceCard.id(computer: id)), .page(id, page)]
    }

    /// Opens a page of this Mac, also one that has its place on the Devices page.
    func open(_ page: Page) {
        switch page {
        case .server: (self.page, computerPath) = (.computers, [.here(.server)])
        case .router: (self.page, computerPath) = (.computers, [])
        default: self.page = page
        }
    }

    /// The routers and computers this Mac uses, each once.
    var cards: [DeviceCard] { DeviceCard.all(config, computers ?? []) }

    /// Makes a tunnel to the Snake Server of a computer this Mac manages: it
    /// was paired once, so nothing is paired again.
    func useAsTunnel(_ c: Computer) {
        guard let there = model(of: c.id), joining.insert(c.id).inserted else { return }
        Task {
            if let why = await makeTunnel(c, there) { tell(tr("There is no tunnel to “\(c.name)” yet. \(why.sentence)")) }
            joining.remove(c.id)
        }
    }

    /// Returns why not.
    private func makeTunnel(_ c: Computer, _ there: AppModel) async -> String? {
        await there.refreshServer()
        guard let server = there.server else { return ServerView.sentence(there.serverProblem ?? tr("its Snake Server did not answer")) }
        guard let invite = server.status.invite, !invite.isEmpty else {
            return tr("Its Snake Server is off, or has no address for devices. Set that up on its Snake Server page first.")
        }
        do {
            let made = try await helper.importSnakey(invite: invite, deviceName: deviceName)
            let device = there.serverConfig.newDevice(deviceName, made)
            if let why = await there.saveServer(tr("Adding “\(device.name)”"), shown: SheetShown(), {
                // It may be made again on a list that has it (ServerEdits).
                if !$0.devices.contains(where: { $0.pin == device.pin }) { $0.devices.append(device) }
            }) {
                // Its answer may be what got lost.
                await there.refreshServer()
                guard there.serverProblem == nil, there.serverConfig.devices.contains(where: { $0.pin == device.pin }) else { return why }
            }
            var new = config
            let tunnel = new.addSnakey(name: c.name, made: made)
            if let why = await save(new) {
                await refresh()
                guard !config.tunnels.contains(where: { $0.id == tunnel.id }) else { return nil }
                there.removeServerDevice(device)
                return why
            }
            return nil
        } catch {
            return ServerView.sentence(error.localizedDescription)
        }
    }

    /// Just paired: on the list at once.
    func added(_ c: Computer) {
        computersLine.took((computers ?? []).filter { $0.id != c.id } + [c])
    }

    func change(_ c: Computer) {
        computersLine.add({ list in
            if let i = list.firstIndex(where: { $0.id == c.id }) { list[i] = c }
        }, send: { [helper] in try await helper.changeComputer(c.id, name: c.name, addr: c.addr) },
        refused: { [weak self] in self?.undone(tr("Changing “\(c.name)”"), $0, $1) })
    }

    func remove(_ c: Computer) {
        computersLine.add({ $0.removeAll { $0.id == c.id } },
                          send: { [helper] in try await helper.removeComputer(c.id) },
                          refused: { [weak self] in self?.undone(tr("Removing “\(c.name)”"), $0, $1) })
    }

    func setControl(_ on: Bool) {
        let port = control?.port ?? 0
        controlLine.add({ $0.on = on }, send: { [helper] in try await helper.setControl(on: on, port: port) },
                        refused: { [weak self] in self?.undone(tr("Turning management \(on ? tr("on") : tr("off"))"), $0, $1) })
    }

    func remove(_ c: ControlView.Controller) {
        controlLine.add({ $0.controllers.removeAll { $0.pin == c.pin } },
                        send: { [helper] in try await helper.removeController(c.name) },
                        refused: { [weak self] in self?.undone(tr("Removing “\(c.name)”"), $0, $1) })
    }

    /// Switches a policy of the computer this model is about.
    func setPolicySwitch(_ p: PolicySwitch, on: Bool) {
        policyLine.add({ list in
            if let i = list.firstIndex(where: { $0.id == p.id }) { list[i].on = on }
        }, send: { [helper] in try await helper.setPolicy(p.id, on: on) },
        refused: { [weak self] in self?.undone(tr("Turning “\(p.name)” \(on ? tr("on") : tr("off"))"), $0, $1) })
    }

    func undone(_ what: String, _ error: Error, _ known: Bool) {
        let why = ServerView.sentence(error.localizedDescription)
        tell(known ? tr("\(what) was undone. \(why)") : tr("\(what) may not have worked. \(why)"))
    }

    // MARK: Quit and restart

    /// This model and the computers' that hold a new client's profile
    /// that is not saved yet.
    var profileHolders: [AppModel] {
        ([self] + remotes.values).filter { $0.newClient.map { !$0.saved } ?? false }
    }

    /// "Edit Again" makes sense: its computer is still on the list.
    func canEditAgain(_ notice: Notice) -> Bool {
        guard notice.draft != nil else { return false }
        return notice.computer.map { model(of: $0) != nil } ?? true
    }

    /// Pauses and the like wait only on another computer: a quit stops
    /// this Mac's routing anyway.
    private var farActions: [@Sendable () async throws -> Void] { computer == nil ? [] : actions.map(\.call) }

    /// Changes besides the settings that no helper has answered yet.
    var othersWaiting: Bool {
        serverEdits.waiting > 0 || computersLine.waiting > 0 || controlLine.waiting > 0 || syncHomeLine.waiting > 0 || (sync?.link?.line.waiting ?? 0) > 0 || policyLine.waiting > 0 || !farActions.isEmpty || settingsWaiting
            || remotes.values.contains { $0.othersWaiting }
    }

    /// The same for another computer's settings (this Mac's are looked at
    /// apart from these, see saveWaiting).
    private var settingsWaiting: Bool { computer != nil && (defaultsDraft != nil || saves.waiting > 0) }

    func waitForOthers() async {
        if computer != nil {
            if let d = takeDefaults() {
                let new = config.withDefaults(of: d)
                if new != config, let why = await save(new) { alert = why }
            }
            await saves.last?.value
        }
        await serverEdits.last?.value
        await computersLine.last?.value
        await controlLine.last?.value
        await syncHomeLine.last?.value
        await sync?.link?.line.last?.value
        await policyLine.last?.value
        if computer != nil { for a in actions { await a.task.value } }
        for m in remotes.values { await m.waitForOthers() }
    }

    /// Quitting, while the main thread is held (see saveShownAndWait).
    func sendOthersHeld(until end: DispatchTime) -> QuitSave {
        var all = serverEdits.saveHeld(until: end, helper: helper)
            .and(controlLine.sendHeld(until: end))
            .and(syncHomeLine.sendHeld(until: end))
            .and(sync?.link?.line.sendHeld(until: end) ?? .done)
            .and(computersLine.sendHeld(until: end))
            .and(policyLine.sendHeld(until: end))
            .and(.sending(farActions, until: end))
        if computer != nil { all = saveConfigAndWait(until: end).and(all) }
        for m in remotes.values { all = all.and(m.sendOthersHeld(until: end).at(m.here)) }
        return all
    }
}

import Foundation

/// The sample computers of the stand-in helper.
extension DemoHelper {
    static func sampleControl() -> ControlView {
        var v = ControlView()
        v.on = true
        v.port = 7446
        v.status.on = true
        v.status.running = true
        v.controllers = [.init(name: "iPhone", pin: "sha256:sample-iphone")]
        return v
    }

    public func computers() async throws -> [Computer] { sampleComputers }

    public func computersNearby() async throws -> [PairServer] {
        try await Task.sleep(for: .milliseconds(600))
        return [PairServer(name: "Living Room PC", addr: "192.168.50.33:7445")]
    }

    public func computerPair(where: String, deviceName: String) async throws -> PairJoin {
        try await pairJoin(where: `where`, deviceName: deviceName)
    }

    public func computerPairAnswer(id: String, _ answer: PairAnswer) async throws -> ComputerPaired {
        try await Task.sleep(for: .milliseconds(800))
        guard answer != .stop else { return ComputerPaired(error: "the icons differed, so nothing was paired") }
        let made = Computer(id: UUID().uuidString, name: "Living Room PC", addr: "192.168.50.33:7446")
        sampleComputers.append(made)
        return ComputerPaired(computer: made)
    }

    public func changeComputer(_ id: String, name: String, addr: String) async throws -> [Computer] {
        guard let i = sampleComputers.firstIndex(where: { $0.id == id }) else { throw HelperError.refused("no such computer") }
        sampleComputers[i].name = name
        sampleComputers[i].addr = addr
        return sampleComputers
    }

    public func removeComputer(_ id: String) async throws -> [Computer] {
        sampleComputers.removeAll { $0.id == id }
        return sampleComputers
    }

    /// Another stand-in, so what is changed there does not show here.
    public nonisolated func remote(_ id: String) -> (any HelperAPI)? { DemoHelper() }

    public func policies() async throws -> [PolicySwitch] {
        let ways = try await status().policies ?? []
        return cfg.policies.map { p in
            let on = cfg.isOn(p.id, in: cfg.profileAt(router: DemoHelper.routerKey)?.id)
            return PolicySwitch(id: p.id, name: p.name, on: on, folderOff: cfg.folderOn(p) ? nil : true,
                                text: ways.first { $0.id == p.id }?.text ?? (on ? "On" : "Off"))
        }
    }

    public func setPolicy(_ id: Int, on: Bool) async throws -> [PolicySwitch] {
        cfg.setOn(on, policy: id, in: cfg.profileAt(router: DemoHelper.routerKey)?.id)
        revision += 1
        return try await policies()
    }

    public func control() async throws -> ControlView { controlView }

    public func setControl(on: Bool, port: Int) async throws -> ControlView {
        controlView.on = on
        controlView.status.on = on
        controlView.status.running = on
        return controlView
    }

    public func removeController(_ name: String) async throws -> ControlView {
        controlView.controllers.removeAll { $0.name == name }
        return controlView
    }

    public func controlPairStart() async throws -> ServerPairing {
        var p = try await serverPairStart(name: "")
        p.qr = Snakey.controlPrefix + "192.168.50.12:7445"
        pairing = p
        return p
    }

    public func controlPairStatus() async throws -> ServerPairing {
        let devices = serverConfig.devices
        let p = try await serverPairStatus()
        if serverConfig.devices != devices {
            serverConfig.devices = devices
            controlView.controllers.append(.init(name: "Tablet", pin: "sha256:sample-\(p.id)"))
        }
        return p
    }

    public func controlPairAnswer(id: String, match: Bool) async throws -> ServerPairing {
        try await serverPairAnswer(id: id, match: match)
    }

    public func controlPairCancel(id: String) async throws { try await serverPairCancel(id: id) }
}

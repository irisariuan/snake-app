import Foundation

// Managing one Snake computer from another device (snake-core
// daemon/control.go and daemon/computers.go). Both computers are on one
// network, and were paired by icons. The helper keeps the keys and makes
// the calls; the app names the computer by its id.

/// A computer this device may manage.
public struct Computer: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Where it is: host:port.
    public var addr: String
    /// What it said about itself when its state was last read (nil: not read
    /// yet, or it or the helper is older): its operating system as Go names
    /// it, whether it is a router, the key by which a router is saved, and
    /// the key of its Snakey server, which a tunnel to it names.
    public var system: String?
    public var router: Bool?
    public var routerKey: String?
    public var serverPin: String?

    public var isRouter: Bool { router == true }

    enum CodingKeys: String, CodingKey {
        case id, name, addr, system, router
        case routerKey = "router_key"
        case serverPin = "server_pin"
    }

    public init(id: String, name: String, addr: String, system: String? = nil, serverPin: String? = nil) {
        self.id = id
        self.name = name
        self.addr = addr
        self.system = system
        self.serverPin = serverPin
    }
}

/// How pairing with a computer to manage ended: the computer, or why not.
public struct ComputerPaired: Decodable, Equatable, Sendable {
    public var computer: Computer?
    public var error: String?

    public init(computer: Computer? = nil, error: String? = nil) {
        self.computer = computer
        self.error = error
    }

    private enum CodingKeys: String, CodingKey { case error }

    public init(from decoder: Decoder) throws {
        error = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .error)
        if error == nil { computer = try Computer(from: decoder) }
    }
}

/// A policy's switch, as it counts now (the running profile's).
public struct PolicySwitch: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var on: Bool
    /// A folder it is in is off, so it does nothing.
    public var folderOff: Bool?
    /// How its connections go now.
    public var text: String

    enum CodingKeys: String, CodingKey {
        case id, name, on, text
        case folderOff = "folder_off"
    }

    public init(id: Int, name: String, on: Bool, folderOff: Bool? = nil, text: String) {
        self.id = id
        self.name = name
        self.on = on
        self.folderOff = folderOff
        self.text = text
    }

    /// Its second line: how its connections go. Just switched, the
    /// helper's words are about the other position.
    public var detail: String {
        if folderOff == true { return tr("Its folder is off") }
        if on == (text != "Off") { return said(text) }
        return on ? tr("Turning on…") : tr("Off")
    }
}

/// The devices that may manage this computer.
public struct ControlView: Decodable, Equatable, Sendable {
    /// A device that may manage this computer.
    public struct Controller: Codable, Equatable, Identifiable, Sendable {
        public var name: String
        public var pin: String
        public var id: String { pin }

        public init(name: String, pin: String) {
            self.name = name
            self.pin = pin
        }
    }

    public struct Status: Codable, Equatable, Sendable {
        public var on = false
        public var running = false
        public var error: String?

        public init() {}
    }

    public var on = false
    public var port = 0
    @NullAsEmpty public var controllers: [Controller] = []
    public var status = Status()
    /// Its file cannot be read; nothing can be changed until it is mended.
    public var fileError: String?

    enum CodingKeys: String, CodingKey {
        case on, port, controllers, status
        case fileError = "file_error"
    }

    public init() {}
}

/// The helper's calls about both sides.
public protocol ComputersAPI: Sendable {
    /// The computers this device may manage.
    func computers() async throws -> [Computer]
    /// Computers on this network that wait for a device to pair.
    func computersNearby() async throws -> [PairServer]
    /// Connects to a waiting computer (address or "snake-control:" line)
    /// and says whether to enter its icons or to compare them.
    func computerPair(where: String, deviceName: String) async throws -> PairJoin
    func computerPairAnswer(id: String, _ answer: PairAnswer) async throws -> ComputerPaired
    func changeComputer(_ id: String, name: String, addr: String) async throws -> [Computer]
    func removeComputer(_ id: String) async throws -> [Computer]
    /// The helper of a computer this device manages. It refuses what can
    /// be done only on the computer itself (who manages it, stopping it).
    /// nil: not possible here.
    func remote(_ id: String) -> (any HelperAPI)?

    func policies() async throws -> [PolicySwitch]
    func setPolicy(_ id: Int, on: Bool) async throws -> [PolicySwitch]

    /// Who may manage this computer.
    func control() async throws -> ControlView
    func setControl(on: Bool, port: Int) async throws -> ControlView
    func removeController(_ name: String) async throws -> ControlView
    /// Waits for one device to pair, as serverPairStart does.
    func controlPairStart() async throws -> ServerPairing
    func controlPairStatus() async throws -> ServerPairing
    func controlPairAnswer(id: String, match: Bool) async throws -> ServerPairing
    func controlPairCancel(id: String) async throws
}

extension ComputersAPI {
    private var no: HelperError { .refused(tr("managing computers is not available here")) }

    public func computers() async throws -> [Computer] { throw no }
    public func computersNearby() async throws -> [PairServer] { throw no }
    public func computerPair(where: String, deviceName: String) async throws -> PairJoin { throw no }
    public func computerPairAnswer(id: String, _ answer: PairAnswer) async throws -> ComputerPaired { throw no }
    public func changeComputer(_ id: String, name: String, addr: String) async throws -> [Computer] { throw no }
    public func removeComputer(_ id: String) async throws -> [Computer] { throw no }
    public func remote(_ id: String) -> (any HelperAPI)? { nil }
    public func policies() async throws -> [PolicySwitch] { throw no }
    public func setPolicy(_ id: Int, on: Bool) async throws -> [PolicySwitch] { throw no }
    public func control() async throws -> ControlView { throw no }
    public func setControl(on: Bool, port: Int) async throws -> ControlView { throw no }
    public func removeController(_ name: String) async throws -> ControlView { throw no }
    public func controlPairStart() async throws -> ServerPairing { throw no }
    public func controlPairStatus() async throws -> ServerPairing { throw no }
    public func controlPairAnswer(id: String, match: Bool) async throws -> ServerPairing { throw no }
    public func controlPairCancel(id: String) async throws { throw no }
}

extension Snakey {
    /// What the QR code of a computer that can be managed starts with.
    public static let controlPrefix = "snake-control:"

    /// The address to give the helper from typed or pasted text, as
    /// `pairTarget` does for a server.
    public static func controlTarget(in text: String) -> String? { target(in: text, prefix: controlPrefix) }
}

/// Text as one part of a path.
public func pathSegment(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text
}

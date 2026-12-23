import Foundation
import Testing
@testable import SnakeKit

struct PairingTests {
    /// snakey-protocol snakey/pair/icons.go IconNames, in order: the number
    /// the handshake picks must mean the same drawing on both sides.
    static let handshakeNames = ["Fork","Gaze","Ouroboros","Sidewinder","Slither","Gateway","Key","Masked","Private Route","Relay","Bore","Depth","Passage","Portal","Through","Exchange","Link","Pair","Plug","Power","Branches","Globe","Hub","Mesh","Signal","Fingerprint","Guardian","Lock","Vault","Verified","Chip","Desktop","Dish","Headphones","Phone","Router","Server","Tower","Anchor","Bridge","Compass","Flag","Home","Pin","Send","Signpost","Bars","Bell","Bolt","Clock","Gauge","Hourglass","Pulse","Rocket","Cloud","Database","File","Folder","Packet","Terminal","Eye","Firewall","Umbrella","User"]

    @Test func iconsAreThe64OfTheHandshakeInOrder() {
        #expect(PairingIcon.all.count == 64)
        #expect(PairingIcon.all.map(\.name) == Self.handshakeNames)
        #expect(PairingIcon.number(64) == nil)
        #expect(PairingIcon.number(0)?.name == "Fork")
    }

    @Test func everyShapeReadsWholeAndStaysNearItsBox() {
        for icon in PairingIcon.all {
            #expect(!icon.shapes.isEmpty, "\(icon.name)")
            for shape in icon.shapes {
                let steps = shape.steps
                #expect(steps.count == shape.path.filter(\.isLetter).count, "\(icon.name): \(shape.path)")
                for step in steps {
                    let points: [(Double, Double)]
                    switch step {
                    case let .move(x, y), let .line(x, y): points = [(x, y)]
                    case let .quad(cx, cy, x, y): points = [(cx, cy), (x, y)]
                    case let .cubic(a, b, c, d, x, y): points = [(a, b), (c, d), (x, y)]
                    case .close: points = []
                    }
                    for (x, y) in points {
                        // Control points may reach outside while the curve stays
                        // inside (Eye's Q16 -6 and Q16 38, Anchor's Q16 37).
                        #expect((-8...40).contains(x) && (-8...40).contains(y), "\(icon.name): \(step)")
                    }
                }
            }
        }
    }

    @Test func pairTargetTakesAddressesAndPairLines() {
        #expect(Snakey.pairTarget(in: "  192.168.50.1 ") == "192.168.50.1")
        #expect(Snakey.pairTarget(in: "example.com:7445") == "example.com:7445")
        #expect(Snakey.pairTarget(in: "scan: snakey-pair:10.0.0.1:7445,example.com:7445\n") == "snakey-pair:10.0.0.1:7445,example.com:7445")
        #expect(Snakey.pairTarget(in: "") == nil)
        #expect(Snakey.pairTarget(in: "two words") == nil)
        #expect(Snakey.pairTarget(in: "https://example.com") == nil)
    }

    @Test func answersDecodeAsTheHelperSendsThem() throws {
        let ok = try JSONDecoder().decode(PairResult.self, from: Data(#"{"conf":"{}","pin":"sha256:ab","listed":"Mac","mamba_key":"k"}"#.utf8))
        #expect(ok.made == SnakeyImport(conf: "{}", pin: "sha256:ab", mambaKey: "k"))
        #expect(ok.listed == "Mac")
        let no = try JSONDecoder().decode(PairResult.self, from: Data(#"{"error":"the server's owner said the icons differ"}"#.utf8))
        #expect(no.made == nil)
        let join = try JSONDecoder().decode(PairJoin.self, from: Data(#"{"id":"a1","icons":[{"n":3,"name":"Sidewinder"}]}"#.utf8))
        #expect(join.icons == [.init(n: 3, name: "Sidewinder")] && !join.enter)
        let enter = try JSONDecoder().decode(PairJoin.self, from: Data(#"{"id":"a1","enter":true,"icons":[]}"#.utf8))
        #expect(enter == PairJoin(id: "a1", enter: true))
        let near = try JSONDecoder().decode([PairServer].self, from: Data(#"[{"name":"lab","addr":"10.0.0.2:7445"}]"#.utf8))
        #expect(near.first?.id == "10.0.0.2:7445")
    }

    @Test func requestsAreAsTheHelperReadsThem() throws {
        func json(_ v: some Encodable) throws -> String {
            let e = JSONEncoder()
            e.outputFormatting = .sortedKeys
            return String(decoding: try e.encode(v), as: UTF8.self)
        }
        #expect(try json(PairAnswer.icons([3, 0, 3])) == #"{"icons":[3,0,3]}"#)
        #expect(try json(PairAnswer.match) == #"{"match":true}"#)
        #expect(try json(PairAnswer.stop) == #"{"match":false}"#)
        #expect(try json(PairJoinRequest(where: "h:1", name: "Mac")) == #"{"enter":true,"name":"Mac","where":"h:1"}"#)
        #expect(try json(PairWaitRequest()) == #"{"enter":true,"name":""}"#)
    }

    @Test func entryHoldsSevenIcons() {
        var e = PairEntry()
        e.undo()
        e.add(64)
        e.add(-1)
        #expect(e.numbers.isEmpty)
        for n in [5, 5, 0, 63, 1, 2] { e.add(n) }
        #expect(!e.isFull)
        e.add(3)
        e.add(4)
        #expect(e.isFull && e.numbers == [5, 5, 0, 63, 1, 2, 3])
        e.undo()
        #expect(e.numbers == [5, 5, 0, 63, 1, 2] && !e.isFull)
    }

    @Test func entryHoldsAsManyIconsAsAsked() {
        var e = PairEntry(count: 4)
        for n in [42, 62, 10, 52, 1] { e.add(n) }
        #expect(e.isFull && e.numbers == [42, 62, 10, 52])
    }
}

import Foundation
import Testing
@testable import SnakeKit

struct ProtocolIconTests {
    @Test func everyIconReadsWholeAndStaysInItsBox() {
        for p in SnakeyProtocol.allCases {
            let steps = p.iconSteps
            // Every command letter of the file becomes one step.
            let commands = p.iconPath.filter(\.isLetter).count
            #expect(steps.count == commands, "\(p.name): \(steps.count) steps for \(commands) commands")
            #expect(steps.first.map { if case .move = $0 { true } else { false } } == true)
            for step in steps {
                let points: [(Double, Double)]
                switch step {
                case let .move(x, y), let .line(x, y): points = [(x, y)]
                case let .quad(cx, cy, x, y): points = [(cx, cy), (x, y)]
                case let .cubic(a, b, c, d, x, y): points = [(a, b), (c, d), (x, y)]
                case .close: points = []
                }
                for (x, y) in points {
                    // Viper's chin has a control point below the box (Q16 37); the curve itself stays inside.
                    #expect((0...32).contains(x) && (0...40).contains(y), "\(p.name): \(step)")
                }
            }
        }
    }

    @Test func readsRelativeAndRepeatedCommands() {
        let steps = IconPath.steps("m1 2 3 4 h5 v-6 q1 1 2 2 c1 1 2 2 3 3 z L0,0 1-1Z")
        #expect(steps == [
            .move(x: 1, y: 2), .line(x: 4, y: 6), .line(x: 9, y: 6), .line(x: 9, y: 0),
            .quad(cx: 10, cy: 1, x: 11, y: 2), .cubic(c1x: 12, c1y: 3, c2x: 13, c2y: 4, x: 14, y: 5),
            .close, .line(x: 0, y: 0), .line(x: 1, y: -1), .close,
        ])
    }

    @Test func statusNamesFindTheProtocol() {
        #expect(SnakeyProtocol(name: "Mamba") == .mamba)
        #expect(SnakeyProtocol(name: "Viper") == .quic)
        #expect(SnakeyProtocol(name: "Boa") == .ws)
    }
}

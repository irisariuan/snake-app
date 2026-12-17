import Foundation
import Testing
@testable import SnakeMobile

@Test func packetBatchSplitsEachPacket() {
    let big = Data(repeating: 7, count: 300)
    var batch = Data([0, 2, 1, 2, 1, 44]) + big
    // A slice that does not start at 0, as Data from Objective-C may be.
    batch = Data([9, 9]) + batch
    let packets = PacketBatch.split(batch.dropFirst(2))
    #expect(packets == [Data([1, 2]), big])
}

@Test func packetBatchStopsAtACutPacket() {
    #expect(PacketBatch.split(Data([0, 1, 5, 0, 9, 1])) == [Data([5])])
    #expect(PacketBatch.split(Data([0])) == [])
    #expect(PacketBatch.split(Data()) == [])
}

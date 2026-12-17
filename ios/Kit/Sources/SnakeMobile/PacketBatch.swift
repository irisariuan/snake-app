import Foundation

/// The core's batches of packets for the system (snake-core
/// mobile.PacketBatchSink): each packet preceded by its length as two
/// bytes, big-endian.
public enum PacketBatch {
    /// The packets of a batch, each copied out of it (the core's buffer
    /// is only valid during its call). A length that runs past the end
    /// ends the batch there.
    public static func split(_ batch: Data) -> [Data] {
        var packets: [Data] = []
        var i = batch.startIndex
        while batch.endIndex - i >= 2 {
            let n = Int(batch[i]) << 8 | Int(batch[i + 1])
            let from = i + 2
            guard n > 0, batch.endIndex - from >= n else { break }
            packets.append(batch.subdata(in: from..<from + n))
            i = from + n
        }
        return packets
    }
}

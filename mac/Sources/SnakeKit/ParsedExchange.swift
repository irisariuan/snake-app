import Foundation

#if canImport(ImageIO)
import ImageIO
#endif

/// What to draw of a request and its answer (snake-core shared/parsed). The
/// helper has written out what does not show.
public struct ParsedExchange: Codable, Equatable, Sendable {
    public struct Field: Codable, Equatable, Sendable {
        public var name: String
        public var value: String?
        /// What a header's value consists of (cookies), if it is a list.
        @NullAsEmpty public var parts: [Field] = []
    }

    public struct Run: Codable, Equatable, Sendable {
        /// How to colour it; words of a newer helper stay uncoloured.
        public var kind: String?
        public var text: String
    }

    public struct Body: Codable, Equatable, Sendable {
        /// "text", "form", "image" or "left_out".
        public var kind: String
        public var format: String?
        @NullAsEmpty public var blocks: [[Run]] = []
        @NullAsEmpty public var fields: [Field] = []
        public var data: Data?
        @NullAsEmpty public var raw: [String] = []
        public var cut: Bool?
    }

    @NullAsEmpty public var query: [Field] = []
    @NullAsEmpty public var requestHeaders: [Field] = []
    @NullAsEmpty public var answerHeaders: [Field] = []
    public var requestBody: Body?
    public var answerBody: Body?
    /// What was changed on the way: came and passed on are not the same.
    @NullAsEmpty public var changes: [MessageChange] = []

    enum CodingKeys: String, CodingKey {
        case query, changes
        case requestHeaders = "req_headers"
        case answerHeaders = "resp_headers"
        case requestBody = "req_body"
        case answerBody = "resp_body"
    }
}

extension StringProtocol {
    /// A block of a text to be drawn: its last line break would show as an
    /// empty line.
    var withoutLastBreak: String { String(last == "\n" ? dropLast() : self[...]) }
}

#if canImport(ImageIO)
/// A picture from a site, made no larger than it is shown.
struct SitePicture: @unchecked Sendable { // a CGImage does not change
    var image: CGImage
    /// Its own size.
    var width: Int
    var height: Int

    /// A small file can claim to be a huge picture, which takes that much
    /// memory to open.
    static let mostPixels = 64_000_000
    static let mostShown = 2048

    /// Takes a while: not for the main thread. nil: it cannot be shown.
    static func open(_ data: Data) -> SitePicture? {
        let plain = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, plain),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, plain) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Int, let height = about[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= mostPixels / height,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), mostShown),
              ] as CFDictionary)
        else { return nil }
        return SitePicture(image: image, width: width, height: height)
    }
}
#endif

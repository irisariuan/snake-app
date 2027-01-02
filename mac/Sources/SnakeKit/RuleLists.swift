import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Rule lists: named sets of site rules that several policies can use,
/// kept in a list of their own, such as a block list from the web. The
/// helper reads the common file formats (POST /v1/lists/read, the core's
/// rules.ReadList) and writes the router's .rules format.

/// What the helper read from a file.
public struct RuleListImport: Codable, Equatable, Sendable {
    /// A line that is no rule.
    public struct LeftOut: Codable, Equatable, Sendable {
        public var line: Int
        public var text: String
        public var error: String

        public init(line: Int, text: String, error: String) {
            self.line = line
            self.text = text
            self.error = error
        }
    }

    public var list: RuleList
    /// The first of the lines left out, and how many there are.
    @NullAsEmpty public var leftOut: [LeftOut] = []
    public var leftOutCount: Int
    /// Lines that came from another format.
    public var converted: Int
    /// How many of its rules have Snake open HTTPS sites.
    public var mitm: Int?

    enum CodingKeys: String, CodingKey {
        case list
        case leftOut = "left_out"
        case leftOutCount = "left_out_count"
        case converted, mitm
    }

    public init(list: RuleList, leftOut: [LeftOut] = [], leftOutCount: Int? = nil, converted: Int = 0, mitm: Int? = nil) {
        self.mitm = mitm
        self.list = list
        self.leftOut = leftOut
        self.leftOutCount = leftOutCount ?? leftOut.count
        self.converted = converted
    }

    /// What there is to say to the person: nil: nothing.
    public var note: String? {
        let all = [opens, omitted].compactMap(\.self)
        return all.isEmpty ? nil : all.joined(separator: "\n")
    }

    private var opens: String? {
        guard let n = mitm, n > 0 else { return nil }
        return n == 1 ? tr("1 rule has Snake open HTTPS sites. Each policy asks you before it uses it.") : tr("\(n) rules have Snake open HTTPS sites. Each policy asks you before it uses them.")
    }

    private var omitted: String? {
        guard leftOutCount > 0 else { return nil }
        let lines = leftOut.prefix(3).map { tr("Line \($0.line): \(said($0.error))") }
        let more = leftOutCount - lines.count
        return (leftOutCount == 1 ? tr("1 line is no rule and was left out.") : tr("\(leftOutCount) lines are no rules and were left out."))
            + lines.map { "\n" + $0 }.joined() + (more > 0 && !lines.isEmpty ? "\n" + tr("and \(more) more") : "")
    }
}

extension RuleList {
    public static let olderHelper = tr("the running helper is older and cannot read rule lists; update Snake there")
    /// The longest list an app shows as text to edit, in lines.
    public static let editMax = 5000
    public var tooLongToEdit: Bool { domains.count + asns.count + cidrs.count > Self.editMax }

    /// Its rules: comments do not count. It looks at each line, so what
    /// is drawn often keeps it (ClientConfig.ruleCounts).
    public var count: Int { (Hiss.isHiss(domains) ? Hiss.count(domains) : domains.count { !$0.hasPrefix("#") }) + asns.count + cidrs.count }

    /// The rules as the text of a rule editor (the Sites box).
    public var text: String {
        var p = Policy(id: 0, name: "")
        (p.domains, p.asns, p.cidrs) = (domains, asns, cidrs)
        return PolicyRules.sitesText(of: p)
    }

    /// Takes the rules from an editor's text. Returns the first problem,
    /// and then changes nothing.
    public mutating func setText(_ text: String) -> String? {
        let lines = PolicyRules.parse(text, mode: .sites)
        if let problem = PolicyRules.problems(lines).first { return problem }
        if let app = lines.first(where: { $0.kind == .app || $0.kind == .leftOut }) {
            return tr("line \(app.number): apps go in the policy, not in a list")
        }
        var p = Policy(id: 0, name: "")
        _ = PolicyRules.apply(lines, to: &p)
        // Comments stay: a list from the web says in them who made it.
        domains = lines.filter { [.site, .comment, .hiss].contains($0.kind) }.map(\.value)
        (asns, cidrs) = (p.asns, p.cidrs)
        return nil
    }

    /// A name for its .rules file.
    public var fileName: String {
        let safe = name.map { "/:\\\"<>|?*".contains($0) ? "-" : $0 }
        return (safe.isEmpty ? "Rules" : String(safe)) + ".rules"
    }

    /// Where it came from, short: the site of its address.
    public var site: String? {
        guard let source, let host = URL(string: source)?.host(), !host.isEmpty else { return nil }
        return host
    }
}

/// A list in an editor.
public struct RuleListDraft: Equatable, Identifiable, Sendable {
    public let id: UUID
    public var list: RuleList
    /// The saved list it changes; nil: a new one.
    public var old: String?
    /// What was left out when its file was read.
    public var note: String?
    /// The way back to version 1 of its rules, after a refused save.
    public var version = RulesVersion()
    /// The rules are what the reader for sites made of a text. It leaves out lines
    /// that mean something in the MITM tab, such as a site to leave alone: only
    /// the reader for that tab may make MITM rules of the text (OpenList).
    var wasRead = false

    public init(list: RuleList, old: String? = nil, note: String? = nil) {
        id = UUID()
        self.list = list
        self.old = old
        self.note = note
    }

    /// A new list from a file or an address.
    public init(_ read: RuleListImport, name: String, source: String? = nil) {
        var list = read.list
        if list.name.isEmpty { list.name = name }
        list.source = source ?? list.source.flatMap { RuleListDownload.address($0)?.absoluteString }
        self.init(list: list, note: read.note)
        wasRead = true
    }
}

/// What a download did to its list.
public enum RuleListRefresh: Equatable, Sendable {
    case changed, same
    /// The list was changed or deleted meanwhile, so it was left alone.
    case otherList
}

extension ClientConfig {
    /// How many rules each list has, by its name.
    public var ruleCounts: [String: Int] {
        Dictionary(ruleLists.map { ($0.name, $0.count) }, uniquingKeysWith: { a, _ in a })
    }

    /// The policies that use a rule list.
    public func policies(usingList name: String) -> [Policy] { policies.filter { $0.lists.contains(name) } }

    /// Saves a list in the place of the one named `old` (nil: a new one);
    /// the policies follow a new name. Returns why it cannot be, and then
    /// changes nothing.
    public mutating func saveList(_ new: RuleList, replacing old: String?) -> String? {
        var list = new
        list.name = list.name.trimmingCharacters(in: .whitespacesAndNewlines)
        list.source = list.source?.trimmingCharacters(in: .whitespacesAndNewlines)
        if list.source?.isEmpty == true { list.source = nil }
        if list.name.isEmpty { return tr("The list needs a name.") }
        if let source = list.source, RuleListDownload.address(source) == nil {
            return tr("The web address must start with https://.")
        }
        if list.name != old, ruleLists.contains(where: { $0.name == list.name }) {
            return tr("There is a rule list named “\(list.name)” already.")
        }
        guard let old, let i = ruleLists.firstIndex(where: { $0.name == old }) else {
            ruleLists.append(list)
            return nil
        }
        // A policy with apps and no sites takes everything of its apps.
        if list.count == 0, ruleLists[i].count > 0, let p = policies(usingList: old).first {
            return tr("The policy “\(p.name)” uses this list, so it needs a rule. Without one the policy could take everything of its apps.")
        }
        if let why = hissComplaint(about: list, replacing: old) { return why }
        let opened = Hiss.placesMITM(ruleLists[i].domains)
        ruleLists[i] = list
        if old != list.name {
            for p in policies.indices {
                policies[p].lists = policies[p].lists.map { $0 == old ? list.name : $0 }
            }
        }
        // What the person changes in MITM rules that count already needs no other yes.
        if !opened, Hiss.placesMITM(list.domains) { holdMITM(usingList: list.name) }
        return nil
    }

    /// Puts what was downloaded in the list `was`, as it was when the
    /// download began. It keeps its name and its address.
    public mutating func refreshList(_ was: RuleList, with read: RuleListImport) -> RuleListRefresh {
        guard let i = ruleLists.firstIndex(of: was) else { return .otherList }
        var list = read.list
        list.name = was.name
        list.source = was.source
        list.onlyHere = was.onlyHere
        if (list.description ?? "").isEmpty { list.description = was.description }
        // As text: a rule of several lines is one entry or several.
        guard list.text != was.text || list.description != was.description else { return .same }
        ruleLists[i] = list
        if !intercepts.acceptsIncoming { holdMITM(usingList: was.name) }
        return .changed
    }

    /// Takes a list away. One a policy uses stays: without its rules the
    /// policy would cover less than it says, or everything of its apps.
    public mutating func removeList(_ name: String) -> Bool {
        guard policies(usingList: name).isEmpty else { return false }
        ruleLists.removeAll { $0.name == name }
        return true
    }
}

/// Downloads a rule list. The app does, not the helper: so the download
/// follows the person's policies as any other connection does.
public enum RuleListDownload {
    /// The longest file taken. On an iPhone it goes through the VPN's
    /// process, which iOS gives little memory.
    #if os(iOS)
    static let megabytes = 1
    #else
    static let megabytes = 5
    #endif
    public static let maxBytes = megabytes << 20
    private static var tooLong: HelperError { .refused(tr("the file is larger than \(megabytes) MB")) }

    /// The address, when it is one a list can come from.
    public static func address(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// A name for the list of an address: its file's.
    public static func name(of url: URL) -> String {
        let file = url.deletingPathExtension().lastPathComponent
        return file.isEmpty || file == "/" ? url.host() ?? "List" : file
    }

    /// The text of a file, or why it is none.
    public static func text(_ data: Data) throws -> String {
        guard data.count <= maxBytes else { throw tooLong }
        guard let text = String(data: data, encoding: .utf8) else { throw HelperError.refused(tr("the file is not a text file")) }
        return text
    }

    /// The text of a file on this device.
    public static func text(ofFile url: URL) throws -> String {
        #if canImport(Darwin)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #endif
        // Not read when it is too long.
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes {
            throw tooLong
        }
        return try text(Data(contentsOf: url))
    }

    #if canImport(Darwin)
    public static func text(from url: URL) async throws -> String {
        // Nothing is kept, and no cookies are sent.
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 30
        settings.timeoutIntervalForResource = 120
        let session = URLSession(configuration: settings)
        defer { session.invalidateAndCancel() }
        let (bytes, answer) = try await session.bytes(from: url, delegate: OnlyHTTPS())
        if let http = answer as? HTTPURLResponse, http.statusCode != 200 {
            if (300..<400).contains(http.statusCode) {
                throw HelperError.refused(tr("the site sends the download on to an address that is not https"))
            }
            throw HelperError.refused(tr("the site answered \(http.statusCode)"))
        }
        var data = Data()
        data.reserveCapacity(min(max(0, Int(answer.expectedContentLength)), maxBytes))
        for try await b in bytes {
            data.append(b)
            if data.count > maxBytes { break }
        }
        return try text(data)
    }
    #endif
}

#if canImport(Darwin)
/// Follows a download to another address only when that is https too.
private final class OnlyHTTPS: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url?.scheme?.lowercased() == "https" ? request : nil
    }
}
#endif

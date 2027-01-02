import Foundation

/// A list in the editor of the Rule Lists page. There are two kinds: rules for
/// sites, and, from before version 2.1, rules for the MITM tab. The page shows
/// them together, and a new list can change from one to the other.
public struct OpenList: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case rules(RuleListDraft)
        case mitm(MITMListDraft)
    }

    public let id = UUID()
    public private(set) var kind: Kind
    /// The same text, read as the other kind.
    private var other: Kind?
    /// The rules for sites are what a reader made of a text. It leaves out lines
    /// that mean something in the MITM tab, such as a site to leave alone: only
    /// the reader for that tab may make MITM rules of the text.
    private var wasRead: Bool
    /// Why that reader did not take the text.
    private var refused: String?

    public init(_ kind: Kind) { self.init(kind, other: nil, wasRead: false) }

    fileprivate init(_ kind: Kind, other: Kind?, wasRead: Bool, refused: String? = nil) {
        (self.kind, self.other, self.wasRead, self.refused) = (kind, other, wasRead, refused)
    }

    public var isMITM: Bool { if case .mitm = kind { true } else { false } }
    /// Nothing of it is saved yet.
    public var isNew: Bool {
        switch kind {
        case .rules(let d): d.old == nil
        case .mitm(let d): d.old == nil
        }
    }

    /// Makes it a list of the other kind, with what was typed so far.
    /// - Parameter text: the rules in the editor; nil: too many to edit, so they
    ///   are as they were read.
    /// - Returns: why it stays as it is; nil: it changed.
    public mutating func change(name: String, source: String?, text: String?) -> String? {
        guard isNew else { return nil }
        if case .rules(let d) = kind, wasRead {
            guard text == nil || text == d.list.text, refused != nil || other != nil else {
                return tr("This list was read as rules for sites, and then changed. Read it again to use it in the MITM tab.")
            }
            if let refused { return tr("This cannot be a list for the MITM tab: \(refused)") }
        }
        let was = kind
        switch kind {
        case .rules(let d):
            var new = MITMListDraft(list: MITMList(name: name, lines: Lines.split(text ?? d.list.text)))
            if text == nil || text == d.list.text, case .mitm(let read)? = other { new = read }
            (new.list.name, new.list.source, new.list.onlyHere) = (name, source, d.list.onlyHere)
            new.list.description = d.list.description
            kind = .mitm(new)
        case .mitm(let d):
            let typed = text ?? d.list.text
            var new = RuleListDraft(list: RuleList(name: name))
            if text == nil || text == d.list.text, case .rules(let read)? = other { new = read } else {
                // As they are, also those that are no rules for sites: the editor says which.
                new.list.domains = typed.isEmpty ? [] : typed.components(separatedBy: "\n")
                wasRead = false
            }
            (new.list.name, new.list.source, new.list.onlyHere) = (name, source, d.list.onlyHere)
            new.list.description = d.list.description
            kind = .rules(new)
        }
        // Once something was typed, what was read is no longer the same text.
        other = text == nil || text == was.text ? was : nil
        return nil
    }
}

extension OpenList.Kind {
    fileprivate var text: String {
        switch self {
        case .rules(let d): d.list.text
        case .mitm(let d): d.list.text
        }
    }
}

extension HelperAPI {
    /// Reads the text of a new list, whichever kind it is. Nothing is saved.
    /// - Parameter mitm: it may be rules for the MITM tab.
    public func readAnyList(_ text: String, name: String, source: String?, mitm: Bool) async throws -> OpenList {
        let sites: Result<RuleListImport, any Error>
        do { sites = .success(try await readList(text)) } catch { sites = .failure(error) }
        let rules = (try? sites.get()).map { OpenList.Kind.rules(RuleListDraft($0, name: name, source: source)) }
        let left = (try? sites.get())?.leftOutCount ?? .max
        // In version 2 it says itself what it is.
        guard mitm, !Hiss.isHiss(text: text) else {
            return OpenList(.rules(RuleListDraft(try sites.get(), name: name, source: source)), other: nil, wasRead: true)
        }
        let tab: MITMListImport
        do { tab = try await readMITMList(text) } catch {
            return OpenList(.rules(RuleListDraft(try sites.get(), name: name, source: source)), other: nil, wasRead: true, refused: error.localizedDescription)
        }
        let lines = OpenList.Kind.mitm(MITMListDraft(tab, name: name, source: source))
        guard let rules else { return OpenList(lines) }
        return tab.leftOutCount < left ? OpenList(lines, other: rules, wasRead: true) : OpenList(rules, other: lines, wasRead: true)
    }
}

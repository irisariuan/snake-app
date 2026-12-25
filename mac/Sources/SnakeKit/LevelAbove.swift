import SwiftUI

extension EnvironmentValues {
    /// Where a setting that is left alone comes from: "As the Default Page".
    @Entry public var levelAbove = ""
}

extension ClientConfig {
    /// The words for a policy in this folder.
    public func levelAbove(policyIn folder: String?) -> String {
        folders.contains { $0.name == folder } ? tr("As the Folder") : tr("As the Default Page")
    }

    /// The words for a folder in this one.
    public func levelAbove(folderIn parent: String?) -> String {
        guard let parent, !parent.isEmpty else { return tr("As the Default Page") }
        return tr("As “\(parent)”")
    }
}

/// "As the Default Page (On)"
public func asAbove(_ level: String, _ now: String) -> String { tr("\(level) (\(now))") }

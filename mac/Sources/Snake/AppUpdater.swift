import Foundation
import Security
import SnakeKit

/// Keeps a downloaded Snake up to date: looks once a day for a newer
/// version on GitHub, downloads it, and puts it in this app's place when
/// Snake restarts or quits.
///
/// What it installs is signed with a Developer ID certificate of the team
/// that signed this app, and newer than this app by a number that the
/// signature covers. Where it was downloaded from proves nothing.
@MainActor @Observable
final class AppUpdater {
    /// nil in an app that was built by hand (see UpdateNotice).
    static let shared: AppUpdater? = {
        guard let mine = AppRelease.Number(Bundle.main.infoDictionary?["CFBundleVersion"] as? String),
              let team = ownTeam() else { return nil }
        return AppUpdater(mine: mine, team: team)
    }()

    enum State: Equatable {
        case idle
        case looking
        case downloading(AppRelease.Number)
        case ready(AppRelease.Number)
    }

    let mine: AppRelease.Number
    private let team: String
    private(set) var state = State.idle
    private(set) var checked: Date?
    private(set) var problem: String?
    /// The new app, checked, in a folder of its own.
    private var ready: (number: AppRelease.Number, folder: URL)?
    private var loop: Task<Void, Never>?
    private static let checkedKey = "updateChecked"

    private init(mine: AppRelease.Number, team: String) {
        (self.mine, self.team) = (mine, team)
        checked = UserDefaults.standard.object(forKey: Self.checkedKey) as? Date
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                // Not at once: routing starts first after a login.
                try? await Task.sleep(for: .seconds(60))
                // One that failed is tried again in an hour.
                if UpdateNotice.isOn, AppUpdate.due(self?.checked) { await self?.look(asked: false) }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    var busy: Bool {
        switch state {
        case .looking, .downloading: true
        case .idle, .ready: false
        }
    }

    /// asked: the person did, and hears why it failed.
    func look(asked: Bool = true) async {
        guard !busy else { return }
        state = .looking
        defer { state = ready.map { .ready($0.number) } ?? .idle }
        do {
            if let new = try await AppRelease.newest(), new.number > (ready?.number ?? mine) {
                state = .downloading(new.number)
                let folder = try await Self.fetch(new, team: team, for: Bundle.main.bundleURL)
                if let old = ready?.folder { try? FileManager.default.removeItem(at: old) }
                ready = (new.number, folder)
            }
            (checked, problem) = (Date(), nil)
            UserDefaults.standard.set(checked, forKey: Self.checkedKey)
        } catch {
            if asked { problem = error.localizedDescription }
        }
    }

    /// Puts the new app in this one's place; returns what went wrong. Only
    /// right before this copy ends: it runs on with the old code.
    func install() -> String? {
        guard let new = ready else { return nil }
        ready = nil
        state = .idle
        defer { try? FileManager.default.removeItem(at: new.folder) }
        do {
            _ = try FileManager.default.replaceItemAt(Bundle.main.bundleURL, withItemAt: new.folder.appending(path: "Snake.app"),
                                                      options: .usingNewMetadataOnly)
            return nil
        } catch {
            return tr("The update could not be installed: \(error.localizedDescription)")
        }
    }

    private struct Problem: LocalizedError {
        let errorDescription: String?
    }

    /// Downloads the version and checks it. The folder it returns holds
    /// Snake.app and is on the same disk as the app, so that installing it
    /// is only a change of names.
    private nonisolated static func fetch(_ release: AppRelease, team: String, for app: URL) async throws -> URL {
        let files = FileManager.default
        // macOS runs an app that was not moved out of the disk image or the
        // Downloads folder from a place that cannot be written.
        guard files.isWritableFile(atPath: app.deletingLastPathComponent().path(percentEncoded: false)),
              files.isWritableFile(atPath: app.path(percentEncoded: false)) else {
            throw Problem(errorDescription: tr("Snake cannot replace itself here. Move it to the Applications folder, then check again."))
        }
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        do {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (file, response) = try await session.download(from: release.download)
            let image = folder.appending(path: "Snake.dmg")
            try files.moveItem(at: file, to: image)
            try AppUpdate.check((response as? HTTPURLResponse)?.statusCode ?? 0)
            try await Task.detached { try unpack(image, release.number, team, in: folder) }.value
            return folder
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    private nonisolated static func unpack(_ image: URL, _ number: AppRelease.Number, _ team: String, in folder: URL) throws {
        let files = FileManager.default
        let unsigned = Problem(errorDescription: tr("The update is not signed by the developer of this app, so it was not installed."))
        let unreadable = Problem(errorDescription: tr("The update could not be opened."))
        // Before macOS opens it.
        guard signed(image, by: team, identifier: nil) else { throw unsigned }
        let disk = folder.appending(path: "disk")
        try files.createDirectory(at: disk, withIntermediateDirectories: false)
        let paths = [disk, image].map { $0.path(percentEncoded: false) }
        guard run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", paths[0], paths[1]]) else { throw unreadable }
        let new = folder.appending(path: "Snake.app")
        let copied = run("/usr/bin/ditto", [disk.appending(path: "Snake.app").path(percentEncoded: false), new.path(percentEncoded: false)])
        if !run("/usr/bin/hdiutil", ["detach", "-quiet", paths[0]]) { _ = run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", paths[0]]) }
        guard copied else { throw unreadable }
        // The copy is what gets installed, so the copy is what is checked.
        guard signed(new, by: team, identifier: "com.ariuan.snake") else { throw unsigned }
        guard let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist")),
              AppRelease.Number(info["CFBundleVersion"] as? String) == number else { throw unreadable }
        try? files.removeItem(at: image)
        try? files.removeItem(at: disk)
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// The team in this app's own signature; nil without one.
    private static func ownTeam() -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return team
    }

    /// Whether every part of it is signed with a Developer ID certificate
    /// of the team. The two numbers are Apple's marks for Developer ID, on
    /// the certificate that issued it and on the certificate itself (as in
    /// the requirement codesign writes into such an app).
    private nonisolated static func signed(_ file: URL, by team: String, identifier: String?) -> Bool {
        var text = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(team)\""
        if let identifier { text += " and identifier \"\(identifier)\"" }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}

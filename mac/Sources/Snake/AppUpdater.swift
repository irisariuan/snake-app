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

    enum Work: Equatable {
        case looking
        case downloading(AppRelease.Number)
    }

    /// A new app that waits, checked, in a folder of its own.
    private struct Ready {
        let number: AppRelease.Number
        let folder: URL
        /// The person had it looked for, rather than the daily look.
        var asked: Bool
    }

    let mine: AppRelease.Number
    private let team: String
    private(set) var work: Work?
    private(set) var checked: Date?
    private(set) var problem: String?
    /// The newest version GitHub had, whether or not it could be fetched.
    private(set) var newest: AppRelease.Number?
    private var ready: Ready?
    /// A version that cannot be used here, which trying again does not
    /// change: it is not downloaded every hour.
    private(set) var refused: (number: AppRelease.Number, at: Date)?
    private var loop: Task<Void, Never>?
    private var tidied = false
    private static let checkedKey = "updateChecked"
    private static let newestKey = "updateNewest"

    private init(mine: AppRelease.Number, team: String) {
        (self.mine, self.team) = (mine, team)
        checked = UserDefaults.standard.object(forKey: Self.checkedKey) as? Date
        newest = AppRelease.Number(UserDefaults.standard.string(forKey: Self.newestKey))
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                // Not at once: routing starts first after a login.
                try? await Task.sleep(for: .seconds(60))
                await self?.lookIfDue()
                try? await Task.sleep(for: .seconds(3600), tolerance: .seconds(300))
            }
        }
    }

    /// Before the first download: what an earlier run left goes away.
    private func tidyOnce() async {
        guard !tidied else { return }
        tidied = true
        await Task.detached { Self.tidy() }.value
    }

    private func lookIfDue() async {
        if work == nil { await tidyOnce() }
        guard UpdateNotice.isOn else { return }
        // One that is known but not here yet: the download failed, or it
        // could not be put in place when Snake quit.
        let missing = isBehind && ready == nil && refused == nil
        if missing || AppUpdate.due(checked) { await look(asked: false) }
    }

    var isBehind: Bool { newest.map { $0 > mine } ?? false }

    /// The version that is installed when Snake restarts or quits. With the
    /// updates switched off (on: false) only one the person asked for.
    func offered(on: Bool) -> AppRelease.Number? {
        guard let ready, on || ready.asked else { return nil }
        return ready.number
    }

    /// asked: the person did, and hears of every failure.
    func look(asked: Bool = true) async {
        guard work == nil else { return }
        work = .looking
        defer { work = nil }
        await tidyOnce()
        do {
            let found = try await AppRelease.newest()
            (checked, newest) = (Date(), found?.number)
            UserDefaults.standard.set(checked, forKey: Self.checkedKey)
            UserDefaults.standard.set(newest?.description, forKey: Self.newestKey)
            guard let found, found.number > (ready?.number ?? mine) else {
                (problem, refused) = (nil, nil)
                if asked { ready?.asked = true }
                return
            }
            if !asked, let refused, refused.number == found.number, !AppUpdate.due(refused.at) { return }
            work = .downloading(found.number)
            let folder = try await Self.fetch(found, team: team, for: Bundle.main.bundleURL)
            let old = ready?.folder
            ready = Ready(number: found.number, folder: folder, asked: asked)
            (problem, refused) = (nil, nil)
            if let old { try? FileManager.default.removeItem(at: old) }
        } catch let error as Problem {
            problem = error.localizedDescription
            if case .downloading(let number) = work { refused = (number, Date()) }
        } catch {
            if asked { problem = error.localizedDescription }
        }
    }

    /// Puts the new app in this one's place; returns what went wrong. Only
    /// right before this copy ends: it runs on with the old code.
    func install() -> String? {
        guard offered(on: UpdateNotice.isOn) != nil, let new = ready else { return nil }
        ready = nil
        defer { try? FileManager.default.removeItem(at: new.folder) }
        let app = new.folder.appending(path: "Snake.app")
        do {
            // It may have waited for weeks, where other programs can write.
            try Self.check(app, new.number, team)
            _ = try FileManager.default.replaceItemAt(Bundle.main.bundleURL, withItemAt: app, options: .usingNewMetadataOnly)
            return nil
        } catch {
            return tr("The update could not be installed: \(error.localizedDescription)")
        }
    }

    /// The app ends: nothing of a download that still runs is left behind.
    func abandon() {
        if work != nil { Self.tidy() }
    }

    private struct Problem: LocalizedError {
        let errorDescription: String?
    }

    /// Where updates are kept. Not in a temporary folder: macOS empties
    /// those, and an update can wait for long.
    private nonisolated static let place = URL.applicationSupportDirectory.appending(path: "Snake/Updates")

    /// Removes what earlier downloads left, with a disk image still open.
    private nonisolated static func tidy() {
        let files = FileManager.default
        for folder in (try? files.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? [] {
            let disk = folder.appending(path: "disk")
            if files.fileExists(atPath: disk.path(percentEncoded: false)) { detach(disk) }
            try? files.removeItem(at: folder)
        }
    }

    private nonisolated static func detach(_ disk: URL) {
        let path = disk.path(percentEncoded: false)
        if !run("/usr/bin/hdiutil", ["detach", "-quiet", path]) { _ = run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", path]) }
    }

    /// Downloads the version and checks it. The folder it returns holds
    /// Snake.app.
    private nonisolated static func fetch(_ release: AppRelease, team: String, for app: URL) async throws -> URL {
        let files = FileManager.default
        // macOS runs an app that was not moved out of the disk image or the
        // Downloads folder from a place that cannot be written.
        guard files.isWritableFile(atPath: app.deletingLastPathComponent().path(percentEncoded: false)),
              files.isWritableFile(atPath: app.path(percentEncoded: false)) else {
            throw Problem(errorDescription: tr("Snake cannot replace itself here. Move it to the Applications folder, then check again."))
        }
        let folder = place.appending(path: UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // "This method works only when" both are "on the same volume"
        // (FileManager.replaceItemAt).
        guard volume(folder) == volume(app) else {
            try? files.removeItem(at: folder)
            throw Problem(errorDescription: tr("Snake cannot replace itself here. Move it to the Applications folder, then check again."))
        }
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

    private nonisolated static func volume(_ place: URL) -> NSObject? {
        (try? place.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }

    private nonisolated static func unpack(_ image: URL, _ number: AppRelease.Number, _ team: String, in folder: URL) throws {
        let files = FileManager.default
        // Before macOS opens it.
        guard signed(image, by: team, identifier: nil) else { throw unsigned }
        let disk = folder.appending(path: "disk")
        try files.createDirectory(at: disk, withIntermediateDirectories: false)
        guard run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint",
                                       disk.path(percentEncoded: false), image.path(percentEncoded: false)]) else { throw unreadable }
        let new = folder.appending(path: "Snake.app")
        let copied = run("/usr/bin/ditto", [disk.appending(path: "Snake.app").path(percentEncoded: false), new.path(percentEncoded: false)])
        detach(disk)
        guard copied else { throw unreadable }
        // The copy is what gets installed, so the copy is what is checked.
        try check(new, number, team)
        try? files.removeItem(at: image)
        try? files.removeItem(at: disk)
    }

    private nonisolated static var unsigned: Problem {
        Problem(errorDescription: tr("The update is not signed by the developer of this app, so it was not installed."))
    }

    private nonisolated static var unreadable: Problem { Problem(errorDescription: tr("The update could not be opened.")) }

    /// Throws unless the app is whole, from the team, of this version and
    /// for this macOS.
    private nonisolated static func check(_ app: URL, _ number: AppRelease.Number, _ team: String) throws {
        guard signed(app, by: team, identifier: "com.ariuan.snake") else { throw unsigned }
        guard let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")),
              AppRelease.Number(info["CFBundleVersion"] as? String) == number,
              let needs = info["LSMinimumSystemVersion"] as? String else { throw unreadable }
        let parts = needs.split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts[1], patchVersion: parts[2])) else {
            throw Problem(errorDescription: tr("Snake \(number.description) needs macOS \(needs) or later."))
        }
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

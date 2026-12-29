import AppKit

/// "1.10.0" is newer than "1.9". A leading "v", as in release tags, does not matter.
struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]

    init?(_ text: String) {
        let numbers = text.trimmingPrefix("v").split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.contains(nil) else { return nil }
        parts = numbers.compactMap { $0 }
    }

    var description: String { parts.map(String.init).joined(separator: ".") }

    static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }

    static func < (a: AppVersion, b: AppVersion) -> Bool {
        for index in 0..<max(a.parts.count, b.parts.count) {
            let (x, y) = (index < a.parts.count ? a.parts[index] : 0, index < b.parts.count ? b.parts[index] : 0)
            if x != y { return x < y }
        }
        return false
    }
}

/// A newer version of the app, published as a GitHub release.
struct AppUpdate: Equatable {
    let version: AppVersion
    let notes: String
    let archive: URL

    /// What GitHub says about the newest release. Nil when it is not newer than `current`.
    init?(release data: Data, newerThan current: AppVersion) throws {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String, browser_download_url: URL }
            let tag_name: String
            let body: String?
            let assets: [Asset]
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard let version = AppVersion(release.tag_name) else { throw UpdateError.unreadable }
        guard version > current else { return nil }
        guard let archive = release.assets.first(where: { $0.name == "Verso.zip" })?.browser_download_url, archive.scheme == "https" else {
            throw UpdateError.unreadable
        }
        self.version = version
        self.archive = archive
        notes = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum UpdateError: LocalizedError {
    case unreachable, unreadable, damaged, cannotReplace

    var errorDescription: String? {
        switch self {
        case .unreachable: "GitHub did not answer. Check the connection and try again."
        case .unreadable: "The newest release has no version of Verso this one can install."
        case .damaged: "The download is not a complete copy of Verso. Nothing was changed."
        case .cannotReplace: "Verso cannot replace itself where it is now. Move it to the Applications folder, open it there and try again."
        }
    }
}

enum UpdateService {
    static let newestRelease = URL(string: "https://api.github.com/repos/mrundeville-hub/Verso/releases/latest")!

    static func check(current: AppVersion) async throws -> AppUpdate? {
        var request = URLRequest(url: newestRelease, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { throw UpdateError.unreachable }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try AppUpdate(release: data, newerThan: current)
        case 404: return nil // nothing has been released yet
        default: throw UpdateError.unreachable
        }
    }

    /// Downloads the update and puts it in the place of `app`. The old copy stays until the new one is in.
    static func install(_ update: AppUpdate, over app: URL) async throws {
        let files = FileManager.default
        guard files.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw UpdateError.cannotReplace }
        guard
            let (download, response) = try? await URLSession.shared.download(from: update.archive),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { throw UpdateError.unreachable }
        defer { try? files.removeItem(at: download) }

        // On the same disk as the app, so that the swap is one move.
        guard let folder = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true) else {
            throw UpdateError.cannotReplace
        }
        defer { try? files.removeItem(at: folder) }
        try await run("/usr/bin/ditto", "-x", "-k", download.path, folder.path)

        let new = folder.appending(path: "Verso.app")
        guard let bundle = Bundle(url: new), bundle.bundleIdentifier == Bundle(url: app)?.bundleIdentifier, bundle.appVersion == update.version else {
            throw UpdateError.damaged
        }
        try await run("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path)
        do {
            _ = try files.replaceItemAt(app, withItemAt: new)
        } catch {
            throw UpdateError.cannotReplace
        }
    }

    private static func run(_ tool: String, _ arguments: String...) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        let status: Int32 = try await withCheckedThrowingContinuation { done in
            process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { done.resume(throwing: UpdateError.damaged) }
        }
        guard status == 0 else { throw UpdateError.damaged }
    }

    /// Quits, and opens the app at `app` once this one is gone.
    @MainActor static func relaunch(_ app: URL) {
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", "\(getpid())", app.path]
        try? waiter.run()
        NSApp.terminate(nil)
    }
}

extension Bundle {
    var appVersion: AppVersion? {
        (object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
    }
}

import AppKit
import Foundation

/// Checks GitHub Releases for a newer build and installs it in place.
/// Uses the public API, falling back to the `gh` CLI (which carries your
/// GitHub login) so it also works if the repo is private.
@MainActor
final class Updater: ObservableObject {
    static let repo = "squeaksquad/tailrsync"
    static let assetName = "tailrsync.zip"

    struct Release: Equatable {
        let tag: String
        let version: String
        let downloadURL: URL?
        let notes: String
    }

    @Published private(set) var available: Release?
    @Published private(set) var busy = false
    /// Shown in an alert after a user-initiated check or a failed install.
    @Published var message: String?

    let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"

    private static let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// Whether this copy runs from an .app bundle it can replace.
    var canInstall: Bool { Bundle.main.bundlePath.hasSuffix(".app") }

    func check(userInitiated: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        guard let release = await latestRelease() else {
            if userInitiated { message = "Couldn't reach GitHub to check for updates." }
            return
        }
        if Self.isNewer(release.version, than: currentVersion) {
            available = release
        } else {
            available = nil
            if userInitiated { message = "tailrsync \(currentVersion) is the latest version." }
        }
    }

    func installAndRelaunch() async {
        guard let release = available, canInstall, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("tailrsync-update-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = try await download(release, into: work)

            let unpacked = work.appendingPathComponent("unpacked")
            let unzip = await runCommand("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
            let newApp = unpacked.appendingPathComponent("tailrsync.app")
            guard unzip.status == 0, FileManager.default.fileExists(atPath: newApp.path) else {
                throw UpdateError("The downloaded update couldn't be unpacked.")
            }
            let verify = await runCommand("/usr/bin/codesign", ["--verify", "--deep", newApp.path])
            guard verify.status == 0 else { throw UpdateError("The downloaded app's signature is invalid.") }

            // Swap the bundle once this process has exited, then reopen it.
            let script = work.appendingPathComponent("swap.sh")
            try """
            #!/bin/sh
            while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
            rm -rf \(shellQuote(Bundle.main.bundlePath)) && mv \(shellQuote(newApp.path)) \(shellQuote(Bundle.main.bundlePath))
            open \(shellQuote(Bundle.main.bundlePath))
            """.write(to: script, atomically: true, encoding: .utf8)
            let swapper = Process()
            swapper.executableURL = URL(fileURLWithPath: "/bin/sh")
            swapper.arguments = [script.path]
            try swapper.run()
            NSApp.terminate(nil)
        } catch {
            message = "Update failed: \((error as? UpdateError)?.text ?? error.localizedDescription)"
        }
    }

    // MARK: - GitHub

    private func latestRelease() async -> Release? {
        let path = "repos/\(Self.repo)/releases/latest"
        if let url = URL(string: "https://api.github.com/\(path)") {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let release = Self.parse(data) {
                return release
            }
        }
        // Private repo or rate-limited: use the gh CLI's login.
        guard let gh = Self.gh else { return nil }
        let r = await runCommand(gh, ["api", path])
        guard r.status == 0 else { return nil }
        return Self.parse(Data(r.out.joined(separator: "\n").utf8))
    }

    private func download(_ release: Release, into dir: URL) async throws -> URL {
        let dest = dir.appendingPathComponent(Self.assetName)
        if let url = release.downloadURL,
           let (tmp, response) = try? await URLSession.shared.download(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200 {
            try FileManager.default.moveItem(at: tmp, to: dest)
            return dest
        }
        guard let gh = Self.gh else { throw UpdateError("Couldn't download the update.") }
        let r = await runCommand(gh, ["release", "download", release.tag, "-R", Self.repo,
                                      "-p", Self.assetName, "-D", dir.path, "--clobber"])
        guard r.status == 0, FileManager.default.fileExists(atPath: dest.path) else {
            throw UpdateError(r.errorText.isEmpty ? "Couldn't download the update." : r.errorText)
        }
        return dest
    }

    static func parse(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else { return nil }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let asset = assets.first { $0["name"] as? String == assetName }
        let url = (asset?["browser_download_url"] as? String).flatMap(URL.init(string:))
        return Release(tag: tag,
                       version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
                       downloadURL: url,
                       notes: json["body"] as? String ?? "")
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private struct UpdateError: Error {
        let text: String
        init(_ text: String) { self.text = text }
    }
}

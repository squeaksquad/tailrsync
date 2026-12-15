import Foundation

/// What to copy where, already in rsync's argument form.
struct TransferJob {
    var sources: [String]
    var destination: String

    /// Local files/folders → a folder on the remote machine.
    static func send(_ sources: [URL], to target: String, folder: String, quote: Bool) -> TransferJob {
        // No trailing slash on sources: rsync copies each folder itself, not its contents.
        TransferJob(sources: sources.map { $0.standardizedFileURL.path },
                    destination: remote(target, withSlash(folder), quote: quote))
    }

    /// Remote files/folders → a local folder.
    static func get(_ paths: [String], from target: String, into folder: URL, quote: Bool) -> TransferJob {
        TransferJob(sources: paths.map { remote(target, $0, quote: quote) },
                    destination: withSlash(folder.standardizedFileURL.path))
    }

    private static func remote(_ target: String, _ path: String, quote: Bool) -> String {
        "\(target):\(quote ? shellQuote(path) : path)"
    }

    private static func withSlash(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }
}

/// Drives rsync: dry runs, copies with byte-level progress, and verification.
@MainActor
final class TransferEngine: ObservableObject {
    enum Phase: Equatable { case idle, scanning, copying, verifying, finished, failed, cancelled }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status = ""
    @Published private(set) var currentFile = ""
    @Published private(set) var bytesDone: Int64 = 0
    @Published private(set) var bytesTotal: Int64 = 0
    @Published private(set) var log: [String] = []

    /// e.g. "openrsync: protocol version 29" or "rsync  version 3.4.1  protocol version 32"
    let rsyncVersion: String
    /// openrsync and rsync < 3.2.4 pass the remote path through the remote
    /// shell, so spaces must be quoted by us. Newer rsync escapes it itself.
    let quoteRemotePath: Bool
    /// The remote-shell command handed to rsync's -e. Overridable for tests.
    let sshCommand: String

    private var streamer: LineStreamer?
    private var cancelled = false

    init(sshCommand: String? = nil) {
        self.sshCommand = sshCommand
            ?? ProcessInfo.processInfo.environment["TAILRSYNC_SSH"]
            ?? ([Tools.ssh] + Tools.sshOptions).joined(separator: " ")
        let version = Self.readVersion()
        rsyncVersion = version
        quoteRemotePath = Self.needsQuoting(version)
    }

    var isBusy: Bool { [.scanning, .copying, .verifying].contains(phase) }

    var fraction: Double? {
        guard bytesTotal > 0 else { return phase == .copying ? nil : (phase == .finished ? 1 : nil) }
        return min(1, Double(bytesDone) / Double(bytesTotal))
    }

    func reset() {
        guard !isBusy else { return }
        phase = .idle
        status = ""
        currentFile = ""
        bytesDone = 0
        bytesTotal = 0
        log = []
    }

    func cancel() {
        cancelled = true
        streamer?.cancel()
    }

    // MARK: - Operations

    /// Lists what a copy would transfer, without copying.
    func dryRun(_ job: TransferJob) async {
        begin(.scanning, "Checking what would be copied…")
        let scan = await listChanges(job)
        guard finishIfStopped(scan.status, scan.errors) else { return }
        let files = scan.entries.filter { !$0.isDir }
        log = scan.entries.map { "\($0.isDir ? "dir " : "file") \($0.name)" }
        bytesTotal = files.reduce(0) { $0 + $1.size }
        phase = .finished
        status = files.isEmpty
            ? "Nothing to copy: the destination is already up to date."
            : "Would copy \(files.count) file\(files.count == 1 ? "" : "s") (\(Self.bytes(bytesTotal))). Nothing was copied."
    }

    /// Copies, then verifies with a second dry run.
    func copy(_ job: TransferJob) async {
        begin(.scanning, "Scanning…")
        let scan = await listChanges(job)
        guard finishIfStopped(scan.status, scan.errors) else { return }

        let files = scan.entries.filter { !$0.isDir }
        bytesTotal = files.reduce(0) { $0 + $1.size }
        if files.isEmpty {
            phase = .finished
            status = "Already up to date: nothing to copy."
            return
        }

        phase = .copying
        var completed: Int64 = 0, currentSize: Int64 = 0, count = 0
        var errors: [String] = []
        let args = arguments(job, dryRun: false)
        let exit = await stream(args) { [self] line, isError in
            if line.hasPrefix("FILE:"), let e = Entry(String(line.dropFirst(5))) {
                guard !e.isDir else { return }
                completed += currentSize
                currentSize = e.size
                count += 1
                currentFile = e.name
                bytesDone = completed
                status = "Copying \(count) of \(files.count)…"
            } else if let n = Self.progressBytes(line) {
                bytesDone = completed + min(n, currentSize)
            } else if isError {
                errors.append(line)
                log.append(line)
            }
        }
        // 24 = some source files vanished mid-copy; the rest went fine.
        guard finishIfStopped(exit == 24 ? 0 : exit, errors) else { return }
        bytesDone = bytesTotal
        currentFile = ""

        phase = .verifying
        status = "Verifying…"
        let check = await listChanges(job)
        guard finishIfStopped(check.status, check.errors) else { return }
        let differ = check.entries.filter { !$0.isDir }
        log += differ.map { "differs: \($0.name)" }
        phase = differ.isEmpty ? .finished : .failed
        status = differ.isEmpty
            ? "Done: \(files.count) file\(files.count == 1 ? "" : "s") (\(Self.bytes(bytesTotal))) copied and verified."
            : "Copied, but \(differ.count) file\(differ.count == 1 ? "" : "s") still differ. See the log."
    }

    /// Compares source and destination without copying.
    func verify(_ job: TransferJob) async {
        begin(.verifying, "Comparing…")
        let check = await listChanges(job)
        guard finishIfStopped(check.status, check.errors) else { return }
        let differ = check.entries.filter { !$0.isDir }
        log = differ.map { "differs: \($0.name)" }
        phase = .finished
        status = differ.isEmpty
            ? "In sync: the destination matches."
            : "\(differ.count) file\(differ.count == 1 ? "" : "s") missing or different on the destination."
    }

    // MARK: - rsync plumbing

    struct Entry {
        let size: Int64
        let name: String
        var isDir: Bool { name.hasSuffix("/") }

        /// Parses an "--out-format=%l|%n" line.
        init?(_ line: String) {
            guard let bar = line.firstIndex(of: "|"), let size = Int64(line[..<bar]) else { return nil }
            self.size = size
            self.name = String(line[line.index(after: bar)...])
        }
    }

    func arguments(_ job: TransferJob, dryRun: Bool) -> [String] {
        var args = ["-a", "--partial", "-e", sshCommand]
        args += dryRun ? ["-n", "--out-format=%l|%n"] : ["--progress", "--out-format=FILE:%l|%n"]
        return args + job.sources + [job.destination]
    }

    private func listChanges(_ job: TransferJob) async -> (status: Int32, entries: [Entry], errors: [String]) {
        var entries: [Entry] = [], errors: [String] = []
        let status = await stream(arguments(job, dryRun: true)) { line, isError in
            if isError { errors.append(line) } else if let e = Entry(line) { entries.append(e) }
        }
        return (status, entries, errors)
    }

    private func stream(_ args: [String], onLine: @escaping LineStreamer.LineHandler) async -> Int32 {
        if cancelled { return -2 }
        return await withCheckedContinuation { cont in
            let s = LineStreamer(Tools.rsync, args, onLine: onLine) { [self] status in
                streamer = nil
                cont.resume(returning: status)
            }
            streamer = s
            do { try s.start() } catch {
                streamer = nil
                cont.resume(returning: -1)
            }
        }
    }

    private func begin(_ p: Phase, _ message: String) {
        cancelled = false
        phase = p
        status = message
        currentFile = ""
        bytesDone = 0
        bytesTotal = 0
        log = []
    }

    /// Returns true to continue; otherwise records cancellation or failure.
    private func finishIfStopped(_ exit: Int32, _ errors: [String]) -> Bool {
        if cancelled {
            phase = .cancelled
            status = "Cancelled. Run Copy again to resume; finished files are skipped."
            return false
        }
        guard exit != 0 else { return true }
        let detail = errors.filter { !$0.hasPrefix("**") }.suffix(3).joined(separator: " ")
        phase = .failed
        status = "rsync failed (exit \(exit))" + (detail.isEmpty ? "." : ": \(detail)")
        log += errors
        return false
    }

    /// Parses a --progress line such as "  3,000,000 100%  246.96MB/s ...".
    static func progressBytes(_ line: String) -> Int64? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[1].hasSuffix("%") else { return nil }
        return Int64(parts[0].replacingOccurrences(of: ",", with: ""))
    }

    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    private static func readVersion() -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: Tools.rsync)
        p.arguments = ["--version"]
        p.standardOutput = pipe
        p.standardError = pipe
        guard (try? p.run()) != nil else { return "rsync not found" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").first.map(String.init) ?? ""
    }

    static func needsQuoting(_ version: String) -> Bool {
        if version.contains("openrsync") { return true }
        guard let r = version.range(of: #"version (\d+)\.(\d+)\.(\d+)"#, options: .regularExpression) else { return true }
        let nums = version[r].dropFirst("version ".count).split(separator: ".").compactMap { Int($0) }
        guard nums.count == 3 else { return true }
        return (nums[0], nums[1], nums[2]) < (3, 2, 4)
    }
}

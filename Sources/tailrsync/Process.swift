import Foundation

/// Locations of the command-line tools the app drives. GUI apps don't get the
/// shell's PATH, so these are resolved from known install locations.
enum Tools {
    static let ssh = "/usr/bin/ssh"

    /// Non-interactive: never prompt for a password inside a GUI app, fail fast,
    /// and trust a tailnet host's key the first time it's seen.
    static let sshOptions = [
        "-o", "BatchMode=yes",
        "-o", "ConnectTimeout=8",
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", "LogLevel=ERROR",
    ]

    static let tailscale = firstExecutable([
        "/usr/local/bin/tailscale",
        "/opt/homebrew/bin/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    ])

    /// Prefers a full rsync 3.x (Homebrew) over the system openrsync.
    static let rsync = firstExecutable([
        "/opt/homebrew/bin/rsync",
        "/usr/local/bin/rsync",
        "/usr/bin/rsync",
    ]) ?? "/usr/bin/rsync"

    private static func firstExecutable(_ paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// Single-quotes a string for a POSIX shell.
func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Runs a process and delivers its stdout/stderr line by line on the main
/// thread. Lines are split on both \n and \r, so rsync progress updates arrive
/// as separate lines.
final class LineStreamer {
    typealias LineHandler = @MainActor (_ line: String, _ isError: Bool) -> Void
    typealias ExitHandler = @MainActor (_ status: Int32) -> Void

    private let process = Process()
    private let queue = DispatchQueue(label: "tailrsync.streamer")
    private var buffers: [Bool: Data] = [:]
    private var closedPipes: Set<Bool> = []
    private var exited = false
    private var finished = false
    private var status: Int32 = 0
    /// Keeps the streamer alive while the process runs, so callers needn't.
    private var keepAlive: LineStreamer?
    private let onLine: LineHandler
    private let onExit: ExitHandler

    init(_ executable: String, _ arguments: [String], onLine: @escaping LineHandler, onExit: @escaping ExitHandler) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        self.onLine = onLine
        self.onExit = onExit
    }

    func start() throws {
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        attach(out.fileHandleForReading, isError: false)
        attach(err.fileHandleForReading, isError: true)
        process.terminationHandler = { p in
            self.queue.async {
                self.exited = true
                self.status = p.terminationStatus
                self.finishIfDone()
            }
        }
        keepAlive = self
        do { try process.run() } catch {
            keepAlive = nil
            throw error
        }
    }

    func cancel() {
        if process.isRunning { process.terminate() }
    }

    private func attach(_ handle: FileHandle, isError: Bool) {
        handle.readabilityHandler = { fh in
            let data = fh.availableData
            // EOF can be reported more than once before the handler is removed.
            if data.isEmpty { fh.readabilityHandler = nil }
            self.queue.async {
                if data.isEmpty {
                    guard !self.closedPipes.contains(isError) else { return }
                    if let rest = self.buffers[isError], !rest.isEmpty {
                        self.deliver([String(decoding: rest, as: UTF8.self)], isError: isError)
                    }
                    self.buffers[isError] = nil
                    self.closedPipes.insert(isError)
                    self.finishIfDone()
                    return
                }
                var buf = self.buffers[isError, default: Data()]
                buf.append(data)
                var lines: [String] = []
                while let i = buf.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                    let line = buf[buf.startIndex..<i]
                    if !line.isEmpty { lines.append(String(decoding: line, as: UTF8.self)) }
                    buf = Data(buf[buf.index(after: i)...])
                }
                self.buffers[isError] = buf
                self.deliver(lines, isError: isError)
            }
        }
    }

    private func deliver(_ lines: [String], isError: Bool) {
        guard !lines.isEmpty else { return }
        let handler = onLine
        DispatchQueue.main.async {
            MainActor.assumeIsolated { lines.forEach { handler($0, isError) } }
        }
    }

    private func finishIfDone() {
        guard exited, closedPipes.count == 2, !finished else { return }
        finished = true
        process.terminationHandler = nil
        let s = status, handler = onExit
        DispatchQueue.main.async {
            MainActor.assumeIsolated { handler(s) }
        }
        keepAlive = nil
    }
}

struct RunResult {
    var status: Int32
    var out: [String]
    var err: [String]

    /// stderr with ssh's informational noise removed, for showing to the user.
    var errorText: String {
        err.filter { !$0.hasPrefix("**") && !$0.hasPrefix("Pseudo-terminal") }
            .joined(separator: "\n")
    }
}

/// Runs a command to completion and collects its output.
@MainActor
func runCommand(_ executable: String, _ arguments: [String]) async -> RunResult {
    await withCheckedContinuation { cont in
        var out: [String] = [], err: [String] = []
        let streamer = LineStreamer(executable, arguments,
            onLine: { line, isError in
                if isError { err.append(line) } else { out.append(line) }
            },
            onExit: { status in
                cont.resume(returning: RunResult(status: status, out: out, err: err))
            })
        do { try streamer.start() } catch {
            cont.resume(returning: RunResult(status: -1, out: [], err: [error.localizedDescription]))
        }
    }
}

import XCTest
@testable import tailrsync

@MainActor
final class TransferEngineTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tailrsync-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A stand-in for ssh: drops options and the host, then runs the command
    /// through /bin/sh, the way a remote login shell would.
    private func fakeSSH() throws -> String {
        let url = root.appendingPathComponent("fakessh")
        try """
        #!/bin/sh
        while [ $# -gt 0 ]; do case "$1" in -o|-l|-p) shift 2;; -*) shift;; *) shift; break;; esac; done
        exec /bin/sh -c "$*"
        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private func write(_ path: String, bytes: Int) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<bytes).map { UInt8($0 % 251) }).write(to: url)
    }

    func testCopiesFolderItselfIntoDestinationWithSpaces() async throws {
        try write("src/My Folder/big file.bin", bytes: 2_000_000)
        try write("src/My Folder/sub dir/a.txt", bytes: 10)
        let dest = root.appendingPathComponent("dest dir/AT AAX")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let engine = TransferEngine(sshCommand: try fakeSSH())
        let source = root.appendingPathComponent("src/My Folder")
        let job = TransferJob.send([source], to: "fakehost", folder: dest.path, quote: engine.quoteRemotePath)

        await engine.dryRun(job)
        XCTAssertEqual(engine.phase, .finished, engine.status)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("My Folder").path),
                       "dry run must not copy")

        await engine.copy(job)
        XCTAssertEqual(engine.phase, .finished, engine.status)
        XCTAssertTrue(engine.status.contains("verified"), engine.status)
        XCTAssertEqual(engine.bytesDone, 2_000_010)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("My Folder/big file.bin").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("My Folder/sub dir/a.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("big file.bin").path),
                       "contents must not spill into the destination")

        await engine.verify(job)
        XCTAssertTrue(engine.status.hasPrefix("In sync"), engine.status)

        try write("src/My Folder/new.txt", bytes: 5)
        await engine.verify(job)
        XCTAssertTrue(engine.status.hasPrefix("1 file"), engine.status)
    }

    func testGetPullsSelectedItemsIntoLocalFolder() async throws {
        try write("remote side/My Folder/sub dir/a.txt", bytes: 10)
        try write("remote side/b file.txt", bytes: 1_000)
        try write("remote side/not selected.txt", bytes: 5)
        let remote = root.appendingPathComponent("remote side").path
        let local = root.appendingPathComponent("local dest")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)

        let engine = TransferEngine(sshCommand: try fakeSSH())
        let job = TransferJob.get([remote + "/My Folder", remote + "/b file.txt"], from: "fakehost",
                                  into: local, quote: engine.quoteRemotePath)
        await engine.copy(job)
        XCTAssertEqual(engine.phase, .finished, engine.status)
        XCTAssertEqual(engine.bytesDone, 1_010)
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.appendingPathComponent("My Folder/sub dir/a.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.appendingPathComponent("b file.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.appendingPathComponent("not selected.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.appendingPathComponent("sub dir").path))

        await engine.verify(job)
        XCTAssertTrue(engine.status.hasPrefix("In sync"), engine.status)
    }

    func testFailureIsReported() async throws {
        let engine = TransferEngine(sshCommand: "/usr/bin/false")
        try write("src/x.txt", bytes: 1)
        await engine.copy(.send([root.appendingPathComponent("src/x.txt")], to: "nohost", folder: "/tmp", quote: true))
        XCTAssertEqual(engine.phase, .failed, engine.status)
    }

    func testParsing() {
        XCTAssertEqual(TransferEngine.progressBytes("      3,000,000 100%  246.96MB/s   00:00:00 (xfer#1, to-check=1/4)"), 3_000_000)
        XCTAssertEqual(TransferEngine.progressBytes("   32768   1%    1.2MB/s    0:00:10"), 32768)
        XCTAssertNil(TransferEngine.progressBytes("FILE:12|a b"))
        XCTAssertEqual(TransferEngine.Entry("12|My Folder/a|b.txt")?.name, "My Folder/a|b.txt")
        XCTAssertTrue(TransferEngine.needsQuoting("openrsync: protocol version 29"))
        XCTAssertTrue(TransferEngine.needsQuoting("rsync  version 3.2.3  protocol version 31"))
        XCTAssertFalse(TransferEngine.needsQuoting("rsync  version 3.4.1  protocol version 32"))
        XCTAssertEqual(shellQuote("it's"), #"'it'\''s'"#)
    }
}

final class SSHConfigAndUpdaterTests: XCTestCase {
    func testUserFromHostNameMatch() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("ssh-config-\(UUID().uuidString)").path
        try """
        # Tailscale hosts
        Host desk-pc
            HostName desk-pc.tailnet-example.ts.net
            User "jane doe"

        Host m2
          HostName=studio-mac
          User jdoe

        Host *
            User nobody
        """.write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }

        XCTAssertEqual(SSHConfig.user(for: ["studio-mac", "studio-mac.tailnet-example.ts.net."], configPath: path),
                       .init(user: "jdoe", alias: "m2"))
        XCTAssertEqual(SSHConfig.user(for: ["desk-pc", "desk-pc.tailnet-example.ts.net."], configPath: path)?.user, "jane doe")
        XCTAssertNil(SSHConfig.user(for: ["searxng"], configPath: path), "wildcard blocks are left to ssh")
    }

    @MainActor
    func testVersionsAndReleaseParsing() {
        XCTAssertTrue(Updater.isNewer("0.2.0", than: "0.1.0"))
        XCTAssertTrue(Updater.isNewer("0.10.0", than: "0.9.1"))
        XCTAssertTrue(Updater.isNewer("1.0.1", than: "1.0"))
        XCTAssertFalse(Updater.isNewer("0.2.0", than: "0.2.0"))
        XCTAssertFalse(Updater.isNewer("0.1.9", than: "0.2.0"))

        let json = #"{"tag_name":"v0.3.0","body":"notes","assets":[{"name":"tailrsync.zip","browser_download_url":"https://example.com/tailrsync.zip"}]}"#
        let r = Updater.parse(Data(json.utf8))
        XCTAssertEqual(r?.version, "0.3.0")
        XCTAssertEqual(r?.downloadURL?.absoluteString, "https://example.com/tailrsync.zip")
    }
}

import Foundation

struct RemoteItem: Identifiable, Hashable {
    let name: String
    let isDir: Bool
    var id: String { name }
}

/// Browses the remote machine's filesystem over SSH.
@MainActor
final class RemoteBrowser: ObservableObject {
    @Published private(set) var path = ""
    @Published private(set) var items: [RemoteItem] = []
    var folders: [String] { items.filter(\.isDir).map(\.name) }
    @Published private(set) var loading = false
    @Published var error: String?

    private(set) var target: String?
    private var generation = 0

    static func lastPath(for target: String) -> String {
        UserDefaults.standard.string(forKey: "path.\(target)") ?? ""
    }

    /// Opens a folder; an empty path means the remote home folder.
    func open(target: String, path: String) async {
        self.target = target
        generation += 1
        let gen = generation
        loading = true
        error = nil

        let cd = path.isEmpty ? "cd" : "cd -- \(shellQuote(path))"
        let r = await runCommand(Tools.ssh, Tools.sshOptions + [target, "\(cd) && pwd && ls -1Ap"])
        guard gen == generation else { return }  // a newer request superseded this one
        loading = false

        if r.status != 0 {
            // 255 is ssh's own failure (can't connect / auth). Otherwise the folder
            // probably vanished, so fall back to home.
            if r.status != 255, !path.isEmpty {
                await open(target: target, path: "")
                return
            }
            error = r.errorText.isEmpty ? "ssh exited with status \(r.status)." : r.errorText
            items = []
            return
        }
        guard let first = r.out.first else {
            error = "Unexpected empty reply from \(target)."
            return
        }
        self.path = first
        // `ls -p` marks folders with a trailing slash. Folders sort first.
        items = r.out.dropFirst()
            .map { $0.hasSuffix("/") ? RemoteItem(name: String($0.dropLast()), isDir: true) : RemoteItem(name: $0, isDir: false) }
            .sorted { a, b in
                a.isDir != b.isDir ? a.isDir : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        UserDefaults.standard.set(first, forKey: "path.\(target)")
    }

    func enter(_ folder: String) async {
        guard let target else { return }
        await open(target: target, path: Self.join(path, folder))
    }

    func up() async {
        guard let target, path != "/" else { return }
        await open(target: target, path: (path as NSString).deletingLastPathComponent)
    }

    func home() async {
        guard let target else { return }
        await open(target: target, path: "")
    }

    func reload() async {
        guard let target else { return }
        await open(target: target, path: path)
    }

    func makeFolder(_ name: String) async {
        guard let target, !name.isEmpty else { return }
        let newPath = Self.join(path, name)
        let r = await runCommand(Tools.ssh, Tools.sshOptions + [target, "mkdir -p -- \(shellQuote(newPath))"])
        if r.status != 0 {
            error = r.errorText.isEmpty ? "Couldn't create folder." : r.errorText
            return
        }
        await open(target: target, path: newPath)
    }

    static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }
}

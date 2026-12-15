import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var tailnet = Tailnet()
    @StateObject private var browser = RemoteBrowser()
    @StateObject private var engine = TransferEngine()
    @EnvironmentObject private var updater: Updater

    @AppStorage("selectedHost") private var storedHost = ""
    @State private var selection: String?
    @State private var user = ""
    /// User found for the selected machine in ~/.ssh/config, used when `user` is empty.
    @State private var configMatch: SSHConfig.Match?
    @State private var newHost = ""
    @State private var sources: [URL] = []
    @State private var showHidden = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var dropTargeted = false
    @State private var showLog = false
    @AppStorage("direction") private var direction = Direction.send.rawValue
    @AppStorage("localFolder") private var localFolderPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path
    /// Names selected in the remote browser (Get mode).
    @State private var remoteSelection = Set<String>()

    private var target: String? {
        guard let host = selection, !host.isEmpty else { return nil }
        let login = user.isEmpty ? configMatch?.user : user
        return login.map { "\($0)@\(host)" } ?? host
    }

    private var userPlaceholder: String {
        configMatch.map { "\($0.user) (ssh config: \($0.alias))" } ?? "default"
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } detail: {
            if let host = selection {
                detail(host)
            } else {
                ContentUnavailableView("Pick a machine", systemImage: "network",
                                       description: Text("Choose a machine on your tailnet."))
            }
        }
        .task {
            await tailnet.refresh()
            if !storedHost.isEmpty { selection = storedHost }
        }
        .onChange(of: selection) { _, host in hostChanged(host) }
        .toolbar {
            if let release = updater.available {
                Button {
                    Task { await updater.installAndRelaunch() }
                } label: {
                    Label("Update to \(release.version)", systemImage: "arrow.down.circle.fill")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(updater.busy || !updater.canInstall)
                .help(updater.canInstall ? "Download, install and relaunch" : "Not running from an .app bundle")
            }
        }
        .alert("tailrsync", isPresented: Binding(get: { updater.message != nil }, set: { if !$0 { updater.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(updater.message ?? "")
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Tailnet") {
                if let error = tailnet.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                ForEach(tailnet.peers) { peer in
                    HostRow(name: peer.id, detail: peer.os, online: peer.online).tag(peer.id)
                }
            }
            Section("SSH hosts") {
                ForEach(tailnet.customHosts, id: \.self) { host in
                    HostRow(name: host, detail: "ssh alias", online: nil)
                        .tag(host)
                        .contextMenu {
                            Button("Remove") {
                                if selection == host { selection = nil }
                                tailnet.removeCustom(host)
                            }
                        }
                }
                TextField("Add host or alias…", text: $newHost)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        let h = newHost.trimmingCharacters(in: .whitespaces)
                        tailnet.addCustom(h)
                        if !h.isEmpty { selection = h }
                        newHost = ""
                    }
            }
        }
        .toolbar {
            Button {
                Task { await tailnet.refresh() }
            } label: {
                Label("Refresh machines", systemImage: "arrow.clockwise")
            }
        }
    }

    // MARK: - Detail

    private var isGet: Bool { direction == Direction.get.rawValue }

    private func detail(_ host: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header(host)
            if isGet {
                remoteBox(host, title: "Copy from \(host)  ·  select files or folders, double-click to open")
                localDestinationBox
            } else {
                sourceBox
                remoteBox(host, title: "Into this folder on \(host)  ·  double-click to open")
            }
            actionBar
        }
        .padding(16)
    }

    private func header(_ host: String) -> some View {
        HStack(spacing: 10) {
            Text(host).font(.title2.bold())
            if let state = tailnet.link[host] {
                LinkBadge(state: state)
            }
            Picker("Direction", selection: $direction) {
                Label("Send", systemImage: "arrow.up.right").tag(Direction.send.rawValue)
                Label("Get", systemImage: "arrow.down.left").tag(Direction.get.rawValue)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Send copies from this Mac to \(host). Get copies from \(host) to this Mac.")
            .disabled(engine.isBusy)
            Spacer()
            Text("User").foregroundStyle(.secondary)
            TextField(userPlaceholder, text: $user)
                .frame(width: 220)
                .onSubmit { userChanged(host) }
        }
    }

    /// Send: local files and folders to copy.
    private var sourceBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                if sources.isEmpty {
                    Text("Drop folders or files here")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                } else {
                    ForEach(sources, id: \.self) { url in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable().frame(width: 18, height: 18)
                            Text(url.lastPathComponent)
                            Text(url.deletingLastPathComponent().path)
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.head)
                            Spacer()
                            Button {
                                sources.removeAll { $0 == url }
                            } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    Button("Add…", action: chooseSources)
                    if !sources.isEmpty { Button("Clear") { sources = [] } }
                }
            }
            .padding(4)
        } label: {
            Text("Copy")
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.accentColor, lineWidth: 2)
                .opacity(dropTargeted ? 1 : 0)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadURLs(providers) { addSource($0) }
            return true
        }
    }

    /// Get: the local folder that receives the copy.
    private var localDestinationBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: localFolder.path))
                        .resizable().frame(width: 18, height: 18)
                    Text(localFolder.path)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1).truncationMode(.head)
                    Spacer()
                    Button("Choose…", action: chooseLocalFolder)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([localFolder])
                    } label: { Image(systemName: "magnifyingglass") }
                        .help("Show in Finder")
                }
                ForEach(selectedRemoteItems) { item in
                    previewLine(localFolder.appendingPathComponent(item.name).path + (item.isDir ? "/" : ""),
                                merges: item.isDir && localFolderContains(item.name))
                }
            }
            .padding(4)
        } label: {
            Text("Into this folder on this Mac  ·  drop a folder to change it")
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.accentColor, lineWidth: 2)
                .opacity(dropTargeted ? 1 : 0)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadURLs(providers) { url in
                if url.hasDirectoryPath { localFolderPath = url.standardizedFileURL.path }
            }
            return true
        }
    }

    private func remoteBox(_ host: String, title: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Button { Task { await browser.up() } } label: { Image(systemName: "chevron.up") }
                        .help("Parent folder")
                        .disabled(browser.path == "/" || browser.path.isEmpty)
                    Button { Task { await browser.home() } } label: { Image(systemName: "house") }
                        .help("Home folder")
                    Text(browser.path.isEmpty ? "…" : browser.path)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1).truncationMode(.head)
                        .textSelection(.enabled)
                    Spacer()
                    if browser.loading { ProgressView().controlSize(.small) }
                    Toggle("Hidden", isOn: $showHidden).toggleStyle(.checkbox)
                    Button { newFolderName = ""; showNewFolder = true } label: { Image(systemName: "folder.badge.plus") }
                        .help("New folder here")
                        .disabled(browser.path.isEmpty)
                    Button { Task { await browser.reload() } } label: { Image(systemName: "arrow.clockwise") }
                        .help("Reload")
                }
                if let error = browser.error {
                    Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                }
                // Selecting only matters for Get; Send copies into the open folder.
                List(visibleItems, selection: isGet ? $remoteSelection : .constant(Set<String>())) { item in
                    Label {
                        Text(item.name)
                    } icon: {
                        Image(systemName: item.isDir ? "folder.fill" : "doc")
                            .foregroundStyle(item.isDir ? Color.accentColor : .secondary)
                    }
                    .foregroundStyle(item.isDir || isGet ? .primary : .secondary)
                }
                .contextMenu(forSelectionType: String.self) { _ in
                } primaryAction: { names in
                    guard names.count == 1, let name = names.first,
                          browser.items.contains(where: { $0.name == name && $0.isDir }) else { return }
                    Task { await browser.enter(name) }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .frame(minHeight: 140)

                if !isGet, !sources.isEmpty, !browser.path.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(sources, id: \.self) { url in
                            previewLine(RemoteBrowser.join(browser.path, url.lastPathComponent) + (url.hasDirectoryPath ? "/" : ""),
                                        merges: browser.folders.contains(url.lastPathComponent))
                        }
                    }
                }
            }
            .padding(4)
        } label: {
            Text(title)
        }
        .alert("New folder", isPresented: $showNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") { Task { await browser.makeFolder(newFolderName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Created inside \(browser.path)")
        }
        .onChange(of: browser.path) { _, _ in remoteSelection = [] }
    }

    private func previewLine(_ path: String, merges: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary)
            Text(path)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
            if merges {
                Text("merges into existing folder")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if engine.phase != .idle {
                if engine.isBusy {
                    if let f = engine.fraction { ProgressView(value: f) } else { ProgressView().progressViewStyle(.linear) }
                }
                HStack {
                    Image(systemName: statusIcon).foregroundStyle(statusColor)
                    Text(engine.status).textSelection(.enabled)
                    Spacer()
                    if engine.bytesTotal > 0, engine.phase == .copying {
                        Text("\(TransferEngine.bytes(engine.bytesDone)) of \(TransferEngine.bytes(engine.bytesTotal))")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                if !engine.currentFile.isEmpty {
                    Text(engine.currentFile)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            HStack {
                Button(showLog ? "Hide log" : "Log") { showLog.toggle() }
                    .disabled(engine.log.isEmpty)
                Text(engine.rsyncVersion).font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                if engine.isBusy {
                    Button("Cancel", role: .cancel) { engine.cancel() }
                } else {
                    Button("Dry Run") { run(engine.dryRun) }
                        .help("Show what would be copied without copying")
                    Button("Verify") { run(engine.verify) }
                        .help("Check the destination matches the source")
                    Button(isGet ? "Get" : "Send") { run(engine.copy) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
            }
            .disabled(!engine.isBusy && job == nil)
            if showLog {
                ScrollView {
                    Text(engine.log.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(height: 120)
                .background(.background.secondary)
            }
        }
    }

    // MARK: - Helpers

    private var visibleItems: [RemoteItem] {
        showHidden ? browser.items : browser.items.filter { !$0.name.hasPrefix(".") }
    }

    private var selectedRemoteItems: [RemoteItem] {
        browser.items.filter { remoteSelection.contains($0.name) }
    }

    private var localFolder: URL { URL(fileURLWithPath: localFolderPath, isDirectory: true) }

    private func localFolderContains(_ name: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: localFolder.appendingPathComponent(name).path, isDirectory: &isDir) && isDir.boolValue
    }

    /// The transfer the buttons would run, or nil if something's missing.
    private var job: TransferJob? {
        guard let target, !browser.path.isEmpty, !browser.loading, browser.error == nil else { return nil }
        if isGet {
            let paths = selectedRemoteItems.map { RemoteBrowser.join(browser.path, $0.name) }
            guard !paths.isEmpty else { return nil }
            return .get(paths, from: target, into: localFolder, quote: engine.quoteRemotePath)
        }
        guard !sources.isEmpty else { return nil }
        return .send(sources, to: target, folder: browser.path, quote: engine.quoteRemotePath)
    }

    private var statusIcon: String {
        switch engine.phase {
        case .finished: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "stop.circle"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var statusColor: Color {
        switch engine.phase {
        case .finished: return .green
        case .failed: return .red
        case .cancelled: return .orange
        default: return .accentColor
        }
    }

    private func run(_ op: @escaping @MainActor (TransferJob) async -> Void) {
        guard let job else { return }
        Task { await op(job) }
    }

    private func loadURLs(_ providers: [NSItemProvider], _ handle: @escaping @MainActor (URL) -> Void) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { handle(url) } }
            }
        }
    }

    private func addSource(_ url: URL) {
        let u = url.standardizedFileURL
        if !sources.contains(u) { sources.append(u) }
    }

    private func chooseSources() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        if panel.runModal() == .OK { panel.urls.forEach(addSource) }
    }

    private func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = localFolder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { localFolderPath = url.standardizedFileURL.path }
    }

    private func hostChanged(_ host: String?) {
        guard let host else { return }
        storedHost = host
        user = UserDefaults.standard.string(forKey: "user.\(host)") ?? ""
        let names = tailnet.peers.first { $0.id == host }?.names ?? [host]
        configMatch = SSHConfig.user(for: names)
        engine.reset()
        openBrowser()
        if !tailnet.isCustom(host) { Task { await tailnet.ping(host) } }
    }

    private func userChanged(_ host: String) {
        let u = user.trimmingCharacters(in: .whitespaces)
        user = u
        UserDefaults.standard.set(u, forKey: "user.\(host)")
        openBrowser()
    }

    private func openBrowser() {
        guard let target else { return }
        Task { await browser.open(target: target, path: RemoteBrowser.lastPath(for: target)) }
    }
}

enum Direction: String {
    case send, get
}

private struct HostRow: View {
    let name: String
    let detail: String
    let online: Bool?

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(online == nil ? Color.blue : (online! ? Color.green : Color.gray))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .opacity(online == false ? 0.55 : 1)
    }
}

private struct LinkBadge: View {
    let state: Tailnet.LinkState

    var body: some View {
        Text(state.label)
            .font(.caption)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
            .help("Tailscale path to this machine. Relayed connections are slower.")
    }

    private var color: Color {
        switch state {
        case .checking: return .secondary
        case .direct: return .green
        case .relayed: return .orange
        case .unreachable: return .red
        }
    }
}

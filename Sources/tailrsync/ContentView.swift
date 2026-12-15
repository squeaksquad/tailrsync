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
                ContentUnavailableView("Pick a destination", systemImage: "network",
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

    private func detail(_ host: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header(host)
            sourceBox
            destinationBox(host)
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
            Spacer()
            Text("User").foregroundStyle(.secondary)
            TextField(userPlaceholder, text: $user)
                .frame(width: 220)
                .onSubmit { userChanged(host) }
        }
    }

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
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { addSource(url) }
                }
            }
            return true
        }
    }

    private func destinationBox(_ host: String) -> some View {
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
                List(visibleFolders, id: \.self) { name in
                    Label(name, systemImage: "folder")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { Task { await browser.enter(name) } }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .frame(minHeight: 140)

                if !sources.isEmpty, !browser.path.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(sources, id: \.self) { url in
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary)
                                Text(RemoteBrowser.join(browser.path, url.lastPathComponent) + (url.hasDirectoryPath ? "/" : ""))
                                    .font(.system(.caption, design: .monospaced))
                                    .lineLimit(1).truncationMode(.middle)
                                if browser.folders.contains(url.lastPathComponent) {
                                    Text("merges into existing folder")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
            }
            .padding(4)
        } label: {
            Text("Into this folder on \(host)  ·  double-click to open")
        }
        .alert("New folder", isPresented: $showNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") { Task { await browser.makeFolder(newFolderName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Created inside \(browser.path)")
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
                    Button("Copy") { run(engine.copy) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
            }
            .disabled(!engine.isBusy && !canRun)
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

    private var visibleFolders: [String] {
        showHidden ? browser.folders : browser.folders.filter { !$0.hasPrefix(".") }
    }

    private var canRun: Bool {
        target != nil && !sources.isEmpty && !browser.path.isEmpty && !browser.loading && browser.error == nil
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

    private func run(_ op: @escaping @MainActor ([URL], String, String) async -> Void) {
        guard let target else { return }
        let dest = browser.path
        Task { await op(sources, target, dest) }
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

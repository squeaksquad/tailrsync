import AppKit
import SwiftUI

@main
struct TailRsyncApp: App {
    @StateObject private var updater = Updater()

    init() {
        // Lets `swift run` (no .app bundle) show a normal window and Dock icon.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("tailrsync") {
            ContentView()
                .frame(minWidth: 820, minHeight: 600)
                .environmentObject(updater)
                .task { await updater.check(userInitiated: false) }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    Task { await updater.check(userInitiated: true) }
                }
            }
        }
    }
}

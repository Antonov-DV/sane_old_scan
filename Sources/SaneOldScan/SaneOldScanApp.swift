import SwiftUI

@main
struct SaneOldScanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = ScanViewModel()

    var body: some Scene {
        WindowGroup("SaneOldScan") {
            ContentView()
                .environmentObject(viewModel)
        }
        .windowResizability(.contentMinSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

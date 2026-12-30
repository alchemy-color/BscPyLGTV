import SwiftUI

@main
struct BscPyLgtvApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup("BscPyLGTV") {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 1020, minHeight: 680)
                .task {
                    appState.startBridge()
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1180, height: 760)
    }
}

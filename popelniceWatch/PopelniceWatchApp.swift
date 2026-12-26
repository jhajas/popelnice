import SwiftUI

@main
struct PopelniceWatchApp: App {
    @StateObject private var viewModel = WatchViewModel()

    var body: some Scene {
        WindowGroup {
            BinListView()
                .environmentObject(viewModel)
        }
    }
}

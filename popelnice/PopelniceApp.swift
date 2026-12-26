//
//  popelniceApp.swift
//  popelnice
//
//  Created by Josef Hajas on 2025-04-25.
//

import SwiftUI

@main
struct PopelniceApp: App {
    @StateObject private var viewModel: TrashBinViewModel

    init() {
        let viewModel = TrashBinViewModel()
        let sync = LocationSync.shared
        sync.activate()
        // Offer the same locations in the Apple Watch app.
        viewModel.watchedDidChange = { sync.send($0) }
        sync.send(viewModel.watched)
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(viewModel)
        }
    }
}

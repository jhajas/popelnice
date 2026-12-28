//
//  popelniceApp.swift
//  popelnice
//
//  Created by Josef Hajas on 2025-04-25.
//

import SwiftUI

@main
struct PopelniceApp: App {
    @StateObject private var viewModel = TrashBinViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(viewModel)
        }
    }
}

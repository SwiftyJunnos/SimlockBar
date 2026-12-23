import AppKit
import Foundation
import SwiftUI

struct SimlockBarApp: App {
    static let settingsWindowID = "simlockbar-settings"

    @StateObject private var viewModel = MonitorViewModel()
    @StateObject private var updater = AppUpdater()

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(viewModel: viewModel, updater: updater)
        } label: {
            MenuBarLabelView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)

        Window("SimlockBar 설정", id: Self.settingsWindowID) {
            SettingsView(viewModel: viewModel, updater: updater)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 500, height: 760)
    }
}

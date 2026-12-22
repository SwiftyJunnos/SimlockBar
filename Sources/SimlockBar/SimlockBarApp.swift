import AppKit
import Foundation
import SwiftUI

struct SimlockBarApp: App {
    static let settingsWindowID = "simlockbar-settings"

    @StateObject private var viewModel = MonitorViewModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(viewModel: viewModel)
        } label: {
            MenuBarLabelView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)

        Window("SimlockBar 설정", id: Self.settingsWindowID) {
            SettingsView(viewModel: viewModel)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 500, height: 620)
    }
}

import AppKit
import SimlockBarCore
import SwiftUI

/// Renders the views offscreen. It does not open the menu or read the screen.
/// The window is never key, so AppKit draws switches and default buttons in gray.
@MainActor
enum ScreenshotCapturer {
    private enum Appearance: String, CaseIterable {
        case dark, light

        var nsAppearance: NSAppearance? {
            NSAppearance(named: self == .dark ? .darkAqua : .aqua)
        }
    }

    static func run(outputDirectory: URL) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        Task { @MainActor in
            let live = MonitorViewModel(autoStartPolling: false)
            await live.fetchOnceForSnapshot()
            capture(viewModel: live, updater: AppUpdater(startsUpdater: false), name: "live", in: outputDirectory)

            #if DEBUG
            captureEditor(viewModel: live, in: outputDirectory)
            for sample in SampleData.all {
                let viewModel = MonitorViewModel(autoStartPolling: false)
                viewModel.showSample(
                    snapshot: sample.snapshot,
                    config: sample.config,
                    localDaemonEnvironments: sample.localDaemonEnvironments,
                    localDaemonStates: sample.localDaemonStates
                )
                let updater = AppUpdater(startsUpdater: false)
                updater.showSample(pendingUpdate: sample.pendingUpdate)
                capture(viewModel: viewModel, updater: updater, name: "sample-\(sample.name)", in: outputDirectory)
            }
            #endif
            exit(0)
        }

        app.run()
        exit(0)
    }

    private static func capture(
        viewModel: MonitorViewModel, updater: AppUpdater, name: String, in directory: URL
    ) {
        for appearance in Appearance.allCases {
            render(
                PopoverContentView(viewModel: viewModel, updater: updater)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)),
                appearance: appearance,
                to: directory.appendingPathComponent("popover-\(name)-\(appearance.rawValue).png")
            )
            render(
                SettingsView(viewModel: viewModel, updater: updater)
                    .background(Color(nsColor: .windowBackgroundColor)),
                height: 760,
                appearance: appearance,
                to: directory.appendingPathComponent("settings-\(name)-\(appearance.rawValue).png")
            )
        }
    }

    #if DEBUG
    private static func captureEditor(viewModel: MonitorViewModel, in directory: URL) {
        let editors: [(name: String, target: TargetConfig?)] = [
            ("create", nil),
            ("local", .defaultLocal),
            ("ssh", TargetConfig(id: "ssh", name: "Sample Mac Studio", kind: .ssh, sshHost: "user@100.0.0.2")),
        ]
        for editor in editors {
            render(
                TargetEditorSheet(existing: editor.target, viewModel: viewModel, onSave: { _ in }, onCancel: {})
                    .background(Color(nsColor: .windowBackgroundColor)),
                appearance: .dark,
                to: directory.appendingPathComponent("editor-\(editor.name)-dark.png")
            )
        }
    }
    #endif

    /// Without `height`, the image has the size that the view asks for, as the real popover does.
    private static func render(
        _ view: some View,
        height: CGFloat? = nil,
        appearance: Appearance,
        to url: URL
    ) {
        let hostingView = NSHostingView(rootView: view)
        var size = hostingView.fittingSize
        if let height { size.height = height }

        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance.nsAppearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hostingView
        window.setContentSize(size)
        window.display()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        hostingView.layoutSubtreeIfNeeded()

        guard let bitmap = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else { return }
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url, options: .atomic)
        window.orderOut(nil)
    }
}

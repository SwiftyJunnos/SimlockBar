import Combine
import Foundation
import Sparkle

/// Owns Sparkle. release.sh sets the feed URL, so a build from source never replaces itself with a release.
@MainActor
final class AppUpdater: NSObject, ObservableObject {
    enum PendingUpdate {
        /// Sparkle found an update but needs the user, for example to authorize the installation.
        case needsConfirmation(version: String)
        /// Downloaded. It installs when the app quits, or at once with `install`.
        case readyToInstall(version: String, install: () -> Void)

        var version: String {
            switch self {
            case .needsConfirmation(let version), .readyToInstall(let version, _): return version
            }
        }
    }

    @Published private(set) var pendingUpdate: PendingUpdate?
    @Published private(set) var isAvailable = false
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var updatesAutomatically = false

    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    private var controller: SPUStandardUpdaterController?

    init(startsUpdater: Bool = true) {
        super.init()
        guard startsUpdater, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }

        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: self, userDriverDelegate: self
        )
        self.controller = controller
        isAvailable = true
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        readAutomaticSetting()
    }

    func setUpdatesAutomatically(_ enabled: Bool) {
        // Sparkle allows automatic downloads only while automatic checks are on.
        controller?.updater.automaticallyChecksForUpdates = enabled
        controller?.updater.automaticallyDownloadsUpdates = enabled
        readAutomaticSetting()
    }

    /// Opens Sparkle's window. If an update is already pending, Sparkle brings that one to the front.
    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    func installPendingUpdate() {
        switch pendingUpdate {
        case .readyToInstall(_, let install): install()
        case .needsConfirmation: checkForUpdates()
        case nil: break
        }
    }

    private func readAutomaticSetting() {
        guard let updater = controller?.updater else { return }
        updatesAutomatically = updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
    }

    #if DEBUG
    func showSample(pendingUpdate: PendingUpdate?) {
        isAvailable = true
        canCheckForUpdates = true
        updatesAutomatically = true
        self.pendingUpdate = pendingUpdate
    }
    #endif
}

extension AppUpdater: SPUUpdaterDelegate {
    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        pendingUpdate = .readyToInstall(version: item.displayVersionString, install: immediateInstallHandler)
        return true
    }
}

/// A menu bar app is rarely in front, so Sparkle would open its window behind other apps.
/// The popover shows the update instead.
extension AppUpdater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !handleShowingUpdate {
            pendingUpdate = .needsConfirmation(version: update.displayVersionString)
        }
    }

    func standardUserDriverWillFinishUpdateSession() {
        if case .needsConfirmation = pendingUpdate { pendingUpdate = nil }
    }
}

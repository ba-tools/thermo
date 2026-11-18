import Foundation
import Sparkle

/// Wraps Sparkle's standard updater. Feed URL and public key come from
/// Info.plist (SUFeedURL / SUPublicEDKey). The "Check for Updates…" menu item
/// drives a manual check; automatic background checks are enabled via
/// SUEnableAutomaticChecks.
final class UpdaterController {
    static let shared = UpdaterController()

    private let controller: SPUStandardUpdaterController

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    var canCheckForUpdates: Bool {
        controller.updater.canCheckForUpdates
    }
}

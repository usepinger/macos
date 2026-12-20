import AppKit
import Sparkle

/// Wraps Sparkle 2. Sparkle is only started when the process runs from a bundled
/// Pinger.app whose Info.plist has SUFeedURL, so running with swift run during
/// development never touches Sparkle and cannot crash on a missing bundle or feed.
@MainActor
final class UpdaterController {
    static let shared = UpdaterController()

    private var controller: SPUStandardUpdaterController?

    /// True when running from a .app bundle that declares SUFeedURL.
    static var isBundledWithFeed: Bool {
        let bundle = Bundle.main
        guard bundle.bundleURL.pathExtension == "app",
              bundle.bundleIdentifier != nil,
              let feed = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              !feed.isEmpty
        else { return false }
        return true
    }

    var isAvailable: Bool { controller != nil }

    private init() {
        guard Self.isBundledWithFeed else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    /// User-initiated "Check for Updates…".
    func checkForUpdates() {
        guard let controller else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}

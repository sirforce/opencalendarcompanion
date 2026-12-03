import Foundation
import Observation
import Sparkle

/// Checks this project's GitHub releases for a newer version and installs it, using Sparkle.
/// Every update is verified against the project's signing key before it is installed.
@Observable
final class AppUpdater {
    /// Whether "Check for Updates" can be used right now (false while a check is already running).
    private(set) var canCheck = false
    /// Bumped when a setting changes, so views re-read it.
    private var revision = 0

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    /// `enabled` is false for demo and test runs. Development builds never update themselves either.
    init(enabled: Bool) {
        #if DEBUG
        let active = false
        #else
        let active = enabled && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        #endif
        guard active else {
            controller = nil
            return
        }
        // Starting the updater schedules the automatic checks. The first time, Sparkle asks
        // whether you want them.
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let value = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheck = value }
        }
    }

    var isAvailable: Bool { controller != nil }

    var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var automaticallyChecks: Bool {
        get { _ = revision; return controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue; revision += 1 }
    }

    var automaticallyDownloads: Bool {
        get { _ = revision; return controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue; revision += 1 }
    }

    var lastCheck: Date? { _ = revision; return controller?.updater.lastUpdateCheckDate }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
        revision += 1
    }
}

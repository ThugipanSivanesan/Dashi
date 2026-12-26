import Combine
import Sparkle
import SwiftUI

/// Wraps Sparkle's updater, which stays inert when the build has no `SUPublicEDKey`.
@MainActor
final class Updater: ObservableObject {
    private let controller: SPUStandardUpdaterController
    @Published var canCheckForUpdates = false

    init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        let configured = !(key ?? "").isEmpty
        controller = SPUStandardUpdaterController(
            startingUpdater: configured, updaterDelegate: nil, userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }

    /// Presents Sparkle's standard "check for updates" flow.
    func checkForUpdates() {
        controller.updater.checkForUpdates()
    }
}

import AppKit
import DashiCore
import SwiftUI

/// Entry point for the Dashi menu bar app.
@main
struct DashiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var claudeViewModel = Self.viewModel(ClaudeSubscriptionProvider(), "claude")
    @State private var codexViewModel = Self.viewModel(CodexSubscriptionProvider(), "codex")
    @State private var dailyTokensViewModel = DailyTokensViewModel()
    @StateObject private var updater = Updater()

    /// Builds a provider's view model with its own log category.
    private static func viewModel(
        _ provider: any LimitProvider, _ category: String
    ) -> LimitViewModel {
        LimitViewModel(
            provider: provider, consent: UserDefaultsConsentStore(),
            log: RedactingLog(category: category), pollInterval: Settings.pollInterval())
    }

    var body: some Scene {
        MenuBarExtra {
            LimitView(
                claudeViewModel: claudeViewModel,
                codexViewModel: codexViewModel,
                dailyTokensViewModel: dailyTokensViewModel,
                consent: UserDefaultsConsentStore(),
                updater: updater)
        } label: {
            LimitMenuBarLabel(
                claudeViewModel: claudeViewModel, codexViewModel: codexViewModel
            )
            .task { await claudeViewModel.poll() }
            .task { await codexViewModel.poll() }
        }
        .menuBarExtraStyle(.window)
    }
}

/// Hides the Dock icon so Dashi lives only in the menu bar.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

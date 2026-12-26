import Foundation
import Observation

/// Drives the "Today" readout from the local logs.
@MainActor
@Observable
public final class DailyTokensViewModel {
    /// Today's usage, or `nil` until the first load completes.
    public private(set) var tokens: DailyTokens?

    @ObservationIgnored private let claude: DailyTokenReader
    @ObservationIgnored private let codex: DailyTokenReader
    @ObservationIgnored private var isLoading = false

    public convenience init() {
        self.init(
            claude: { TokenLog.claude().tokensToday() }, codex: { TokenLog.codex().tokensToday() })
    }

    init(claude: @escaping DailyTokenReader, codex: @escaping DailyTokenReader) {
        self.claude = claude
        self.codex = codex
    }

    /// Scans both providers' logs at the same time, off the main thread.
    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let claudeScan = Task.detached(priority: .utility, operation: claude)
        let codexScan = Task.detached(priority: .utility, operation: codex)
        tokens = DailyTokens(claude: await claudeScan.value, codex: await codexScan.value)
    }
}

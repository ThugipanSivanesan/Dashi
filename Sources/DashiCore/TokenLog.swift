import Foundation

/// One turn read from a session log.
struct LoggedTurn {
    let timestamp: String?
    /// Identifies the turn, or `nil` when it can't be deduplicated.
    let key: String?
    let tokens: ProviderDailyTokens
}

/// Sums today's token usage from a CLI's append-only JSONL session logs.
struct TokenLog: Sendable {
    static let maxFileBytes = 64 << 20  // 64 MiB

    let directory: URL
    /// Text that every line with usage contains.
    let marker: String
    /// Decodes one line, returning `nil` when it reports no usage.
    let decode: @Sendable (Data, JSONDecoder) -> LoggedTurn?
    var now: @Sendable () -> Date = Date.init
    var calendar = Calendar.current

    /// Returns the current local day's usage, or `nil` when the directory is missing.
    func tokensToday() -> ProviderDailyTokens? {
        guard FileManager.default.fileExists(atPath: directory.path),
            let today = calendar.dateInterval(of: .day, for: now())
        else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let timestamps = TimestampParser()
        var total = ProviderDailyTokens()
        var seen = Set<String>()
        for file in files(modifiedSince: today.start) {
            forEachMarkedLine(of: file) { line in
                guard let turn = decode(line, decoder),
                    let date = turn.timestamp.flatMap(timestamps.date(from:)),
                    date >= today.start, date < today.end,
                    turn.key.map({ seen.insert($0).inserted }) ?? true
                else { return }
                total += turn.tokens
            }
        }
        return total
    }

    /// Lists the regular `.jsonl` files within the size cap that changed since `cutoff`.
    private func files(modifiedSince cutoff: Date) -> [URL] {
        let keys: Set<URLResourceKey> = [
            .contentModificationDateKey, .isRegularFileKey, .fileSizeKey,
        ]
        let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        return (enumerator?.compactMap { $0 as? URL } ?? []).filter { url in
            guard url.pathExtension == "jsonl",
                let values = try? url.resourceValues(forKeys: keys),
                values.isRegularFile == true,
                let modified = values.contentModificationDate,
                let size = values.fileSize
            else { return false }
            return modified >= cutoff && size <= Self.maxFileBytes
        }
    }

    /// Calls `body` with each line of the file that contains the marker.
    private func forEachMarkedLine(of file: URL, _ body: (Data) -> Void) {
        guard let data = try? Data(contentsOf: file) else { return }
        let newline = UInt8(ascii: "\n")
        let marker = Data(marker.utf8)
        var start = data.startIndex
        while let match = data.range(of: marker, in: start..<data.endIndex) {
            let lineStart = data[start..<match.lowerBound].lastIndex(of: newline).map { $0 + 1 }
            let lineEnd = data[match.upperBound...].firstIndex(of: newline) ?? data.endIndex
            body(data[(lineStart ?? start)..<lineEnd])
            start = lineEnd
        }
    }
}

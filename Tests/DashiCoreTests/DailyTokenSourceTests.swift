import XCTest

@testable import DashiCore

/// Writes session logs and scans them with a fixed clock and calendar.
class TokenLogTestCase: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_700_000_000)  // 2023-11-14T22:13:20Z
    let oneTurn = ProviderDailyTokens(inputTokens: 10, outputTokens: 3, unpricedTokens: 13)
    let twoTurns = ProviderDailyTokens(inputTokens: 20, outputTokens: 6, unpricedTokens: 26)

    struct Scan {
        var files: [String: Data] = [:]
        var codex = false
        var prepare: (URL) throws -> Void = { _ in }
    }

    func stamp(_ offset: Double = 0) -> String { now.addingTimeInterval(offset).ISO8601Format() }

    func claude(
        _ time: String? = nil, id: String? = "a", model: String? = nil,
        usage: String = #""input_tokens":10,"output_tokens":3"#
    ) -> String {
        let requestID = id.map { #""requestId":"r-\#($0)","# } ?? ""
        let messageID = id.map { #""id":"m-\#($0)","# } ?? ""
        let model = model.map { #""model":"\#($0)","# } ?? ""
        return #"{"type":"assistant","timestamp":"\#(time ?? stamp())",\#(requestID)"message":{"#
            + #"\#(messageID)\#(model)"usage":{\#(usage)}}}"#
    }

    func codex(_ input: Int, _ cached: Int, _ output: Int, at time: String? = nil) -> String {
        #"{"timestamp":"\#(time ?? stamp())","payload":{"type":"token_count","info":"#
            + #"{"last_token_usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"#
            + #""output_tokens":\#(output)}}}}"#
    }

    func jsonl(_ lines: [String], separator: String = "\n", terminator: String = "\n") -> Data {
        Data((lines.joined(separator: separator) + terminator).utf8)
    }

    func files(_ contents: Data...) -> [String: Data] {
        Dictionary(uniqueKeysWithValues: contents.enumerated().map { ("\($0)/s.jsonl", $1) })
    }

    func claudeFile(_ lines: String...) -> Scan { Scan(files: files(jsonl(lines))) }

    func codexFile(_ lines: String...) -> Scan { Scan(files: files(jsonl(lines)), codex: true) }

    func total(_ scan: Scan, timeZone: TimeZone = .gmt) throws -> ProviderDailyTokens? {
        try withTemporaryDirectory { root in
            for (path, data) in scan.files {
                let url = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
            }
            try scan.prepare(root)
            var source = scan.codex ? TokenLog.codex(directory: root) : .claude(directory: root)
            source.now = { [now] in now }
            source.calendar = Calendar(identifier: .gregorian)
            source.calendar.timeZone = timeZone
            return source.tokensToday()
        }
    }

    func assertTotals(_ cases: KeyValuePairs<String, (Scan, ProviderDailyTokens?)>) throws {
        for (name, (scan, expected)) in cases {
            XCTAssertEqual(try total(scan), expected, name)
        }
    }
}

final class DailyTokenSourceTests: TokenLogTestCase {
    func testFormatTokenCount() {
        let cases: [(Int, String)] = [
            (0, "0"), (823, "823"), (5_600, "5.6K"), (12_340, "12.3K"), (340_000, "340K"),
            (1_000_000, "1M"), (1_200_000, "1.2M"), (3_400_000_000, "3.4B"),
            (999_949, "999.9K"), (999_950, "1M"), (999_999, "1M"), (999_949_999, "999.9M"),
            (999_999_500, "1B"), (-999_950, "-1M"), (-999_999_500, "-1B"),
            (999_999_949_999, "1000B"), (1_000_000_000_000, "1000B"),
            (Int.min, "-9223372036.9B"), (Int.min + 1, "-9223372036.9B"),
        ]
        for (count, expected) in cases {
            XCTAssertEqual(formatTokenCount(count), expected, "\(count)")
        }
    }

    func testLinesWithinOneFile() throws {
        let (line, other, noID) = (claude(), claude(id: "b"), claude(id: nil))
        var invalidUTF8 = jsonl([claude(id: "x", model: "BAD"), line])
        invalidUTF8.replace(Data("BAD".utf8), with: [0xFF, 0xFE, 0xFD])
        let doubleMarker = line.replacing(
            #"{"type""#, with: #"{"toolUseResult":{"usage":{"input_tokens":99}},"type""#)
        let category =
            #""input_tokens":100,"output_tokens":20,"#
            + #""cache_creation_input_tokens":5,"cache_read_input_tokens":7"#
        let crlf = jsonl([line, other], separator: "\r\n", terminator: "\r\n")
        let unterminated = jsonl([line, other], terminator: "")
        let otherType =
            #"{"timestamp":"\#(stamp())","payload":{"type":"event_msg","#
            + #""note":"token_count","info":{"last_token_usage":{"input_tokens":9}}}}"#
        try assertTotals([
            "split by category": (
                claudeFile(claude(usage: category)),
                ProviderDailyTokens(
                    inputTokens: 100, outputTokens: 20, cacheCreationTokens: 5,
                    cacheReadTokens: 7, unpricedTokens: 132)
            ),
            "other day and user line ignored": (
                claudeFile(
                    claude(stamp(-26 * 3600)), #"{"type":"user","timestamp":"\#(stamp())"}"#, other),
                oneTurn
            ),
            "same id deduped": (claudeFile(line, line), oneTurn),
            "no id not deduped": (claudeFile(noID, noID), twoTurns),
            "malformed skipped": (claudeFile(#"{"usage": oops"#, line), oneTurn),
            "no trailing newline": (Scan(files: files(unterminated)), twoTurns),
            "CRLF line ends": (Scan(files: files(crlf)), twoTurns),
            "invalid UTF-8 skipped": (Scan(files: files(invalidUTF8)), oneTurn),
            "marker twice counted once": (claudeFile(doubleMarker), oneTurn),
            "codex cached split from input": (
                codexFile(codex(13_090, 10_112, 385)),
                ProviderDailyTokens(
                    inputTokens: 2_978, outputTokens: 385, cacheReadTokens: 10_112,
                    unpricedTokens: 13_475)
            ),
            "codex non-token_count and other day ignored": (
                codexFile(otherType, codex(500, 0, 50, at: stamp(-26 * 3600)), codex(40, 0, 10)),
                ProviderDailyTokens(inputTokens: 40, outputTokens: 10, unpricedTokens: 50)
            ),
        ])
    }

    func testLocalDayBoundariesFollowTheCalendarTimeZone() throws {
        let cases: KeyValuePairs<String, [String: Bool]> = [
            "UTC": [
                "2023-11-13T23:59:59.999Z": false, "2023-11-14T00:00:00Z": true,
                "2023-11-14T23:59:59Z": true, "2023-11-15T00:00:00Z": false,
            ],
            "Asia/Tokyo": [
                "2023-11-14T14:59:59Z": false, "2023-11-14T15:00:00Z": true,
                "2023-11-15T07:00:00+09:00": true, "2023-11-15T15:00:00.000Z": false,
            ],
            "America/Los_Angeles": [
                "2023-11-14T07:59:59Z": false, "2023-11-14T08:00:00Z": true,
                "2023-11-15T07:59:59Z": true, "2023-11-15T08:00:00Z": false,
            ],
        ]
        for (zone, times) in cases {
            for (time, counted) in times {
                let timeZone = try XCTUnwrap(TimeZone(identifier: zone))
                let total = try total(claudeFile(claude(time)), timeZone: timeZone)
                XCTAssertEqual(total, counted ? oneTurn : .init(), "\(zone) \(time)")
            }
        }
    }

    func testFileSelection() throws {
        let line = jsonl([claude()])
        func change(_ body: @escaping (URL) throws -> Void) -> Scan {
            Scan(files: files(line)) { try body($0.appendingPathComponent("0/s.jsonl")) }
        }
        func resize(_ size: Int) -> Scan {
            change { try FileHandle(forWritingTo: $0).truncate(atOffset: UInt64(size)) }
        }
        let backdate = change { [now] file in
            try FileManager.default.setAttributes(
                [.modificationDate: now - 3 * 86_400], ofItemAtPath: file.path)
        }
        let remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        let (turnA, turnB) = (jsonl([claude(id: "a")]), jsonl([claude(id: "b")]))
        let (codexA, codexB) = (jsonl([codex(1, 0, 2)]), jsonl([codex(1, 0, 2, at: stamp(60))]))
        try assertTotals([
            "summed and deduped across files": (Scan(files: files(turnA, turnB, turnA)), twoTurns),
            "non-jsonl skipped": (Scan(files: ["p/s.json": line, "p/s.txt": line]), .init()),
            "old mtime skipped": (backdate, .init()),
            "64 MiB read": (resize(TokenLog.maxFileBytes), oneTurn),
            "over 64 MiB skipped": (resize(TokenLog.maxFileBytes + 1), .init()),
            "codex summed and deduped across files": (
                Scan(files: files(codexA, codexB, codexA), codex: true),
                ProviderDailyTokens(inputTokens: 2, outputTokens: 4, unpricedTokens: 6)
            ),
            "claude missing directory": (Scan(prepare: remove), nil),
            "codex missing directory": (Scan(codex: true, prepare: remove), nil),
            "claude empty directory": (Scan(), .init()),
            "codex empty directory": (Scan(codex: true), .init()),
        ])
    }
}

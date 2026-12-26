import XCTest

@testable import DashiCore

let providerEpoch = Date(timeIntervalSince1970: 1_000_000)

/// Returns the `LimitError` the provider throws, or `nil` when it returns limits.
func currentLimitsError(_ provider: any LimitProvider) async -> LimitError? {
    do {
        _ = try await provider.currentLimits()
        return nil
    } catch {
        return error as? LimitError ?? .requestFailed("not a LimitError: \(error)")
    }
}

/// Describes each window as "kind title utilization reset-second".
func windowSummary(_ limits: SubscriptionLimits) -> [String] {
    limits.windows.map {
        "\($0.kind) \($0.title) \($0.limit.utilization) "
            + ($0.limit.resetsAt.map { "\(Int($0.timeIntervalSince1970))" } ?? "nil")
    }
}

/// One provider and the request parts the shared endpoint tests expect from it.
private struct Subject: Sendable {
    let name: String
    let url: URL
    let headers: [String: String]
    let okBody: String
    let make:
        @Sendable (@escaping TokenReader<Bool>, @escaping HTTPTransport, URL) -> any LimitProvider

    /// Fetches once and returns the error and the requests sent.
    func fetch(
        status: Int = 200, headers: [String: String] = [:], body: String? = nil, url: URL? = nil,
        read: @escaping TokenReader<Bool> = { true }, transport: HTTPTransport? = nil
    ) async -> (LimitError?, [URLRequest]) {
        let requests = Box<[URLRequest]>([])
        let stub = stubTransport(
            Script(status), body: body ?? okBody, headers: headers, requests: requests)
        let error = await currentLimitsError(make(read, transport ?? stub, url ?? self.url))
        return (error, requests.value)
    }
}

private let subjects =
    [
        Subject(
            name: "Claude", url: ClaudeSubscriptionProvider.defaultURL,
            headers: ["anthropic-beta": "oauth-2025-04-20", "Content-Type": "application/json"],
            okBody: #"{"five_hour":{"utilization":10},"seven_day":{"utilization":5}}"#,
            make: { read, transport, url in
                let token = ClaudeOAuthToken(accessToken: Secret("fake-token"), expiresAt: nil)
                return ClaudeSubscriptionProvider(
                    credentials: { try read() == true ? token : nil },
                    transport: transport, endpoint: url, now: { providerEpoch })
            })
    ]
    + ["fake-account", nil].map { (accountId: String?) in
        Subject(
            name: "Codex \(accountId ?? "no account")", url: CodexSubscriptionProvider.defaultURL,
            headers: [
                "Accept": "application/json", "User-Agent": "Dashi",
                "ChatGPT-Account-Id": accountId,
            ]
            .compactMapValues { $0 },
            okBody: codexPayload(codexWindow(10, nil, 18000), codexWindow(5, nil, 604800)),
            make: { read, transport, url in
                let token = CodexOAuthToken(accessToken: Secret("fake-token"), accountId: accountId)
                return CodexSubscriptionProvider(
                    credentials: { try read() == true ? token : nil },
                    transport: transport, endpoint: url, now: { providerEpoch })
            })
    }

private func codexWindow(_ percent: Double, _ reset: Int?, _ seconds: Int?) -> String {
    #"{"used_percent":\#(percent),"reset_at":\#(reset.map(String.init) ?? "null"),"limit_window_seconds":\#(seconds.map(String.init) ?? "null")}"#
}

private func codexPayload(_ primary: String?, _ secondary: String?) -> String {
    #"{"plan_type":"plus","rate_limit":{"primary_window":\#(primary ?? "null"),"secondary_window":\#(secondary ?? "null")}}"#
}

final class UsageProviderContractTests: XCTestCase {
    /// Refuses plain HTTP, wrong and look-alike hosts before reading credentials or requesting.
    func testRefusesUnexpectedEndpointsBeforeReadingCredentials() async throws {
        for subject in subjects {
            let host = try XCTUnwrap(subject.url.host)
            for bad in [
                "http://\(host)", "https://evil.example", "https://\(host).evil.example",
                "https://evil\(host)", "https://\(host)@evil.example", "ftp://\(host)",
            ] {
                let url = try XCTUnwrap(URL(string: bad + "/usage"))
                let (error, requests) = await subject.fetch(
                    url: url, read: { throw LimitError.needsReauth })
                XCTAssertEqual(
                    error, .requestFailed("refusing to send credentials to an unexpected endpoint"),
                    bad)
                XCTAssertTrue(requests.isEmpty, "\(subject.name) \(bad)")
            }
        }
    }

    /// Sends one GET to the endpoint with the Bearer token and the provider's headers.
    func testSendsTheExpectedRequest() async throws {
        for subject in subjects {
            let requests = Box<[URLRequest]>([])
            let limits = try await subject.make(
                { true }, stubTransport(Script(200), body: subject.okBody, requests: requests),
                subject.url
            ).currentLimits()
            XCTAssertEqual(
                windowSummary(limits), ["session 5-hour 10.0 nil", "weekly Weekly 5.0 nil"])
            XCTAssertEqual(limits.fetchedAt, providerEpoch, subject.name)
            let request = try XCTUnwrap(requests.value.first)
            XCTAssertEqual(request.url, subject.url, subject.name)
            XCTAssertEqual(
                [request.httpMethod, "\(request.timeoutInterval)"], ["GET", "15.0"], subject.name)
            let expected = subject.headers.merging(["Authorization": "Bearer fake-token"]) { $1 }
            XCTAssertEqual(request.allHTTPHeaderFields, expected, subject.name)
        }
    }

    /// Maps each status code and each 429 Retry-After header to the result, with one request each.
    func testMapsStatusCodes() async {
        let statuses: [(Int, LimitError?)] = [
            (200, nil), (401, .needsReauth), (403, .needsReauth), (302, .requestFailed("HTTP 302")),
            (500, .requestFailed("HTTP 500")), (503, .requestFailed("HTTP 503")),
        ]
        let retryAfters: [(String?, TimeInterval?)] = [
            ("120", 120), (" 42 ", 42), ("Mon, 12 Jan 1970 13:48:10 GMT", 90),
            ("Thu, 01 Jan 1970 00:00:00 GMT", 0), ("-5", 0), ("soon", nil), (nil, nil),
        ]
        for subject in subjects {
            for (status, expected) in statuses {
                let (error, requests) = await subject.fetch(status: status)
                XCTAssertEqual(error, expected, "\(subject.name) \(status)")
                XCTAssertEqual(requests.count, 1, "\(subject.name) \(status)")
            }
            for (header, seconds) in retryAfters {
                let headers = header.map { ["Retry-After": $0] } ?? [:]
                let (error, _) = await subject.fetch(status: 429, headers: headers)
                XCTAssertEqual(
                    error, .rateLimited(retryAfter: seconds), "\(subject.name) \(headers)")
            }
        }
    }

    /// Maps transport errors, undecodable bodies, read failures and a missing token to their errors.
    func testMapsFailures() async {
        let timeout = URLError(.timedOut)
        let transports: [(HTTPTransport, LimitError)] = [
            ({ _ in throw timeout }, .requestFailed(timeout.localizedDescription)),
            ({ _ in throw LimitError.rateLimited(retryAfter: 7) }, .rateLimited(retryAfter: 7)),
        ]
        let reads: [(TokenReader<Bool>, LimitError)] = [
            ({ nil }, .notSignedIn),
            (
                { throw CredentialsError.keychain(-50) },
                .requestFailed("credentials: keychain(-50)")
            ),
        ]
        for subject in subjects {
            for (transport, expected) in transports {
                let (error, _) = await subject.fetch(transport: transport)
                XCTAssertEqual(error, expected, subject.name)
            }
            for (read, expected) in reads {
                let (error, requests) = await subject.fetch(read: read)
                XCTAssertEqual(error, expected, subject.name)
                XCTAssertTrue(requests.isEmpty, subject.name)
            }
            for body in ["not json", "[1]", #"{"rate_limit":1,"five_hour":1}"#] {
                let (error, _) = await subject.fetch(body: body)
                guard case .requestFailed(let message) = error, message.hasPrefix("decode: ") else {
                    return XCTFail("\(subject.name) \(body): \(String(describing: error))")
                }
            }
        }
    }
}

final class CodexSubscriptionProviderTests: XCTestCase {
    /// Places each window by its length, not its position, and drops a window with no length.
    func testDecodesWindowsByLength() throws {
        let short = codexWindow(41, 1_000_900, 18000)
        let long = codexWindow(12.5, 1_600_000, 604800)
        let both = ["session 5-hour 41.0 1000900", "weekly Weekly 12.5 1600000"]
        let rows: [(json: String, windows: [String])] = [
            (codexPayload(short, long), both), (codexPayload(long, short), both),
            (codexPayload(long, nil), [both[1]]), (codexPayload(nil, short), [both[0]]),
            (codexPayload(codexWindow(55, 1_000_900, nil), nil), []),
            (#"{"rate_limit":{"primary_window":{"used_percent":55,"reset_at":1000900}}}"#, []),
            (#"{"plan_type":"free"}"#, []),
        ]
        for row in rows {
            let limits = try CodexSubscriptionProvider.decodeUsage(
                Data(row.json.utf8), fetchedAt: providerEpoch)
            XCTAssertEqual(windowSummary(limits), row.windows, row.json)
            XCTAssertEqual(limits.fetchedAt, providerEpoch)
        }
    }
}

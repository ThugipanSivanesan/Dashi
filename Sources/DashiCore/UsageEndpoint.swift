import Foundation

/// Performs an HTTP request.
typealias HTTPTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// A provider's usage endpoint and the only host that may receive its token.
struct UsageEndpoint: Sendable {
    let url: URL
    let allowedHost: String
    var transport: HTTPTransport = UsageEndpoint.urlSession

    /// Sends requests through `URLSession`.
    static let urlSession: HTTPTransport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LimitError.requestFailed("non-HTTP response")
        }
        return (data, http)
    }

    /// Throws unless the URL is HTTPS on the allowed host.
    func validate() throws {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == allowedHost else {
            throw LimitError.requestFailed("refusing to send credentials to an unexpected endpoint")
        }
    }

    /// Requests the endpoint with the token and returns the body of a 200 response.
    func fetch(token: Secret, headers: [String: String], now: Date) async throws -> Data {
        try validate()
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.allHTTPHeaderFields = headers
        request.setValue("Bearer \(token.reveal())", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as LimitError {
            throw error
        } catch {
            throw LimitError.requestFailed(error.localizedDescription)
        }
        switch response.statusCode {
        case 200: return data
        case 401, 403: throw LimitError.needsReauth
        case 429: throw LimitError.rateLimited(retryAfter: parseRetryAfter(response, now: now))
        default: throw LimitError.requestFailed("HTTP \(response.statusCode)")
        }
    }
}

/// Decodes a snake_case usage payload, reporting a mismatch as a failed request.
func decodeUsagePayload<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    do {
        return try decoder.decode(type, from: data)
    } catch {
        throw LimitError.requestFailed("decode: \(error.localizedDescription)")
    }
}

/// Parses a `Retry-After` header, in seconds or HTTP-date form, into a delay in seconds.
func parseRetryAfter(_ response: HTTPURLResponse, now: Date) -> TimeInterval? {
    guard
        let raw = response.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespaces)
    else { return nil }
    if let seconds = TimeInterval(raw) { return max(0, seconds) }

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "GMT")
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    return formatter.date(from: raw).map { max(0, $0.timeIntervalSince(now)) }
}

/// Parses ISO-8601 timestamps with any number of fractional-second digits, or none.
struct TimestampParser {
    private let fractional = ISO8601DateFormatter()
    private let plain = ISO8601DateFormatter()

    init() {
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func date(from string: String) -> Date? {
        fractional.date(from: string)
            ?? plain.date(from: string.replacing(/\.\d+/, with: "", maxReplacements: 1))
    }
}

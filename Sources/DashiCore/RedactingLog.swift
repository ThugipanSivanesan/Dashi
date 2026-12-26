import Foundation
import os

/// Masks secret-shaped substrings.
struct Redactor: Sendable {
    private let patterns = [
        #"sk-ant-[A-Za-z0-9_\-]{16,}"#,
        #"sk-[A-Za-z0-9_\-]{16,}"#,
        #"Bearer\s+[A-Za-z0-9._\-]+"#,
        #"\b[0-9a-f]{64}\b"#,
        #"\b[1-9A-HJ-NP-Za-km-z]{40,90}\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    func redact(_ input: String) -> String {
        patterns.reduce(input) { text, pattern in
            pattern.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "***")
        }
    }
}

/// Logs to the unified log, redacting every message first.
public struct RedactingLog: Sendable {
    private let logger: Logger
    private let redactor = Redactor()

    public init(category: String) {
        logger = Logger(subsystem: "com.dashi", category: category)
    }

    func info(_ message: String) {
        logger.info("\(redactor.redact(message), privacy: .public)")
    }

    func error(_ message: String) {
        logger.error("\(redactor.redact(message), privacy: .public)")
    }
}

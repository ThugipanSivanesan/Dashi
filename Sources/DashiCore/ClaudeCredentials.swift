import Foundation
import Security
import os

/// Reads a provider's stored token, returning `nil` when the user is not signed in.
typealias TokenReader<Token> = @Sendable () throws -> Token?

/// The OAuth access token Claude Code stores locally.
struct ClaudeOAuthToken: Sendable, Equatable {
    let accessToken: Secret
    let expiresAt: Date?

    func isExpired(now: Date) -> Bool {
        expiresAt.map { $0 <= now } ?? false
    }
}

enum CredentialsError: Error, Equatable {
    case keychain(OSStatus)

    /// Whether the user refused the Keychain prompt.
    var isAccessDenied: Bool {
        self == .keychain(errSecUserCanceled) || self == .keychain(errSecAuthFailed)
    }
}

/// Reads Claude Code's Keychain item, or `~/.claude/.credentials.json` when there is none.
///
/// Credential locations/format informed by griffinmartin/opencode-claude-auth (MIT).
/// https://github.com/griffinmartin/opencode-claude-auth
enum ClaudeCredentials {
    static func read(
        keychainService: String = "Claude Code-credentials",
        fileURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/.credentials.json")
    ) throws -> ClaudeOAuthToken? {
        try (keychainData(service: keychainService) ?? CredentialFile.read(at: fileURL))
            .flatMap(parse)
    }

    /// Returns the item's data, or `nil` when the Keychain has no such item.
    private static func keychainData(service: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CredentialsError.keychain(status) }
        return item as? Data
    }

    /// Parses the `claudeAiOauth` payload, whose `expiresAt` is in epoch milliseconds or seconds.
    static func parse(_ data: Data) throws -> ClaudeOAuthToken? {
        struct Root: Decodable {
            let claudeAiOauth: OAuth?
            struct OAuth: Decodable {
                let accessToken: String
                let expiresAt: Double?
            }
        }
        let root = try JSONDecoder().decode(Root.self, from: data)
        guard let oauth = root.claudeAiOauth, !oauth.accessToken.isEmpty else { return nil }
        return ClaudeOAuthToken(
            accessToken: Secret(oauth.accessToken),
            expiresAt: oauth.expiresAt.map {
                Date(timeIntervalSince1970: $0 > 1_000_000_000_000 ? $0 / 1000 : $0)
            })
    }
}

/// Holds the last token read, until it expires or a caller invalidates it.
final class ClaudeTokenCache: Sendable {
    private let read: TokenReader<ClaudeOAuthToken>
    private let now: @Sendable () -> Date
    private let cached = OSAllocatedUnfairLock<ClaudeOAuthToken?>(initialState: nil)

    init(read: @escaping TokenReader<ClaudeOAuthToken>, now: @escaping @Sendable () -> Date) {
        self.read = read
        self.now = now
    }

    /// Returns the valid cached token, or reads and caches a new one.
    func token() throws -> (token: ClaudeOAuthToken, isCached: Bool)? {
        if let token = cached.withLock({ $0 }), !token.isExpired(now: now()) {
            return (token, true)
        }
        invalidate()
        guard let fresh = try read() else { return nil }
        cached.withLock { $0 = fresh }
        return (fresh, false)
    }

    /// Drops the cached token.
    func invalidate() {
        cached.withLock { $0 = nil }
    }
}

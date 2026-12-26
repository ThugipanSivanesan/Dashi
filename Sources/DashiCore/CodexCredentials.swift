import Foundation

/// The OAuth access token the Codex CLI stores locally.
struct CodexOAuthToken: Sendable, Equatable {
    let accessToken: Secret
    var accountId: String?
}

/// Reads the `auth.json` file the Codex CLI writes.
enum CodexCredentials {
    static func read(
        fileURL: URL = homeDirectory().appendingPathComponent("auth.json")
    ) throws -> CodexOAuthToken? {
        try CredentialFile.read(at: fileURL).flatMap(parse)
    }

    /// Returns `$CODEX_HOME` when it is set and not empty, else `~/.codex`.
    static func homeDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        guard let codexHome = environment["CODEX_HOME"], !codexHome.isEmpty else {
            return home.appendingPathComponent(".codex")
        }
        return URL(fileURLWithPath: (codexHome as NSString).expandingTildeInPath)
    }

    /// Parses the file, returning `nil` when it holds no access token.
    static func parse(_ data: Data) throws -> CodexOAuthToken? {
        struct Root: Decodable {
            let tokens: Tokens?
            struct Tokens: Decodable {
                let accessToken: String?
                let accountId: String?
            }
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let tokens = try decoder.decode(Root.self, from: data).tokens
        guard let access = tokens?.accessToken, !access.isEmpty else { return nil }
        return CodexOAuthToken(accessToken: Secret(access), accountId: tokens?.accountId)
    }
}

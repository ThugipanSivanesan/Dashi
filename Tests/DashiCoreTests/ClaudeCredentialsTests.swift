import XCTest

@testable import DashiCore

final class ClaudeCredentialsTests: XCTestCase {
    /// Reads each file through an empty Keychain service: token, expiry in ms or s, or nil.
    func testReadsTheFileWhenTheKeychainHasNoItem() throws {
        let fake = { ClaudeOAuthToken(accessToken: Secret("fake"), expiresAt: $0) }
        let expiry = Date(timeIntervalSince1970: 1_735_500_000)
        let rows: [(json: String, token: ClaudeOAuthToken?)] = [
            (
                #"{"claudeAiOauth":{"accessToken":"fake","expiresAt":1735500000000,"scopes":["a"]}}"#,
                fake(expiry)
            ),
            (#"{"claudeAiOauth":{"accessToken":"fake","expiresAt":1735500000}}"#, fake(expiry)),
            (#"{"claudeAiOauth":{"accessToken":"fake"}}"#, fake(nil)),
            (#"{"claudeAiOauth":{"accessToken":""}}"#, nil), ("{}", nil),
        ]
        try withTemporaryDirectory { directory in
            let service = "dashi-tests-\(UUID().uuidString)"
            let file = directory.appendingPathComponent(".credentials.json")
            XCTAssertNil(try ClaudeCredentials.read(keychainService: service, fileURL: file))
            for row in rows {
                try Data(row.json.utf8).write(to: file)
                XCTAssertEqual(
                    try ClaudeCredentials.read(keychainService: service, fileURL: file), row.token,
                    row.json)
            }
            try Data("not json".utf8).write(to: file)
            XCTAssertThrowsError(
                try ClaudeCredentials.read(keychainService: service, fileURL: file))
        }
    }
}

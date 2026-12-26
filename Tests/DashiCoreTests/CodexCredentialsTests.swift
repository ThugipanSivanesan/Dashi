import XCTest

@testable import DashiCore

final class CodexCredentialsTests: XCTestCase {
    /// Reads the access token and account id from the file, or nil without a file or a token.
    func testReadsTheFile() throws {
        let rows: [(json: String, token: CodexOAuthToken?)] = [
            (
                #"""
                {"OPENAI_API_KEY":null,"last_refresh":"2025-12-28T12:34:56Z","tokens":{"id_token":"fake-id",
                 "access_token":"fake","refresh_token":"fake-refresh","account_id":"fake-account"}}
                """#,
                CodexOAuthToken(accessToken: Secret("fake"), accountId: "fake-account")
            ),
            (#"{"tokens":{"access_token":"fake"}}"#, CodexOAuthToken(accessToken: Secret("fake"))),
            (#"{"OPENAI_API_KEY":"fake-key","tokens":{"account_id":"fake-account"}}"#, nil),
            (#"{"tokens":{"access_token":""}}"#, nil), ("{}", nil),
        ]
        try withTemporaryDirectory { directory in
            let file = directory.appendingPathComponent("auth.json")
            XCTAssertNil(try CodexCredentials.read(fileURL: file))
            for row in rows {
                try Data(row.json.utf8).write(to: file)
                XCTAssertEqual(try CodexCredentials.read(fileURL: file), row.token, row.json)
            }
            try Data("not json".utf8).write(to: file)
            XCTAssertThrowsError(try CodexCredentials.read(fileURL: file))
        }
    }

    /// Uses a non-empty CODEX_HOME, with a tilde expanded, else ~/.codex.
    func testHomeDirectory() {
        let home = URL(fileURLWithPath: "/Users/example")
        let rows: [(environment: [String: String], path: String)] = [
            (["CODEX_HOME": "/tmp/codex-home"], "/tmp/codex-home"),
            (["CODEX_HOME": "~/codex-home"], NSHomeDirectory() + "/codex-home"),
            (["CODEX_HOME": ""], "/Users/example/.codex"), ([:], "/Users/example/.codex"),
        ]
        for (environment, path) in rows {
            XCTAssertEqual(
                CodexCredentials.homeDirectory(environment: environment, home: home).path, path)
        }
    }
}

import XCTest

@testable import DashiCore

final class CredentialFileTests: XCTestCase {
    /// Reads a regular file up to the size cap and refuses missing, directory, symlink and oversize paths.
    func testReadsOnlySmallRegularFiles() throws {
        try withTemporaryDirectory { directory in
            let file = directory.appendingPathComponent("auth.json")
            try Data("{}".utf8).write(to: file)
            let full = directory.appendingPathComponent("full.json")
            try Data(count: CredentialFile.maxBytes).write(to: full)
            let big = directory.appendingPathComponent("big.json")
            try Data(count: CredentialFile.maxBytes + 1).write(to: big)
            let link = directory.appendingPathComponent("link.json")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)

            let rows: [(URL, Data?)] = [
                (file, Data("{}".utf8)), (full, Data(count: CredentialFile.maxBytes)),
                (directory.appendingPathComponent("nope.json"), nil), (directory, nil), (link, nil),
                (big, nil),
            ]
            for (url, data) in rows {
                XCTAssertEqual(CredentialFile.read(at: url), data, url.lastPathComponent)
            }
        }
    }
}

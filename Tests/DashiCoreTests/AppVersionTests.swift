import XCTest

@testable import DashiCore

final class AppVersionTests: XCTestCase {
    /// Formats each short version and build pair, trimming blanks.
    func testLabelFormatsShortVersionAndBuild() {
        let cases: [((String?, String?), String)] = [
            (("0.4.0", "8"), "v0.4.0 (8)"), (("0.4.0", nil), "v0.4.0"), (("0.4.0", ""), "v0.4.0"),
            (("0.4.0", "   "), "v0.4.0"), ((nil, "8"), "dev"), (("", "8"), "dev"),
            (("   ", "8"), "dev"),
            ((nil, nil), "dev"), (("  0.4.0  ", "  8  "), "v0.4.0 (8)"),
        ]
        for ((shortVersion, build), expected) in cases {
            XCTAssertEqual(
                AppVersion.label(shortVersion: shortVersion, build: build), expected,
                "short=\(String(describing: shortVersion)) build=\(String(describing: build))")
        }
    }

    /// Reads the version keys from a bundle's Info.plist, or labels a bundle without them "dev".
    func testLabelReadsVersionKeysFromBundle() throws {
        let cases: [([String: String], String)] = [
            (["CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "42"], "v1.2.3 (42)"),
            (["CFBundleIdentifier": "com.example.probe"], "dev"),
        ]
        for (info, expected) in cases {
            try withTemporaryDirectory { root in
                let contents = root.appendingPathComponent("Probe.bundle/Contents")
                try FileManager.default.createDirectory(
                    at: contents, withIntermediateDirectories: true)
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
                let bundle = try XCTUnwrap(Bundle(url: root.appendingPathComponent("Probe.bundle")))
                XCTAssertEqual(AppVersion.label(bundle: bundle), expected, "\(info)")
            }
        }
    }
}

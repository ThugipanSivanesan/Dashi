import Foundation

/// Reads the small credential files that other tools write.
enum CredentialFile {
    static let maxBytes = 1 << 20  // 1 MiB

    /// Returns the contents of a regular file within the size cap, never following a symlink.
    static func read(at url: URL) -> Data? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys),
            values.isSymbolicLink != true,
            values.isRegularFile == true,
            let size = values.fileSize, size <= maxBytes
        else { return nil }
        return try? Data(contentsOf: url)
    }
}

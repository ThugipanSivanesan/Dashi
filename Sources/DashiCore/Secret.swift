/// A sensitive string that prints as `***`.
struct Secret: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    private let raw: String

    init(_ raw: String) {
        self.raw = raw
    }

    /// Returns the plaintext, for use only where a request is built.
    func reveal() -> String { raw }

    var description: String { "***" }
    var debugDescription: String { "Secret(***)" }
}

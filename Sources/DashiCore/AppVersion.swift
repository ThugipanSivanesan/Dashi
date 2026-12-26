import Foundation

/// Renders the running build's version as a short label.
public enum AppVersion {
    /// Formats the version keys of a bundle.
    public static func label(bundle: Bundle = .main) -> String {
        label(
            shortVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                as? String,
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
    }

    /// Formats "v1.2.3 (45)", "v1.2.3" when the build is blank, or "dev" when the version is blank.
    static func label(shortVersion: String?, build: String?) -> String {
        guard let version = nonBlank(shortVersion) else { return "dev" }
        return "v\(version)" + (nonBlank(build).map { " (\($0))" } ?? "")
    }

    private static func nonBlank(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

import Foundation

/// Stores whether the user accepted the experimental / ToS risk of the gauges.
public protocol ConsentStore: Sendable {
    func hasConsented() -> Bool
    func setConsented(_ value: Bool)
}

public struct UserDefaultsConsentStore: ConsentStore {
    private static let key = "dashi.claudeGaugeConsent"

    public init() {}

    public func hasConsented() -> Bool {
        UserDefaults.standard.bool(forKey: Self.key)
    }

    public func setConsented(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: Self.key)
    }
}

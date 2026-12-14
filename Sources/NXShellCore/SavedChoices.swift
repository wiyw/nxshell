import CoreFoundation
import Foundation

public enum SavedChoices {
    public static func string(_ key: String, domain: String) -> String? {
        CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? String
    }

    public static func setString(_ value: String?, key: String, domain: String) {
        CFPreferencesSetAppValue(key as CFString, value as CFString?, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }

    public static func remove(_ key: String, domain: String) {
        CFPreferencesSetAppValue(key as CFString, nil, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }
}

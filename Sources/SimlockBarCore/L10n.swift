import Foundation

public enum L10n {
    public static let supportedLanguages = ["en", "ko", "zh-Hans", "zh-Hant", "ja"]

    @TaskLocal
    private static var languageOverride: String?

    /// Prefers `Bundle.main` when packaged as a `.app` bundle (which contains `.lproj` directories
    /// in `Contents/Resources/`), and falls back to SwiftPM's `Bundle.module` for `swift test` and
    /// unbundled CLI runs.
    public static let resourceBundle: Bundle = {
        if Bundle.main.url(forResource: "Localizable", withExtension: "strings") != nil {
            return .main
        }
        return .module
    }()

    public static var activeBundle: Bundle {
        if let language = languageOverride, let bundle = bundle(forLanguage: language) {
            return bundle
        }
        if resourceBundle === Bundle.main {
            return resourceBundle
        }
        // Unbundled SwiftPM executables have no .lproj in Bundle.main, so NSBundle.localizedString
        // on Bundle.module falls back to the development region unless we pick the .lproj explicitly.
        if let preferred = Bundle.preferredLocalizations(
            from: resourceBundle.localizations,
            forPreferences: Locale.preferredLanguages
        ).first, let bundle = bundle(forLanguage: preferred) {
            return bundle
        }
        return resourceBundle
    }

    public static var activeLocale: Locale {
        if let language = languageOverride {
            return Locale(identifier: language)
        }
        if let preferred = Bundle.preferredLocalizations(
            from: resourceBundle.localizations,
            forPreferences: Locale.preferredLanguages
        ).first {
            return Locale(identifier: preferred)
        }
        return .current
    }

    public static func bundle(forLanguage language: String) -> Bundle? {
        guard let path = resourceBundle.path(forResource: language, ofType: "lproj") else {
            return nil
        }
        return Bundle(path: path)
    }

    public static func withLanguage<T>(_ language: String?, operation: () throws -> T) rethrows -> T {
        try $languageOverride.withValue(language, operation: operation)
    }

    public static func string(_ key: String) -> String {
        activeBundle.localizedString(forKey: key, value: nil, table: nil)
    }

    public static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), locale: activeLocale, arguments: arguments)
    }
}

import Foundation

/// Looks the English text up in Localizable.xcstrings and returns the translation for the app's
/// language, or the English text itself when there is none. With arguments the result is used as a
/// format string: pass every value as a `String` and mark it with `%@` (a literal percent is `%%`).
func L(_ key: String, _ args: CVarArg...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    return args.isEmpty ? format : String(format: format, locale: .current, arguments: args)
}

extension String {
    /// The translation of a label that is stored in English (a factor name, a workout type…).
    var loc: String { L(self) }
}

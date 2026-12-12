import Foundation

/// Interface translations, same catalogue as Android and desktop. Ukrainian is the source language written in the
/// code; scripts/sync_i18n.py copies the needed strings into i18n/<lang>.json as {ukrainian: translation}.
enum I18n {
    struct Language: Identifiable {
        let code: String
        let name: String
        var id: String { code }
    }

    /// Native names. "system" follows the device language (English if we don't have it).
    static let languages: [Language] = [
        ("uk", "Українська"), ("en", "English"), ("es", "Español"), ("fr", "Français"), ("de", "Deutsch"),
        ("pt", "Português"), ("it", "Italiano"), ("pl", "Polski"), ("tr", "Türkçe"), ("zh", "简体中文"), ("ja", "日本語"),
    ].map { Language(code: $0.0, name: $0.1) }
    static let defaultsKey = "ui_lang"
    static let defaultLanguage = "uk"
    private static let supported = Set(languages.map { $0.code })
    private static var tables: [String: [String: String]] = [:]
    private static let lock = NSLock()

    static func isSupported(_ code: String) -> Bool { code == "system" || supported.contains(code) }

    /// The language the UI is shown in right now.
    static var current: String {
        let chosen = UserDefaults.standard.string(forKey: defaultsKey) ?? defaultLanguage
        if chosen == "system" {
            let device = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
            return supported.contains(device) ? device : "en"
        }
        return supported.contains(chosen) ? chosen : defaultLanguage
    }

    static func table(_ lang: String) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = tables[lang] { return cached }
        var table: [String: String] = [:]
        if let url = Bundle.main.url(forResource: lang, withExtension: "json", subdirectory: "i18n"),
           let data = try? Data(contentsOf: url),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            table = object
        }
        tables[lang] = table
        return table
    }
}

/// Translates a Ukrainian UI string; `{0}`, `{1}`… are replaced by `args`.
func T(_ source: String, _ args: CustomStringConvertible...) -> String {
    let lang = I18n.current
    var text = lang == "uk" ? source : (I18n.table(lang)[source] ?? I18n.table("en")[source] ?? source)
    for (i, arg) in args.enumerated() {
        text = text.replacingOccurrences(of: "{\(i)}", with: arg.description)
    }
    return text
}

/// Phone-only labels that have not yet been added to the shared catalogue.
func phoneText(_ uk: String, _ en: String, _ args: CustomStringConvertible...) -> String {
    let language = I18n.current
    var value = language == "uk" ? uk : (I18n.table(language)[uk] ?? en)
    for (index, arg) in args.enumerated() {
        value = value.replacingOccurrences(of: "{\(index)}", with: arg.description)
    }
    return value
}

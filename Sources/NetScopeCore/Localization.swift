import Foundation

public enum AppLanguage: String, CaseIterable, Sendable, Identifiable {
    case english = "en", simplifiedChinese = "zh-Hans", traditionalChinese = "zh-Hant"
    case japanese = "ja", korean = "ko", german = "de", french = "fr", spanish = "es", portuguese = "pt-BR"
    public var id: String { rawValue }
    public var nativeName: String {
        switch self {
        case .english: return "English"; case .simplifiedChinese: return "简体中文"; case .traditionalChinese: return "繁體中文"
        case .japanese: return "日本語"; case .korean: return "한국어"; case .german: return "Deutsch"
        case .french: return "Français"; case .spanish: return "Español"; case .portuguese: return "Português (Brasil)"
        }
    }
}

private struct LocalizedMessage: Codable { let key: String; let arguments: [String] }
private let messagePrefix = "\u{1e}NetScope:"

public enum NetScopeLocalization {
    public static var language: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: "NetScope.language") ?? "en") ?? .english
    }
    public static func text(_ value: String, language: AppLanguage) -> String {
        if value.hasPrefix(messagePrefix), let data = String(value.dropFirst(messagePrefix.count)).data(using: .utf8),
           let message = try? JSONDecoder().decode(LocalizedMessage.self, from: data) {
            let template = text(message.key, language: language)
            let pieces = template.components(separatedBy: "%@")
            var result = pieces[0]
            for index in 1..<pieces.count {
                let argument = index <= message.arguments.count ? message.arguments[index - 1] : "%@"
                result += (argument.hasPrefix(messagePrefix) ? text(argument, language: language) : argument) + pieces[index]
            }
            return result
        }
        if let url = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj"), let bundle = Bundle(url: url) {
            let missing = "\u{1e}NetScopeMissing"
            let translated = bundle.localizedString(forKey: value, value: missing, table: "Localizable")
            if translated != missing { return translated }
        }
        return EnglishStrings.values[value] ?? value
    }
}

/// Resolve at render time so an in-progress scan's message changes language with the UI.
public func T(_ value: String) -> String { NetScopeLocalization.text(value, language: NetScopeLocalization.language) }
public func M(_ key: String, _ arguments: Any...) -> String {
    let message = LocalizedMessage(key: key, arguments: arguments.map { String(describing: $0) })
    guard let data = try? JSONEncoder().encode(message), let encoded = String(data: data, encoding: .utf8) else { return key }
    return messagePrefix + encoded
}
public func F(_ key: String, _ arguments: Any...) -> String {
    let message = LocalizedMessage(key: key, arguments: arguments.map { String(describing: $0) })
    guard let data = try? JSONEncoder().encode(message), let encoded = String(data: data, encoding: .utf8) else { return T(key) }
    return T(messagePrefix + encoded)
}

import Foundation

enum LanguageChoice: String, CaseIterable {
    case system
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"

    static let preferenceKey = "languagePreference"

    func title(_ text: AppLocalization) -> String {
        switch self {
        case .system: return text("跟随系统")
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        }
    }

    func resolved(preferredLanguages: [String]) -> LanguageChoice {
        guard self == .system else { return self }
        for identifier in preferredLanguages {
            let language = Locale.Language(identifier: identifier)
            switch language.languageCode?.identifier {
            case "en": return .english
            case "zh":
                if let script = language.script?.identifier {
                    if script == "Hant" { return .traditionalChinese }
                    if script == "Hans" { return .simplifiedChinese }
                }
                let traditionalRegions = ["HK", "MO", "TW"]
                return traditionalRegions.contains(language.region?.identifier ?? "")
                    ? .traditionalChinese : .simplifiedChinese
            default: continue
            }
        }
        return .english
    }
}

struct AppLocalization {
    let language: LanguageChoice
    private let bundle: Bundle?
    private let locale: Locale

    init(_ choice: LanguageChoice, preferredLanguages: [String] = Locale.preferredLanguages) {
        let language = choice.resolved(preferredLanguages: preferredLanguages)
        self.language = language
        bundle = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj").flatMap(Bundle.init(url:))
        locale = Locale(identifier: language.rawValue)
    }

    var appName: String { self("猫咪键盘") }

    func callAsFunction(_ key: String, _ arguments: CVarArg...) -> String {
        format(key, arguments: arguments)
    }

    func format(_ key: String, arguments: [CVarArg]) -> String {
        let template = bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
        return arguments.isEmpty ? template : String(format: template, locale: locale, arguments: arguments)
    }

    func errorMessage(_ error: Error) -> String {
        switch error {
        case let error as PetError:
            switch error {
            case .resource(let name): return self("无法读取桌宠资源（%@）。", self(name))
            case .metal(let operation): return self("Metal 初始化失败（%@）。", self(operation))
            }
        case let error as ModelImportError:
            return format(error.message, arguments: error.arguments)
        default:
            return error.localizedDescription
        }
    }
}

import AppKit
import Foundation
import ObjectiveC.runtime
import SwiftUI

/// 用户在设置里选择的界面语言；默认跟随系统，重启后生效。
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case en

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return L10n.t("跟随系统")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

/// 轻量中英本地化：
/// - 源码仍以中文为唯一文案源；英文在 `en.lproj/Localizable.strings` 中按中文原文映射；
/// - `Text` 包装把运行时字符串（状态、错误、动态数值）也交给同一张表；
/// - Button/Label/TextField 等 SwiftUI 字面量通过 en.lproj + locale 环境本地化；
/// - 代码注释、更新记录不翻译。
enum L10n {
    private static let languageKey = SharedKeys.appLanguageKey

    static var selectedLanguage: AppLanguage {
        if let raw = ProcessInfo.processInfo.environment["TOOLBOX_LANGUAGE"],
           let value = AppLanguage(rawValue: raw) {
            return value
        }
        if let raw = UserDefaults(suiteName: SharedKeys.suiteName)?.string(forKey: languageKey),
           let value = AppLanguage(rawValue: raw) {
            return value
        }
        return .system
    }

    /// 当前生效语言；跟随系统时按系统首选语言判断（中文→简中，其他→英文）。
    static var effectiveLanguage: AppLanguage {
        switch selectedLanguage {
        case .zhHans: return .zhHans
        case .en: return .en
        case .system:
            let first = Locale.preferredLanguages.first ?? "zh-Hans"
            return first.lowercased().hasPrefix("zh") ? .zhHans : .en
        }
    }

    static var locale: Locale {
        Locale(identifier: effectiveLanguage == .en ? "en" : "zh-Hans")
    }

    static func setSelected(_ language: AppLanguage) {
        UserDefaults(suiteName: SharedKeys.suiteName)?.set(language.rawValue, forKey: languageKey)
    }

    /// 进程启动时调用：让 AppKit/SwiftUI 的系统控件也使用生效语言。
    static func applyAtLaunch() {
        UserDefaults.standard.set([effectiveLanguage == .en ? "en" : "zh-Hans"], forKey: "AppleLanguages")
        installAlertLocalization()
    }

    /// NSAlert 的 messageText / informativeText / 按钮标题不会走 SwiftUI Text；
    /// 统一在 setter 处翻译，避免每个弹窗手工包 L10n.t。
    private static func installAlertLocalization() {
        let pairs = [
            ("setMessageText:", "l10n_setMessageText:"),
            ("setInformativeText:", "l10n_setInformativeText:"),
            ("addButtonWithTitle:", "l10n_addButtonWithTitle:"),
        ]
        for (originalName, replacementName) in pairs {
            guard let original = class_getInstanceMethod(NSAlert.self, Selector(originalName)),
                  let replacement = class_getInstanceMethod(NSAlert.self, Selector(replacementName)) else { continue }
            method_exchangeImplementations(original, replacement)
        }
    }

    private static var englishBundle: Bundle? {
        guard let path = Bundle.main.path(forResource: "en", ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }

    /// 翻译任意中文 UI 文案；中文模式或未收录时原样返回。
    static func translate(_ zh: String) -> String {
        guard effectiveLanguage == .en, !zh.isEmpty else { return zh }
        guard let bundle = englishBundle else { return zh }
        let value = bundle.localizedString(forKey: zh, value: nil, table: nil)
        return value == zh ? zh : value
    }

    /// `translate` 的短别名，便于调用点书写。
    static func t(_ zh: String) -> String { translate(zh) }

    /// 带占位符的动态文案：列表用 `%@` / `%lld`，按 String(format:) 传参。
    static func format(_ zh: String, _ args: CVarArg...) -> String {
        String(format: translate(zh), arguments: args)
    }
}

/// 替代 SwiftUI.Text 的薄包装：让 `Text(运行时字符串)` 也走中文→英文映射。
/// 仅在本模块内生效；SwiftUI 的 Button/Label/TextField 字面量仍由 en.lproj 本地化。
struct Text: View {
    private let content: SwiftUI.Text

    init(_ content: String) {
        self.content = SwiftUI.Text(L10n.translate(content))
    }

    init(verbatim content: String) {
        self.content = SwiftUI.Text(verbatim: content)
    }

    init(_ content: AttributedString) {
        self.content = SwiftUI.Text(content)
    }

    var body: some View {
        content
    }
}


private extension NSAlert {
    @objc func l10n_setMessageText(_ text: String) {
        l10n_setMessageText(L10n.translate(text))
    }

    @objc func l10n_setInformativeText(_ text: String) {
        l10n_setInformativeText(L10n.translate(text))
    }

    @objc func l10n_addButton(withTitle title: String) -> NSButton {
        l10n_addButton(withTitle: L10n.translate(title))
    }
}

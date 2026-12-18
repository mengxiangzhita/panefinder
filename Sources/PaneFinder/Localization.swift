import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english
    case chinese

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return L("跟随系统", "Follow System")
        case .english: return "English"
        case .chinese: return "简体中文"
        }
    }
}

final class L10nStateLock: @unchecked Sendable {
    static let shared = L10nStateLock()
    private let lock = NSLock()
    private var _isEnglish: Bool = false

    var isEnglish: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isEnglish
        }
        set {
            lock.lock()
            _isEnglish = newValue
            lock.unlock()
        }
    }
}

@MainActor
final class L10nStore: ObservableObject {
    static let shared = L10nStore()

    private static let storageKey = "panefinder.appLanguage"

    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.storageKey)
            syncEffectiveLanguage()
            version &+= 1
        }
    }
    @Published private(set) var version: Int = 0

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.storageKey),
           let saved = AppLanguage(rawValue: raw) {
            self.language = saved
        } else {
            self.language = .system
        }
        syncEffectiveLanguage()
    }

    var isEnglish: Bool {
        L10nStateLock.shared.isEnglish
    }

    func overrideForSession(_ lang: AppLanguage) {
        language = lang
    }

    private func syncEffectiveLanguage() {
        let english: Bool
        switch language {
        case .english:
            english = true
        case .chinese:
            english = false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            english = !preferred.hasPrefix("zh")
        }
        L10nStateLock.shared.isEnglish = english
    }
}

/// Lightweight bilingual localization helper supporting instant live switching (zh-Hans / en).
func L(_ zh: String, _ en: String) -> String {
    L10nStateLock.shared.isEnglish ? en : zh
}

import AppKit
import Foundation
import Security

/// Übernimmt beim ersten Start, was Fork 1.x anders ablegte als das Original. Alles andere
/// (Modi, Wörterbuch, Sprache, Stimmprofile, Webhook-Zugang) liegt am selben Ort.
@MainActor
enum ForkMigration {
    private static let doneKey = "fork.hasMigratedOpenAIKey"
    private static let noticeKey = "fork.showsShortcutNotice"

    /// Der OpenAI-Schlüssel aus 1.x als Modell-Anbieter, wenn noch keiner eingerichtet ist.
    /// Der alte Eintrag bleibt liegen: Wer zu 1.9.1 zurückgeht, behält seinen Schlüssel.
    static func run() {
        rememberShortcutNotice()
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        if AIProviderStore.config == nil, let key = legacyOpenAIKey() {
            // Lehnt der Schlüsselbund ab, beim nächsten Start noch einmal versuchen.
            guard APIKeyStore.key(for: .openAI) != nil || APIKeyStore.save(key, for: .openAI) else { return }
            AIProviderStore.config = AIProviderConfig(provider: .openAI)
        }
        defaults.set(true, forKey: doneKey)
    }

    /// Vor dem ersten Schreiben der settings.json aufrufen, danach fehlen die alten Kürzel.
    static func rememberShortcutNotice() {
        guard let data = try? Data(contentsOf: AppSupportPaths.settingsURL),
              LegacyShortcuts.needsNotice(settingsJSON: data) else { return }
        UserDefaults.standard.set(true, forKey: noticeKey)
    }

    static func showShortcutNoticeIfNeeded() {
        guard UserDefaults.standard.bool(forKey: noticeKey) else { return }
        UserDefaults.standard.removeObject(forKey: noticeKey)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Bitte Tastenkürzel neu vergeben"
        alert.informativeText = "Kürzel nur aus Zusatztasten wie Ctrl + Option gibt es in dieser Version nicht mehr. Eigene Kürzel brauchen eine weitere Taste, zum Beispiel Ctrl + Option + B. Du findest sie in den Einstellungen unter Diktat."
        alert.runModal()
    }

    private static func legacyOpenAIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.blitztext.preview.credentials",
            kSecAttrAccount as String: "openAIAPIKey",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        return key
    }
}

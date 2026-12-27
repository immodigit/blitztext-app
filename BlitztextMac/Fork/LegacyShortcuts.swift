import Foundation

/// Kürzel aus Fork 1.x, die nur aus Zusatztasten bestanden (`Ctrl + Option`). Das Original
/// kennt solche Kürzel nicht. Ohne Hinweis würde nach dem Update auf einer Tastatur ohne fn
/// still gar keines mehr reagieren.
enum LegacyShortcuts {
    /// Wahr, wenn mindestens ein Kürzel ohne fn belegt war. Die fn-Kürzel sind in beiden gleich.
    static func needsNotice(settingsJSON: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: settingsJSON) as? [String: Any],
              let app = root["app"] as? [String: Any],
              let bindings = app["hotkeyBindings"] else { return false }
        return combinations(in: bindings).contains { !$0.isEmpty && !$0.contains("function") }
    }

    private static func combinations(in value: Any) -> [[String]] {
        if let keys = value as? [String] {
            // Ein flaches Array [Modus, Kürzel, …] enthält Modusnamen, eine Kombination nur Zusatztasten.
            return keys.allSatisfy(modifiers.contains) ? [keys] : []
        }
        if let list = value as? [Any] { return list.flatMap(combinations) }
        if let map = value as? [String: Any] { return map.values.flatMap(combinations) }
        return []
    }

    private static let modifiers: Set<String> = ["function", "control", "option", "shift", "command"]
}

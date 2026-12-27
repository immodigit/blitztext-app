import AppKit

/// Hilfe beim Freigeben des Einfügens: ein kleines Fenster neben den Systemeinstellungen,
/// aus dem man genau diese App in die Liste zieht. Hier steht nur die Logik, das Fenster
/// in `PermissionHelperPanel`.
///
/// Fürs Mikrofon gibt es das nicht: Dessen Liste nimmt keine Apps an, macOS trägt sie nach
/// der ersten Abfrage selbst ein.
enum PermissionHelper {
    // MARK: Fenster der Systemeinstellungen

    static let settingsBundleID = "com.apple.systempreferences"

    /// Ein Fenster aus der Liste des Fensterservers. Lage und Besitzer gibt macOS ohne
    /// Bildschirmaufnahme-Freigabe heraus, nur Titel und Inhalt nicht.
    struct Window: Equatable {
        var pid: pid_t
        var layer: Int
        var bounds: CGRect
    }

    /// Das Hauptfenster: das größte normale, neben Blättern und Menüs.
    static func settingsWindow(in windows: [Window], pid: pid_t?) -> CGRect? {
        guard let pid else { return nil }
        return windows
            .filter { $0.pid == pid && $0.layer == 0 }
            .map(\.bounds)
            .max { $0.width * $0.height < $1.width * $1.height }
    }

    /// Der Fensterserver zählt von der oberen Kante des Hauptbildschirms, AppKit von der unteren.
    static func appKitRect(_ rect: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: Platz

    private static let gap: CGFloat = 10
    /// Breite der Seitenleiste in den Systemeinstellungen. Die Liste liegt rechts davon.
    private static let sidebar: CGFloat = 220

    /// Unter dem Fenster, sonst unten darin. Immer ganz auf dem Bildschirm.
    static func frame(size: CGSize, settings: CGRect, screen: CGRect) -> CGRect {
        let content = max(settings.width - sidebar, 0)
        var x = settings.maxX - content / 2 - size.width / 2
        // Schmaler als das Hilfsfenster: rechtsbündig, damit nichts übersteht.
        x = min(x, settings.maxX - size.width - gap)
        var y = settings.minY - gap - size.height
        if y < screen.minY { y = settings.minY + gap }
        x = min(max(x, screen.minX), screen.maxX - size.width)
        y = min(max(y, screen.minY), screen.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    // MARK: Sichtbar oder nicht

    enum Step: Equatable {
        case show, hide
        /// Die Freigabe ist da: kurz bestätigen, dann schließen.
        case finish
        case close
    }

    static func step(
        isReady: Bool, hasSettingsWindow: Bool, isSettingsInFront: Bool, isDragging: Bool,
        hasSeenSettings: Bool, waited: TimeInterval, patience: TimeInterval
    ) -> Step {
        // Ein Fenster, das beim Ziehen verschwindet, bricht das Ziehen ab.
        if isDragging { return .show }
        if isReady { return .finish }
        guard hasSettingsWindow else {
            return hasSeenSettings || waited > patience ? .close : .hide
        }
        // Auch während macOS nach Passwort oder Touch ID fragt, bleibt es im Hintergrund.
        return isSettingsInFront ? .show : .hide
    }

    // MARK: Ziehen

    /// Nur kopieren, nie bewegen: Sonst könnte die App im Papierkorb landen, wenn man sie
    /// dort fallen lässt.
    static let dragOperation: NSDragOperation = .copy

    // MARK: Texte

    struct Instructions: Equatable {
        var title: String
        var detail: String
        /// Zeigt „Pfad kopieren“ für den Auswahldialog hinter „+“.
        var offersPath: Bool
    }

    static func instructions(hasProtectionOverride: Bool) -> Instructions {
        guard hasProtectionOverride else {
            return Instructions(
                title: "Zieh Blitztext oben in die Liste „Bedienungshilfen“",
                detail: "Steht Blitztext dort schon, reicht der Schalter daneben. macOS fragt nach Passwort oder Touch ID.",
                offersPath: false
            )
        }
        // Ab 27.3 ist nirgends belegt, dass die Liste gezogene Apps annimmt. Der Weg über
        // „+“ und den Pfad geht sicher.
        return Instructions(
            title: "Füge Blitztext unter „\(ProtectionOverrideLabels.setting)“ hinzu",
            detail: "Pfad kopieren, in der Liste auf „+“ klicken, \u{21E7}\u{2318}G drücken und den Pfad einsetzen. "
                + "Dann „\(ProtectionOverrideLabels.allApps)“ wählen, nicht den blauen Knopf „\(ProtectionOverrideLabels.chooseApps)“.",
            offersPath: true
        )
    }

    /// Der Ort der laufenden App, damit bei mehreren Kopien klar ist, welche gemeint ist.
    static func displayPath(_ path: String, home: String = NSHomeDirectory()) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

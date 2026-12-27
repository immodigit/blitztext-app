import CoreGraphics

/// Das Zeichen des Forks: ein T, dessen Stamm ein Blitz ist. Einzige Quelle der Form für
/// Menüleiste, Hauptseite und App-Icon (`scripts/fork-icon.sh`).
enum BlitzT {
    /// Ecken in einem Feld von 100 × 100, y nach unten.
    private static let corners: [(CGFloat, CGFloat)] = [
        (14, 10), (92, 10), (85, 31), (63, 31), (58, 46), (74, 46),
        (34, 94), (43, 60), (27, 60), (37, 31), (7, 31),
    ]

    /// `flipped`: y zeigt nach unten (SwiftUI). Sonst nach oben (AppKit, Core Graphics).
    static func path(in rect: CGRect, flipped: Bool) -> CGPath {
        let side = min(rect.width, rect.height)
        let origin = CGPoint(x: rect.midX - side / 2, y: rect.midY - side / 2)
        let path = CGMutablePath()
        path.addLines(between: corners.map { x, y in
            CGPoint(x: origin.x + x / 100 * side, y: origin.y + (flipped ? y : 100 - y) / 100 * side)
        })
        path.closeSubpath()
        return path
    }

    /// Band-Verlauf aus dem Corporate Design (tokens.css, `--band-verlauf`), von oben nach unten.
    static let gradient: [(location: CGFloat, red: CGFloat, green: CGFloat, blue: CGFloat)] = [
        (0, 0x08 / 255, 0x8B / 255, 0x8C / 255),
        (0.38, 0x07 / 255, 0x7B / 255, 0x7C / 255),
        (1, 0x06 / 255, 0x6A / 255, 0x6B / 255),
    ]
}

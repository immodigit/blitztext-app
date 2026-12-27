import AppKit
import SwiftUI

struct BlitzTShape: Shape {
    func path(in rect: CGRect) -> Path { Path(BlitzT.path(in: rect, flipped: true)) }
}

/// Blitz-T auf Petrol, wie das App-Icon.
struct BlitzTBadge: View {
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(
                stops: BlitzT.gradient.map {
                    .init(color: Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue), location: $0.location)
                },
                startPoint: .top, endPoint: .bottom
            ))
            .overlay(BlitzTShape().fill(.white).padding(size * 0.17))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Steht auf der Hauptseite anstelle des Logos des Originals (`BrandRow`).
struct ForkBrandRow: View {
    var body: some View {
        HStack(spacing: 9) {
            BlitzTBadge()
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Blitztext").font(.ui(14, .bold))
                Text(verbatim: "Fork von immodigit").font(.ui(10.5)).foregroundStyle(.secondary)
            }
            .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Blitztext, Fork von immodigit"))
    }
}

/// Version des Forks und der Stand des Originals, der darin steckt.
struct ForkVersionInfo: View {
    let version: String

    var body: some View {
        HStack(spacing: 9) {
            BlitzTBadge()
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "Fork von immodigit \(version)").font(.ui(11.5, .semibold))
                Text(verbatim: "Enthält das Original bis Version \(WhatsNew.version)")
                    .font(.ui(10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

enum ForkMenuBarIcon {
    /// Das Zeichen in vier Streifen von oben nach unten, jeder mit eigener Deckkraft. So
    /// läuft die Bewegung bei Aufnahme und Verarbeitung weiter wie im Original.
    static func draw(in bounds: CGRect, alphas: [CGFloat]) {
        guard let context = NSGraphicsContext.current?.cgContext, !alphas.isEmpty else { return }
        let area = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = BlitzT.path(in: area, flipped: false)
        let height = area.height / CGFloat(alphas.count)
        for (index, alpha) in alphas.enumerated() {
            context.saveGState()
            context.clip(to: CGRect(
                x: bounds.minX, y: area.maxY - CGFloat(index + 1) * height, width: bounds.width, height: height
            ))
            context.addPath(path)
            context.setFillColor(CGColor(gray: 0, alpha: alpha))
            context.fillPath()
            context.restoreGState()
        }
    }

    static var idle: NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            draw(in: bounds, alphas: [1])
            return true
        }
        image.isTemplate = true
        return image
    }
}

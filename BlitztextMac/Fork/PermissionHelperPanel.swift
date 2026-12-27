import AppKit
import SwiftUI

/// Führt das Hilfsfenster: folgt den Systemeinstellungen und schließt sich, sobald die
/// Freigabe da ist. Nur nach einem Klick auf „Öffnen“, nie von selbst.
@MainActor
final class PermissionHelperPanel {
    static let shared = PermissionHelperPanel()

    @Observable
    final class Model {
        var instructions = PermissionHelper.instructions(hasProtectionOverride: false)
        var isDone = false
    }

    private static let interval: TimeInterval = 0.25
    /// So lange dürfen die Systemeinstellungen zum Öffnen brauchen.
    private static let patience: TimeInterval = 20

    private let model = Model()
    private var panel: NSPanel?
    private var timer: Timer?
    private var isReady: () -> Bool = { false }
    private var started = Date()
    private var hasSeenSettings = false
    fileprivate var isDragging = false

    /// - Parameter isReady: liest die Freigabe neu, ohne zu fragen.
    func show(hasProtectionOverride: Bool, isReady: @escaping () -> Bool) {
        close()
        guard !isReady() else { return }
        self.isReady = isReady
        model.instructions = PermissionHelper.instructions(hasProtectionOverride: hasProtectionOverride)
        model.isDone = false
        started = Date()
        hasSeenSettings = false
        // `.common`, damit das Fenster auch beim Verschieben der Einstellungen mitläuft.
        let timer = Timer(timeInterval: Self.interval, repeats: true) { _ in
            MainActor.assumeIsolated { PermissionHelperPanel.shared.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        isDragging = false
    }

    private func update() {
        let settings = NSRunningApplication.runningApplications(withBundleIdentifier: PermissionHelper.settingsBundleID).first
        let window = PermissionHelper.settingsWindow(in: Self.windows(), pid: settings?.processIdentifier)
        if window != nil { hasSeenSettings = true }
        // Minimiert oder auf einem anderen Space zählt nicht als geschlossen.
        let isOpen = window != nil || (hasSeenSettings && settings?.isTerminated == false)
        let step = PermissionHelper.step(
            isReady: isReady(),
            hasSettingsWindow: isOpen,
            isSettingsInFront: window != nil && settings?.isActive == true,
            isDragging: isDragging,
            hasSeenSettings: hasSeenSettings,
            waited: Date().timeIntervalSince(started),
            patience: Self.patience
        )
        switch step {
        case .show:
            guard !isDragging, let window else { return }
            present(beside: window)
        case .hide:
            panel?.orderOut(nil)
        case .close:
            close()
        case .finish:
            finish()
        }
    }

    private func finish() {
        guard let panel, panel.isVisible else { return close() }
        timer?.invalidate()
        timer = nil
        model.isDone = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak panel] in
            // Ein inzwischen neu geöffnetes Fenster bleibt stehen.
            guard let self, let panel, self.panel === panel, self.timer == nil else { return }
            self.close()
        }
    }

    private func present(beside window: CGRect) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        guard let main = NSScreen.screens.first else { return }
        let settings = PermissionHelper.appKitRect(window, mainScreenHeight: main.frame.height)
        let screen = NSScreen.screens.max {
            $0.frame.intersection(settings).area < $1.frame.intersection(settings).area
        } ?? main
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        let frame = PermissionHelper.frame(size: size, settings: settings, screen: screen.visibleFrame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func makePanel() -> NSPanel {
        // Nimmt den Systemeinstellungen nie den Fokus.
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true
        )
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = NSHostingView(rootView: PermissionHelperView(model: model) { [weak self] in self?.close() })
        return panel
    }

    private static func windows() -> [PermissionHelper.Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw) else { return nil }
            return PermissionHelper.Window(pid: pid, layer: layer, bounds: bounds)
        }
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

struct PermissionHelperView: View {
    let model: PermissionHelperPanel.Model
    let onClose: () -> Void

    @State private var hasCopied = false

    private var path: String { Bundle.main.bundleURL.path }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: model.isDone ? "checkmark.circle.fill" : "arrow.up.circle.fill")
                    .font(.ui(17, .semibold))
                    .foregroundStyle(model.isDone ? BlitztextTheme.ready : BlitztextTheme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: model.isDone ? "Fertig, Blitztext darf jetzt einfügen" : model.instructions.title)
                        .font(.ui(13, .semibold))
                    Text(verbatim: model.isDone ? "Du kannst die Systemeinstellungen schließen." : model.instructions.detail)
                        .font(.ui(11.5))
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.ui(10, .bold)).foregroundStyle(.secondary)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "Schließen"))
            }
            if !model.isDone { tile }
        }
        .padding(14)
        .frame(width: 440, alignment: .leading)
        .background(BlitztextTheme.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.12)))
    }

    private var tile: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable().frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: Bundle.main.bundleURL.lastPathComponent).font(.ui(12.5, .semibold))
                Text(verbatim: PermissionHelper.displayPath(path))
                    .font(.ui(10.5)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if model.instructions.offersPath {
                // Platz für den Knopf, der darüber liegt.
                Color.clear.frame(width: 118, height: 1)
            } else {
                Image(systemName: "hand.draw").font(.ui(15)).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(BlitztextTheme.tonal, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(BlitztextTheme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        )
        .overlay(AppDragSource(url: Bundle.main.bundleURL))
        .overlay(alignment: .trailing) {
            // Über der Ziehfläche, sonst käme der Klick nicht an.
            if model.instructions.offersPath {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                    hasCopied = true
                } label: {
                    Text(verbatim: hasCopied ? "Kopiert" : "Pfad kopieren")
                }
                .buttonStyle(GlassActionButtonStyle())
                .padding(.trailing, 10)
            }
        }
    }
}

/// Die ganze Kachel lässt sich ziehen und liefert die App als Datei, wie aus dem Finder.
private struct AppDragSource: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> DragView { DragView(url: url) }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView, NSDraggingSource {
        private let url: URL
        private var isPressed = false

        init(url: URL) {
            self.url = url
            super.init(frame: .zero)
            toolTip = "In die Liste ziehen"
            setAccessibilityElement(false)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) { isPressed = true }
        override func mouseUp(with event: NSEvent) { isPressed = false }

        override func mouseDragged(with event: NSEvent) {
            guard isPressed else { return }
            isPressed = false
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let point = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(
                NSRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48),
                contents: NSWorkspace.shared.icon(forFile: url.path)
            )
            PermissionHelperPanel.shared.isDragging = true
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            PermissionHelper.dragOperation
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            PermissionHelperPanel.shared.isDragging = false
        }
    }
}

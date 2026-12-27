import AppKit
import SwiftUI

/// Spielt dezente akustische Signale beim Start und Ende einer Aufnahme,
/// analog zur Diktierfunktion von macOS.
enum RecordingSoundService {
    private static let volume: Float = 0.4

    static func playRecordingStarted() {
        play(named: "Tink")
    }

    static func playRecordingStopped() {
        play(named: "Pop")
    }

    /// Der Rekorder ist an keinen Thread gebunden, Einstellungen und NSSound gehören auf den Hauptthread.
    private static func play(named name: String) {
        Task { @MainActor in
            guard ForkSettings.shared.playsRecordingSounds, let sound = NSSound(named: name) else { return }
            sound.volume = volume
            sound.play()
        }
    }
}

struct RecordingSoundsToggle: View {
    @Bindable private var settings = ForkSettings.shared

    var body: some View {
        Toggle("Kurzer Ton bei Start und Ende der Aufnahme", isOn: $settings.playsRecordingSounds)
            .toggleStyle(.trailingSwitch)
    }
}

import FluidAudio
import SwiftUI

/// Der laufende Fortschritt, für die Seiten im Menü und die Prozente neben dem Blitz.
@Observable
@MainActor
final class FileProgress {
    static let shared = FileProgress()

    enum Owner { case meeting, file }

    private(set) var fraction: Double?
    /// Nur wenn sich die angezeigten Prozente ändern.
    @ObservationIgnored var onChange: ((String?) -> Void)?

    @ObservationIgnored private var owner: Owner?
    @ObservationIgnored private var plan = EvaluationProgress.Plan(duration: 0, summarizes: false)
    @ObservationIgnored private var stage = EvaluationProgress.Stage.preparing
    @ObservationIgnored private var stageStart = Date()
    @ObservationIgnored private var timer: Timer?

    var percentText: String? { EvaluationProgress.percentText(fraction) }

    /// Auch mitten in einer Auswertung, sobald die Länge bekannt ist. Der Balken läuft nie zurück.
    func begin(_ owner: Owner, stage: EvaluationProgress.Stage, plan: EvaluationProgress.Plan) {
        // Ein Diktat aus dem Verlauf neben einem Meeting: Das Meeting behält die Anzeige.
        guard self.owner == nil || self.owner == owner else { return }
        self.owner = owner
        self.plan = plan
        enter(stage, owner)
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { FileProgress.shared.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func enter(_ stage: EvaluationProgress.Stage, _ owner: Owner) {
        guard self.owner == owner else { return }
        self.stage = stage
        stageStart = Date()
        raise(to: plan.fraction(stage, inner: 0))
    }

    func report(_ inner: Double, _ stage: EvaluationProgress.Stage) {
        guard owner != nil, self.stage == stage else { return }
        raise(to: plan.fraction(stage, inner: inner))
    }

    func end(_ owner: Owner) {
        guard self.owner == owner else { return }
        self.owner = nil
        timer?.invalidate()
        timer = nil
        set(nil)
    }

    private func tick() {
        switch stage {
        case .preparing, .summarizing:
            report(EvaluationProgress.estimate(elapsed: Date().timeIntervalSince(stageStart), expected: plan.expected(stage)), stage)
        case .transcribing, .separating:
            break
        }
    }

    private func raise(to value: Double) { set(max(fraction ?? 0, value)) }

    private func set(_ value: Double?) {
        guard value != fraction else { return }
        let before = percentText
        fraction = value
        if percentText != before { onChange?(percentText) }
    }

    #if DEBUG
    /// Für `ForkSnapshots`.
    func preview(_ value: Double?) { fraction = value }
    #endif

    // MARK: - Meldungen der Modelle

    /// Hört Parakeet zu, solange eine Datei oder ein Meeting transkribiert wird. Ein Diktat
    /// meldet nichts.
    static func follow(_ manager: AsrManager) async -> Task<Void, Never>? {
        guard shared.owner != nil, shared.stage == .transcribing else { return nil }
        let stream = await manager.transcriptionProgressStream
        return Task { @MainActor in
            do {
                for try await value in stream { shared.report(value, .transcribing) }
            } catch {}
        }
    }

    /// Der letzte Teil gehört dem Abgleich mit den Stimmprofilen.
    nonisolated static func separated(_ done: Int, of total: Int) {
        guard total > 0 else { return }
        Task { @MainActor in shared.report(0.85 * Double(done) / Double(total), .separating) }
    }
}

/// Balken mit Prozent, darüber die Datei und wie viele noch warten.
struct FileProgressBar: View {
    private var progress: FileProgress { .shared }
    private var queue: AudioFileQueue { .shared }

    var body: some View {
        if let fraction = progress.fraction {
            VStack(alignment: .leading, spacing: 5) {
                if let name = queue.currentName {
                    Text(verbatim: name)
                        .font(.ui(11.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                HStack(spacing: 10) {
                    ProgressView(value: fraction)
                    Text(verbatim: progress.percentText ?? "")
                        .font(.ui(12, .semibold).monospacedDigit())
                        .fixedSize()
                }
                if !queue.waiting.isEmpty {
                    Text(verbatim: queue.waiting.count == 1 ? "Danach noch 1 Datei" : "Danach noch \(queue.waiting.count) Dateien")
                        .font(.ui(11)).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// Auf der Audiodatei-Seite, wenn eine Datei ausnahmsweise nicht nach Personen getrennt wurde.
struct NotSeparatedNote: View {
    let appState: AppState

    var body: some View {
        if let job = AudioFileQueue.shared.shown, job.state == .done, let reason = job.note, !AudioFileQueue.shared.isRunning,
           job.name == appState.audioFile.fileName {
            VStack(alignment: .leading, spacing: 8) {
                Label { Text(verbatim: "Nicht nach Personen getrennt. \(reason)") } icon: { Image(systemName: "person.2.slash") }
                    .font(.ui(11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    AudioFileQueue.shared.add([job.url], writesFiles: job.writesFiles, appState: appState)
                } label: {
                    Label { Text(verbatim: "Noch einmal nach Personen trennen") } icon: { Image(systemName: "person.2.wave.2") }
                }
                .buttonStyle(.subtle)
                .disabled(!appState.meeting.canEvaluateFile)
            }
        }
    }
}

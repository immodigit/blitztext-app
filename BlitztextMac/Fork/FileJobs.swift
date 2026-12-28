import CryptoKit
import Foundation
import Observation

/// Eine Audio- oder Videodatei als Auftrag: vom Einreihen, über das Ergebnis, bis ihre Stimmen
/// einen Namen haben. Gespräche liegen unter „Meetings“, hier steht dann nur ihre ID.
struct FileJob: Codable, Equatable, Identifiable {
    enum State: String, Codable { case waiting, running, done, failed }

    var id = UUID()
    let url: URL
    let writesFiles: Bool
    var addedAt = Date()
    var state = State.waiting
    /// Das Gespräch. Während der Auswertung das angefangene Meeting mit der umgewandelten Aufnahme.
    var meetingID: UUID?
    /// Nur eine Person spricht: Das Ergebnis ist kein Meeting und liegt deshalb hier.
    var singleVoice: MeetingRecord?
    /// Ergebnis ohne Trennung nach Personen.
    var plainText: String?
    /// Warum die Datei scheiterte oder nicht getrennt wurde.
    var note: String?
    var isSeen = false
    var isDismissed = false
    /// Die .txt neben der Quelle und ein Abdruck dessen, was Blitztext hineingeschrieben hat.
    var textFile: URL?
    var textDigest: String?

    var name: String { url.lastPathComponent }
    var isFinished: Bool { state == .done || state == .failed }
    /// Unter dieser ID führt `MeetingVoices` die Stimmen der Datei.
    var voicesID: UUID? { singleVoice?.id ?? meetingID }

    mutating func wrote(_ text: String, to file: URL) {
        textFile = file
        textDigest = Self.digest(text)
    }

    func mayRewrite(onDisk: String?) -> Bool {
        guard let textDigest else { return false }
        return FileEvaluation.mayRewrite(onDisk: onDisk.map(Self.digest), written: textDigest)
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Die Aufträge auf der Platte, verschlüsselt wie Verlauf und Meetings. So überlebt jede Datei
/// eines Stapels einen Neustart: fertige mit ihren offenen Stimmen, die übrigen zum Nachholen.
@Observable
@MainActor
final class FileJobStore {
    /// So lange liegen auch die Hörproben in `MeetingVoices`.
    static let keepFor: TimeInterval = 30 * 24 * 3600

    private(set) var jobs: [FileJob] = []
    /// Nil für Vorschau und Prüfläufe: nichts wird gelesen oder geschrieben.
    @ObservationIgnored private let files: SealedStoreFiles?
    @ObservationIgnored private let openVoices: @MainActor (UUID) -> Int
    /// Der Schlüsselbund gab den Schlüssel nicht her: Die Datei bleibt, wie sie ist, Neues wartet
    /// daneben bis zum nächsten Start (`SealedStoreFiles`).
    @ObservationIgnored private var isLockedOut = false
    @ObservationIgnored private var isClosed = false

    init(files: SealedStoreFiles?, openVoices: @escaping @MainActor (UUID) -> Int, now: Date = Date()) {
        self.files = files
        self.openVoices = openVoices
        guard let files else { return }
        var stored: [FileJob] = []
        switch files.readMain([FileJob].self) {
        case .value(let value): stored = value
        case .missing: break
        case .unreadable:
            if files.keyIsUnavailable() { isLockedOut = true } else { files.moveMainAside() }
        }
        let pending = files.readPending([FileJob].self) ?? []
        let newer = Set(pending.map(\.id))
        stored = stored.filter { !newer.contains($0.id) } + pending
        jobs = stored.filter { isKept($0, now: now) }
        if jobs != stored || !pending.isEmpty { save() }
    }

    /// Ein Gespräch bleibt, damit ein späterer Name noch in die .txt kommt. Text gibt es hier nur,
    /// solange jemand ihn noch ansehen oder benennen muss.
    private func isKept(_ job: FileJob, now: Date) -> Bool {
        guard now.timeIntervalSince(job.addedAt) < Self.keepFor else { return false }
        return !job.isFinished || needsReview(job) || job.meetingID != nil
    }

    func needsReview(_ job: FileJob) -> Bool {
        job.isFinished && !job.isDismissed && (!job.isSeen || openVoices(of: job) > 0)
    }

    func openVoices(of job: FileJob) -> Int { job.voicesID.map(openVoices) ?? 0 }

    /// Fertig, aber noch nicht angesehen oder mit Stimmen ohne Namen, in der Reihenfolge der Dateien.
    var toReview: [FileJob] { jobs.filter(needsReview) }
    /// Noch nicht ausgewertet: in der Warteschlange oder von einem Neustart unterbrochen.
    var unfinished: [FileJob] { jobs.filter { !$0.isFinished } }

    func job(_ id: UUID) -> FileJob? { jobs.first { $0.id == id } }
    func conversation(_ meetingID: UUID) -> FileJob? { jobs.first { $0.meetingID == meetingID } }

    @discardableResult
    func add(_ urls: [URL], writesFiles: Bool) -> [FileJob] {
        let new = urls.map { FileJob(url: $0, writesFiles: writesFiles) }
        jobs += new
        save()
        return new
    }

    func update(_ id: UUID, _ change: (inout FileJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        var job = jobs[index]
        change(&job)
        guard job != jobs[index] else { return }
        jobs[index] = job
        save()
    }

    /// „Erledigt“ auf der Hauptseite. Die Stimmen eines Gesprächs bleiben am Meeting.
    func dismiss(_ ids: [UUID]) {
        for index in jobs.indices where ids.contains(jobs[index].id) { jobs[index].isDismissed = true }
        save()
    }

    func remove(_ ids: [UUID]) {
        jobs.removeAll { ids.contains($0.id) }
        save()
    }

    /// „Blitztext von diesem Mac entfernen“: Danach schreibt diese Sitzung nichts mehr.
    func closeForCleanup() {
        jobs = []
        isClosed = true
    }

    private func save() {
        guard let files, !isClosed else { return }
        if isLockedOut {
            try? files.writePending(jobs)
        } else if (try? files.writeMain(jobs)) != nil {
            files.removePending()
        }
    }

    #if DEBUG
    /// Für `ForkSnapshots`.
    func preview(_ jobs: [FileJob]) { self.jobs = jobs }
    #endif
}

/// Das Durchgehen der Dateien nach einem Stapel: Reihenfolge und Texte.
enum FileReview {
    static func position(of id: UUID, in ids: [UUID]) -> String? {
        ids.firstIndex(of: id).map { "Datei \($0 + 1) von \(ids.count)" }
    }

    static func next(after id: UUID, in ids: [UUID]) -> UUID? { step(1, from: id, in: ids) }
    static func previous(before id: UUID, in ids: [UUID]) -> UUID? { step(-1, from: id, in: ids) }

    private static func step(_ offset: Int, from id: UUID, in ids: [UUID]) -> UUID? {
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return nil }
        return ids[index + offset]
    }

    static func title(files: Int, openVoices: Int) -> String {
        let count = fileCount(files)
        return openVoices == 0 ? "\(count) fertig" : "\(count): \(voices(openVoices))"
    }

    static func fileCount(_ count: Int) -> String { count == 1 ? "1 Datei" : "\(count) Dateien" }

    static func voices(_ open: Int) -> String {
        switch open {
        case 0: return "Keine Stimme offen"
        case 1: return "1 Stimme ohne Namen"
        default: return "\(open) Stimmen ohne Namen"
        }
    }

    static func names(_ names: [String]) -> String {
        names.count <= 3 ? names.joined(separator: ", ")
            : names.prefix(2).joined(separator: ", ") + " und \(names.count - 2) weitere"
    }
}

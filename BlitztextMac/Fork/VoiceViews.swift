import SwiftUI

/// Die Fork-Zeilen auf der Ergebnisseite eines Meetings: Redeanteil, Stimmen, Webhook.
/// Ein einziger Baustein, damit `MeetingView` nur an einer Stelle vom Original abweicht.
struct ForkMeetingExtras: View {
    let meeting: MeetingController
    let record: MeetingRecord
    var service: MeetingVoices = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let shares = record.talkShares(maxColored: TalkShareChart.palette.count)
            if shares.count >= 2 {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Redeanteil nach Wörtern")
                    TalkShareChart(shares: shares)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel()
                }
            }
            if !AudioFileQueue.shared.isReviewing(record.id) {
                MeetingVoicesSection(meeting: meeting, record: record, service: service)
            }
            MeetingWebhookButton(record: record)
        }
    }
}

// MARK: - Stimmen

struct MeetingVoicesSection: View {
    let meeting: MeetingController
    let record: MeetingRecord
    let service: MeetingVoices

    var body: some View {
        if ForkSettings.shared.recognizesVoices {
            let speaking = Set(record.turns.map(\.speaker))
            let voices = service.voices(for: record.id).filter { speaking.contains($0.speaker) }
            if !service.isModelInstalled {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Stimmen wiedererkennen")
                    VoiceModelDownloadControl()
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel()
                }
            } else if !voices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Stimmen")
                    ForEach(voices) { voice in
                        Group {
                            if let id = voice.profileID, let profile = service.store.profile(id) {
                                RecognizedVoiceRow(meeting: meeting, record: record, service: service, voice: voice, profile: profile)
                            } else {
                                OpenVoiceCard(meeting: meeting, record: record, service: service, voice: voice)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel()
                    }
                }
            }
        }
    }
}

private struct RecognizedVoiceRow: View {
    let meeting: MeetingController
    let record: MeetingRecord
    let service: MeetingVoices
    let voice: MeetingVoices.Voice
    let profile: VoiceProfile

    var body: some View {
        HStack(spacing: 8) {
            if let sample = voice.samples.first {
                SamplePlayButton(url: service.sampleURL(sample, in: record.id))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name)
                    .font(.ui(12.5, .medium))
                Text("Erkannt, \(Int(((voice.similarity ?? 0) * 100).rounded())) % Ähnlichkeit")
                    .font(.ui(11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Stimmt nicht") {
                service.reject(voice, in: record.id)
                // Nur den automatisch gesetzten Namen zurücknehmen, keinen selbst vergebenen.
                if record.speakerNames[voice.speaker] == profile.name {
                    meeting.rename(speaker: voice.speaker, to: "", in: record.id)
                }
            }
            .buttonStyle(.subtle)
        }
    }
}

private struct OpenVoiceCard: View {
    let meeting: MeetingController
    let record: MeetingRecord
    let service: MeetingVoices
    let voice: MeetingVoices.Voice
    @State private var name = ""

    var body: some View {
        let suggestion = service.suggestion(for: voice, in: record.id)
        VStack(alignment: .leading, spacing: 8) {
            Text(suggestion.map { "\(record.name(for: voice.speaker)) klingt wie \($0.profile.name) (\(Int(($0.similarity * 100).rounded())) %)" }
                ?? "Wer ist \(record.name(for: voice.speaker))?")
                .font(.ui(12.5, .semibold))

            ForEach(voice.samples) { sample in
                HStack(alignment: .top, spacing: 8) {
                    SamplePlayButton(url: service.sampleURL(sample, in: record.id))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(MeetingView.clock(sample.start))
                            .font(.ui(11).monospacedDigit())
                            .foregroundStyle(.tertiary)
                        Text(sample.quote.isEmpty ? "(ohne erkannten Text)" : "„\(sample.quote)“")
                            .font(.ui(11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if let suggestion {
                Button("Ja, das ist \(suggestion.profile.name)") { save(suggestion.profile.name) }
                    .buttonStyle(.filledAction)
            }

            HStack(spacing: 8) {
                TextField(suggestion == nil ? "Name" : "Jemand anderes", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.ui(12))
                    .onSubmit { save(name) }
                Button("Merken") { save(name) }
                    .buttonStyle(.glassAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 8) {
                if !service.store.profiles.isEmpty {
                    Menu("Bekannte Person ...") {
                        ForEach(service.store.sortedProfiles) { profile in
                            Button(profile.name) { save(profile.name) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                Spacer()
                Button("Überspringen") { service.skip(voice, in: record.id) }
                    .buttonStyle(.subtle)
            }
            .font(.ui(12))

            Text(voice.vector == nil
                ? "Zu wenig Sprache für ein Stimmprofil, der Name gilt nur für dieses Meeting."
                : "Merken legt ein Stimmprofil auf diesem Mac an, damit die Person künftig erkannt wird. Bei anderen nur mit deren Einverständnis.")
                .font(.ui(11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { name = record.speakerNames[voice.speaker] ?? "" }
    }

    private func save(_ entered: String) {
        let shown = service.learn(voice, as: entered, in: record.id)
        guard !shown.isEmpty else { return }
        meeting.rename(speaker: voice.speaker, to: shown, in: record.id)
    }
}

struct SamplePlayButton: View {
    let url: URL
    private var player: VoiceSamplePlayer { .shared }

    var body: some View {
        let isPlaying = player.playingURL == url
        Button {
            player.toggle(url)
        } label: {
            Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(BlitztextTheme.onAccent)
                .frame(width: 22, height: 22)
                .background(Circle().fill(BlitztextTheme.accent))
        }
        .buttonStyle(.plain)
        .help(isPlaying ? "Hörprobe stoppen" : "Hörprobe abspielen")
        .accessibilityLabel(isPlaying ? "Hörprobe stoppen" : "Hörprobe abspielen")
    }
}

/// Einmaliger Download, nur auf Klick.
struct VoiceModelDownloadControl: View {
    private var service: MeetingVoices { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let progress = service.downloadProgress {
                ProgressView(value: progress)
                Text("Lädt, \(Int(progress * 100)) %")
                    .font(.ui(11))
                    .foregroundStyle(.secondary)
            } else {
                Text("Erkennt bekannte Personen an der Stimme. Einmaliger Download (ca. 11 MB), danach läuft alles auf diesem Mac.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Stimmerkennung laden") { service.downloadModel() }
                    .buttonStyle(.glassAction)
            }
            if let error = service.downloadError {
                Text(error)
                    .font(.ui(11))
                    .foregroundStyle(BlitztextTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Einstellungen

struct VoiceProfilesSettingsSection: View {
    var service: MeetingVoices = .shared
    @Bindable private var settings = ForkSettings.shared
    @State private var editing: UUID?
    @State private var editedName = ""
    @State private var confirmDeleteAll = false
    @State private var deleting: VoiceProfile?

    private var store: VoiceProfileStore { service.store }

    var body: some View {
        SettingsSection(title: "Stimmen") {
            Toggle("Bekannte Personen an der Stimme erkennen", isOn: $settings.recognizesVoices)
                .toggleStyle(.trailingSwitch)

            if settings.recognizesVoices, !service.isModelInstalled {
                VoiceModelDownloadControl()
            }

            if store.profiles.isEmpty {
                Text("Noch keine Stimmprofile. Neue Stimmen benennst du auf der Ergebnisseite eines Meetings.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(store.sortedProfiles) { row(for: $0) }

                Text("Je Stimme liegen ein Fingerabdruck und eine kurze Hörprobe auf diesem Mac, nichts wird hochgeladen. Stimmprofile anderer Personen sind biometrische Daten: nur mit deren Einverständnis speichern.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Alle Stimmprofile löschen") { confirmDeleteAll = true }
                    .buttonStyle(.subtle)
                    .confirmationDialog("Alle \(store.profiles.count) Stimmprofile löschen?", isPresented: $confirmDeleteAll) {
                        Button("Löschen", role: .destructive) { store.deleteAll() }
                    } message: {
                        Text("Blitztext erkennt diese Stimmen danach nicht mehr.")
                    }
            }
        }
        .confirmationDialog(
            "Stimmprofil „\(deleting?.name ?? "")“ löschen?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            Button("Löschen", role: .destructive) {
                if let deleting { store.delete(deleting.id) }
                deleting = nil
            }
        }
    }

    private func row(for profile: VoiceProfile) -> some View {
        HStack(spacing: 8) {
            if let url = store.sampleURL(for: profile.id) { SamplePlayButton(url: url) }
            if editing == profile.id {
                TextField("Name", text: $editedName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commit(profile) }
                Button("Sichern") { commit(profile) }
                    .buttonStyle(.glassAction)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.name)
                        .font(.ui(12.5, .medium))
                    Text(profile.sampleCount == 1 ? "aus 1 Aufnahme gelernt" : "aus \(profile.sampleCount) Aufnahmen gelernt")
                        .font(.ui(11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    editedName = profile.name
                    editing = profile.id
                } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless)
                    .help("Umbenennen")
                Button { deleting = profile } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Löschen")
            }
        }
    }

    private func commit(_ profile: VoiceProfile) {
        store.rename(profile.id, to: editedName)
        editing = nil
    }
}

extension VoiceProfileStore {
    var sortedProfiles: [VoiceProfile] {
        profiles.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

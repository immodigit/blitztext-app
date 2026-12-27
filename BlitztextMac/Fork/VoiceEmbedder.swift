import AVFoundation
import CoreML
import Foundation
import SpeakerKit
import WhisperKit

enum VoicePaths {
    /// Stimmprofile: profiles.json plus je Profil eine kurze Hörprobe (.wav), wie in Fork 1.x.
    static var profilesDirectoryURL: URL {
        #if DEBUG
        // Prüfläufe (`-BlitztextMeetingCheck`) mit einer Kopie der Profile.
        if let path = UserDefaults.standard.string(forKey: "BlitztextVoicesDir") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        #endif
        return AppSupportPaths.appSupportDirectoryURL.appendingPathComponent("voices", isDirectory: true)
    }

    /// Noch nicht benannte Stimmen je Meeting, siehe `MeetingVoices`.
    static var pendingDirectoryURL: URL {
        profilesDirectoryURL.appendingPathComponent("meetings", isDirectory: true)
    }

    static var modelsDirectoryURL: URL {
        AppSupportPaths.localModelsDirectoryURL.appendingPathComponent("speakerkit", isDirectory: true)
    }
}

enum VoiceModelError: LocalizedError {
    case missing
    case incomplete
    case invalidOutput

    var errorDescription: String? {
        switch self {
        case .missing: return "Das Modell für die Stimmprofile ist noch nicht geladen (Einstellungen, Meeting)."
        case .incomplete: return "Der Download für die Stimmprofile ist unvollständig. Bitte erneut versuchen."
        case .invalidOutput: return "Das Stimm-Modell lieferte keinen Fingerabdruck."
        }
    }
}

/// Fingerabdruck einer Stimme mit demselben Pyannote-Modell (WeSpeaker, 256 Werte) wie in
/// Fork 1.x: Die dort gelernten Profile und gemessenen Schwellen gelten weiter. Wer wann
/// spricht, kommt dagegen aus der Meeting-Auswertung des Originals (`SpeakerDiarizer`).
///
/// Die Vorverarbeitung normalisiert über den ganzen 30-s-Block. Mit Stille aufgefüllte
/// Blöcke liefern einen völlig anderen Fingerabdruck (gemessen: dieselbe Stimme -0,09 statt
/// 1,0). Kurze Sprache wird darum wiederholt, bis der Block voll ist. Gemittelt wird über
/// halb überlappende 10-s-Fenster, die Fenstergröße von Pyannote.
actor VoiceEmbedder {
    static let shared = VoiceEmbedder()

    /// Version des Stimmraums. Mit einem anderen Modell passen alte Profile nicht mehr.
    static let identifier = "pyannote-v3/W8A16"

    private static let chunkSamples = 480_000   // 30 s bei 16 kHz
    private static let maskFrames = 1767        // 30 s
    private static let maskRows = 64
    private static let windowFrames = 589       // 10 s
    private static let windowStride = 294       // 5 s, halb überlappend
    private static let maxChunks = 4
    private static let sampleRate = 16_000.0

    private var models: (preprocessor: MLModel, embedder: MLModel)?

    // MARK: - Modell

    static var isModelInstalled: Bool { modelDirectory() != nil }

    private static func modelDirectory() -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: VoicePaths.modelsDirectoryURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return nil }
        for case let url as URL in enumerator where url.lastPathComponent == "SpeakerEmbedder.mlmodelc" {
            let folder = url.deletingLastPathComponent()
            if folder.lastPathComponent == "W8A16",
               FileManager.default.fileExists(atPath: folder.appendingPathComponent("SpeakerEmbedderPreprocessor.mlmodelc").path) {
                return folder
            }
        }
        return nil
    }

    /// Lädt die Modelle (~11 MB) einmalig, nur auf ausdrücklichen Wunsch.
    func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard !Self.isModelInstalled else { return progress(1) }
        try FileManager.default.createDirectory(at: VoicePaths.modelsDirectoryURL, withIntermediateDirectories: true)
        HuggingFaceAccess.prepare()
        // Über den Basistyp: SpeakerKitDiarizer hat zwei gleichlautende Überladungen.
        let manager: ModelManager = SpeakerKitDiarizer.pyannote(config: PyannoteConfig(
            downloadBase: VoicePaths.modelsDirectoryURL.path,
            download: true, load: false, verbose: false, logLevel: .error
        ))
        try await manager.downloadModels { update in
            progress(update.fractionCompleted.isFinite ? update.fractionCompleted : 0)
        }
        guard Self.isModelInstalled else { throw VoiceModelError.incomplete }
        progress(1)
    }

    func unload() { models = nil }

    private func loaded() async throws -> (preprocessor: MLModel, embedder: MLModel) {
        if let models { return models }
        guard let folder = Self.modelDirectory() else { throw VoiceModelError.missing }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let loaded = (
            preprocessor: try await MLModel.load(contentsOf: folder.appendingPathComponent("SpeakerEmbedderPreprocessor.mlmodelc"), configuration: configuration),
            embedder: try await MLModel.load(contentsOf: folder.appendingPathComponent("SpeakerEmbedder.mlmodelc"), configuration: configuration)
        )
        models = loaded
        return loaded
    }

    // MARK: - Fingerabdruck

    /// Aus den Abschnitten, in denen nur diese Person spricht: Mittel über bis zu vier über
    /// die Aufnahme verteilte 30-s-Blöcke. Nil bei weniger als `minimumSpeech` Sekunden.
    /// Liest nur diese Blöcke, eine zweistündige Aufnahme liegt nie ganz im Speicher.
    func voiceprint(audioURL: URL, spans: [TimeSpan], minimumSpeech: Double) async throws -> [Float]? {
        let total = spans.reduce(0) { $0 + $1.duration }
        guard total >= minimumSpeech else { return nil }
        let models = try await loaded()
        let file = try AVAudioFile(forReading: audioURL)

        let chunkSeconds = Double(Self.chunkSamples) / Self.sampleRate
        let chunks = min(Self.maxChunks, max(1, Int((total / chunkSeconds).rounded(.up))))
        let lastStart = max(0, total - chunkSeconds)
        var sum: [Float] = []

        for index in 0..<chunks {
            try Task.checkCancellation()
            let start = chunks == 1 ? 0 : lastStart * Double(index) / Double(chunks - 1)
            var samples: [Float] = []
            for range in SpeechWindow.ranges(in: spans, from: start, to: start + chunkSeconds) {
                samples += try VoiceClip.samples(from: file, span: range)
            }
            guard !samples.isEmpty else { continue }
            let speech = samples
            while samples.count < Self.chunkSamples {
                samples.append(contentsOf: speech.prefix(Self.chunkSamples - samples.count))
            }
            for window in try windowEmbeddings(of: samples, models: models) {
                let vector = VoiceVectorMath.normalized(window)
                sum = sum.isEmpty ? vector : zip(sum, vector).map { $0 + $1 }
            }
        }
        return sum.isEmpty ? nil : VoiceVectorMath.normalized(sum)
    }

    private func windowEmbeddings(of samples: [Float], models: (preprocessor: MLModel, embedder: MLModel)) throws -> [[Float]] {
        // Float32-Eingaben; CoreML wandelt um. Den Typ Float16 gibt es auf Intel-Macs nicht.
        let waveform = try MLMultiArray(shape: [1, NSNumber(value: Self.chunkSamples)], dataType: .float32)
        let wave = waveform.dataPointer.bindMemory(to: Float.self, capacity: Self.chunkSamples)
        for index in 0..<Self.chunkSamples { wave[index] = samples[index] }

        let features = try models.preprocessor.prediction(from: MLDictionaryFeatureProvider(dictionary: ["waveforms": waveform]))
        guard let preprocessed = features.featureValue(for: "preprocessor_output_1")?.multiArrayValue else {
            throw VoiceModelError.invalidOutput
        }

        let maskCount = Self.maskRows * Self.maskFrames
        let mask = try MLMultiArray(shape: [1, NSNumber(value: Self.maskRows), NSNumber(value: Self.maskFrames)], dataType: .float32)
        let maskPointer = mask.dataPointer.bindMemory(to: Float.self, capacity: maskCount)
        for index in 0..<maskCount { maskPointer[index] = 0 }
        var rows = 0
        for start in stride(from: 0, through: Self.maskFrames - Self.windowFrames, by: Self.windowStride) {
            for frame in start..<(start + Self.windowFrames) { maskPointer[rows * Self.maskFrames + frame] = 1 }
            rows += 1
        }

        let output = try models.embedder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "preprocessor_output_1": preprocessed,
            "speaker_masks": mask,
        ]))
        guard let embeddings = output.featureValue(for: "speaker_embeddings")?.multiArrayValue else {
            throw VoiceModelError.invalidOutput
        }
        let size = embeddings.shape[2].intValue
        return (0..<rows).map { row in
            (0..<size).map { embeddings[[0, NSNumber(value: row), NSNumber(value: $0)]].floatValue }
        }
    }
}

// MARK: - Hörproben

enum VoiceClip {
    static func samples(from file: AVAudioFile, span: TimeSpan) throws -> [Float] {
        let rate = file.processingFormat.sampleRate
        let start = max(0, AVAudioFramePosition(span.start * rate))
        let end = min(file.length, AVAudioFramePosition(span.end * rate))
        guard end > start,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(end - start))
        else { return [] }
        file.framePosition = start
        try file.read(into: buffer, frameCount: AVAudioFrameCount(end - start))
        guard let channel = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    /// Ausschnitt als 16-kHz-WAV, auf angenehme Lautstärke gebracht (Telefonmitschnitte sind leise).
    static func write(from audioURL: URL, span: TimeSpan, to url: URL) throws {
        let source = try AVAudioFile(forReading: audioURL)
        var clip = try samples(from: source, span: span)
        guard !clip.isEmpty else { return }
        let peak = clip.map(abs).max() ?? 0
        if peak > 0.0001 {
            let gain = min(0.9 / peak, 8)
            clip = clip.map { $0 * gain }
        }
        let format = AudioFileConverter.targetFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(clip.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(clip.count)
        clip.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: clip.count) }
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
}

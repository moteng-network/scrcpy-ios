import AVFoundation
import Combine
import Foundation
import Speech

@MainActor final class AIVoiceInput: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published private(set) var recording = false
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    private var recorder: AVAudioRecorder?
    private var file: URL?
    private var job: Task<Void, Never>?
    private var audioConfiguration: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var playingRemoteAudio = false
    private var transcribe: (() -> Void)?

    static var supported: Bool {
        if #available(iOS 26.0, *) { return SpeechTranscriber.isAvailable }
        return false
    }

    func start(language: String, playingRemoteAudio: Bool, result: @escaping (String) -> Void) {
        guard #available(iOS 26.0, *), Self.supported, !recording, !busy else { return }
        self.playingRemoteAudio = playingRemoteAudio
        busy = true
        message = L("准备本机语音模型…","Preparing the on-device speech model…")
        job = Task {
            do {
                guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
                    throw CocoaError(.featureUnsupported)
                }
                let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
                if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    message = L("正在下载语音模型…","Downloading the speech model…")
                    try await install.downloadAndInstall()
                }
                try Task.checkCancellation()
                guard await AVAudioApplication.requestRecordPermission() else {
                    message = L("请允许麦克风权限。","Allow microphone access to use voice input.")
                    busy = false
                    return
                }
                try Task.checkCancellation()
                transcribe = { [weak self] in self?.decode(transcriber, onResult: result) }
                try beginRecording()
            } catch is CancellationError {
                busy = false
            } catch {
                cancel()
                busy = false
                message = L("无法为所选语言启动离线语音输入。","Could not start offline voice input for this language.")
            }
        }
    }

    private func beginRecording() throws {
        let session = AVAudioSession.sharedInstance()
        audioConfiguration = (session.category, session.mode, session.categoryOptions)
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scrcpy-voice-\(UUID().uuidString).wav")
        file = url
        let recorder = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16
        ])
        recorder.delegate = self
        self.recorder = recorder
        guard recorder.record(forDuration: 60) else { throw CocoaError(.fileWriteUnknown) }
        busy = false
        recording = true
        message = L("录音中…","Recording…")
    }

    func finishRecording() {
        guard recording else { return }
        recorder?.stop()
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.recorder === recorder else { return }
            self.recorder = nil
            self.recording = false
            self.restoreAudio()
            if flag { self.transcribe?() }
            else {
                self.cancel()
                self.message = L("录音失败，请重试。","Recording failed. Try again.")
            }
        }
    }

    @available(iOS 26.0, *)
    private func decode(_ transcriber: SpeechTranscriber, onResult: @escaping (String) -> Void) {
        guard let file else { return }
        transcribe = nil
        busy = true
        message = L("正在转写…","Transcribing…")
        job = Task {
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            defer {
                try? FileManager.default.removeItem(at: file)
                if self.file == file { self.file = nil }
                busy = false
            }
            let collect = Task {
                var parts: [String] = []
                for try await result in transcriber.results where result.isFinal {
                    parts.append(String(result.text.characters))
                }
                return parts.joined()
            }
            defer { collect.cancel() }
            do {
                if let time = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: file)) {
                    try await analyzer.finalizeAndFinish(through: time)
                } else { await analyzer.cancelAndFinishNow() }
                let text = try await collect.value.trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                message = text.isEmpty ? L("没有识别到语音。","No speech was recognized.") : ""
                if !text.isEmpty { onResult(text) }
            } catch {
                await analyzer.cancelAndFinishNow()
                if !Task.isCancelled { message = L("语音转写失败。","Transcription failed.") }
            }
        }
    }

    func cancel() {
        let decoding = busy && recorder == nil && transcribe == nil
        job?.cancel()
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        recording = false
        if !decoding, let file {
            try? FileManager.default.removeItem(at: file)
            self.file = nil
        }
        transcribe = nil
        restoreAudio()
    }

    private func restoreAudio() {
        guard let (category, mode, options) = audioConfiguration else { return }
        audioConfiguration = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(category, mode: mode, options: options)
        if !playingRemoteAudio { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
    }
}

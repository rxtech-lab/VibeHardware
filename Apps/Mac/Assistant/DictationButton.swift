import AVFoundation
@preconcurrency import Speech
import SwiftUI

/// Dictation only edits the draft. Submitting a design request is a separate action.
struct DictationButton: View {
    @Binding var text: String
    @StateObject private var microphone = LocalDictation()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Button {
            if microphone.active {
                microphone.stop()
            } else {
                microphone.start(draft: $text)
            }
        } label: {
            if microphone.requesting {
                ProgressView().controlSize(.small)
            } else if microphone.active {
                Label("Stop", systemImage: "stop.circle.fill").foregroundStyle(.red)
            } else {
                Image(systemName: "mic")
            }
        }
        .accessibilityLabel(microphone.active ? "Stop dictation" : "Dictate instruction")
        .help(microphone.active ? "Stop dictation" : "Dictate on this Mac")
        .alert("Dictation unavailable", isPresented: Binding(
            get: { microphone.message != nil },
            set: { if !$0 { microphone.message = nil } }
        )) {
            Button("OK") { microphone.message = nil }
        } message: {
            Text(microphone.message ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && !microphone.requesting { microphone.stop() }
        }
        .onChange(of: text) { _, value in
            if microphone.active && value != microphone.latestDraft { microphone.stop() }
        }
        .onDisappear { microphone.stop() }
    }
}

@MainActor
private final class LocalDictation: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var requesting = false
    @Published var message: String?

    private(set) var latestDraft = ""
    private var generation = 0
    private var engine: AVAudioEngine?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognizer: SFSpeechRecognizer?

    func start(draft: Binding<String>) {
        guard !active else { return }
        generation += 1
        let session = generation
        latestDraft = draft.wrappedValue
        active = true
        requesting = true
        Task {
            let speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status) }
            }
            guard session == generation else { return }
            guard speech == .authorized else {
                stop("Allow Speech Recognition in System Settings → Privacy & Security to dictate instructions.")
                return
            }
            guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition,
                  recognizer.isAvailable else {
                stop("On-device recognition is unavailable for this Mac’s current language. You can still type an instruction.")
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard session == generation else { return }
            guard allowed else {
                stop("Allow Microphone access in System Settings → Privacy & Security.")
                return
            }
            guard NSApp.isActive else { stop(); return }
            record(using: recognizer, draft: draft, session: session)
        }
    }

    private func record(using recognizer: SFSpeechRecognizer, draft: Binding<String>, session: Int) {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            stop("Connect a microphone and select it in System Settings → Sound.")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = ["Raspberry Pi Pico", "GPIO", "LED", "breadboard", "GP14", "GP15"]
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            request.append(buffer)
        }
        self.engine = engine
        self.request = request
        self.recognizer = recognizer
        let prefix = latestDraft.isEmpty || latestDraft.last?.isWhitespace == true ? latestDraft : latestDraft + " "
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let phrase = result?.bestTranscription.formattedString
            let done = result?.isFinal == true
            Task { @MainActor in
                guard let self, session == self.generation else { return }
                guard draft.wrappedValue == self.latestDraft else { self.stop(); return }
                if let phrase, !phrase.isEmpty {
                    self.latestDraft = prefix + phrase
                    draft.wrappedValue = self.latestDraft
                }
                if done || error != nil { self.stop(error?.localizedDescription) }
            }
        }
        do {
            engine.prepare()
            try engine.start()
            requesting = false
        } catch {
            stop(error.localizedDescription)
        }
    }

    func stop(_ reason: String? = nil) {
        guard active else { return }
        generation += 1
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
        engine = nil
        requesting = false
        active = false
        message = reason
    }
}

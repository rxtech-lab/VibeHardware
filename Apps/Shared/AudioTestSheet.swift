import AVFoundation
import SwiftUI
import VibeHardwareCore
import VibeHardwareSimulator

struct AudioTestSheet: View {
    let features: [ProductFeature]
    @Environment(\.dismiss) private var dismiss
    @State private var engine: AVAudioEngine?
    @State private var monitoring = false
    @State private var level: Float = -60
    @State private var errorMessage: String?
    #if os(iOS) || os(visionOS)
    @State private var previousCategory: AVAudioSession.Category?
    #endif

    var body: some View {
        VStack(spacing: 16) {
            Text("Test Audio").font(.title2.bold())
            Text("This test uses your device’s audio hardware.")
                .foregroundStyle(.secondary)
            if features.contains(where: { $0.kind == .speaker }) {
                Button("Play Chime", systemImage: "speaker.wave.2", action: playChime)
                    .disabled(monitoring)
            }
            if features.contains(where: { $0.kind == .microphone }) {
                Toggle("Test Microphone", isOn: $monitoring)
                if monitoring {
                    ProgressView(value: level + 60, total: 60) {
                        Text("Input level")
                    }
                }
            }
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(idealWidth: 360, maxWidth: 420)
        .task(id: monitoring) {
            if monitoring {
                await startMonitoring()
            } else {
                stop()
            }
        }
        .onDisappear { stop() }
    }

    private func playChime() {
        stop()
        errorMessage = nil
        let samples = AudioTestSignal.chime()
        let count = AVAudioFrameCount(samples.count)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: AudioTestSignal.sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let channel = buffer.floatChannelData?[0] else {
            errorMessage = "Couldn’t prepare the chime."
            return
        }
        buffer.frameLength = count
        channel.update(from: samples, count: samples.count)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            self.engine = engine
            player.scheduleBuffer(buffer)
            player.play()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startMonitoring() async {
        stop()
        errorMessage = nil
        let granted = await AVAudioApplication.requestRecordPermission()
        guard !Task.isCancelled else { return }
        guard granted else {
            errorMessage = "Allow microphone access in Settings to test input."
            monitoring = false
            return
        }
        do {
            #if os(iOS) || os(visionOS)
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord {
                previousCategory = session.category
                try session.setCategory(.playAndRecord)
            }
            #endif
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
                errorMessage = "No microphone is available."
                monitoring = false
                return
            }
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable buffer, _ in
                guard let channel = buffer.floatChannelData?[0] else { return }
                let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
                let reading = AudioTestSignal.decibels(samples)
                Task { @MainActor in level = reading }
            }
            try engine.start()
            self.engine = engine
        } catch {
            errorMessage = error.localizedDescription
            monitoring = false
        }
    }

    private func stop() {
        engine?.stop()
        engine = nil
        level = -60
        #if os(iOS) || os(visionOS)
        if let previousCategory {
            try? AVAudioSession.sharedInstance().setCategory(previousCategory)
            self.previousCategory = nil
        }
        #endif
    }
}

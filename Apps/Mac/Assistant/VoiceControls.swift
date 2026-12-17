import SwiftUI

struct VoiceControls: View {
    let live: LiveDesignCall

    private var caption: String {
        if !live.connected { return "Connecting to Codex…" }
        if !live.caption.isEmpty { return live.caption }
        return live.muted ? "Microphone muted" : "Listening…"
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(caption)
                .font(.body.weight(.medium))
                .lineSpacing(2)
                .lineLimit(4)
                .truncationMode(.head)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18).padding(.vertical, 11)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
                .accessibilityIdentifier("macCallStatus")

            HStack(spacing: 8) {
                let mute = live.muted ? "Unmute microphone" : "Mute microphone"
                Button { live.toggleMute() } label: {
                    Label(mute, systemImage: live.muted ? "mic.slash.fill" : "mic.fill")
                        .frame(width: 36, height: 36)
                        .background(live.muted ? Color.orange.opacity(0.2) : .primary.opacity(0.08), in: Circle())
                }
                .help(mute)
                .disabled(!live.connected)

                let share = live.sharing ? "Stop sharing 3D view" : "Share 3D view"
                Button { live.setSharing(!live.sharing) } label: {
                    Label(share, systemImage: live.sharing ? "video.fill" : "video")
                        .foregroundStyle(live.sharing ? Color.white : .primary)
                        .frame(width: 36, height: 36)
                        .background(live.sharing ? Color.green : .primary.opacity(0.08), in: Circle())
                }
                .help(share)
                .disabled(!live.connected)

                CallWaveform(live: live)
                    .frame(height: 34).padding(.horizontal, 6)

                Button(role: .destructive) { live.end() } label: {
                    Label("End Call", systemImage: "phone.down.fill")
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.red, in: Circle())
                }
                .help("End voice chat")
                .accessibilityIdentifier("endVoiceChat")
            }
            .font(.system(size: 16, weight: .medium))
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .padding(8).padding(.leading, 4)
            .glassEffect(.regular, in: .capsule)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 16).padding(.bottom, 16).padding(.top, 10)
    }
}

private struct CallWaveform: View {
    let live: LiveDesignCall
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var levels: [Double] = []

    var body: some View {
        Canvas { context, size in
            let count = max(1, Int(size.width / 5))
            let pitch = size.width / CGFloat(count)
            let ink = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [.cyan, .blue, .indigo]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            for i in 0..<count {
                let index = levels.count - count + i
                let level = index >= 0 ? levels[index] : 0
                let height = 3 + (size.height - 3) * min(1, sqrt(level * 2))
                let bar = CGRect(x: (CGFloat(i) + 0.5) * pitch - 1.5, y: (size.height - height) / 2,
                                 width: 3, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: ink)
            }
        }
        .accessibilityHidden(true)
        .task(id: live.connected && !reduceMotion) {
            levels = []
            guard live.connected, !reduceMotion else { return }
            while !Task.isCancelled {
                let level = await live.audioLevel()
                guard !Task.isCancelled else { return }
                levels.append(level)
                if levels.count > 80 { levels.removeFirst() }
                try? await Task.sleep(for: .milliseconds(75))
            }
        }
    }
}

struct VoiceSheet: View {
    @ObservedObject var studio: Studio
    @State private var share = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 58))
                    .foregroundStyle(.tint)
                Text("Talk to Codex").font(.title2.bold())
                Text("Describe your circuit or ask for changes. Codex uses your microphone and can edit this design during the call.")
                    .multilineTextAlignment(.center)
                Divider()
                Toggle("Share 3D view", isOn: $share).toggleStyle(.switch)
                    .font(.headline)
                Text("Codex can see the circuit as you zoom, orbit or select a part. Other windows and the rest of your screen stay private.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Voice Chat")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start Call") {
                        dismiss()
                        studio.live.startLocal(in: studio, shareView: share)
                    }
                    .disabled(studio.live.isLocal || studio.live.status != nil)
                }
            }
        }
        .frame(width: 430, height: 360)
    }
}

import SwiftUI

struct VoiceControls: View {
    @ObservedObject var studio: Studio
    private var live: LiveDesignCall { studio.live }

    var body: some View {
        if live.isLocal {
            Button(live.muted ? "Unmute" : "Mute", systemImage: live.muted ? "mic.slash.fill" : "mic.fill") {
                live.toggleMute()
            }
            .help(live.muted ? "Unmute microphone" : "Mute microphone")
            .disabled(!live.connected)
            Button(live.sharing ? "Stop Sharing" : "Share 3D View",
                   systemImage: live.sharing ? "video.fill" : "video") {
                live.setSharing(!live.sharing)
            }
            .labelStyle(.titleAndIcon)
            .disabled(!live.connected)
            .help("Share only this circuit view, including zoom and selection, with Codex")
            Button("End Call", systemImage: "phone.down.fill", role: .destructive) { live.end() }
                .tint(.red)
                .help("End voice chat")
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

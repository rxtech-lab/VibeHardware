import SwiftUI
import CoreImage.CIFilterBuiltins
import VibeHardwareConnection

struct ConnectionStatus: View {
    @ObservedObject var host: HardwareHost
    let live: LiveDesignCall

    var body: some View {
        if host.hasSession {
            Divider().frame(height: 12)
            if let status = live.status {
                Image(systemName: "waveform").foregroundStyle(.tint)
                Text(status).accessibilityIdentifier("liveCallStatus")
            } else {
                Label(host.isConnected ? "iPhone connected" : "Reconnecting to iPhone…", systemImage: "iphone")
                    .labelStyle(.titleAndIcon)
            }
        }
    }
}

struct ConnectButton: View {
    @ObservedObject var host: HardwareHost
    let show: () -> Void
    var body: some View {
        Button(host.hasSession ? "Manage iPhone Connection…" : "Connect iPhone…", systemImage: "iphone") {
            if !host.hasSession && host.qrPayload == nil { host.start() }
            show()
        }
        .labelStyle(.titleAndIcon).accessibilityIdentifier("connect")
    }
}

struct PairingSheet: View {
    @ObservedObject var host: HardwareHost
    let live: LiveDesignCall
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let payload = host.qrPayload, let image = code(payload) {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                        .frame(width: 260, height: 260).padding(20).background(.white, in: RoundedRectangle(cornerRadius: 18))
                        .accessibilityLabel("One-time pairing code")
                } else {
                    Image(systemName: host.isConnected ? "checkmark.circle.fill" : "iphone.radiowaves.left.and.right")
                        .font(.system(size: 70)).foregroundStyle(.tint)
                }
                Text(host.status).font(.headline)
                if let deadline = host.expiresAt {
                    Text("Code expires in \(deadline, style: .timer)").monospacedDigit().foregroundStyle(.secondary)
                }
                if host.hasSession {
                    if let status = live.status {
                        Label(status, systemImage: "waveform")
                        Button("End Call", role: .destructive) { live.end() }
                    }
                    Button("Disconnect iPhone", role: .destructive) { host.stop() }
                } else if host.qrPayload == nil {
                    Button("Generate New Code") { host.start() }
                }
                Text(host.hasSession
                     ? "Start a call on iPhone to talk to Codex. You can share AR views and review design changes there."
                     : "Pair only your own iPhone. It can use this Mac’s Codex account for live calls and design edits.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center).padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Connect iPhone")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(width: 460, height: 510)
        .onDisappear { if !host.hasSession { host.stop() } }
    }

    private func code(_ payload: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}

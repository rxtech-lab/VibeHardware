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
                Label(host.status, systemImage: host.vision ? "visionpro" : "iphone")
                    .labelStyle(.titleAndIcon)
            }
        }
    }
}

struct ConnectButton: View {
    @ObservedObject var host: HardwareHost
    let show: () -> Void
    var body: some View {
        Button(host.hasSession ? "Manage Connection…" : "Connect Device…", systemImage: "iphone") {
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
    @StateObject private var invitation = VisionInvitation()
    @State private var vision = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if !host.hasSession && !host.vision {
                    Picker("Device", selection: $vision) {
                        Label("iPhone", systemImage: "iphone").tag(false)
                        Label("Vision Pro", systemImage: "visionpro").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: vision) { _, enabled in
                        if enabled { host.stop(); invitation.start() }
                        else { invitation.stop(); host.start() }
                    }
                }
                if vision || host.vision { visionContent }
                else { phoneContent }
            }
            .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Connect Device")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(width: 480, height: 590)
        .onAppear { vision = host.vision }
        .onChange(of: host.vision) { previous, current in
            if previous && !current && vision { invitation.start() }
        }
        .onDisappear { invitation.stop(); if !host.hasSession { host.stop() } }
    }

    @ViewBuilder private var callControls: some View {
        if let status = live.status {
            Label(status, systemImage: "waveform")
            Button("End Call", role: .destructive) { live.end() }
        }
    }

    @ViewBuilder private var visionContent: some View {
        if host.hasSession {
            Label(host.status, systemImage: "visionpro")
            callControls
            Button("Disconnect Vision Pro", role: .destructive) { host.stop() }
        } else if let comparison = invitation.comparison {
            Text("Check the code on Vision Pro").font(.title2.bold())
            Text(comparison).font(.system(size: 32, weight: .semibold, design: .monospaced))
            Text("Only connect if the codes match. The headset can control the simulation and use this Mac’s Codex account for voice calls and design edits.")
            HStack {
                Button("Decline", role: .cancel) { invitation.start() }
                Button("Codes Match · Connect") { invitation.approve(on: host) }.buttonStyle(.borderedProminent)
            }
        } else if let name = invitation.marker, let image = VisionMarker.image(name) {
            Image(decorative: image, scale: 1).interpolation(.none).resizable()
                .frame(width: 300, height: 300).padding(28).background(.white, in: .rect(cornerRadius: 18))
                .accessibilityLabel("Vision Pro pairing marker")
            Text("On Vision Pro, choose **Designs → Pair with Mac**. Look at this marker through the scanning frame.")
        } else if let error = invitation.error {
            Text(error)
            Button("Try Again") { invitation.start() }
        } else if host.vision {
            Text(host.status)
            Button("Start Over") { host.stop() }
        } else {
            ProgressView("Preparing marker…")
        }
    }

    @ViewBuilder private var phoneContent: some View {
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
            callControls
            Button("Disconnect iPhone", role: .destructive) { host.stop() }
        } else if host.qrPayload == nil {
            Button("Generate New Code") { host.start() }
        }
        Text(host.hasSession
             ? "Start a call on iPhone to talk to Codex. You can share AR views and review design changes there."
             : "Pair only your own iPhone. It can use this Mac’s Codex account for live calls and design edits.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func code(_ payload: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}

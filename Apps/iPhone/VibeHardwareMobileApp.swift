import SwiftUI
import TipKit
import UniformTypeIdentifiers
import VibeHardwareConnection
import VibeHardwareCore

@main
struct VibeHardwareMobileApp: App {
    @StateObject private var client = HardwareClient()
    @Environment(\.scenePhase) private var phase

    init() {
        try? Tips.configure()
    }

    var body: some Scene {
        WindowGroup {
            ConnectionScreen(client: client)
                .onChange(of: phase) { _, phase in
                    switch phase {
                    case .inactive: client.press(false)
                    case .background: client.suspend()
                    case .active: client.resume()
                    @unknown default: break
                    }
                }
        }
    }
}

private enum PairingPurpose: String, Identifiable {
    case view, create
    var id: String { rawValue }
}

private struct ConnectionScreen: View {
    @ObservedObject var client: HardwareClient
    @Environment(\.scenePhase) private var phase
    @State private var library = DesignLibrary()
    @State private var recent: [SavedDesign] = []
    @State private var local: SavedDesign?
    @State private var replayWelcome = false
    @State private var pairing: PairingPurpose?
    @State private var scanned: (code: String, purpose: PairingPurpose)?
    @State private var createAfterPairing = false
    @State private var creating: UUID?
    @State private var startVoice = false
    @State private var legacyID = UUID()
    @State private var importing = false
    @State private var opening = false
    @State private var pendingURL: URL?
    @State private var message: String?

    private var connecting: Bool { client.snapshot == nil && client.status != "Disconnected" }
    private var working: Bool { connecting || creating != nil || opening }
    private var preview: SavedDesign? {
        guard let snapshot = client.snapshot, snapshot.hasPreview, creating == nil, !createAfterPairing else { return nil }
        return SavedDesign(id: snapshot.designID ?? legacyID, project: snapshot.project, isDraft: snapshot.isDesigning)
    }

    var body: some View {
        destination
            .disabled(working)
            .overlay { if working { progress } }
            .fullScreenCover(isPresented: $replayWelcome) {
                WelcomeView {
                    replayWelcome = false
                    if client.snapshot == nil { local = .example }
                }
            }
            .sheet(item: $pairing, onDismiss: connectIfRequested) { purpose in
                PairingSheet(creating: purpose == .create) { code in
                    scanned = (code, purpose)
                    pairing = nil
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [UTType(importedAs: "com.rxlab.vibehardware.project", conformingTo: .package)]) {
                switch $0 {
                case let .success(url): open(url)
                case let .failure(error): message = error.localizedDescription
                }
            }
            .onOpenURL { url in
                if client.snapshot != nil || working {
                    pendingURL = url
                } else { open(url) }
            }
            .confirmationDialog("Disconnect from Mac and open this design?", isPresented: Binding(
                get: { pendingURL != nil }, set: { if !$0 { pendingURL = nil } }
            ), titleVisibility: .visible, presenting: pendingURL) { url in
                Button("Disconnect and Open") { cancel(); open(url) }
            }
            .onChange(of: client.connected) { _, connected in
                if connected, createAfterPairing { create() }
            }
            .onChange(of: client.status) { _, status in
                if status == "Disconnected" {
                    creating = nil
                    createAfterPairing = false
                    startVoice = false
                }
            }
            .onChange(of: client.error) { _, error in
                if let error { message = error }
            }
            .onChange(of: preview) { _, design in
                guard let design else { return }
                Task {
                    do { try await library.save(design) }
                    catch { message = "Couldn’t save an offline copy. \(error.localizedDescription)" }
                }
            }
            .alert("VibeHardware", isPresented: Binding(
                get: { message != nil }, set: { if !$0 { message = nil } }
            )) { Button("OK") {} } message: { Text(message ?? "") }
            .sensoryFeedback(.selection, trigger: pairing)
            .sensoryFeedback(.selection, trigger: importing)
            .sensoryFeedback(.selection, trigger: local?.id)
            .sensoryFeedback(.selection, trigger: replayWelcome)
            .sensoryFeedback(.success, trigger: client.connected) { _, new in new }
            .sensoryFeedback(.error, trigger: message) { _, new in new != nil }
    }

    @ViewBuilder private var destination: some View {
        if let local {
            CircuitWorkspace(client: client, local: local, startVoice: $startVoice,
                             close: { self.local = nil }, create: create)
                .id(local.id)
        } else if client.snapshot != nil, !createAfterPairing, creating == nil {
            CircuitWorkspace(client: client, local: nil, startVoice: $startVoice,
                             close: client.disconnect, create: create)
        } else {
            DesignHome(recent: recent, create: { pairing = .create }, pair: { pairing = .view },
                       open: { importing = true }, viewDesign: { local = $0 }, welcome: { replayWelcome = true })
                .task {
                    do { recent = try await library.recent() }
                    catch { message = "Couldn’t load recent designs. \(error.localizedDescription)" }
                }
        }
    }

    private var progress: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
            VStack(spacing: 18) {
                ProgressView()
                Text(opening ? "Opening design…" : creating != nil ? "Creating on Mac…" : client.status)
                    .font(.headline)
                if !opening { Button("Cancel", role: .cancel, action: cancel) }
            }
            .padding(32)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
        }
    }

    private func open(_ url: URL) {
        guard !opening else { return }
        opening = true
        replayWelcome = false
        pairing = nil
        scanned = nil
        Task {
            defer { opening = false }
            do { local = try await library.open(url) }
            catch { message = error.localizedDescription }
        }
    }

    private func cancel() {
        creating = nil
        createAfterPairing = false
        startVoice = false
        client.disconnect()
    }

    private func connectIfRequested() {
        guard let scanned else { return }
        self.scanned = nil
        legacyID = UUID()
        createAfterPairing = scanned.purpose == .create
        client.pair(scanned.code)
    }

    private func create() {
        createAfterPairing = false
        guard client.connected, client.supportsDesigns, client.supportsLive else {
            cancel()
            message = "Connect to a Mac running the latest VibeHardware with Codex voice enabled."
            return
        }
        let request = UUID()
        creating = request
        Task {
            do {
                try await client.createDesign()
                guard creating == request else { return }
                startVoice = phase == .active && client.connected
                creating = nil
            } catch {
                guard creating == request else { return }
                creating = nil
                message = error.localizedDescription
            }
        }
    }
}

private struct PairingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = false
    let creating: Bool
    let scanned: (String) -> Void

    var body: some View {
        content
            .sensoryFeedback(.impact(weight: .light), trigger: scanning)
    }

    @ViewBuilder private var content: some View {
        if scanning {
            ScannerScreen(scanned: scanned)
        } else {
            NavigationStack {
                List {
                    Section {
                        Label("Turn on Wi-Fi on both devices.", systemImage: "1.circle.fill")
                        Label("Choose **Connect Device → iPhone** in VibeHardware on your Mac.", systemImage: "2.circle.fill")
                        Label("Scan the code and allow local network access.", systemImage: "3.circle.fill")
                    } header: {
                        VStack(spacing: 16) {
                            Image(systemName: creating ? "waveform" : "macbook.and.iphone")
                                .font(.system(size: 54))
                                .foregroundStyle(.tint)
                            Text(creating
                                 ? "Pair to open a new design on your Mac and start a voice call with Codex."
                                 : "Explore the design on your Mac from this iPhone.")
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                        }
                        .textCase(nil)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 20)
                    } footer: {
                        if creating {
                            Text("Describe your design, try the live preview and ask for changes. Accept the design to open the editor on your Mac. AR sharing starts off.")
                                .padding(.top, 8)
                        } else {
                            Label("Pairing is encrypted. QR scans stay on this iPhone.", systemImage: "lock.fill")
                                .padding(.top, 8)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    Button { scanning = true } label: {
                        Label(creating ? "Scan & Start Voice" : "Scan QR Code", systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity, minHeight: 26)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .font(.headline)
                    .padding()
                    .accessibilityIdentifier("scan-code")
                }
                .navigationTitle(creating ? "Create with Voice" : "Pair with Mac")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
        }
    }
}

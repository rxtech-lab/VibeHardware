import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// A model build that's waiting for Blender. Retrying runs the same build again.
struct BlenderRequest: Identifiable {
    let id = UUID()
    let reason: String
    var actionTitle = "Build Model"
    let retry: @MainActor () -> Void
    let cancel: @MainActor () -> Void
}

@MainActor @Observable
final class BlenderSetup {
    enum Phase: Equatable {
        case checking
        case missing(String)
        case installing
        case ready(BlenderInstallation)
    }

    private(set) var phase: Phase
    private(set) var log: [String] = []
    private(set) var installError: String?
    private var installTask: Task<Void, Never>?

    let homebrew: URL? = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        .map { URL(fileURLWithPath: $0) }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }

    init(reason: String) { phase = .missing(reason) }

    var isReady: Bool { if case .ready = phase { true } else { false } }

    func check() async {
        guard phase != .installing else { return }
        phase = .checking
        await BlenderBuilder.shared.forgetInstallation()
        do { phase = .ready(try await BlenderInstallation.locate()) }
        catch { phase = .missing(error.localizedDescription) }
    }

    func choose(_ url: URL) async {
        let executable = BlenderInstallation.executable(for: url)
        phase = .checking
        switch await BlenderInstallation.inspect(executable) {
        case .success(let installation):
            UserDefaults.standard.set(executable.path, forKey: BlenderInstallation.overrideKey)
            await BlenderBuilder.shared.forgetInstallation()
            phase = .ready(installation)
        case .failure(let error):
            phase = .missing(error.reason)
        case nil:
            phase = .missing("\(url.lastPathComponent) isn’t a Blender app.")
        }
    }

    func installWithHomebrew() {
        guard let homebrew, installTask == nil else { return }
        phase = .installing
        installError = nil
        log = ["$ brew install --cask blender"]
        installTask = Task {
            var environment = Subprocess.minimalEnvironment()
            environment["HOMEBREW_NO_ENV_HINTS"] = "1"
            environment["NONINTERACTIVE"] = "1"
            do {
                let output = try await Subprocess.run(homebrew, ["install", "--cask", "blender"],
                                                      environment: environment, timeout: .seconds(1_800)) { line in
                    Task { @MainActor [weak self] in self?.append(line) }
                }
                installTask = nil
                phase = .missing("")
                if output.status != 0 {
                    installError = output.timedOut ? "Homebrew took too long to install Blender."
                        : "Homebrew couldn’t install Blender. Check the log, or download it from blender.org."
                }
                await check()
            } catch {
                installTask = nil
                installError = error.localizedDescription
                phase = .missing("Homebrew couldn’t start.")
            }
        }
    }

    func cancelInstall() {
        installTask?.cancel()
        installTask = nil
    }

    private func append(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        log = Array((log + [trimmed]).suffix(200))
    }
}

struct BlenderSetupSheet: View {
    let request: BlenderRequest
    @State private var setup: BlenderSetup
    @State private var choosing = false
    @Environment(\.dismiss) private var dismiss

    init(request: BlenderRequest) {
        self.request = request
        _setup = State(initialValue: BlenderSetup(reason: request.reason))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.tint)
                        .frame(width: 44)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("VibeHardware builds 3D models with Blender")
                            .font(.headline)
                        Text("The agent writes a Blender script for each model. Blender runs it on this Mac "
                             + "without network access and exports a USDZ file for the preview. "
                             + "Install Blender \(BlenderInstallation.minimum.major).\(BlenderInstallation.minimum.minor) or later to continue.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                status
                if setup.phase == .installing || !setup.log.isEmpty { installLog }
                Spacer(minLength: 0)
                options
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .navigationTitle("Blender Required")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        setup.cancelInstall()
                        request.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(request.actionTitle) {
                        request.retry()
                        dismiss()
                    }
                    .disabled(!setup.isReady)
                }
            }
        }
        .frame(width: 560, height: 520)
        .interactiveDismissDisabled(setup.phase == .installing)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.application, .unixExecutable]) { result in
            if case .success(let url) = result { Task { await setup.choose(url) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may have finished a manual install in the meantime.
            if !setup.isReady && setup.phase != .installing { Task { await setup.check() } }
        }
        .onChange(of: setup.isReady) { _, ready in
            guard ready else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        }
    }

    @ViewBuilder private var status: some View {
        switch setup.phase {
        case .checking:
            Label { Text("Looking for Blender…") } icon: { ProgressView().controlSize(.small) }
        case .missing(let reason):
            VStack(alignment: .leading, spacing: 6) {
                if !reason.isEmpty {
                    Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if let error = setup.installError {
                    Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                }
            }
        case .installing:
            Label { Text("Installing Blender with Homebrew. This downloads about 400 MB.") }
                icon: { ProgressView().controlSize(.small) }
        case .ready(let installation):
            Label("Blender \(installation.version) is ready.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        }
    }

    private var installLog: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(setup.log.enumerated()), id: \.offset) { index, line in
                        Text(line).id(index)
                    }
                }
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(height: 150)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .onChange(of: setup.log.count) { _, count in proxy.scrollTo(count - 1, anchor: .bottom) }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            if setup.homebrew != nil {
                Button {
                    setup.installWithHomebrew()
                } label: {
                    Label("Install with Homebrew", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(setup.phase == .installing || setup.isReady)
            }
            HStack(spacing: 10) {
                Button {
                    NSWorkspace.shared.open(URL(string: "https://www.blender.org/download/")!)
                } label: {
                    Label("Download from blender.org", systemImage: "safari").frame(maxWidth: .infinity)
                }
                Button {
                    choosing = true
                } label: {
                    Label("Locate Blender…", systemImage: "folder").frame(maxWidth: .infinity)
                }
                Button {
                    Task { await setup.check() }
                } label: {
                    Label("Check Again", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
            }
            .controlSize(.large)
            .disabled(setup.phase == .installing || setup.phase == .checking)
        }
    }
}

#Preview {
    BlenderSetupSheet(request: BlenderRequest(reason: "Blender isn’t installed on this Mac.", retry: {}, cancel: {}))
}

import Sparkle
import SwiftUI
import TipKit
import UniformTypeIdentifiers
import VibeHardwareCore
import VibeHardwareSimulator

/// A document is an immutable snapshot for SwiftUI's undo and autosave machinery.
/// The one-shot pairing handoff only exists while opening a new window.
struct HardwareDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.hardware]
    let file: DesignFile
    let version = UUID()
    let handoff: (@MainActor @Sendable (Studio) -> Void)?

    init(file: DesignFile = DesignFile(), handoff: (@MainActor @Sendable (Studio) -> Void)? = nil) {
        self.file = file
        self.handoff = handoff
    }

    init(configuration: ReadConfiguration) throws {
        let file = try DesignFile(reading: configuration.file)
        try PicoSimulator.validate(file.project.program)
        self.init(file: file)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try file.fileWrapper()
    }
}

@main
struct VibeHardwareApp: App {
    @State private var settings = HardwareChat()
    private let updates: SPUStandardUpdaterController? = {
        #if DEBUG
        return nil
        #else
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32,
              let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: feed), url.scheme == "https", url.host != nil else { return nil }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        if controller.updater.automaticallyChecksForUpdates {
            controller.updater.checkForUpdatesInBackground()
        }
        return controller
        #endif
    }()

    init() {
        try? Tips.configure()
    }

    var body: some Scene {
        DocumentGroup(newDocument: HardwareDocument()) { configuration in
            DesignWindow(document: configuration.$document, fileURL: configuration.fileURL)
                .frame(minWidth: 1030, minHeight: 650)
        }
        .defaultSize(width: 1350, height: 850)
        .commands {
            CircuitCommands()
            CommandGroup(after: .appInfo) {
                if let updates {
                    UpdateCommands(controller: updates)
                }
            }
        }

        Settings {
            AgentSettings(chat: settings)
        }
    }
}

private struct UpdateCommands: View {
    let controller: SPUStandardUpdaterController
    @State private var canCheck = false
    @State private var automatic = false

    var body: some View {
        Button("Check for Updates…") { controller.checkForUpdates(nil) }
            .disabled(!canCheck)
            .onReceive(controller.updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
        Toggle("Automatically Check for Updates", isOn: Binding(
            get: { automatic },
            set: { controller.updater.automaticallyChecksForUpdates = $0 }
        ))
        .onReceive(controller.updater.publisher(for: \.automaticallyChecksForUpdates)) { automatic = $0 }
    }
}

private struct DesignWindow: View {
    @Binding var document: HardwareDocument
    let fileURL: URL?
    @StateObject private var studio: Studio
    @Environment(\.newDocument) private var newDocument
    @Environment(\.appearsActive) private var appearsActive

    init(document: Binding<HardwareDocument>, fileURL: URL?) {
        _document = document
        self.fileURL = fileURL
        _studio = StateObject(wrappedValue: Studio(document: document.wrappedValue))
    }

    var body: some View {
        Workspace(studio: studio)
            .focusedSceneObject(studio)
            .onAppear {
                studio.onEdit = { [binding = $document] in binding.wrappedValue = $0 }
                studio.onCreate = { [newDocument] next in newDocument(next) }
                document.handoff?(studio)
            }
            .onChange(of: fileURL, initial: true) { studio.documentURL = fileURL }
            .onChange(of: document.version) { studio.restore(document) }
            .onChange(of: appearsActive) {
                if !appearsActive { studio.release() }
            }
            .onDisappear { studio.close() }
    }
}

private struct CircuitCommands: Commands {
    @FocusedObject private var studio: Studio?

    var body: some Commands {
        CommandGroup(after: .saveItem) {
            Button("Import USDZ…") { studio?.sheet = .importModel }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(studio == nil)
            Button("Export…") { studio?.sheet = .export }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(studio == nil || (studio?.isDesigning == true && studio?.isProduct != true))
        }
        CommandMenu("Circuit") {
            Button("Open Agent") {
                studio?.inspectorVisible = false
                studio?.chatVisible = true
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(studio == nil)
            Button("Welcome to VibeHardware") { studio?.sheet = .welcome }
                .disabled(studio == nil)
            Divider()
            Group {
                Button("Customize 3D Model…") { studio?.sheet = .editModel }
                Button("Edit Wiring…") { studio?.sheet = .wiring }
                    .keyboardShortcut("w", modifiers: [.command, .option, .shift])
                Divider()
                if studio?.isProduct == false {
                Button(studio?.state.isRunning == true ? "Pause" : "Run") {
                    if let studio { studio.setRunning(!studio.state.isRunning) }
                }.keyboardShortcut("r")
                Button("Reset") { studio?.reset() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Press and Release Button") { studio?.testButton() }
                    .disabled(studio?.state.isRunning != true)
                    .keyboardShortcut("b", modifiers: [.command, .option])
                Divider()
                }
                Button("Undo Design Change") {
                    if let previous = studio?.previous { studio?.replace(with: previous, undo: true) }
                }.disabled(studio?.previous == nil || studio?.draft != studio?.project.program)
            }
            .disabled(studio?.hasPreview != true)
        }
    }
}

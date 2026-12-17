import Foundation
import VibeHardwareCore
import VibeHardwareSimulator

/// The phone keeps offline copies. It never writes to a source document or
/// copies the Mac's conversation, unapplied firmware or unrelated assets.
struct SavedDesign: Identifiable, Equatable, Sendable {
    let id: UUID
    let project: HardwareProject
    let isDraft: Bool
    var date: Date?

    static let example = SavedDesign(id: UUID(), project: .example, isDraft: false)
    static let voicePad: SavedDesign = {
        var panel = ProductDesign()
        panel.connections = [
            .init(key: "confirm", output: "screen", text: "OK"),
            .init(key: "confirm", output: "led1"),
            .init(key: "reject", output: "screen", text: "NO"),
            .init(key: "reject", output: "led3"),
            .init(key: "mic", output: "screen", text: "MIC"),
            .init(key: "mic", output: "led2")
        ]
        return sample(panel)
    }()
    static let intercom = sample(.intercom)

    private static func sample(_ design: ProductDesign) -> SavedDesign {
        var project = HardwareProject.example
        project.name = design.title
        project.product = design
        return SavedDesign(id: UUID(), project: project, isDraft: false)
    }
}

actor DesignLibrary {
    private let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Designs", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    func recent() throws -> [SavedDesign] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        return files.compactMap { url -> SavedDesign? in
            guard url.pathExtension == "vibehardware", var design = try? Self.read(url) else { return nil }
            design.date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return design
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    func save(_ design: SavedDesign) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appending(component: design.id.uuidString + ".vibehardware")
        var file = DesignFile()
        file.id = design.id
        file.project = design.project
        file.draft = design.project.program
        file.isDesigning = design.isDraft
        file.hasPreview = true
        try file.fileWrapper().write(to: destination, options: .atomic, originalContentsURL: nil)
    }

    func open(_ url: URL) throws -> SavedDesign {
        guard url.isFileURL, url.pathExtension.lowercased() == "vibehardware" else {
            throw ProjectIssue("Choose a .vibehardware design.")
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<SavedDesign, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { source in
            result = Result { try Self.read(source) }
        }
        if let error { throw error }
        guard let result else { throw ProjectIssue("Couldn’t read this design.") }
        let source = try result.get()
        // Use the imported document’s name, never the UUID of the offline package.
        let design = SavedDesign(id: source.id, project: source.project.namedForDisplay(at: url), isDraft: source.isDraft)
        try save(design)
        return design
    }

    private static func read(_ url: URL) throws -> SavedDesign {
        let file = try DesignFile(reading: FileWrapper(url: url, options: []))
        guard !file.isDesigning || file.hasPreview else {
            throw ProjectIssue("This draft doesn’t have a preview yet. Pair with the Mac to keep designing.")
        }
        if file.project.product == nil { try PicoSimulator.validate(file.project.program) }
        return SavedDesign(id: file.id, project: file.project, isDraft: file.isDesigning)
    }
}

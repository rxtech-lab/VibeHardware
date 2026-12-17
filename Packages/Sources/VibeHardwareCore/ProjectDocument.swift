import Foundation

public struct ProjectIssue: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

extension HardwareProject {
    /// Keep an explicit project name. For a starter, show the user's document
    /// name on iPhone without marking the Mac document as edited on every rename.
    public func namedForDisplay(at url: URL?) -> Self {
        guard name == Self.example.name, let url, url.pathExtension.lowercased() == "vibehardware" else { return self }
        let title = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 256 else { return self }
        var copy = self
        copy.name = title
        return copy
    }

    public func validate() throws {
        try product?.validate()
        try validateModels()
        let example = Self.example
        let ids = components.map(\.id) + wires.map(\.id)
        guard !name.isEmpty, name.count <= 256, program.utf8.count <= 65536,
              Set(ids).count == ids.count, ids.allSatisfy(Self.validID), wires.count <= 64,
              example.components.allSatisfy({ component($0.id) != nil }) else {
            throw ProjectIssue("Keep the starter parts, use unique IDs, up to 64 wires and a program up to 64 KiB.")
        }
        for part in components {
            let valid: Bool
            if let starter = example.component(part.id) {
                valid = part.part == starter.part && part.assembly.layer == starter.assembly.layer
            } else if part.id == "display" {
                valid = part.part == Self.displayPart && part.assembly.layer == "Electronics"
            } else {
                valid = part.id.hasPrefix("custom_") && part.part.identifier == "vh.usdz.1" &&
                    models?[part.id] != nil && part.pins.isEmpty && part.priceCents == nil &&
                    part.size.min() > 0 && part.size.isBounded(by: 500) && part.assembly.layer == "Accessories"
            }
            guard valid, part.position.isBounded(by: 500), part.assembly.offset.isBounded(by: 500),
                  abs(part.rotation) <= 2 * .pi, part.name.utf8.count <= 256 else {
                throw ProjectIssue("Invalid part or placement for \(part.id).")
            }
        }
        var pairs = Set<Set<Pin>>()
        for wire in wires {
            guard wire.start != wire.end, pairs.insert([wire.start, wire.end]).inserted,
                  wire.handles.count == 2, wire.handles.allSatisfy({ $0.isBounded(by: 500) }),
                  wire.assembly.layer == "Wiring", wire.assembly.offset.isBounded(by: 500),
                  wire.gauge == 22, wire.color <= 0xFFFFFF, wire.name.utf8.count <= 256,
                  location(of: wire.start) != nil, location(of: wire.end) != nil else {
                throw ProjectIssue("Check for duplicate connections, invalid terminals or an invalid route for \(wire.name).")
            }
        }
    }
}

public struct DesignMessage: Codable, Equatable, Sendable {
    public let isUser: Bool
    public let text: String

    public init(isUser: Bool, text: String) {
        self.isUser = isUser
        self.text = text
    }
}

/// Only portable identifiers travel with the design. Accounts, credentials and
/// live sessions remain on the device.
public struct DesignAgentSelection: Codable, Equatable, Sendable {
    public let clientID: String
    public let modelID: String?
    public let effort: String?

    public init(clientID: String, modelID: String? = nil, effort: String? = nil) {
        self.clientID = clientID
        self.modelID = modelID
        self.effort = effort
    }
}

public struct DesignThread: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let messages: [DesignMessage]
    public let agentSelection: DesignAgentSelection?
}

/// A value snapshot of a .vibehardware package.
public struct DesignFile: Sendable {
    public var project = HardwareProject.example
    public var id = UUID()
    public var isDesigning = true
    public var hasPreview = false
    public var draft = HardwareProject.example.program
    public var conversation: [DesignMessage] = []
    public var agentSelection: DesignAgentSelection?
    public private(set) var threadID = UUID()
    public private(set) var previousThreads: [DesignThread] = []

    /// Keep the active transcript in the original field for older readers.
    public mutating func openThread(_ id: UUID? = nil) {
        let next: DesignThread?
        if let id {
            guard let index = previousThreads.firstIndex(where: { $0.id == id }) else { return }
            next = previousThreads.remove(at: index)
        } else {
            guard !conversation.isEmpty else { return }
            next = nil
        }
        if !conversation.isEmpty {
            previousThreads.insert(DesignThread(id: threadID, messages: conversation, agentSelection: agentSelection), at: 0)
        }
        threadID = next?.id ?? UUID()
        conversation = next?.messages ?? []
        if let next { agentSelection = next.agentSelection }
    }
    private var models: Asset = .folder([:])
    private var materials: Asset = .folder([:])

    private struct Manifest: Codable {
        let formatVersion: Int
        let name: String
    }

    private struct Circuit: Codable {
        let components: [Component]
        let wires: [Wire]
        let product: ProductDesign?
        let models: [String: ModelRecord]?
    }

    private struct ModelRecord: Codable {
        let name: String
        let scale: Float
        let rotationDegrees: Point3
        let offset: Point3
    }

    // An optional sidecar keeps the version 1 circuit readable in older apps.
    private struct Session: Codable {
        let id: UUID
        let isDesigning: Bool
        let hasPreview: Bool
        let draft: String?
        let conversation: [DesignMessage]
        let agentSelection: DesignAgentSelection?
        let threadID: UUID?
        let previousThreads: [DesignThread]?
    }

    private static let fileLimit = 1_048_576
    private static let sessionLimit = 16 * fileLimit

    public init() {}

    public init(reading wrapper: FileWrapper) throws {
        guard wrapper.isDirectory, let files = wrapper.fileWrappers,
              let firmware = files["firmware"], firmware.isDirectory else {
            throw ProjectIssue("Expected a VibeHardware package with a firmware folder.")
        }
        func data(_ name: String, in folder: FileWrapper, limit: Int = Self.fileLimit) throws -> Data {
            guard let file = folder.fileWrappers?[name], file.isRegularFile,
                  (file.fileAttributes[FileAttributeKey.size.rawValue] as? Int ?? 0) <= limit,
                  let bytes = file.regularFileContents, bytes.count <= limit else {
                throw ProjectIssue("Invalid project file \(name).")
            }
            return bytes
        }
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(Manifest.self, from: data("project.json", in: wrapper))
        guard (1...3).contains(manifest.formatVersion) else { throw ProjectIssue("Unsupported project format \(manifest.formatVersion).") }
        let circuit = try decoder.decode(Circuit.self, from: data("circuit.json", in: wrapper))
        guard manifest.formatVersion != 2 || circuit.product != nil else { throw ProjectIssue("Missing product design.") }
        let steps = try decoder.decode([String: AssemblyStep].self, from: data("assembly.json", in: wrapper))
        guard let program = String(data: try data("main.vh", in: firmware), encoding: .utf8) else {
            throw ProjectIssue("The program must be UTF-8 text.")
        }
        project = HardwareProject(name: manifest.name, components: circuit.components, wires: circuit.wires,
                                  program: program, product: circuit.product)
        var modelFiles = Set<String>()
        if let records = circuit.models {
            guard records.count <= 64, let folder = files["models"], folder.isDirectory else {
                throw ProjectIssue("Expected a models folder with up to 64 embedded models.")
            }
            var remaining = USDZModel.byteLimit
            project.models = [:]
            for (id, record) in records {
                guard HardwareProject.validID(id) else { throw ProjectIssue("Invalid model ID.") }
                let filename = "vh-\(id).usdz"
                let bytes = try data(filename, in: folder, limit: remaining)
                remaining -= bytes.count
                modelFiles.insert(filename)
                var model = USDZModel(name: record.name, data: bytes)
                model.scale = record.scale
                model.rotationDegrees = record.rotationDegrees
                model.offset = record.offset
                project.models?[id] = model
            }
        }
        try project.validate()
        models = try Asset.folder(named: "models", in: files, excluding: modelFiles)
        guard project.components.allSatisfy({ steps[$0.id] == $0.assembly }),
              project.wires.allSatisfy({ steps[$0.id] == $0.assembly }) else {
            throw ProjectIssue("The assembly instructions do not match this circuit.")
        }
        materials = try Asset.folder(named: "materials", in: files)
        if files["design.json"] != nil {
            let session = try decoder.decode(Session.self, from: data("design.json", in: wrapper, limit: Self.sessionLimit))
            id = session.id
            isDesigning = session.isDesigning
            hasPreview = session.hasPreview
            draft = session.draft ?? program
            conversation = session.conversation
            agentSelection = session.agentSelection
            threadID = session.threadID ?? threadID
            previousThreads = session.previousThreads ?? []
        } else {
            // Legacy projects were already in the circuit editor.
            isDesigning = false
            hasPreview = true
            draft = program
        }
    }

    public func fileWrapper() throws -> FileWrapper {
        try project.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        func json<T: Encodable>(_ value: T, limit: Int = Self.fileLimit) throws -> FileWrapper {
            let bytes = try encoder.encode(value)
            guard bytes.count <= limit else { throw ProjectIssue("The design exceeds the document size limit.") }
            return FileWrapper(regularFileWithContents: bytes)
        }
        let session = Session(id: id, isDesigning: isDesigning, hasPreview: hasPreview,
                              draft: draft == project.program ? nil : draft, conversation: conversation,
                              agentSelection: agentSelection, threadID: threadID,
                              previousThreads: previousThreads.isEmpty ? nil : previousThreads)
        let steps = project.components.map { ($0.id, $0.assembly) } + project.wires.map { ($0.id, $0.assembly) }
        guard case var .folder(entries) = models else { throw ProjectIssue("Missing models folder.") }
        let records = project.models?.mapValues {
            ModelRecord(name: $0.name, scale: $0.scale, rotationDegrees: $0.rotationDegrees, offset: $0.offset)
        }
        let reserved = Set(entries.keys.map { $0.lowercased() })
        for (id, model) in project.models ?? [:] {
            let filename = "vh-\(id).usdz"
            guard !reserved.contains(filename.lowercased()) else { throw ProjectIssue("The file \(filename) already exists in models.") }
            entries[filename] = .file(model.data)
        }
        let extended = records != nil || project.product?.connections != nil ||
            project.components.count != HardwareProject.example.components.count ||
            project.wires.map { [$0.start, $0.end] } != HardwareProject.example.wires.map { [$0.start, $0.end] }
        return FileWrapper(directoryWithFileWrappers: [
            // Older circuit-only editors must not silently erase the product on save.
            "project.json": try json(Manifest(formatVersion: extended ? 3 : (project.product == nil ? 1 : 2), name: project.name)),
            "design.json": try json(session, limit: Self.sessionLimit),
            "circuit.json": try json(Circuit(components: project.components, wires: project.wires, product: project.product, models: records)),
            "assembly.json": try json(Dictionary(uniqueKeysWithValues: steps)),
            "firmware": FileWrapper(directoryWithFileWrappers: [
                "main.vh": FileWrapper(regularFileWithContents: Data(project.program.utf8))
            ]),
            "models": Asset.folder(entries).wrapper,
            "materials": materials.wrapper
        ])
    }

    // FileWrapper is mutable and may read lazily. Take an independent value
    // snapshot before a scoped URL is released or an autosave replaces the file.
    private enum Asset: Sendable {
        case file(Data)
        case folder([String: Asset])

        static func folder(named name: String, in files: [String: FileWrapper], excluding names: Set<String> = []) throws -> Asset {
            guard let entry = files[name] else { return .folder([:]) }
            guard entry.isDirectory, let children = entry.fileWrappers else { throw ProjectIssue("Expected a folder for \(name).") }
            return .folder(try children.filter { !names.contains($0.key) }.mapValues { try Asset($0, depth: 1) })
        }

        init(_ entry: FileWrapper, depth: Int = 0) throws {
            if entry.isRegularFile, let bytes = entry.regularFileContents {
                self = .file(bytes)
            } else if entry.isDirectory, depth < 64, let children = entry.fileWrappers {
                self = .folder(try children.mapValues { try Asset($0, depth: depth + 1) })
            } else {
                throw ProjectIssue("Embedded assets must be readable files or folders without links.")
            }
        }

        var wrapper: FileWrapper {
            switch self {
            case let .file(bytes): FileWrapper(regularFileWithContents: bytes)
            case let .folder(children): FileWrapper(directoryWithFileWrappers: children.mapValues(\.wrapper))
            }
        }
    }
}

public enum ProjectDocument {
    public static func save(_ project: HardwareProject, to url: URL) throws {
        let existing = FileManager.default.fileExists(atPath: url.path) ? url : nil
        try save(project, to: url, copyingAssetsFrom: existing)
    }

    public static func save(_ project: HardwareProject, to url: URL, copyingAssetsFrom source: URL?) throws {
        var file: DesignFile
        if let source {
            file = try DesignFile(reading: FileWrapper(url: source))
        } else {
            file = DesignFile()
            file.isDesigning = false
            file.hasPreview = true
        }
        if file.draft == file.project.program { file.draft = project.program }
        file.project = project
        try file.fileWrapper().write(to: url, options: .atomic, originalContentsURL: nil)
    }

    public static func open(_ url: URL) throws -> HardwareProject {
        try DesignFile(reading: FileWrapper(url: url)).project
    }
}

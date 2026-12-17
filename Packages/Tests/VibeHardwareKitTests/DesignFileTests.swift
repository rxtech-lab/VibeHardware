import Foundation
import Testing
import VibeHardwareCore
import VibeHardwareExport

struct DesignFileTests {
    @Test func switchingThreadsRestoresMessagesAndAgentAcrossReopen() throws {
        var design = DesignFile()
        let first = design.threadID
        let initial = DesignAgentSelection(clientID: "codex", modelID: "first", effort: "high")
        design.agentSelection = initial
        design.conversation = [DesignMessage(isUser: true, text: "Add a button")]
        design.openThread()
        let second = design.threadID
        #expect(second != first)
        #expect(design.conversation.isEmpty)
        #expect(design.agentSelection == initial)
        design.openThread()
        #expect(design.threadID == second)
        #expect(design.previousThreads.map(\.id) == [first])
        design.conversation = [DesignMessage(isUser: true, text: "Move the display")]
        let other = DesignAgentSelection(clientID: "claudeCode", modelID: "second", effort: "low")
        design.agentSelection = other

        var reopened = try DesignFile(reading: design.fileWrapper())
        #expect(reopened.threadID == second)
        reopened.openThread(first)
        #expect(reopened.conversation.first?.text == "Add a button")
        #expect(reopened.agentSelection == initial)
        #expect(reopened.previousThreads.map(\.id) == [second])
        reopened.openThread(second)
        #expect(reopened.conversation == design.conversation)
        #expect(reopened.agentSelection == other)
        #expect(reopened.previousThreads == design.previousThreads)
        reopened.openThread()
        reopened.openThread(first)
        #expect(reopened.previousThreads.map(\.id) == [second])
    }

    @Test func displayNameTracksTheFileWithoutRenamingCustomDesigns() {
        let url = URL(filePath: "/Designs/Night Light.vibehardware")
        var project = HardwareProject.example
        #expect(project.namedForDisplay(at: url).name == "Night Light")
        #expect(project.namedForDisplay(at: nil) == .example)
        #expect(project.namedForDisplay(at: url.deletingPathExtension()) == .example)
        project.name = "Bedroom light"
        #expect(project.namedForDisplay(at: url) == project)
    }

    @Test func draftAndConversationSurviveAcceptance() throws {
        var design = DesignFile()
        #expect(design.id != DesignFile().id)
        #expect(design.isDesigning && !design.hasPreview)
        design.project.name = "Night light"
        design.project.components[0].position.x += 3
        design.hasPreview = true
        design.conversation = [
            DesignMessage(isUser: true, text: "Move the Pico 3 mm to the right."),
            DesignMessage(isUser: false, text: "Try the updated layout.")
        ]
        let draft = try DesignFile(reading: design.fileWrapper())
        #expect(draft.id == design.id)
        #expect(draft.project == design.project)
        #expect(draft.conversation == design.conversation)
        #expect(draft.isDesigning && draft.hasPreview)
        design.isDesigning = false
        design.draft = "Unfinished main.vh edit"
        let accepted = try DesignFile(reading: design.fileWrapper())
        #expect(!accepted.isDesigning && accepted.hasPreview)
        #expect(accepted.id == draft.id)
        #expect(accepted.draft == design.draft)
        #expect(accepted.project.program == Firmware.hold)
        #expect(accepted.conversation == draft.conversation)
    }

    @Test func copiedDocumentsKeepIndependentAgentSelectionsAcrossSaves() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appending(path: "First.vibehardware")
        let second = directory.appending(path: "Second.vibehardware")
        var original = DesignFile()
        original.agentSelection = DesignAgentSelection(clientID: "codex", modelID: "model-a", effort: "high")
        try original.fileWrapper().write(to: first, options: .atomic, originalContentsURL: nil)
        try ProjectDocument.save(original.project, to: second, copyingAssetsFrom: first)
        var copy = try DesignFile(reading: FileWrapper(url: second))
        #expect(copy.id == original.id)
        #expect(copy.agentSelection == original.agentSelection)

        copy.agentSelection = DesignAgentSelection(clientID: "claudeCode", modelID: "model-b", effort: "low")
        try copy.fileWrapper().write(to: second, options: .atomic, originalContentsURL: nil)
        try ProjectDocument.save(original.project, to: first)
        #expect(try DesignFile(reading: FileWrapper(url: first)).agentSelection == original.agentSelection)
        #expect(try DesignFile(reading: FileWrapper(url: second)).agentSelection == copy.agentSelection)

        copy.agentSelection = DesignAgentSelection(clientID: "claudeCode")
        #expect(try DesignFile(reading: copy.fileWrapper()).agentSelection == copy.agentSelection)
    }

    @Test func existingSessionWithoutAgentSelectionStillOpens() throws {
        let wrapper = try DesignFile().fileWrapper()
        let session = try #require(wrapper.fileWrappers?["design.json"])
        wrapper.removeFileWrapper(session)
        let id = UUID()
        let json = """
        {"id":"\(id)","isDesigning":true,"hasPreview":false,"draft":"draft","conversation":[]}
        """
        wrapper.addRegularFile(withContents: Data(json.utf8), preferredFilename: "design.json")
        let reopened = try DesignFile(reading: wrapper)
        #expect(reopened.id == id)
        #expect(reopened.draft == "draft")
        #expect(reopened.agentSelection == nil)
        #expect(reopened.previousThreads.isEmpty)
    }

    @Test func legacyPackagesOpenInEditorAndKeepEmbeddedAssets() throws {
        let wrapper = try DesignFile().fileWrapper()
        let session = try #require(wrapper.fileWrappers?["design.json"])
        wrapper.removeFileWrapper(session)
        let models = try #require(wrapper.fileWrappers?["models"])
        let materials = try #require(wrapper.fileWrappers?["materials"])
        let shape = Data([42, 1])
        let color = Data([255, 0, 0])
        let folder = FileWrapper(directoryWithFileWrappers: ["part.usdz": FileWrapper(regularFileWithContents: shape)])
        folder.preferredFilename = "enclosure"
        models.addFileWrapper(folder)
        materials.addRegularFile(withContents: color, preferredFilename: "red")
        let legacy = try DesignFile(reading: wrapper)
        #expect(!legacy.isDesigning && legacy.hasPreview)
        #expect(legacy.agentSelection == nil)
        #expect(legacy.draft == legacy.project.program)
        models.removeFileWrapper(folder)
        let saved = try legacy.fileWrapper()
        let recovered = saved.fileWrappers?["models"]?.fileWrappers?["enclosure"]
        #expect(recovered?.fileWrappers?["part.usdz"]?.regularFileContents == shape)
        #expect(saved.fileWrappers?["materials"]?.fileWrappers?["red"]?.regularFileContents == color)
    }

    @Test func projectAPIRoundTripsAtomicSaves() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".vibehardware")
        defer { try? FileManager.default.removeItem(at: url) }
        var project = HardwareProject.example
        try ProjectDocument.save(project, to: url)
        let before = try DesignFile(reading: FileWrapper(url: url))
        project.program = Firmware.toggle
        try ProjectDocument.save(project, to: url)
        let after = try DesignFile(reading: FileWrapper(url: url))
        #expect(after.id == before.id)
        #expect(!after.isDesigning)
        #expect(after.draft == Firmware.toggle)
        #expect(try ProjectDocument.open(url) == project)
    }

    @Test func modelFilesAndTransformsSurviveSavingAndRemovingParts() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".vibehardware")
        defer { try? FileManager.default.removeItem(at: url) }
        var project = HardwareProject.example
        let shape = ModelShape(kind: "box", size: [5, 4, 3], center: .zero, color: 0x218ADE)
        let bytes = try USDZ.generate(name: "Cap", shapes: [shape])
        var model = USDZModel(name: "Cap.usdz", data: bytes)
        try project.assignModel(model, to: "asset_cap")
        model.offset = [2, -1, 4]
        model.rotationDegrees = [30, 45, 90]
        model.scale = 1.5
        try project.assignModel(model, to: "button")
        project.setProduct(ProductDesign())
        try project.assignModel(model, to: "extra_badge", size: [5, 4, 3], position: [30, 20, 10])
        try ProjectDocument.save(project, to: url)
        #expect(try ProjectDocument.open(url) == project)
        let folder = url.appending(path: "models")
        let untracked = folder.appending(path: "reference.usdz")
        try bytes.write(to: untracked)
        #expect(try Data(contentsOf: folder.appending(path: "vh-extra_badge.usdz")) == bytes)

        project.setProduct(nil)
        project.removeModel(from: "asset_cap")
        try ProjectDocument.save(project, to: url)
        let copy = try ProjectDocument.open(url)
        #expect(copy == project)
        #expect(copy.models == ["button": model])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["reference.usdz", "vh-button.usdz"])
        #expect(try Data(contentsOf: untracked) == bytes)
        try FileManager.default.removeItem(at: folder.appending(path: "vh-button.usdz"))
        #expect(throws: ProjectIssue.self) { try ProjectDocument.open(url) }
    }

    @Test func invalidFilesAndLinksAreRejected() throws {
        let wrapper = try DesignFile().fileWrapper()
        let link = FileWrapper(symbolicLinkWithDestinationURL: URL(filePath: "/"))
        let models = try #require(wrapper.fileWrappers?["models"])
        link.preferredFilename = "link"
        models.addFileWrapper(link)
        #expect(throws: ProjectIssue.self) { try DesignFile(reading: wrapper) }
        models.removeFileWrapper(link)
        let firmware = try #require(wrapper.fileWrappers?["firmware"])
        wrapper.removeFileWrapper(firmware)
        link.preferredFilename = "firmware"
        wrapper.addFileWrapper(link)
        #expect(throws: ProjectIssue.self) { try DesignFile(reading: wrapper) }
        #expect(throws: ProjectIssue.self) { try DesignFile(reading: FileWrapper(regularFileWithContents: Data())) }
    }

    @Test func invalidAssemblyAndOversizedMetadataAreRejected() throws {
        let wrapper = try DesignFile().fileWrapper()
        let steps = try #require(wrapper.fileWrappers?["assembly.json"])
        wrapper.removeFileWrapper(steps)
        wrapper.addRegularFile(withContents: Data("{}".utf8), preferredFilename: "assembly.json")
        #expect(throws: ProjectIssue.self) { try DesignFile(reading: wrapper) }
        var document = DesignFile()
        document.draft = String(repeating: "a", count: 16 * 1_048_576)
        #expect(throws: ProjectIssue.self) { try document.fileWrapper() }
    }
}

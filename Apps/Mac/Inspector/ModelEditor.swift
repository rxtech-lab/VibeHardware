import SwiftUI
import UniformTypeIdentifiers
import VibeHardwareCore
import VibeHardwareRenderer

struct ModelAction: View {
    @ObservedObject var studio: Studio
    let id: String

    var body: some View {
        Button("Customize 3D Model…", systemImage: "cube") {
            studio.selection = id
            studio.sheet = .editModel
        }
    }
}

struct ModelEditor: View {
    @ObservedObject var studio: Studio
    let importing: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var original: HardwareProject
    @State private var target: String
    @State private var model: USDZModel?
    @State private var newID = String(UUID().uuidString.prefix(8))
    @State private var size = Point3(repeating: 24)
    @State private var center: Point3
    @State private var picking = false
    @State private var confirming = false
    @State private var isolated = false
    @State private var issue: String?
    @State private var status: String?

    init(studio: Studio, importing: Bool) {
        self.studio = studio
        self.importing = importing
        let project = studio.project
        _original = State(initialValue: project)
        let selected = studio.selection.flatMap { project.modelTargets.contains($0) ? $0 : nil }
        let id = importing ? "new" : selected ?? project.modelTargets.first ?? "new"
        _target = State(initialValue: id)
        _center = State(initialValue: [0, (project.product?.height ?? 14) + 14, 0])
    }

    private var library: Bool { target == "library" || target.hasPrefix("asset_") }
    private var adding: Bool { target == "new" || target == "library" }
    private var deleting: Bool { library || target.hasPrefix("custom_") || target.hasPrefix("extra_") }
    private var id: String {
        if target == "library" { return "asset_" + newID }
        if target == "new" { return (original.product == nil ? "custom_" : "extra_") + newID }
        return target
    }
    private var stale: Bool { studio.project != original }
    private var libraryIDs: [String] { (original.models ?? [:]).keys.filter { $0.hasPrefix("asset_") }.sorted() }

    private func candidate() throws -> HardwareProject {
        var result = original
        if let model {
            try result.assignModel(model, to: id, size: target == "new" ? size : nil,
                                   position: target == "new" ? center : nil)
            try result.validate()
        }
        return result
    }

    var body: some View {
        let draft = try? candidate()
        NavigationStack {
            HStack(spacing: 0) {
                preview(draft ?? original)
                Divider()
                Form {
                    destination
                    source
                    if let model, !library { placement(model) }
                    if original.models?[target] != nil {
                        Button(deleting ? "Remove Model…" : "Restore Built-in Model…", role: .destructive) {
                            confirming = true
                        }
                        .confirmationDialog(deleting ? "Remove this model?" : "Restore the original 3D model?",
                                            isPresented: $confirming, titleVisibility: .visible) {
                            Button(deleting ? "Remove" : "Restore", role: .destructive) {
                                var project = original
                                project.removeModel(from: id)
                                apply(project)
                            }
                        }
                    }
                }
                .formStyle(.grouped).frame(width: 344)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(importing ? "Import USDZ" : "Customize 3D Model")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(adding ? "Add" : "Apply") { if let draft { apply(draft) } }
                        .disabled(stale || draft == nil || draft == original || studio.chat.busy)
                        .accessibilityIdentifier("applyModel")
                }
            }
            .overlay(alignment: .bottom) {
                if stale || draft == nil || status != nil {
                    Text(stale ? "Design changed. Reopen the sheet." : status ?? validationMessage)
                        .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)).padding()
                }
            }
        }
        .frame(width: 900, height: 610)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.usdz]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, let bytes = values.fileSize, bytes <= USDZModel.byteLimit else {
                    throw ProjectIssue("Choose a USDZ file up to 32 MB.")
                }
                try load(USDZModel(name: url.lastPathComponent, data: Data(contentsOf: url)))
            } catch { issue = error.localizedDescription }
        }
        .alert("Cannot use model", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("OK") {}
        } message: { Text(issue ?? "") }
    }

    private var validationMessage: String {
        do { _ = try candidate(); return "" } catch { return error.localizedDescription }
    }

    private var destination: some View {
        Section {
            Picker("Destination", selection: $target) {
                Text("New component").tag("new")
                Text("Model library").tag("library")
                Divider()
                ForEach(original.modelTargets, id: \.self) { part in
                    Text(original.product?.parts.first { $0.id == part }?.name ?? original.component(part)?.name ?? part).tag(part)
                }
                if !libraryIDs.isEmpty {
                    Section("Library") {
                        ForEach(libraryIDs, id: \.self) { key in
                            Text(original.models?[key]?.name ?? key).tag(key)
                        }
                    }
                }
            }
            .accessibilityIdentifier("modelTarget")
            .onChange(of: target, initial: true) { old, new in
                if let next = original.models?[new], !importing || new.hasPrefix("asset_") {
                    // A library destination can become the source for a new component.
                    do { try load(next) }
                    catch {
                        model = nil
                        issue = error.localizedDescription
                    }
                } else if model == original.models?[old] && !importing && !old.hasPrefix("asset_") {
                    model = nil
                }
                isolated = false
            }
        } footer: {
            if library {
                Text("Save this USDZ in the project for the agent to place by ID.").fixedSize(horizontal: false, vertical: true)
            } else if !adding {
                Text("The model fits the part. Pins, wiring and printable geometry stay in place.").fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var source: some View {
        Section("USDZ file") {
            if let model {
                Label(model.name, systemImage: "cube").lineLimit(1).truncationMode(.middle)
                Button("Save USDZ As…") { save(model) }
            }
            HStack {
                Button("Choose File…") { picking = true }.accessibilityIdentifier("chooseUSDZ")
                if let models = original.models, !models.isEmpty {
                    Menu("Use Embedded") {
                        ForEach(models.keys.sorted(), id: \.self) { key in
                            if let item = models[key] {
                                Button("\(item.name) · \(key)") {
                                    do { try load(USDZModel(name: item.name, data: item.data)) }
                                    catch { issue = error.localizedDescription }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func placement(_ value: USDZModel) -> some View {
        let binding = Binding(get: { model ?? value }, set: { model = $0 })
        return Section("Placement") {
            if target == "new" { vector("Center · mm", $center) }
            HStack {
                Text("Scale")
                Slider(value: binding.scale, in: 0.1...4)
                TextField("Scale", value: binding.scale, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden().frame(width: 52)
            }
            vector("Rotation · degrees", binding.rotationDegrees)
            vector("Offset · mm", binding.offset)
            Button("Reset Transform") { model = USDZModel(name: value.name, data: value.data) }
        }
    }

    private func vector(_ label: String, _ vector: Binding<Point3>) -> some View {
        VStack(alignment: .leading) {
            Text(label).foregroundStyle(.secondary)
            HStack {
                ForEach(0..<3, id: \.self) { axis in
                    let name = ["X","Y","Z"][axis]
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    TextField(name, value: Binding(get: { vector.wrappedValue[axis] },
                                                  set: { vector.wrappedValue[axis] = $0 }), format: .number)
                        .labelsHidden().textFieldStyle(.roundedBorder)
                }
            }
        }
    }

    @ViewBuilder private func preview(_ project: HardwareProject) -> some View {
        if library || (adding && model == nil) {
            if let model {
                var sample = HardwareProject.example
                let _ = try? sample.assignModel(model, to: "custom_preview", size: size, position: .zero)
                HardwareViewport(project: sample, state: .init(), selection: .constant(nil), separation: 0,
                                 showLid: false, operate: false, visiblePartIDs: ["custom_preview"])
            } else {
                ContentUnavailableView {
                    Label("Add a 3D model", systemImage: "cube.transparent")
                } description: {
                    Text("Choose a USDZ file to preview it in your design.")
                } actions: {
                    Button("Choose USDZ…") { picking = true }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            HardwareViewport(project: project, state: studio.state, selection: .constant(isolated ? nil : id),
                             separation: 0, showLid: id == "lid", operate: false,
                             visiblePartIDs: isolated ? [id] : nil)
                .overlay(alignment: .bottom) {
                    Picker("Preview", selection: $isolated) {
                        Text("In design").tag(false)
                        Text("Isolate").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 190).padding()
                }
        }
    }

    private func load(_ file: USDZModel) throws {
        let dimensions = try CircuitScene.modelSize(file)
        let longest = dimensions.max()
        // Preserve model units for hardware-scale objects. Fit larger scenes on the workbench.
        let ratio: Float = longest > 100 || longest < 1 ? 24 / longest : 1
        size = Point3((0..<3).map { max(0.01, dimensions[$0] * ratio) })
        center.y = (original.product?.height ?? 14) + size.y/2 + 3
        model = file
    }

    private func apply(_ project: HardwareProject) {
        guard !stale else { return }
        studio.replace(with: project)
        if studio.project == project {
            if project.modelTargets.contains(id) { studio.selection = id }
            if id == "lid" { studio.showLid = true }
            studio.frameID += 1
            dismiss()
        }
    }

    private func save(_ model: USDZModel) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.usdz]
        panel.nameFieldStringValue = model.name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.data.write(to: url, options: .atomic)
            status = "USDZ saved"
            Task { try? await Task.sleep(for: .seconds(2)); status = nil }
        } catch { issue = error.localizedDescription }
    }
}

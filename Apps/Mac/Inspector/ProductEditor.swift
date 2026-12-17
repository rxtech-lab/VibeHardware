import SwiftUI
import VibeHardwareCore
import VibeHardwareRenderer

struct ProductEditor: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var original: HardwareProject
    @State private var design: ProductDesign
    @State private var preview: HardwareProject
    @State private var selection: String?
    @State private var showControls: Bool
    @State private var feature: ProductFeature?
    @State private var issue: String?

    init(studio: Studio) {
        self.studio = studio
        var candidate = studio.project
        let model = candidate.product ?? ProductDesign()
        candidate.product = model
        _original = State(initialValue: studio.project)
        _design = State(initialValue: model)
        _preview = State(initialValue: candidate)
        _selection = State(initialValue: studio.selectedProductPart?.id)
        _showControls = State(initialValue: model.features.contains { $0.matches(studio.selection) })
    }

    private var creating: Bool { original.product == nil }
    private var stale: Bool { original != studio.project || studio.draft != original.program }

    private var candidate: HardwareProject {
        // setProduct removes models for missing parts. A later draft can restore those parts.
        var project = original
        project.setProduct(design)
        return project
    }

    private enum Layout: String, CaseIterable {
        case voice = "Voice Pad", intercom = "Intercom", blank = "Blank Panel"

        var features: [ProductFeature] {
            switch self {
            case .voice: ProductDesign().features
            case .intercom: ProductDesign.intercom.features
            case .blank: []
            }
        }
    }

    private var layout: Layout? { Layout.allCases.first { $0.features == design.features } }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                HardwareViewport(project: preview, state: studio.state, selection: $selection,
                                 separation: 0, showLid: true, operate: false) { _ in }
                    .overlay(alignment: .bottom) {
                        if let warning = stale ? "This design changed. Reopen the editor to continue." : issue {
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .padding(12).background(.regularMaterial, in: .rect(cornerRadius: 14)).padding()
                        }
                    }
                Divider()
                VStack(spacing: 0) {
                    Picker("Edit", selection: $showControls) {
                        Text("Enclosure").tag(false)
                        Text("Controls (\(design.features.count))").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).padding()
                    if showControls { controls } else { enclosure }
                }
                .frame(width: 350)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(creating ? "Design Hardware" : "Edit Design")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(creating ? "Create" : "Apply") {
                        guard !stale, (try? design.validate()) != nil else { return }
                        let project = candidate
                        studio.replace(with: project)
                        if studio.project == project { dismiss() }
                    }
                    .disabled(stale || issue != nil || design == original.product || studio.chat.busy)
                    .accessibilityIdentifier("saveProduct")
                }
            }
        }
        .frame(width: 860, height: 580)
        .onChange(of: design) {
            do {
                try design.validate()
                preview = candidate
                issue = nil
            } catch { issue = error.localizedDescription }
        }
        .onChange(of: selection) {
            if selection != nil { showControls = design.features.contains { $0.matches(selection) } }
        }
        .sheet(item: $feature) { item in
            FeatureEditor(design: $design, item: item) { selection = $0 }
        }
    }

    private var enclosure: some View {
        Form {
            Section {
                TextField("Name", text: $design.title)
                if creating, let layout {
                    Picker("Layout", selection: Binding(get: { layout }, set: { choice in
                        design.features = choice.features
                        if Layout(rawValue: design.title) != nil { design.title = choice.rawValue }
                        selection = nil
                    })) {
                        ForEach(Layout.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .help("Intercom includes a speaker and a microphone.")
                    .accessibilityIdentifier("product-layout")
                }
            }
            Section("Dimensions in millimetres") {
                TextField("Width", value: $design.width, format: .number)
                TextField("Depth", value: $design.depth, format: .number)
                TextField("Case height", value: $design.height, format: .number)
                TextField("Corner radius", value: $design.radius, format: .number)
                TextField("Wall thickness", value: $design.wall, format: .number)
                TextField("Fit clearance", value: $design.clearance, format: .number)
            }
            Section("Finish") {
                ColorPicker("Lower case", selection: $design.caseColor.rgb, supportsOpacity: false)
                ColorPicker("Faceplate", selection: $design.panelColor.rgb, supportsOpacity: false)
            }
        }
        .formStyle(.grouped)
    }

    private var controls: some View {
        List {
            ForEach(design.features) { item in
                Button {
                    selection = item.partID
                    feature = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.kind.symbol)
                            .foregroundStyle(item.kind.isAudio ? Color.secondary : Color(rgb: item.color))
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.kind.isAudio || item.label.isEmpty ? item.kind.name : item.label).fontWeight(.medium)
                            Text(item.id).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(item.x.formatted()), \(item.z.formatted()) mm")
                            .monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle()).padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .listRowBackground(item.matches(selection) ? Color.accentColor.opacity(0.15) : Color.clear)
            }
        }
        .overlay {
            if design.features.isEmpty {
                ContentUnavailableView("Blank Panel", systemImage: "rectangle.dashed",
                                       description: Text("Add a key, LED, speaker, microphone or display."))
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Add Control…", systemImage: "plus") {
                feature = ProductFeature(id: "", kind: .key, x: 0, z: 0)
            }
            .disabled(design.features.count >= 32)
            .padding()
        }
    }
}

private struct FeatureEditor: View {
    @Binding var design: ProductDesign
    let item: ProductFeature
    let select: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProductFeature
    @State private var confirmingRemoval = false
    @State private var error: String?

    init(design: Binding<ProductDesign>, item: ProductFeature, select: @escaping (String?) -> Void) {
        _design = design
        self.item = item
        self.select = select
        _draft = State(initialValue: item)
    }

    private var creating: Bool { item.id.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $draft.kind) {
                        ForEach(ProductFeature.Kind.allCases, id: \.self) { kind in
                            Label(kind.name, systemImage: kind.symbol).tag(kind)
                        }
                    }
                    .onChange(of: draft.kind) { _, kind in
                        if creating && kind.isAudio && draft.id.isEmpty { draft.id = kind.rawValue }
                    }
                    if creating {
                        TextField("Part ID", text: $draft.id, prompt: Text("Letters, numbers or _"))
                    } else {
                        LabeledContent("Part ID", value: item.id)
                    }
                    if draft.kind == .key || draft.kind == .display {
                        TextField("Label", text: $draft.label)
                    }
                    if !draft.kind.isAudio {
                        ColorPicker("Color", selection: $draft.color.rgb, supportsOpacity: false)
                    }
                }
                Section {
                    TextField("X · right", value: $draft.x, format: .number)
                    TextField("Z · front", value: $draft.z, format: .number)
                    let size = draft.kind.footprint
                    LabeledContent("Footprint", value: "\(size.x.formatted()) × \(size.y.formatted()) mm")
                } header: {
                    Text("Position from panel center in millimetres")
                } footer: {
                    if draft.kind.isAudio {
                        Text(draft.kind == .speaker
                             ? "A 20 mm speaker fits behind seven horizontal slots."
                             : "A 10 mm microphone fits behind three vertical slots.")
                    }
                    Text("Leave 8 mm at the edges and 1 mm between controls.")
                }
                if !creating {
                    Button("Remove Control…", role: .destructive) { confirmingRemoval = true }
                        .confirmationDialog("Remove \(item.id) from the panel?", isPresented: $confirmingRemoval,
                                            titleVisibility: .visible) {
                            Button("Remove", role: .destructive) {
                                design.disconnect(item.id)
                                design.features.removeAll { $0.id == item.id }
                                select(nil)
                                dismiss()
                            }
                        }
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(creating ? "Add Control" : "Edit Control")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(creating ? "Add" : "Done", action: save)
                        .disabled(draft.id.isEmpty || draft == item)
                        .accessibilityIdentifier("saveControl")
                }
            }
        }
        .frame(width: 420, height: 480)
        .alert("Cannot place control", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func save() {
        var candidate = design
        if creating {
            candidate.features.append(draft)
        } else if let index = candidate.features.firstIndex(where: { $0.id == item.id }) {
            if draft.kind != item.kind { candidate.disconnect(item.id) }
            candidate.features[index] = draft
        }
        do {
            try candidate.validate()
            design = candidate
            select(draft.partID)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private extension ProductFeature {
    var partID: String { (kind == .key ? "cap_" : "module_") + id }
    func matches(_ selection: String?) -> Bool {
        selection == partID || (kind == .key && selection == "switch_" + id)
    }
}

extension ProductFeature.Kind {
    var name: String { self == .led ? "LED" : rawValue.capitalized }
    var symbol: String {
        switch self {
        case .key: "keyboard"
        case .display: "display"
        case .microphone: "mic"
        case .speaker: "speaker.wave.2"
        case .led: "lightbulb"
        }
    }
}

private extension Binding where Value == UInt32 {
    var rgb: Binding<Color> {
        Binding<Color>(get: { Color(rgb: wrappedValue) }, set: { color in
            guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return }
            func channel(_ value: CGFloat) -> UInt32 { UInt32((Swift.min(1, Swift.max(0, value)) * 255).rounded()) }
            wrappedValue = channel(converted.redComponent) << 16 | channel(converted.greenComponent) << 8
                | channel(converted.blueComponent)
        })
    }
}

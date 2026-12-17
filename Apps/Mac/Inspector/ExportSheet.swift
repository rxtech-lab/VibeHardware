import SwiftUI
import UniformTypeIdentifiers
import VibeHardwareCore
import VibeHardwareExport
import VibeHardwareRenderer

struct ExportSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var layers = true
    @State private var printParts = true
    @State private var profile = PrintProfile()
    @State private var singlePart: Bool
    @State private var partID: String
    @State private var working = false
    @State private var error: String?

    init(studio: Studio) {
        self.studio = studio
        let selected = studio.selectedProductPart.flatMap { $0.printable ? $0.id : nil }
        _singlePart = State(initialValue: selected != nil)
        _partID = State(initialValue: selected ?? "tray")
    }

    private var exportingPart: Bool { studio.isProduct && singlePart }

    var body: some View {
        NavigationStack {
            Form {
                if let product = studio.project.product {
                    productOptions(product)
                } else {
                    circuitOptions
                }
            }
            .formStyle(.grouped).frame(maxWidth: .infinity, maxHeight: .infinity)
            .disabled(working)
            .onChange(of: studio.project.product) { _, product in
                if product?.parts.contains(where: { $0.printable && $0.id == partID }) != true {
                    singlePart = false
                    partID = "tray"
                }
            }
            .navigationTitle(studio.project.product.map { "Export \($0.title)" } ?? "Export Project")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(working) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(exportingPart ? "Save STL…" : "Choose Folder…", action: export)
                        .disabled(working)
                        .accessibilityIdentifier("confirmExport")
                }
            }
            .overlay {
                if working {
                    ProgressView(exportingPart ? "Writing STL…" : "Writing build package…")
                        .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .frame(width: 520, height: 570)
        .interactiveDismissDisabled(working)
        .alert("Export failed", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private func productOptions(_ product: ProductDesign) -> some View {
        let parts = product.parts
        let prints = parts.filter(\.printable)
        Picker("Export", selection: $singlePart) {
            Text("Build Package").tag(false)
            Text("Single Part").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden()
        .accessibilityIdentifier("exportScope")
        if singlePart {
            Section("Printable part") {
                Picker("Part", selection: $partID) {
                    ForEach(prints) { part in
                        Text("\(part.name) · \(part.id).stl").tag(part.id)
                    }
                }
                .accessibilityIdentifier("exportPart")
                if let part = prints.first(where: { $0.id == partID }) {
                    HardwareViewport(project: studio.project, state: studio.state, selection: .constant(nil),
                                     separation: 0, showLid: true, operate: false,
                                     visiblePartIDs: [part.id]) { _ in }
                        .frame(height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    LabeledContent("Width × depth × height", value: measurements(part.size))
                    LabeledContent("Print orientation", value: part.printInverted ? "Face down" : "Base down")
                    Text("STL contains the shape in millimetres. Apply colors and legends separately.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Section("Assembly") {
                LabeledContent("Assembled size", value: measurements(product.size))
                Label("Complete model · USDZ", systemImage: "cube")
                Toggle("Separate USDZ files for printed and purchased parts", isOn: $layers)
                Label("Shopping list · \(parts.count - prints.count) purchased parts · CSV", systemImage: "list.bullet.rectangle")
                Label("Assembly guide · TXT and project · JSON", systemImage: "doc.text")
            }
            Section("3D printing") {
                Toggle("Include a 3MF plate and \(prints.count) individual STL files", isOn: $printParts)
                if printParts {
                    LabeledContent("Wall thickness", value: "\(product.wall.formatted()) mm")
                    LabeledContent("Clearance", value: "\(product.clearance.formatted()) mm")
                    Text("Check the layout against your printer bed before slicing. Apply colors and legends separately.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var circuitOptions: some View {
        Section("Build package") {
            Label("Complete model · USDZ", systemImage: "cube")
            Toggle("Separate USDZ files by assembly layer", isOn: $layers)
            Label("Shopping list and wire lengths · CSV", systemImage: "list.bullet.rectangle")
            Label("Project · JSON and applied program · main.vh", systemImage: "doc.text")
        }
        if studio.draft != studio.project.program {
            Text("The editor has unapplied changes. Export uses the running program.")
        }
        Section("3D printing · millimetres") {
            Toggle("Include 3MF and individual STL files", isOn: $printParts)
            if printParts {
                TextField("Enclosure clearance", value: $profile.clearance, format: .number)
                TextField("Wall thickness", value: $profile.wallThickness, format: .number)
                TextField("Cable opening width (0 to omit)", value: $profile.cableOpening, format: .number)
                TextField("Wire diameter", value: $profile.wireDiameter, format: .number)
                Toggle("Flatten wire undersides", isOn: $profile.flattenWires)
                Text("Printed electronics and wires are visual replicas. Use real parts for a working device.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func export() {
        let project = studio.project
        let separate = layers
        let printProfile = printParts ? profile : nil
        let selectedID = exportingPart ? partID : nil
        let chooser: NSSavePanel
        if let selectedID {
            chooser = NSSavePanel()
            if let stl = UTType(filenameExtension: "stl") { chooser.allowedContentTypes = [stl] }
            chooser.nameFieldStringValue = selectedID + ".stl"
        } else {
            let folder = NSOpenPanel()
            folder.canChooseDirectories = true
            folder.canChooseFiles = false
            chooser = folder
        }
        chooser.canCreateDirectories = true
        chooser.prompt = "Export"
        guard chooser.runModal() == .OK, let destination = chooser.url else { return }
        working = true
        Task {
            defer { working = false }
            do {
                let output = try await Task.detached(priority: .userInitiated) {
                    if let selectedID {
                        try Printable.exportSTL(project, partID: selectedID, to: destination)
                        return destination
                    }
                    return try BuildPackage.write(project, in: destination, layers: separate, profile: printProfile)
                }.value
                dismiss()
                studio.flash("Exported \(output.lastPathComponent)")
                NSWorkspace.shared.activateFileViewerSelecting([output])
            } catch { self.error = error.localizedDescription }
        }
    }
}

import SwiftUI
import VibeHardwareCore
import VibeHardwareRenderer
import VibeHardwareSimulator

/// Exercise a private copy of the circuit. Nothing reaches the document or a
/// paired phone until the entire wiring change is applied.
struct WiringSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var original: HardwareProject
    @State private var project: HardwareProject
    @State private var simulator = PicoSimulator()
    @State private var sequence: UInt64 = 0
    @State private var selection: String?
    @State private var editing: ConnectionDraft?
    @State private var addingDisplay = false
    @State private var removingDisplay = false
    @State private var issue: String?

    init(studio: Studio) {
        self.studio = studio
        _original = State(initialValue: studio.project)
        _project = State(initialValue: studio.project)
        _selection = State(initialValue: studio.selection)
    }

    private var stale: Bool { studio.project != original }
    private var hasDisplay: Bool { project.component("display") != nil }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                HardwareViewport(project: project, state: simulator.state, selection: $selection,
                                 separation: 0, showLid: false, onControl: press)
                    .overlay(alignment: .bottom) { feedback.padding() }
                Divider()
                VStack(spacing: 0) {
                    if let panel = project.product {
                        panelConnections(panel)
                    } else {
                        jumpers
                    }
                }
                .frame(width: 338)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Edit Wiring")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        guard !stale else { return }
                        studio.replace(with: project)
                        if studio.project == project { dismiss() }
                    }
                    .disabled(stale || studio.chat.busy || project == original)
                    .accessibilityIdentifier("applyWiring")
                }
            }
        }
        .frame(width: 900, height: 590)
        .onAppear { resetPreview(project) }
        .sheet(item: $editing) { draft in
            ConnectionEditor(project: project, draft: draft) { next in
                resetPreview(next)
                selection = next.wires.first { $0.id == draft.id }?.id
            }
        }
        .alert("Cannot update wiring", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("OK") {}
        } message: { Text(issue ?? "") }
    }

    private var feedback: some View {
        HStack(spacing: 12) {
            if stale {
                Text("The design changed. Reopen wiring to continue.")
            } else if let error = simulator.diagnostic {
                Text(error.description)
                Button("Reset") { simulator.reset() }
            } else if let panel = project.product {
                if let key = panel.features.first(where: { $0.kind == .key }) {
                    let pressed = !simulator.state.pressed.isEmpty
                    let active = panel.features.first { $0.kind == .display && simulator.state.isLit("module_" + $0.id) }
                    if let active, let text = simulator.state.text(for: "module_" + active.id) {
                        Label(text, systemImage: "display").monospaced()
                    } else {
                        Text(pressed ? "Key pressed" : "Hold a key to test")
                    }
                    if !pressed {
                        Image(systemName: key.kind.symbol).foregroundStyle(.secondary)
                    }
                } else { Text("No keys on this panel") }
            } else {
                let held = simulator.state.pressed.contains("button")
                Button(held ? "Release" : "Hold Button") { press("button", !held) }
                    .accessibilityIdentifier("testWiring")
                Label(simulator.state.ledOn ? "LED on" : "LED off", systemImage: simulator.state.ledOn ? "lightbulb.fill" : "lightbulb")
                if hasDisplay { Label(simulator.state.displayText, systemImage: "display").monospaced() }
            }
        }
        .font(.callout.weight(.medium))
        .padding(.vertical, 8).padding(.horizontal, 14)
        .background(.regularMaterial, in: Capsule())
    }

    @ViewBuilder private var jumpers: some View {
        List {
            Section("Jumpers") {
                ForEach(project.wires) { wire in
                    let route = "\(wire.start.title) → \(wire.end.title)"
                    let title = wire.name == route ? "\(project.component(wire.end.componentID)?.name ?? wire.end.componentID) · \(wire.end.name)" : wire.name
                    connectionRow(title, route, color: wire.color) {
                        selection = wire.id
                        editing = ConnectionDraft(wire: wire)
                    }
                    .listRowBackground(selection == wire.id ? Color.accentColor.opacity(0.15) : Color.clear)
                }
            }
            Section("Digital display") {
                if hasDisplay {
                    Button("Remove Display…", role: .destructive) { removingDisplay = true }
                        .confirmationDialog("Remove the display, its model and connected jumpers?",
                                            isPresented: $removingDisplay, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) {
                                var next = project
                                next.removeDisplay()
                                resetPreview(next)
                                selection = nil
                            }
                        }
                } else {
                    Button("Add Display…", systemImage: "display") { addingDisplay = true }
                        .accessibilityIdentifier("addDisplay")
                        .confirmationDialog("How should the display receive its signal?",
                                            isPresented: $addingDisplay, titleVisibility: .visible) {
                            Button("Push Button") { addDisplay(from: Pin("button", "IN"), ground: Pin("button", "GND")) }
                            Button("Pico GP15") { addDisplay(from: Pin("pico", "GP15"), ground: Pin("pico", "GND23")) }
                            Button("Leave Disconnected") { addDisplay() }
                        }
                }
            }
        }
        Divider()
        Button("Add Jumper…", systemImage: "plus") {
            editing = ConnectionDraft(wire: nil)
        }.padding().disabled(project.wires.count >= 64).accessibilityIdentifier("addJumper")
    }

    @ViewBuilder private func panelConnections(_ panel: ProductDesign) -> some View {
        let links = panel.connections ?? []
        let keys = panel.features.filter { $0.kind == .key }
        let outputs = panel.features.filter { $0.kind == .led || $0.kind == .display }
        if let key = keys.first, let output = outputs.first {
            List {
                Section("Key connections") {
                    ForEach(links.indices, id: \.self) { index in
                        let link = links[index]
                        let target = outputs.first { $0.id == link.output }
                        connectionRow("\(link.key) → \(link.output)", target?.kind == .display ? "Show “\(link.text)”" : "Light LED",
                                      color: target?.color ?? 0) {
                            editing = ConnectionDraft(link: link, index: index)
                        }
                    }
                }
            }
            .overlay {
                if links.isEmpty {
                    ContentUnavailableView("No Connections", systemImage: "cable.connector.horizontal",
                                           description: Text("Connect a key to a display or LED."))
                }
            }
            Divider()
            Button("Add Connection…", systemImage: "plus") {
                editing = ConnectionDraft(link: .init(key: key.id, output: output.id), index: nil)
            }
            .padding().disabled(links.count >= min(ProductDesign.connectionLimit, keys.count * outputs.count))
            .accessibilityIdentifier("addConnection")
        } else {
            ContentUnavailableView("Add Panel Controls", systemImage: "keyboard",
                                   description: Text("Use Edit Design to add a key and a display or LED."))
        }
    }

    private func connectionRow(_ title: String, _ detail: String, color: UInt32, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle().fill(Color(rgb: color)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.callout.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle()).padding(.vertical, 4)
        }.buttonStyle(.plain)
    }

    private func press(_ id: String, _ down: Bool) {
        sequence += 1
        simulator.handle(ControlEvent(deviceID: "preview", controlID: id, pressed: down,
                                      projectRevision: simulator.projectRevision, inputSequence: sequence))
    }

    private func resetPreview(_ next: HardwareProject) {
        do {
            try simulator.apply(next)
            project = next
        } catch { issue = error.localizedDescription }
    }

    private func addDisplay(from source: Pin? = nil, ground: Pin? = nil) {
        var next = project
        do {
            try next.addDisplay()
            if let source, let ground {
                try next.connect(id: ConnectionDraft.newID(), from: source, to: Pin("display", "IN"))
                try next.connect(id: ConnectionDraft.newID(), from: ground, to: Pin("display", "GND"))
            }
            resetPreview(next)
            selection = "display"
        } catch { issue = error.localizedDescription }
    }
}

private extension Pin {
    var title: String { "\(componentID).\(name)" }
}

private struct ConnectionDraft: Identifiable, Equatable {
    let id: String
    let index: Int?
    let creating: Bool
    var start: Pin
    var end: Pin
    var text = "ON"

    static func newID() -> String { "wire_" + UUID().uuidString.prefix(8) }

    init(wire: Wire?) {
        id = wire?.id ?? Self.newID()
        creating = wire == nil
        index = nil
        start = wire?.start ?? Pin("pico", "GP15")
        end = wire?.end ?? Pin("led", "A")
    }

    init(link: PanelConnection, index: Int?) {
        id = Self.newID()
        creating = index == nil
        self.index = index
        start = Pin(link.key, "")
        end = Pin(link.output, "")
        text = link.text
    }
}

private struct ConnectionEditor: View {
    let project: HardwareProject
    let initial: ConnectionDraft
    let save: (HardwareProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ConnectionDraft
    @State private var removing = false
    @State private var issue: String?

    init(project: HardwareProject, draft: ConnectionDraft, save: @escaping (HardwareProject) -> Void) {
        self.project = project
        self.initial = draft
        self.save = save
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let panel = project.product {
                    featurePicker("Key", selection: $draft.start, options: panel.features.filter { $0.kind == .key })
                    featurePicker("Output", selection: $draft.end, options: panel.features.filter { $0.kind == .display || $0.kind == .led })
                    if panel.features.contains(where: { $0.id == draft.end.componentID && $0.kind == .display }) {
                        TextField("While held", text: $draft.text, prompt: Text("1–16 characters"))
                    }
                } else {
                    pinPicker("From", selection: $draft.start)
                    pinPicker("To", selection: $draft.end)
                }
                if !initial.creating {
                    Button("Disconnect…", role: .destructive) { removing = true }
                        .confirmationDialog("Remove this connection?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Disconnect", role: .destructive) { commit(remove: true) }
                        }
                }
            }
            .formStyle(.grouped).frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(initial.creating ? "Add Connection" : "Edit Connection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(initial.creating ? "Add" : "Done") { commit() }
                        .disabled(!initial.creating && draft == initial)
                }
            }
        }
        .frame(width: 410, height: 310)
        .alert("Cannot connect", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("OK") {}
        } message: { Text(issue ?? "") }
    }

    private func featurePicker(_ label: String, selection: Binding<Pin>, options: [ProductFeature]) -> some View {
        Picker(label, selection: selection) {
            ForEach(options) { item in
                Text("\(item.label.isEmpty ? item.kind.name : item.label) · \(item.id)").tag(Pin(item.id, ""))
            }
        }
    }

    private func pinPicker(_ label: String, selection: Binding<Pin>) -> some View {
        Picker(label, selection: selection) {
            ForEach(project.components.filter { !$0.pins.isEmpty }) { part in
                Section(part.name) {
                    ForEach(part.pins.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { name in
                        let pin = Pin(part.id, name)
                        Text(pin.title).tag(pin)
                    }
                }
            }
        }
    }

    private func commit(remove: Bool = false) {
        var next = project
        do {
            if var panel = next.product {
                var links = panel.connections ?? []
                if let index = draft.index { links.remove(at: index) }
                if !remove {
                    let output = draft.end.componentID
                    let screen = panel.features.contains { $0.id == output && $0.kind == .display }
                    links.insert(.init(key: draft.start.componentID, output: output, text: screen ? draft.text : "ON"),
                                 at: draft.index ?? links.count)
                }
                panel.connections = links.isEmpty ? nil : links
                next.product = panel
            } else if remove {
                next.wires.removeAll { $0.id == draft.id }
            } else {
                try next.connect(id: draft.id, from: draft.start, to: draft.end)
            }
            try next.validate()
            save(next)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

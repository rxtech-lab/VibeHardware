import SwiftUI
import VibeHardwareCore

struct PartInspector: View {
    @ObservedObject var studio: Studio

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let part = studio.selectedPart {
                    Label(part.name, systemImage: part.icon).font(.headline)
                    ModelAction(studio: studio, id: part.id)
                    GroupBox("Dimensions") {
                        VStack(spacing: 9) {
                            measure("Width", part.size.x)
                            measure("Depth", part.size.z)
                            measure("Height", part.size.y)
                        }.padding(5)
                    }
                    GroupBox("Position") {
                        VStack(spacing: 9) {
                            measure("X", part.position.x)
                            measure("Y", part.position.y)
                            measure("Z", part.position.z)
                            Button("Move Component…") { studio.sheet = .move }.frame(maxWidth: .infinity)
                        }.padding(5)
                    }
                    let wires = studio.project.wires.filter { $0.start.componentID == part.id || $0.end.componentID == part.id }
                    if !wires.isEmpty {
                        Text("Connections").fontWeight(.semibold)
                        ForEach(wires) { wire in
                            let pin = wire.start.componentID == part.id ? wire.start : wire.end
                            Button {
                                studio.selection = wire.id
                            } label: {
                                HStack {
                                    Circle().fill(Color(rgb: wire.color)).frame(width: 8)
                                    Text(wire.name)
                                    Spacer()
                                    Text(pin.name).font(.callout.monospaced()).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                    Divider()
                    LabeledContent("Unit price", value: part.priceCents.map(price) ?? "Unpriced")
                    Text(part.instruction).foregroundStyle(.secondary)
                } else if let wire = studio.selectedWire {
                    Label(wire.name, systemImage: "cable.connector.horizontal").font(.headline)
                    measure("Length", wire.length(in: studio.project))
                    LabeledContent("Gauge", value: "\(wire.gauge) AWG")
                    Divider()
                    ForEach([wire.start, wire.end], id: \.self) { pin in
                        Button { studio.selection = pin.componentID } label: {
                            LabeledContent(studio.project.component(pin.componentID)?.name ?? "Disconnected",
                                           value: pin.name)
                        }.buttonStyle(.link)
                    }
                    Button("Edit Wiring…") { studio.sheet = .wiring }
                    Text(wire.assembly.instruction).foregroundStyle(.secondary)
                } else {
                    ContentUnavailableView("No Selection", systemImage: "cursorarrow.rays", description: Text("Select a part or wire in the circuit."))
                }
            }.padding(16)
        }.frame(maxHeight: .infinity)
    }

    private func measure(_ label: String, _ value: Float) -> some View {
        LabeledContent(label, value: String(format: "%.2f mm", value)).monospacedDigit()
    }
}

func price(_ cents: Int) -> String { String(format: "$%.2f", Double(cents) / 100) }

struct PlacementSheet: View {
    @ObservedObject var studio: Studio
    let part: Component
    @State private var position: Point3
    @State private var angle: Float
    @Environment(\.dismiss) private var dismiss

    init(studio: Studio, part: Component) {
        self.studio = studio
        self.part = part
        _position = State(initialValue: part.position)
        _angle = State(initialValue: part.rotation * 180 / .pi)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Position in millimetres") {
                    TextField("X", value: $position.x, format: .number)
                    TextField("Y", value: $position.y, format: .number)
                    TextField("Z", value: $position.z, format: .number)
                }
                Section("Rotation") {
                    LabeledContent("Around Y", value: "\(Int(angle))°")
                    Slider(value: $angle, in: -180...180, step: 1)
                }
            }
            .formStyle(.grouped).frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Move \(part.name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        var next = studio.project
                        guard let i = next.components.firstIndex(where: { $0.id == part.id }) else { return }
                        next.components[i].position = position
                        next.components[i].rotation = angle * .pi / 180
                        studio.replace(with: next)
                    }.disabled(abs(position.x) > 500 || abs(position.y) > 500 || abs(position.z) > 500)
                }
            }
        }.frame(width: 445, height: 360)
    }
}

import SwiftUI
import VibeHardwareCore

extension HardwareProject {
    func partName(_ id: String) -> String? {
        if let product { return product.parts.first { $0.id == id }?.name }
        return component(id)?.name ?? wires.first { $0.id == id }?.name
    }
}

struct SpatialPartDetails: View {
    @Environment(\.dismiss) private var dismiss
    let project: HardwareProject
    let id: String
    let isolate: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if let part = project.product?.parts.first(where: { $0.id == id }) {
                    dimensions(part.size)
                    LabeledContent("Source", value: part.printable ? "3D print" : "Purchase")
                    Section("Assembly") { Text(part.instruction) }
                } else if let part = project.component(id) {
                    dimensions(part.size)
                    LabeledContent("Layer", value: part.assembly.layer)
                    Section("Step \(part.assembly.step)") { Text(part.instruction) }
                    ForEach(project.wires.filter { $0.start.componentID == id || $0.end.componentID == id }) {
                        endpoints($0)
                    }
                } else if let wire = project.wires.first(where: { $0.id == id }) {
                    endpoints(wire)
                    LabeledContent("Gauge", value: "\(wire.gauge) AWG")
                    LabeledContent("Length", value: String(format: "%.1f mm", wire.length(in: project)))
                    Section("Step \(wire.assembly.step)") { Text(wire.assembly.instruction) }
                }
            }
            .navigationTitle(project.partName(id) ?? "Part")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("View Alone", action: isolate) }
            }
        }
        .frame(width: 580, height: 460)
    }

    private func dimensions(_ size: Point3) -> some View {
        LabeledContent("Size", value: String(format: "%.1f × %.1f × %.1f mm", size.x, size.z, size.y))
    }

    private func endpoints(_ wire: Wire) -> some View {
        Text("\(wire.start.componentID) \(wire.start.name) → \(wire.end.componentID) \(wire.end.name)")
    }
}

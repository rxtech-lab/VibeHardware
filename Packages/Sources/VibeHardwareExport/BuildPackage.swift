import Foundation
import VibeHardwareCore

public enum BuildPackage {
    public static func write(_ project: HardwareProject, in folder: URL, layers: Bool,
                             profile: PrintProfile? = nil) throws -> URL {
        try project.validate()
        let manager = FileManager.default
        let stage = folder.appending(path: ".vh-\(UUID().uuidString)")
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { if manager.fileExists(atPath: stage.path) { try? manager.removeItem(at: stage) } }
        if let profile {
            try Printable.export(project, profile: profile, to: stage)
        }
        let model = project.product == nil ? "PicoDevice.usdz" : "Product.usdz"
        try USDZ.write(project, to: stage.appending(path: model))
        if layers {
            for layer in USDZ.layers(in: project).sorted() {
                try USDZ.write(project, to: stage.appending(path: "\(layer).usdz"), layer: layer)
            }
        }
        if let models = project.models, !models.isEmpty {
            let folder = stage.appending(path: "models")
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            for (id, model) in models {
                try model.data.write(to: folder.appending(path: "\(id).usdz"), options: .withoutOverwriting)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(project).write(to: stage.appending(path: "project.json"))
        try Data(ShoppingList(project).csv.utf8).write(to: stage.appending(path: "ShoppingList.csv"))
        if let product = project.product {
            let guide = assemblyGuide(product, models: project.models ?? [:], includesPrints: profile != nil)
            try Data(guide.utf8).write(to: stage.appending(path: "Assembly.txt"))
        } else {
            try Data(project.program.utf8).write(to: stage.appending(path: "main.vh"))
            let lines = project.wires.map { wire in
                let length = String(format: "%.2f", wire.length(in: project))
                return "\(wire.id),\(wire.start.componentID).\(wire.start.name),\(wire.end.componentID).\(wire.end.name),\(length),\(wire.gauge)"
            }
            let csv = (["Wire,Start,End,Length (mm),AWG"] + lines).joined(separator: "\r\n")
            try Data(csv.utf8).write(to: stage.appending(path: "Wiring.csv"))
        }
        let name = project.product == nil ? "Pico Build" : "Product Build"
        var destination = folder.appending(path: name)
        var index = 1
        while manager.fileExists(atPath: destination.path) {
            index += 1
            destination = folder.appending(path: "\(name) \(index)")
        }
        try manager.moveItem(at: stage, to: destination)
        return destination
    }

    private static func assemblyGuide(_ product: ProductDesign, models: [String: USDZModel], includesPrints: Bool) -> String {
        func dimensions(_ size: Point3) -> String {
            String(format: "%.2f × %.2f × %.2f mm", size.x, size.z, size.y)
        }
        let prints = includesPrints
            ? "Print one of each STL or use Print.3mf. Check the layout against your printer bed before slicing."
            : "Export again with 3D printing enabled to generate the STL and 3MF files."
        var guide = """
        \(product.title) — assembly guide

        Assembled size (width × depth × height)  \(dimensions(product.size))
        Wall thickness  \(product.wall) mm
        Design clearance  \(product.clearance) mm

        \(prints)
        Use ShoppingList.csv for the purchased parts and Product.usdz for placement.
        Check actual component sizes and test the fit before final assembly.
        The project.json snapshot also includes the separate circuit simulator.
        Plan wiring and firmware for this device before final assembly.

        """
        for (index, part) in product.parts.enumerated() {
            let source: String
            if part.printable {
                let face = part.printInverted ? "top" : "bottom"
                let color = part.surfaces.first.map { String(format: " · #%06X", $0.color) } ?? ""
                source = "Print with \(face) face on bed" + color + (includesPrints ? " · \(part.id).stl" : "")
            } else {
                source = "Purchase"
            }
            guide += "\n\(index + 1). \(part.name) [\(part.id)]\n"
            guide += "   \(source) · \(dimensions(part.size))\n"
            guide += "   \(part.instruction)\n"
            if models[part.id] != nil {
                guide += "   Custom appearance in models/\(part.id).usdz.\n"
                if part.printable { guide += "   STL and 3MF use the original printable geometry.\n" }
            }
            if let legend = part.legend {
                guide += "   Legend “\(legend)” · " + String(format: "#%06X", part.legendColor) + "\n"
            }
        }
        if let connections = product.connections, !connections.isEmpty {
            guide += "\nSimulated connections\n"
            for link in connections {
                let display = product.features.contains { $0.id == link.output && $0.kind == .display }
                guide += "   \(link.key) → \(link.output)" + (display ? " · “\(link.text)”" : "") + "\n"
            }
        }
        return guide
    }
}

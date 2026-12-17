import Foundation
import VibeHardwareCore

public struct ShoppingList: Sendable {
    public struct Item: Identifiable, Sendable {
        public let id: String
        public let name: String
        public let quantity: Int
        public let cents: Int?
        public var subtotal: Int? { cents.map { $0 * quantity } }
    }
    public let items: [Item]
    public var knownCents: Int { items.compactMap(\.subtotal).reduce(0, +) }
    public var isComplete: Bool { items.allSatisfy { $0.cents != nil } }

    public init(_ project: HardwareProject) {
        if let product = project.product {
            items = product.parts.filter { !$0.printable }.map {
                Item(id: $0.id, name: $0.name, quantity: 1, cents: nil)
            }
            return
        }
        items = project.components.map { Item(id: $0.id, name: $0.name, quantity: 1, cents: $0.priceCents) } +
            [Item(id: "wires", name: "Jumper wires", quantity: project.wires.count, cents: 10)]
    }

    public var csv: String {
        let rows = items.map { item in
            let name = item.name.replacingOccurrences(of: "\"", with: "\"\"")
            let escaped = ("=+-@\t\r\n".contains(name.first ?? " ") ? "'" : "") + name
            let unit = item.cents.map { String(format: "%.2f", Double($0)/100) } ?? "Unpriced"
            let total = item.subtotal.map { String(format: "%.2f", Double($0)/100) } ?? "Unpriced"
            let source = item.cents == nil ? "," : "Example,2026-12-17"
            return "\"\(escaped)\",\(item.quantity),\(unit),\(total),USD,\(source)"
        }
        return (["Component,Quantity,Unit price,Subtotal,Currency,Source,Date"] + rows).joined(separator: "\r\n") + "\r\n"
    }
}

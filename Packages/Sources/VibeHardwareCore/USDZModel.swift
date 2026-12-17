import Foundation

/// Visual replacement relative to a part's physical footprint and terminals.
public struct USDZModel: Codable, Equatable, Sendable {
    public static let byteLimit = 32 * 1_048_576
    public let name: String
    public let data: Data
    public var scale: Float = 1
    public var rotationDegrees: Point3 = .zero
    public var offset: Point3 = .zero

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    public func withFile<T>(_ body: (URL) throws -> T) throws -> T {
        try validate()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Model.usdz")
        try data.write(to: url)
        return try body(url)
    }

    public func validate() throws {
        guard (6...128).contains(name.utf8.count), name.lowercased().hasSuffix(".usdz"),
              !name.contains("/"), !name.contains("\\"), !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (0.01...100).contains(scale), rotationDegrees.isBounded(by: 360), offset.isBounded(by: 500) else {
            throw ProjectIssue("Use a USDZ filename, scale of 0.01–100, rotation within 360° and offset within 500 mm.")
        }
        try validateArchive()
    }

    // An embedded model can arrive through a project or a peer without passing
    // through the import preview. Check every stored member before opening it.
    private func validateArchive() throws {
        let start = data.startIndex
        func word(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
        func dword(_ i: Int) -> Int { word(i) | word(i + 2) << 16 }
        guard data.count <= Self.byteLimit, data.count >= 30 + 46 + 22,
              let end = data.suffix(65_557).dropLast(18).range(of: Data([0x50,0x4B,5,6]), options: .backwards)?.lowerBound,
              end + 22 + word(end + 20) == data.endIndex, dword(end + 4) == 0,
              word(end + 8) == word(end + 10), word(end + 10) > 0 else {
            throw ProjectIssue("Choose a valid USDZ package up to 32 MB.")
        }
        let directory = start + dword(end + 16)
        let invalid = ProjectIssue("The USDZ archive contains a missing or invalid file.")
        guard directory + dword(end + 12) == end else { throw invalid }
        var entry = directory
        var paths = Set<String>()
        var foundScene = false
        for _ in 0..<word(end + 10) {
            guard entry + 46 <= end, dword(entry) == 0x02014B50 else { throw invalid }
            let local = start + dword(entry + 42)
            let length = word(entry + 28)
            let next = entry + 46 + length + word(entry + 30) + word(entry + 32)
            let bytes = dword(entry + 24)
            let flags = word(entry + 8)
            guard next <= end, local + 30 <= directory, dword(local) == 0x04034B50,
                  flags & 1 == 0, word(local + 6) == flags,
                  word(entry + 10) == 0, word(local + 8) == 0,
                  dword(entry + 20) == bytes, word(local + 26) == length else { throw invalid }
            let payload = local + 30 + length + word(local + 28)
            let name = data[entry + 46 ..< entry + 46 + length]
            // With a trailing data descriptor (bit 3), local sizes may be absent.
            guard payload + bytes <= directory,
                  flags & 8 != 0 || (dword(local + 18) == bytes && dword(local + 22) == bytes),
                  name == data[local + 30 ..< local + 30 + length],
                  let path = String(data: name, encoding: .utf8), !path.isEmpty,
                  !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"),
                  !path.split(separator: "/").contains(".."), paths.insert(path).inserted else { throw invalid }
            if local == start {
                foundScene = bytes >= 8 && ["usd","usda","usdc"].contains((path as NSString).pathExtension.lowercased()) &&
                    (data[payload...].starts(with: "#usda ".utf8) || data[payload...].starts(with: "PXR-USDC".utf8))
            }
            entry = next
        }
        guard entry == end, foundScene else {
            throw ProjectIssue("The first file in the USDZ package must be a USD scene.")
        }
    }
}

public struct ModelAccessory: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let size: Point3
    public let position: Point3
}

extension Point3 {
    func isBounded(by limit: Float) -> Bool { abs(x) <= limit && abs(y) <= limit && abs(z) <= limit }
}

extension HardwareProject {
    public static func validID(_ id: String) -> Bool {
        (1...48).contains(id.utf8.count) && id.first?.isNumber == false &&
        id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    public var modelTargets: [String] { product?.parts.map(\.id) ?? components.map(\.id) }

    public mutating func assignModel(_ model: USDZModel, to id: String,
                                     size: Point3? = nil, position: Point3? = nil) throws {
        try model.validate()
        guard Self.validID(id) else { throw ProjectIssue("Choose a valid model ID.") }
        if !modelTargets.contains(id) && !id.hasPrefix("asset_") {
            guard id.hasPrefix(product == nil ? "custom_" : "extra_"), let size, let position,
                  size.min() > 0, size.isBounded(by: 500), position.isBounded(by: 500) else {
                throw ProjectIssue("A new part needs an unused custom_ or extra_ ID, size and position in millimetres.")
            }
            let name = String(model.name.dropLast(5))
            if var panel = product {
                panel.accessories = (panel.accessories ?? []) + [ModelAccessory(id: id, name: name, size: size, position: position)]
                product = panel
            } else {
                let definition = PartDefinition(identifier: "vh.usdz.1", size: size, pins: [:], priceCents: nil)
                components.append(Component(id: id, name: name, part: definition, position: position,
                    assembly: AssemblyStep(layer: "Accessories", step: components.count + wires.count + 1,
                        instruction: "Fit the imported part at its design position.", offset: [0,30,0])))
            }
        } else if size != nil || position != nil {
            throw ProjectIssue("Use scale, rotation and offset to adjust an existing model.")
        }
        if models == nil { models = [:] }
        models?[id] = model
    }

    public mutating func removeModel(from id: String) {
        models?[id] = nil
        if models?.isEmpty == true { models = nil }
        if id.hasPrefix("custom_") { components.removeAll { $0.id == id } }
        if id.hasPrefix("extra_") {
            product?.accessories?.removeAll { $0.id == id }
            if product?.accessories?.isEmpty == true { product?.accessories = nil }
        }
    }

    public mutating func setProduct(_ new: ProductDesign?) {
        let retained = Set(new?.parts.map(\.id) ?? [])
        for part in product?.parts ?? [] where !retained.contains(part.id) { models?[part.id] = nil }
        if models?.isEmpty == true { models = nil }
        product = new
    }

    func validateModels() throws {
        let ids = components.map(\.id) + (product?.parts.map(\.id) ?? [])
        guard Set(ids).count == ids.count, (models?.count ?? 0) <= 64 else {
            throw ProjectIssue("Use distinct part IDs and up to 64 models.")
        }
        for extra in product?.accessories ?? [] {
            guard extra.id.hasPrefix("extra_"), models?[extra.id] != nil, extra.size.min() > 0,
                  extra.size.isBounded(by: 500), extra.position.isBounded(by: 500), extra.name.utf8.count <= 128 else {
                throw ProjectIssue("Check the imported accessory and placement.")
            }
        }
        var total = 0
        var filenames = Set<String>()
        for (id, model) in models ?? [:] {
            total += model.data.count
            guard Self.validID(id), filenames.insert(id.lowercased()).inserted,
                  ids.contains(id) || id.hasPrefix("asset_"), total <= USDZModel.byteLimit else {
                throw ProjectIssue("Use distinct model IDs even ignoring case, valid targets and up to 32 MB in total.")
            }
            try model.validate()
        }
    }
}

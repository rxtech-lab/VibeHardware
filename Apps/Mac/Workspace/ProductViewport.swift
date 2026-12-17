import SwiftUI
import VibeHardwareCore
import VibeHardwareRenderer

extension ProductPart {
    var icon: String {
        if let audioKind { return audioKind.symbol }
        return switch id {
        case "panel": "rectangle.grid.3x2"
        case "tray": "shippingbox"
        case _ where id.hasPrefix("cap_"): "keyboard"
        case _ where id.hasPrefix("switch_"): "switch.2"
        case _ where id.hasPrefix("screw_"): "wrench.adjustable"
        default: "cpu"
        }
    }
}

func measurements(_ p: Point3) -> String {
    [p.x,p.z,p.y].map { $0.formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: " × ") + " mm"
}

struct ProductOutline: View {
    let product: ProductDesign
    @ObservedObject var studio: Studio

    var body: some View {
        let parts = product.parts
        List(selection: $studio.selection) {
            ForEach([true,false], id: \.self) { print in
                Section(print ? "Print" : "Purchase") {
                    ForEach(parts.filter { $0.printable == print }) { part in
                        Label(part.name, systemImage: part.icon).tag(part.id)
                            .contextMenu { ModelAction(studio: studio, id: part.id) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct ProductViewport: View {
    @ObservedObject var studio: Studio
    let product: ProductDesign
    @State private var mode = Mode.inspect
    @State private var detailPart: ProductPart?
    private enum Mode { case inspect, play, exploded, solo }
    private var selected: ProductPart? { studio.selectedProductPart }

    var body: some View {
        HardwareViewport(project: studio.project, state: studio.state,
                         selection: mode == .play ? .constant(nil) : $studio.selection,
                         separation: mode == .exploded ? 0.82 : 0, showLid: true, operate: mode == .play,
                         resetCamera: studio.frameID,
                         visiblePartIDs: mode == .solo ? selected.map { [$0.id] } : nil,
                         feed: studio.live.viewportFeed,
                         onShowDetails: { id in detailPart = product.parts.first { $0.id == id } },
                         onControl: studio.setControl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 10) {
                    Image(systemName: selected?.icon ?? "cube")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selected?.name ?? product.title).font(.headline).lineLimit(1)
                        Text(mode == .play ? playHint : measurements(selected?.size ?? product.size))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let selected {
                        Divider().frame(height: 22)
                        Text(selected.printable ? "Print" : "Purchase")
                        Button("Deselect", systemImage: "xmark.circle.fill") { studio.selection = nil }
                            .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                    }
                    ConnectionStatus(host: studio.host, live: studio.live)
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)).padding()
            }
            .overlay(alignment: .bottom) {
                if studio.notice == nil {
                    ViewThatFits(in: .horizontal) {
                        modes.fixedSize()
                        modes.labelStyle(.iconOnly)
                    }
                    .padding(5)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 18)
                }
            }
            .onChange(of: selected?.id) { _, id in
                if id == nil && mode == .solo { mode = .inspect }
                if id != nil && mode == .play { mode = .inspect }
            }
            .sheet(item: $detailPart) { part in
                ProductPartDetails(part: part, project: studio.project, state: studio.state)
            }
            .onChange(of: product) { _, _ in detailPart = nil }
    }

    private var playHint: String {
        product.features.contains { $0.kind == .key }
            ? "Hold a key to test · Right-click for details"
            : "Right-click a part for details"
    }

    private var modes: some View {
        HStack(spacing: 4) {
            option(.inspect, "Inspect", "cube")
            option(.play, "Play", "play.fill")
            option(.exploded, "Exploded", "square.3.layers.3d")
            if selected != nil { option(.solo, "Isolate", "viewfinder") }
        }
    }

    private func option(_ value: Mode, _ name: String, _ symbol: String) -> some View {
        Button {
            if value == .play { studio.selection = nil }
            mode = value
        } label: {
            Label(name, systemImage: symbol)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 13).padding(.vertical, 7)
                .foregroundStyle(mode == value ? Color.white : Color.primary)
                .background(mode == value ? Color.accentColor : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityAddTraits(mode == value ? .isSelected : [])
    }
}

private struct ProductPartDetails: View {
    let part: ProductPart
    let project: HardwareProject
    let state: HardwareState
    @Environment(\.dismiss) private var dismiss

    private var links: [PanelConnection] {
        (project.product?.connections ?? []).filter {
            part.id == "cap_" + $0.key || part.id == "switch_" + $0.key || part.id == "module_" + $0.output
        }
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                HardwareViewport(project: project, state: state, selection: .constant(nil),
                                 separation: 0, showLid: true, operate: false, visiblePartIDs: [part.id])
                Divider()
                Form {
                    Section {
                        LabeledContent("Part ID", value: part.id)
                        LabeledContent("Dimensions", value: measurements(part.size))
                        LabeledContent("Source", value: part.printable ? "Print" : "Purchase")
                        if let model = project.models?[part.id] {
                            LabeledContent("3D model", value: model.name)
                        }
                    }
                    if !links.isEmpty {
                        Section("Connections") {
                            ForEach(links.indices, id: \.self) { index in
                                let link = links[index]
                                LabeledContent("\(link.key) → \(link.output)", value: link.text)
                            }
                        }
                    }
                    Section("Assembly") {
                        Text(part.instruction).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .formStyle(.grouped)
                .textSelection(.enabled)
                .frame(width: 360)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(part.name)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(width: 760, height: 430)
    }
}

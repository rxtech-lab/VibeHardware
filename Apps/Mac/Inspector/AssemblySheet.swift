import SwiftUI
import VibeHardwareCore
import VibeHardwareExport
import VibeHardwareRenderer

struct AssemblySheet: View {
    @ObservedObject var studio: Studio
    @State private var separation: Float = 0.68
    @State private var selectedID: String?
    @State private var showSummary = false
    @State private var cameraReset = 0
    @Environment(\.dismiss) private var dismiss

    init(studio: Studio) {
        self.studio = studio
        _selectedID = State(initialValue: studio.selectedProductPart?.id)
    }

    private struct Step: Identifiable {
        let id: String
        let name: String
        let instruction: String
        var productPart: ProductPart?
    }

    private var steps: [Step] {
        if let product = studio.project.product {
            return product.parts.map {
                Step(id: $0.id, name: $0.name, instruction: $0.instruction, productPart: $0)
            }
        }
        let components = studio.project.components.map { ($0.id, $0.name, $0.assembly) }
        let wires = studio.project.wires.map { ($0.id, $0.name, $0.assembly) }
        return (components + wires).sorted { $0.2.step < $1.2.step }.map {
            Step(id: $0.0, name: $0.1, instruction: $0.2.instruction)
        }
    }

    // Keep the current instruction visible when the user clicks empty space in the viewer.
    private var selection: Binding<String?> {
        Binding(get: {
            let current = steps
            return current.first { $0.id == selectedID }?.id ?? current.first?.id
        }, set: { id in
            guard let id else { return }
            selectedID = id
            showSummary = false
        })
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HardwareViewport(project: studio.project, state: studio.state, selection: selection,
                                     separation: separation, showLid: true, operate: false,
                                     resetCamera: cameraReset) { _ in }
                    HStack(spacing: 12) {
                        Slider(value: $separation, in: 0...1) {
                            Text("Part spacing")
                        } minimumValueLabel: {
                            Text("Together")
                        } maximumValueLabel: {
                            Text("Spread apart")
                        }
                        .labelsHidden()
                        Button("Reset view", systemImage: "viewfinder") { cameraReset += 1 }
                            .labelStyle(.iconOnly).help("Reset view")
                    }
                    .padding()
                }
                Divider()
                VStack(spacing: 0) {
                    Picker("Details", selection: $showSummary) {
                        Text("Steps").tag(false)
                        Text(studio.isProduct ? "Parts" : "Costs").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).padding(16)
                    if showSummary {
                        if let product = studio.project.product {
                            partsList(product.parts)
                        } else {
                            CostSummary(list: ShoppingList(studio.project))
                        }
                    } else {
                        guide(steps)
                    }
                }.frame(width: studio.isProduct ? 350 : 305)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Build Guide")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.frame(width: 940, height: 600)
    }

    @ViewBuilder private func guide(_ steps: [Step]) -> some View {
        let currentID = selection.wrappedValue
        if let index = steps.firstIndex(where: { $0.id == currentID }) {
            let current = steps[index]
            VStack(alignment: .leading, spacing: 8) {
                Text("Step \(index + 1) of \(steps.count)")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                    .accessibilityIdentifier("buildStep")
                Text(current.name).font(.title2.bold())
                if let part = current.productPart {
                    HStack {
                        Text(part.printable ? "Print" : "Purchase").fontWeight(.medium)
                        Spacer()
                        Text(measurements(part.size)).monospacedDigit()
                    }
                    .font(.callout)
                }
                Text(current.instruction)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                HStack {
                    Button("Previous") { selectedID = steps[index - 1].id }
                        .disabled(index == 0)
                    Spacer()
                    if index == steps.count - 1 {
                        Button(studio.isProduct ? "View Parts" : "View Costs") { showSummary = true }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Next Step") { selectedID = steps[index + 1].id }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .controlSize(.large)
            }
            .padding(.horizontal, 20).padding(.bottom, 16)
            Divider()
            ScrollViewReader { proxy in
                List(selection: selection) {
                    ForEach(Array(steps.enumerated()), id: \.element.id) { offset, item in
                        HStack(spacing: 10) {
                            Text("\(offset + 1)").monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 18, alignment: .trailing)
                            Text(item.name)
                        }
                        .tag(item.id)
                    }
                }
                .listStyle(.inset)
                .onChange(of: current.id, initial: true) { _, id in proxy.scrollTo(id) }
            }
        }
    }

    private func partsList(_ parts: [ProductPart]) -> some View {
        List {
            ForEach([true, false], id: \.self) { printable in
                let group = parts.filter { $0.printable == printable }
                Section("\(printable ? "Print" : "Purchase") · \(group.count)") {
                    ForEach(group) { part in
                        Button {
                            selection.wrappedValue = part.id
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(part.name)
                                    Text(printable ? "\(part.id).stl" : measurements(part.size))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 3).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Show assembly step")
                    }
                }
            }
        }
        .listStyle(.inset)
    }
}

private struct CostSummary: View {
    let list: ShoppingList
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(list.items) { item in
                LabeledContent("\(item.quantity) × \(item.name)", value: item.subtotal.map(price) ?? "Unpriced")
            }
            Divider()
            LabeledContent("Priced items", value: price(list.knownCents)).font(.headline)
            Text("Illustrative USD prices · 17 Dec 2026").foregroundStyle(.secondary)
            if !list.isComplete {
                Label("Incomplete estimate. Enclosure costs are unknown.", systemImage: "exclamationmark.triangle")
            }
            Spacer()
        }.monospacedDigit().padding(.horizontal, 16)
    }
}

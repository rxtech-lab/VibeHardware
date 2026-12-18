import SwiftUI
import UniformTypeIdentifiers
import VibeHardwareCore

struct DesignPicker: View {
    let library: DesignLibrary
    let choose: (SavedDesign) -> Void
    let open: (URL) -> Void
    let pair: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var recent: [SavedDesign] = []
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Open Design…", systemImage: "folder") { importing = true }
                    Button("Pair with Mac", systemImage: "viewfinder") {
                        dismiss()
                        pair()
                    }
                }
                if !recent.isEmpty { Section("Recent") { designs(recent) } }
                Section("Samples") { designs([.example, .voicePad, .intercom]) }
            }
            .navigationTitle("Designs")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(width: 580, height: 560)
        .task {
            do { recent = try await library.recent() }
            catch { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [
            UTType(importedAs: "com.rxlab.vibehardware.project", conformingTo: .package)
        ]) { result in
            do { open(try result.get()) }
            catch { message = error.localizedDescription }
        }
        .alert("Designs", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: { Text(message ?? "") }
    }

    private func designs(_ items: [SavedDesign]) -> some View {
        ForEach(items) { design in
            Button {
                dismiss()
                choose(design)
            } label: {
                Label(design.project.displayName, systemImage: design.project.product == nil ? "cpu" : "cube")
            }
        }
    }
}

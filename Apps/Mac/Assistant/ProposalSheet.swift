import SwiftUI
import VibeHardwareAgent
import VibeHardwareCore
import VibeHardwareRenderer

struct ProposalSheet: View {
    @ObservedObject var studio: Studio
    let review: DesignReview
    @State private var selection: String?
    @State private var separation: Float = 0
    @Environment(\.dismiss) private var dismiss

    private var candidate: HardwareProject { review.proposal.project }
    private var physical: Bool { review.physical }
    private var stale: Bool {
        studio.project != review.original || studio.simulator.projectRevision != review.revision ||
        (physical && studio.draft != studio.project.program)
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                if physical {
                    preview
                    Divider()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if stale {
                            Label("The design changed. Ask the agent for a new proposal.",
                                  systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        if physical {
                            Text(candidate.displayName).font(.title2.bold())
                            ForEach(LiveDesignEdit.changes(from: review.original, to: candidate), id: \.self) {
                                Text($0).textSelection(.enabled)
                            }
                        } else {
                            Text("Proposed main.vh").font(.headline)
                            Text(candidate.program).font(.body.monospaced()).textSelection(.enabled)
                            if studio.draft != studio.project.program {
                                Label("Applying replaces the unapplied editor draft.", systemImage: "exclamationmark.triangle")
                            }
                        }
                    }.padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(width: physical ? 300 : 460)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Review Design")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        guard !stale else { return }
                        studio.replace(with: candidate)
                        if studio.project == candidate { dismiss() }
                    }
                    .disabled(stale).accessibilityIdentifier("applyProposal")
                }
            }
        }.frame(width: physical ? 880 : 460, height: physical ? 550 : 325)
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HardwareViewport(project: candidate, state: review.resetState ?? studio.state, selection: $selection,
                             separation: separation, showLid: studio.showLid || candidate.models?["lid"] != review.original.models?["lid"],
                             operate: false) { _ in }
            if candidate.product != nil {
                Slider(value: $separation, in: 0...1) {
                    Text("Part spacing")
                } minimumValueLabel: {
                    Text("Assembled")
                } maximumValueLabel: {
                    Text("Exploded")
                }
                .labelsHidden().padding()
            }
        }
    }
}

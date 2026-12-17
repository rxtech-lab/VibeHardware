import SwiftUI
import VibeHardwareCore
import VibeHardwareRenderer

struct DesignHome: View {
    let recent: [SavedDesign]
    let create: () -> Void
    let pair: () -> Void
    let open: () -> Void
    let viewDesign: (SavedDesign) -> Void
    let welcome: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    action(title: "Create with Voice", subtitle: "Start a new design on your Mac",
                           icon: "waveform", prominent: true, perform: create)
                        .accessibilityIdentifier("create-design")
                    action(title: "Pair with Mac", subtitle: "Explore the design open on your Mac",
                           icon: "macbook.and.iphone", prominent: false, perform: pair)
                        .accessibilityIdentifier("mac-connection")

                    HStack {
                        Text(recent.isEmpty ? "Try a sample" : "Recent designs")
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Open…", systemImage: "folder", action: open)
                            .font(.subheadline.weight(.semibold))
                            .accessibilityLabel("Open design from Files")
                            .accessibilityIdentifier("open-document")
                    }
                    .padding(.top, 18)
                    featured(recent.first ?? .example)
                    if recent.isEmpty {
                        action(title: SavedDesign.intercom.project.displayName, subtitle: "Test a speaker and microphone",
                               icon: "speaker.wave.2", prominent: false) { viewDesign(.intercom) }
                            .accessibilityIdentifier("intercom-design")
                        action(title: SavedDesign.voicePad.project.displayName, subtitle: "Press keys to test the display and LEDs",
                               icon: "keyboard", prominent: false) { viewDesign(.voicePad) }
                            .accessibilityIdentifier("voice-pad-design")
                    }
                    ForEach(recent.dropFirst()) { design in
                        Button { viewDesign(design) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "cube")
                                    .font(.title2).foregroundStyle(.tint)
                                details(design)
                            }
                            .padding()
                            .background(.background, in: .rect(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                    }
                    Text("Designs you open or preview here stay on this iPhone for offline use.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Designs")
            .toolbar {
                Button("Show Welcome", systemImage: "questionmark.circle", action: welcome)
            }
        }
    }

    private func action(title: String, subtitle: String, icon: String, prominent: Bool,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title2.weight(.medium))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(prominent ? .white : Color.accentColor)
                    .background(prominent ? .white.opacity(0.17) : Color.accentColor.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.subheadline)
                        .foregroundStyle(prominent ? .white.opacity(0.94) : Color.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).opacity(0.6)
            }
            .padding(18)
            .foregroundStyle(prominent ? .white : Color.primary)
            .background(prominent ? .accentColor : Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
    }

    private func featured(_ design: SavedDesign) -> some View {
        Button { viewDesign(design) } label: {
            VStack(spacing: 0) {
                HardwareViewport(project: design.project, state: HardwareState(), selection: .constant(nil),
                                 separation: 0, showLid: false, operate: false, onButton: { _ in })
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .frame(height: 218)
                details(design).padding(18)
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(.rect(cornerRadius: 24))
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("featured-design")
    }

    private func details(_ design: SavedDesign) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(design.project.displayName).font(.headline).lineLimit(2)
                if let date = design.date {
                    HStack(spacing: 6) {
                        if design.isDraft { Text("Draft ·") }
                        Text(date, format: .dateTime.month().day().hour().minute())
                    }
                } else {
                    Text("Explore in 3D · No Mac needed")
                }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(.primary, .secondary)
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
        }
        .font(.subheadline)
    }
}

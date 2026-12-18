import SwiftUI

extension Color {
    static let spatialMint = Color(red: 0.43, green: 1, blue: 0.84)
    static let spatialInk = Color(red: 0.025, green: 0.08, blue: 0.12)
}

extension View {
    func spatialAction(expanded: Bool = false) -> some View {
        font(.headline)
            .foregroundStyle(Color.spatialInk)
            .padding(.horizontal, 20)
            .frame(maxWidth: expanded ? .infinity : nil, minHeight: expanded ? 56 : 50)
            .background(Color.spatialMint, in: Capsule())
            .contentShape(Capsule())
    }

    func spatialBar() -> some View {
        padding(9)
            .background(Color.spatialInk.opacity(0.55), in: Capsule())
            .glassBackgroundEffect(in: Capsule())
    }
}

/// Decorative waveform shared by the call sheet and live controls.
private struct VoiceMark: View {
    let compact: Bool

    var body: some View {
        Canvas { context, size in
            let heights: [CGFloat] = compact
                ? [0.18, 0.5, 0.88, 0.42, 0.72, 0.32, 0.14]
                : [0, 0, 0, 0.08, 0.17, 0.32, 0.18, 0.1, 0.22, 0.51, 0.78, 0.46, 0.28, 0.61,
                   1, 0.74, 0.32, 0.16, 0.35, 0.67, 0.55, 0.26, 0.11, 0.23, 0.15, 0.08, 0, 0, 0]
            let step = size.width / CGFloat(heights.count)
            let width = step * 0.58
            var bars = Path()
            for (index, amplitude) in heights.enumerated() {
                let height = max(width, size.height * amplitude)
                let x = step * (CGFloat(index) + 0.5)
                bars.addRoundedRect(in: CGRect(x: x - width / 2, y: (size.height - height) / 2,
                                               width: width, height: height),
                                    cornerSize: CGSize(width: width / 2, height: width / 2))
            }
            context.fill(bars, with: .linearGradient(
                Gradient(colors: [.spatialMint, .cyan, Color(red: 0.63, green: 0.57, blue: 1)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        }
        .frame(width: compact ? 40 : 294, height: compact ? 40 : 92)
        .accessibilityHidden(true)
    }
}

struct SpatialCallSheet: View {
    let project: String
    let designing: Bool
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                Spacer()
            }
            .overlay {
                Label(project, systemImage: "desktopcomputer")
                    .lineLimit(1).font(.headline).foregroundStyle(.secondary)
                    .padding(.horizontal, 60)
            }
            .padding(18)

            ScrollView {
                VStack(spacing: 18) {
                    VoiceMark(compact: false)
                        .shadow(color: .cyan.opacity(0.42), radius: 20)
                        .padding(.vertical, 10)
                    Text("Call Codex")
                        .font(.largeTitle.bold())
                    Text(designing
                         ? "Describe your idea and watch the draft update as you talk."
                         : "Ask about this design or request a change. You’ll review edits before they’re applied.")
                        .font(.body).foregroundStyle(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 50)
            }
            .scrollBounceBehavior(.basedOnSize)

            Button(action: start) {
                Label("Start Call", systemImage: "phone.fill")
                    .spatialAction(expanded: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("live-start")
            .padding(.horizontal, 40)
            Label("Microphone only. No video is shared.", systemImage: "mic.fill")
                .foregroundStyle(.white.opacity(0.82)).font(.footnote)
                .padding(.top, 16).padding(.bottom, 28)
        }
        .frame(width: 520, height: 474)
        .background {
            Color.spatialInk.opacity(0.68)
                .overlay {
                    RadialGradient(colors: [.cyan.opacity(0.19), .clear],
                                   center: UnitPoint(x: 0.44, y: 0.27), startRadius: 0, endRadius: 250)
                }
        }
    }
}

struct SpatialCallBar: View {
    @ObservedObject var call: LiveCall

    var body: some View {
        HStack(spacing: 14) {
            if call.phase == .connecting {
                ProgressView().controlSize(.small)
                Text("Connecting to Codex…").font(.headline)
                Button("Cancel", role: .cancel) { call.end() }
            } else {
                VoiceMark(compact: true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Codex").font(.headline)
                        Text(call.muted ? "Muted" : "Live")
                            .foregroundStyle(call.muted ? Color.orange : .spatialMint)
                            .font(.subheadline.weight(.semibold))
                    }
                    if let notice = call.notice {
                        Text(notice).font(.subheadline).lineLimit(2)
                    } else if !call.caption.isEmpty {
                        Text(verbatim: call.caption)
                            .lineLimit(2).truncationMode(.head)
                    }
                }
                .frame(width: call.caption.isEmpty && call.notice == nil ? 112 : 366, alignment: .leading)
                SpatialCallActions(call: call)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .spatialBar()
    }
}

private struct SpatialCallActions: View {
    @ObservedObject var call: LiveCall

    var body: some View {
        Button(call.muted ? "Unmute" : "Mute",
               systemImage: call.muted ? "mic.slash.fill" : "mic.fill", action: call.toggleMute)
            .labelStyle(.iconOnly)
            .foregroundStyle(call.muted ? Color.orange : .white)
            .accessibilityIdentifier("live-mute")
        Button(role: .destructive) { call.end() } label: {
            Label("End Call", systemImage: "phone.down.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(Color(red: 0.91, green: 0.16, blue: 0.22), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("live-end")
    }
}

struct SpatialCallReview: View {
    @ObservedObject var call: LiveCall
    let review: LiveCall.Review

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VoiceMark(compact: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Review Changes").font(.title2.bold())
                    Text(call.muted ? "Codex · Muted" : "Codex · Live")
                        .font(.subheadline)
                        .foregroundStyle(call.muted ? Color.orange : .spatialMint)
                }
                Spacer()
                SpatialCallActions(call: call)
            }
            .padding(24)
            List {
                Section {
                    LiveChanges(review: review)
                } header: {
                    Text("Proposed by Codex")
                } footer: {
                    Text("Applying these changes updates the open project on your Mac.")
                }
            }
            .scrollContentBackground(.hidden)
            HStack(spacing: 14) {
                Button { call.decide(false, for: review.id) } label: {
                    Text("Decline").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .accessibilityIdentifier("live-decline")
                Button { call.decide(true, for: review.id) } label: {
                    Label("Apply Changes", systemImage: "checkmark")
                        .spatialAction(expanded: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("live-apply")
            }
            .disabled(call.deciding)
            .padding(24)
        }
        .frame(width: 560, height: 480)
        .background(Color.spatialInk.opacity(0.68))
        .overlay {
            if call.deciding {
                ProgressView("Waiting for Mac…")
                    .padding(24)
                    .glassBackgroundEffect()
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: call.deciding)
    }
}

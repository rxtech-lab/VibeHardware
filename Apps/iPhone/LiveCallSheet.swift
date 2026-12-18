#if os(iOS)
import ARKit
#endif
import SwiftUI

#if os(iOS)
struct LiveCallSheet: View {
    let designing: Bool
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "waveform")
                        .font(.system(size: 46, weight: .medium))
                        .foregroundStyle(.tint)
                    Text(designing ? "Describe your design" : "Talk through a design")
                        .font(.title2.bold())
                    Text(designing
                         ? "Codex updates your draft as you talk. Explore the preview here and accept it to open the editor on your Mac."
                         : "Codex uses your voice and the design on your Mac. You’ll review changes here before they’re applied.")
                    Text("AR sharing starts off. When you share, your iPhone sends a snapshot of your design and surroundings to your Mac every few seconds. Codex can request the latest snapshot.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: start) {
                    Label("Start Call", systemImage: "phone.fill")
                        .frame(maxWidth: .infinity, minHeight: 26)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .font(.headline)
                .padding()
                .accessibilityIdentifier("live-start")
            }
            .navigationTitle("Call Codex")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

struct LiveControls: View {
    @ObservedObject var call: LiveCall
    let hasPreview: Bool
    let inAR: Bool
    let placed: Bool
    let openAR: () -> Void

    private var sharing: Bool { call.captureID != nil }
    private var ready: Bool { inAR && placed }
    private var title: String {
        if sharing { return "Codex · Sharing AR" }
        return call.muted ? "Codex · Muted" : "Codex · Live"
    }

    var body: some View {
        if inAR {
            panel
                .tint(.arMint)
                .arGlass(radius: 32)
        } else {
            panel
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
                .overlay(alignment: .top) {
                    if let notice = call.notice {
                        Text(notice)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .padding(12)
                            .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 18))
                            .alignmentGuide(.top) { $0.height + 10 }
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var panel: some View {
        VStack(spacing: inAR ? 10 : 14) {
            if call.phase == .connecting {
                ProgressView("Connecting to Codex…")
                Button("Cancel Call", role: .cancel) { call.end() }
                    .buttonStyle(.bordered)
            } else {
                Label(title, systemImage: sharing ? "video.fill" : (call.muted ? "mic.slash.fill" : "waveform"))
                    .font(.headline)
                    .foregroundStyle(sharing ? Color.orange : (inAR ? .arMint : .primary))
                if inAR {
                    // Keep notices clear of the placement button and target.
                    if let notice = call.notice {
                        Text(notice).font(.subheadline.weight(.medium))
                    } else if !call.caption.isEmpty {
                        Text(call.caption).font(.subheadline).lineLimit(2).truncationMode(.head)
                    }
                } else {
                    Text(call.caption.isEmpty ? (hasPreview ? "Ask about your design or describe a change." : "Describe what you want to build.") : call.caption)
                        .font(.subheadline)
                        .lineLimit(3)
                        .truncationMode(.head)
                }
                HStack {
                    control(call.muted ? "Unmute" : "Mute", icon: call.muted ? "mic.slash.fill" : "mic.fill",
                            color: call.muted ? .orange : controlColor, action: call.toggleMute)
                        .accessibilityIdentifier("live-mute")
                    if hasPreview && ARWorldTrackingConfiguration.isSupported {
                        control(sharing ? "Stop sharing" : (inAR ? "Share AR" : "Open AR"),
                                icon: sharing ? "video.slash.fill" : "arkit",
                                color: sharing ? .orange : controlColor) {
                            if ready || sharing { call.setSharing(!sharing) }
                            else { openAR() }
                        }
                        .disabled(inAR && !ready && !sharing)
                        .accessibilityIdentifier("live-share")
                    }
                    control("End", icon: "phone.down.fill", color: .red) { call.end() }
                        .accessibilityIdentifier("live-end")
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(inAR ? 12 : 16)
        .frame(maxWidth: inAR ? 420 : 440)
    }

    private var controlColor: Color { inAR ? .white.opacity(0.16) : .accentColor }

    private func control(_ label: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title3)
                    .frame(width: inAR ? 46 : 52, height: inAR ? 46 : 52)
                    .foregroundStyle(.white)
                    .background(color, in: Circle())
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(inAR ? Color.white : .primary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

#endif

struct LiveCallFeedback: ViewModifier {
    @ObservedObject var call: LiveCall

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { call.review }, set: { _ in })) { review in
                #if os(visionOS)
                SpatialCallReview(call: call, review: review)
                    .interactiveDismissDisabled()
                #else
                LiveReviewSheet(call: call, review: review)
                    .interactiveDismissDisabled()
                    .presentationDetents([.medium, .large])
                #endif
            }
            .alert("Call ended", isPresented: Binding(
                get: { call.error != nil }, set: { if !$0 { call.clearError() } }
            )) {
                if call.needsMicrophone {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                Button("OK", role: .cancel) {}
            } message: { Text(call.error ?? "") }
            .sensoryFeedback(.selection, trigger: call.muted)
            .sensoryFeedback(.selection, trigger: call.captureID)
            .sensoryFeedback(.impact(weight: .light), trigger: call.phase)
            .sensoryFeedback(.warning, trigger: call.review?.id) { _, value in value != nil }
            .sensoryFeedback(.error, trigger: call.error) { _, value in value != nil }
    }
}

struct LiveChanges: View {
    let review: LiveCall.Review

    var body: some View {
        ForEach(review.changes.indices, id: \.self) { index in
            let change = review.changes[index]
            if change.hasPrefix("Replace main.vh\n") {
                Text("Replace main.vh").font(.headline)
                Text(verbatim: String(change.dropFirst("Replace main.vh\n".count)))
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            } else {
                Text(verbatim: change)
            }
        }
    }
}

#if os(iOS)
private struct LiveReviewSheet: View {
    @ObservedObject var call: LiveCall
    let review: LiveCall.Review

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LiveChanges(review: review)
                } header: {
                    Text("Proposed by Codex")
                } footer: {
                    Text("Applying updates the open project on your Mac and this iPhone.")
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button { call.decide(false, for: review.id) } label: { Text("Decline").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("live-decline")
                    Button { call.decide(true, for: review.id) } label: { Text("Apply").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("live-apply")
                }
                .controlSize(.large)
                .disabled(call.deciding)
                .padding()
            }
            .overlay {
                if call.deciding {
                    ProgressView("Waiting for Mac…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                }
            }
            .navigationTitle("Review Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("End Call", systemImage: "phone.down.fill") { call.end() }
                        .tint(.red)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if call.captureID != nil {
                        Button("Stop sharing", systemImage: "video.slash.fill") { call.setSharing(false) }
                            .tint(.orange)
                    }
                    Button(call.muted ? "Unmute" : "Mute",
                           systemImage: call.muted ? "mic.slash.fill" : "mic.fill", action: call.toggleMute)
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: call.deciding)
    }
}
#endif

import MotionSwiftUI
import SwiftUI

struct WelcomeView: View {
    let start: () -> Void

    var body: some View {
        #if os(macOS)
        VStack(spacing: 24) {
            CircuitPreview()
            introduction
            continueButton.frame(width: 245)
        }
        .padding(.bottom, 28)
        .frame(width: 536)
        .frame(maxHeight: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled()
        #else
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 32) {
                    Spacer(minLength: 0)
                    CircuitPreview()
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    introduction
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                .padding(.horizontal, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            continueButton
                .frame(maxWidth: 460)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        #endif
    }

    private var introduction: some View {
        VStack(spacing: 12) {
            Text("Welcome to VibeHardware")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            #if os(macOS)
            Text("Your first circuit is ready. Click **Test Light** to flash the red LED, then open **Chat** to change how it works.")
                .font(.title3)
            #else
            Text("Hold the button to light up the red LED. Explore the parts and see how they fit together, even without a Mac.")
                .font(.body)
            #endif
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
    }

    private var continueButton: some View {
        Button {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            start()
        } label: {
            Text("Try the Circuit")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .controlSize(.large)
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("welcomeContinue")
    }
}

private struct CircuitPreview: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var player = MotionPlayer(configuration: .init(scale: 1, cacheBytes: 24 << 20, retainsModules: true))
    @State private var wantsPlayback = false
    @State private var missingSource = false

    private var failed: Bool {
        if case .failed = player.status { return true }
        return missingSource || player.renderError != nil
    }

    var body: some View {
        Color(red: 0.04, green: 0.08, blue: 0.15)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if failed {
                    Label("Press the button to light the LED", systemImage: "lightbulb.fill")
                        .foregroundStyle(.white)
                } else if let frame = player.displayedFrame {
                    Image(decorative: frame.image, scale: 1)
                        .resizable()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("A button turns on a red light in a circuit")
                        .accessibilityIdentifier("welcomePlayback")
                        .accessibilityValue("Rendered frame \(frame.frame)")
                } else {
                    ProgressView().tint(.white)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if player.displayedFrame != nil, !failed {
                    Button {
                        wantsPlayback.toggle()
                        syncPlayback()
                    } label: {
                        Image(systemName: wantsPlayback ? "pause.fill" : "play.fill")
                            .font(.body.weight(.semibold))
                            .frame(width: 38, height: 38)
                            .foregroundStyle(.white)
                            .background(.white.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(wantsPlayback ? "Pause preview" : "Play preview")
                    .accessibilityIdentifier("welcomePlaybackToggle")
                    .padding(12)
                    .sensoryFeedback(.selection, trigger: wantsPlayback)
                }
            }
            .task {
                guard let url = Bundle.main.url(forResource: "Welcome", withExtension: "tsx"),
                      let source = try? String(contentsOf: url, encoding: .utf8) else {
                    missingSource = true
                    return
                }
                await player.load(.files(["Welcome.tsx": source], entry: "Welcome.tsx"), compositionID: "Welcome")
                guard !Task.isCancelled else { return }
                wantsPlayback = !reduceMotion
                if reduceMotion { player.seek(to: (player.composition?.durationInFrames ?? 0) / 2) }
                syncPlayback()
            }
            .onChange(of: phase) { _, _ in syncPlayback() }
            .onChange(of: reduceMotion) { _, reduced in
                wantsPlayback = !reduced
                syncPlayback()
            }
            .onDisappear { player.pause() }
    }

    private func syncPlayback() {
        if wantsPlayback && phase == .active { player.play() } else { player.pause() }
    }
}

import SwiftUI
import VibeHardwareCore

struct ProgramPanel: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    Label("main.vh", systemImage: "chevron.left.forwardslash.chevron.right").fontWeight(.medium)
                    if studio.draft != studio.project.program { Circle().fill(.orange).frame(width: 6) }
                    Spacer()
                    Menu("Examples") {
                        Button("Hold to illuminate") { studio.draft = Firmware.hold }
                        Button("Press to toggle") { studio.draft = Firmware.toggle }
                        Divider()
                        Button("Restore Running Code") { studio.draft = studio.project.program }
                    }
                    .fixedSize()
                    Button("Apply") { studio.apply() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("applyCode")
                }
                .padding(.horizontal, 12).frame(height: 42)
                Divider()
                SourceText(source: $studio.draft)
                    .onChange(of: studio.draft) { _, _ in studio.diagnostic = nil }
                if let error = studio.diagnostic {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.red).padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading).background(.red.opacity(0.07))
                        .accessibilityIdentifier("diagnostic")
                }
            }
            .frame(minWidth: 314, maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 0) {
                HStack {
                    Label("Console", systemImage: "terminal").fontWeight(.medium)
                    Spacer()
                    Button { studio.messages.removeAll() } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).help("Clear console")
                }.padding(.horizontal, 12).frame(height: 42)
                Divider()
                ScrollView(.horizontal) {
                    HStack {
                    ForEach(studio.state.pins.keys.sorted(), id: \.self) { pin in
                        let value = studio.state.pins[pin]
                        Text("GP\(pin) \(value.map { $0 ? "HIGH" : "LOW" } ?? "—")")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(value == true ? .green : .secondary)
                            .accessibilityIdentifier("GP\(pin)")
                    }
                    }
                }.fixedSize(horizontal: false, vertical: true).padding(10)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(studio.messages.enumerated()), id: \.offset) { index, line in
                                Text(line).id(index)
                            }
                        }
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.bottom, 10)
                    }
                    .onChange(of: studio.messages) { _, log in proxy.scrollTo(log.count - 1, anchor: .bottom) }
                }
            }.frame(minWidth: 180, idealWidth: 222, maxWidth: 330, maxHeight: .infinity)
        }.background(Color(nsColor: .textBackgroundColor))
    }
}

/// NSTextView preserves a local editing undo stack. Syntax colours are temporary
/// layout attributes, so copying text never changes the source or the clipboard format.
private struct SourceText: NSViewRepresentable {
    @Binding var source: String

    func makeCoordinator() -> Coordinator { Coordinator(source: $source) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        text.isRichText = false
        text.setAccessibilityIdentifier("sourceEditor")
        text.setAccessibilityLabel("Embedded program")
        text.font = .monospacedSystemFont(ofSize: 13.5, weight: .regular)
        text.textContainerInset = NSSize(width: 11, height: 11)
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, text.string != source else { return }
        text.string = source
        context.coordinator.highlight(text)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var source: Binding<String>
        init(source: Binding<String>) { self.source = source }

        func textDidChange(_ notification: Notification) {
            guard let text = notification.object as? NSTextView else { return }
            source.wrappedValue = text.string
            highlight(text)
        }

        func highlight(_ text: NSTextView) {
            guard let layout = text.layoutManager else { return }
            let full = NSRange(location: 0, length: text.string.utf16.count)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            let colors: [(String, NSColor)] = [
                (#"\b(let|true|false)\b"#, .systemPink),
                (#"\b(Input|Output|onPress|onChange)\b"#, .systemPurple),
                (#"\b(write|toggle|value|up|down)\b"#, .systemTeal),
                (#"\b\d+\b"#, .systemBlue),
                (#"//[^\n]*"#, .secondaryLabelColor)
            ]
            for (pattern, color) in colors {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                for match in regex.matches(in: text.string, range: full) {
                    layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: match.range)
                }
            }
        }
    }
}

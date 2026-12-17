import SwiftUI

extension Color {
    static let arMint = Color(red: 0.46, green: 0.96, blue: 0.8)
}

extension View {
    /// A steady contrast against both a bright desk and a dark camera feed.
    func arGlass(radius: CGFloat = 40) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return foregroundStyle(.white)
            .background(Color(red: 0.045, green: 0.065, blue: 0.09).opacity(0.83), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.2), lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}

struct ARTarget: View {
    let tracking: TrackingStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var ready: Bool { tracking == .ready }

    var body: some View {
        if tracking != .placed && tracking != .lost {
            ZStack {
                ForEach(0..<4) { index in
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 28))
                        path.addArc(tangent1End: .zero, tangent2End: CGPoint(x: 28, y: 0), radius: 16)
                        path.addLine(to: CGPoint(x: 28, y: 0))
                    }
                    .stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(Double(index * 90)))
                }
                Circle().stroke(lineWidth: 2).frame(width: 26, height: 26).opacity(ready ? 1 : 0)
                Circle().frame(width: 8, height: 8)
            }
            .frame(width: 120, height: 120)
            .scaleEffect(ready ? 0.8 : 1)
            .foregroundStyle(ready ? Color.arMint : .white)
            .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: ready)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }
}

struct ARPlacementGuide: View {
    let tracking: TrackingStatus
    let compact: Bool
    let place: () -> Void
    let reset: () -> Void

    private var actionOnly: Bool { compact && (tracking == .ready || tracking == .lost) }

    var body: some View {
        if tracking != .placed {
            VStack(spacing: 12) {
                switch tracking {
                case .scanning:
                    guidance("Find a flat surface", "Move slowly over a desk.", icon: "arkit")
                case .aiming:
                    guidance("Aim at the surface", "Or tap a spot on the desk.", icon: "viewfinder")
                case .ready:
                    if !compact {
                        guidance("Surface found", "Use the target or tap the desk.", icon: "checkmark")
                    }
                    action("Place here", icon: "plus.viewfinder", perform: place)
                        .accessibilityIdentifier("ar-place")
                case .lost:
                    if !compact {
                        guidance("Tracking paused", "Return to the original view.", icon: "exclamationmark.triangle")
                    }
                    action(compact ? "Restart tracking" : "Reposition", icon: "viewfinder", perform: reset)
                        .accessibilityIdentifier("ar-reposition")
                case .placed:
                    EmptyView()
                }
            }
            .padding(actionOnly ? 6 : 12)
            .frame(maxWidth: actionOnly ? 244 : 420)
            .arGlass(radius: 32)
        }
    }

    private func guidance(_ title: String, _ hint: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tracking == .lost ? Color.orange : .arMint)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(hint).font(.subheadline).foregroundStyle(.white.opacity(0.85))
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .accessibilityElement(children: .combine)
        .allowsHitTesting(false)
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.arMint, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ARModeBar: View {
    typealias Mode = CircuitWorkspace.Mode
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @Binding var mode: Mode
    let modes: [Mode]
    let title: (Mode) -> String
    let reposition: () -> Void
    private var vertical: Bool { heightClass == .compact }

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            if typeSize.isAccessibilitySize {
                Menu {
                    Picker("Interaction", selection: $mode) {
                        ForEach(modes, id: \.self) { item in Text(title(item)).tag(item) }
                    }
                } label: {
                    label(title(mode), icon: "chevron.up.chevron.down")
                }
                .accessibilityLabel("Interaction")
                .accessibilityValue(title(mode))
            } else {
                ForEach(modes, id: \.self) { item($0) }
            }
            Rectangle().fill(.white.opacity(0.25))
                .frame(width: vertical ? 44 : 1, height: vertical ? 1 : 30)
            Button(action: reposition) { label("Reposition", icon: "viewfinder") }
                .accessibilityIdentifier("ar-reposition")
        }
        .buttonStyle(.plain)
    }

    private func item(_ value: Mode) -> some View {
        let icon = switch value {
        case .operate: modes.contains(.inspect) ? "hand.tap" : "cube"
        case .inspect: "magnifyingglass"
        case .assembly: "square.3.layers.3d"
        }
        return Button { mode = value } label: {
            label(title(value), icon: icon)
                .foregroundStyle(value == mode ? Color.arMint : .white)
                .background(Color.arMint.opacity(value == mode ? 0.14 : 0), in: .rect(cornerRadius: 19))
        }
        .accessibilityAddTraits(mode == value ? .isSelected : [])
    }

    private func label(_ title: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.title3.weight(.medium))
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: vertical ? 48 : 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

#if os(macOS)
import AppKit
import RealityKit
import SwiftUI
import Testing
import VibeHardwareCore
import VibeHardwareSimulator
@testable import VibeHardwareRenderer

@MainActor
struct ProductPreviewTests {
    // Resolve points through the preview camera so tests follow framing and layout changes.
    private func point(on id: String, in view: StudioView) throws -> CGPoint {
        let part = try #require(view.circuit.components[id])
        return try #require(view.project(part.position(relativeTo: nil)))
    }

    @Test func inspectSelectsKeysAndPlayDrivesTheConnectedDisplay() throws {
        var project = HardwareProject.example
        project.product = ProductDesign()
        project.product?.connections = [.init(key: "confirm", output: "screen", text: "ACCEPTED")]
        var simulator = PicoSimulator()
        try simulator.apply(project)
        var selection: String?
        var sequence: UInt64 = 0
        let view = StudioView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.setup()
        func present(playing: Bool) {
            let binding = Binding(get: { selection }, set: { selection = $0 })
            let viewport = HardwareViewport(project: project, state: simulator.state,
                                            selection: playing ? .constant(nil) : binding,
                                            separation: 0, showLid: true, operate: playing, onControl: { id, down in
                sequence += 1
                simulator.handle(ControlEvent(deviceID: "preview", controlID: id, pressed: down,
                                              projectRevision: simulator.projectRevision, inputSequence: sequence))
            })
            view.present(viewport, dark: false)
        }

        present(playing: false)
        let start = try point(on: "cap_confirm", in: view)
        let end = CGPoint(x: start.x + 20, y: start.y)
        view.begin(at: start)
        view.move(to: end)
        view.end(at: end)
        #expect(selection == nil)
        #expect(try point(on: "cap_confirm", in: view) != start)

        let reject = try point(on: "cap_reject", in: view)
        view.begin(at: reject)
        view.end(at: reject)
        #expect(selection == "cap_reject")
        #expect(sequence == 0)

        present(playing: true)
        let confirm = try point(on: "cap_confirm", in: view)
        view.begin(at: confirm)
        #expect(simulator.state.text(for: "module_screen") == "ACCEPTED")
        view.end(at: confirm)
        #expect(simulator.state.pressed.isEmpty)
        #expect(simulator.state.text(for: "module_screen") == nil)
        #expect(selection == "cap_reject")

        view.begin(at: confirm)
        view.move(to: reject)
        #expect(simulator.state.pressed.isEmpty)
        view.end(at: reject)
        #expect(sequence == 4)

        view.begin(at: confirm)
        present(playing: false)
        #expect(simulator.state.pressed.isEmpty)
        view.end(at: confirm)
        #expect(selection == "cap_reject")
        #expect(sequence == 6)
    }

    @Test func playContextMenuShowsOnlyThePartUnderThePointerWithoutOperatingIt() throws {
        // NSMenu dispatches target actions through NSApp, even for an offscreen view.
        _ = NSApplication.shared
        var project = HardwareProject.example
        project.product = ProductDesign()
        var details: [String] = []
        let view = StudioView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.setup()
        let viewport = HardwareViewport(project: project, state: .init(), selection: .constant(nil),
                                        separation: 0, showLid: true, operate: true,
                                        onShowDetails: { details.append($0) },
                                        onControl: { _, _ in Issue.record("Right-click operated the model") })
        view.present(viewport, dark: false)
        func menu(at point: CGPoint) throws -> NSMenu? {
            let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                                                       modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            return view.menu(for: event)
        }

        for id in ["cap_confirm", "module_screen"] {
            let contextMenu = try #require(try menu(at: point(on: id, in: view)))
            let index = try #require(contextMenu.items.firstIndex { $0.title == "Show Details…" })
            contextMenu.performActionForItem(at: index)
        }
        #expect(details == ["cap_confirm", "module_screen"])
        #expect(try menu(at: .zero) == nil)
    }
}
#endif

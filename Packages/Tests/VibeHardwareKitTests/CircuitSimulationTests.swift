import Foundation
import Testing
import VibeHardwareCore
import VibeHardwareSimulator

struct CircuitSimulationTests {
    @Test(arguments: ["signal", "return", "drive", "anode", "ground"])
    func brokenCircuitDoesNotLightLED(_ jumper: String) throws {
        var project = HardwareProject.example
        project.wires.removeAll { $0.id == jumper }
        var simulator = PicoSimulator()
        try simulator.apply(project)
        simulator.input(true)
        #expect(simulator.state.pressed == ["button"])
        #expect(simulator.state.pins[15] == (jumper != "signal" && jumper != "return"))
        #expect(!simulator.state.ledOn)
    }

    @Test func directDisplayNeedsBothSwitchContacts() throws {
        var project = HardwareProject.example
        try project.addDisplay()
        try project.connect(id: "data", from: Pin("button", "IN"), to: Pin("display", "IN"))
        var simulator = PicoSimulator()
        try simulator.apply(project)
        simulator.input(true)
        #expect(!simulator.state.displayOn)
        #expect(simulator.state.ledOn)

        try project.connect(id: "common", from: Pin("display", "GND"), to: Pin("pico", "GND8"))
        try simulator.apply(project)
        #expect(simulator.state.text(for: "display") == "OFF")
        simulator.input(true)
        #expect(simulator.state.text(for: "display") == "ON")
        simulator.input(false, sequence: 2)
        #expect(!simulator.state.displayOn)

        // The contact input also works without a controller in the loop.
        project.wires.removeAll { $0.id != "data" }
        try project.connect(id: "common", from: Pin("display", "GND"), to: Pin("button", "GND"))
        try simulator.apply(project)
        simulator.input(true)
        #expect(simulator.state.displayOn)
        #expect(simulator.state.pins[14] == true)
        #expect(!simulator.state.ledOn)
    }

    @Test func reversedSwitchContactsMustCloseAnOpenPathToTheDisplay() throws {
        var project = HardwareProject.example
        try project.addDisplay()
        try project.connect(id: "data", from: Pin("button", "GND"), to: Pin("display", "IN"))
        try project.connect(id: "common", from: Pin("button", "IN"), to: Pin("display", "GND"))
        var simulator = PicoSimulator()
        try simulator.apply(project)
        #expect(!simulator.state.displayOn)
        simulator.input(true)
        #expect(simulator.state.displayOn)
        simulator.input(false, sequence: 2)
        #expect(!simulator.state.displayOn)

        // A jumper bypassing the switch must not simulate a press.
        try project.connect(id: "bypass", from: Pin("button", "GND"), to: Pin("button", "IN"))
        try simulator.apply(project)
        simulator.input(true)
        #expect(!simulator.state.displayOn)
    }

    @Test func reassignedGPIOAndLatchedOutput() throws {
        var project = HardwareProject.example
        try project.addDisplay()
        try project.connect(id: "signal", from: Pin("button", "IN"), to: Pin("pico", "GP15"))
        try project.connect(id: "drive", from: Pin("pico", "GP14"), to: Pin("resistor", "2"))
        try project.connect(id: "anode", from: Pin("resistor", "1"), to: Pin("led", "A"))
        try project.connect(id: "data", from: Pin("led", "A"), to: Pin("display", "IN"))
        try project.connect(id: "common", from: Pin("display", "GND"), to: Pin("led", "K"))
        project.program = """
        let input = Input(pin: 15, pull: .up)
        let signal = Output(pin: 14)
        onPress(input) { signal.toggle() }
        """
        var simulator = PicoSimulator()
        try simulator.apply(project)
        #expect(!simulator.state.ledOn)
        simulator.input(true)
        simulator.input(false, sequence: 2)
        #expect(simulator.state.ledOn)
        #expect(simulator.state.displayOn)
        simulator.input(true, sequence: 3)
        #expect(!simulator.state.ledOn)
        #expect(!simulator.state.displayOn)
    }

    @Test func rejectedRewirePreservesRunningDisplayAndFirmware() throws {
        var project = HardwareProject.example
        try project.addDisplay()
        try project.connect(id: "data", from: Pin("pico", "GP15"), to: Pin("display", "IN"))
        try project.connect(id: "common", from: Pin("pico", "GND8"), to: Pin("display", "GND"))
        var simulator = PicoSimulator()
        try simulator.apply(project)
        simulator.input(true)
        let before = simulator.state
        let revision = simulator.projectRevision
        #expect(before.displayOn)

        project.removeDisplay()
        project.program = "let led = Output(pin: 15)"
        #expect(throws: ProgramDiagnostic.self) { try simulator.apply(project) }
        #expect(simulator.state == before)
        #expect(simulator.projectRevision == revision)
        #expect(simulator.source == Firmware.hold)
        simulator.input(false, sequence: 2)
        #expect(!simulator.state.displayOn)
        simulator.input(true, sequence: 3)
        #expect(simulator.state.displayOn)
    }

    @Test func pulledDownInputNeedsHighDrive() throws {
        var project = HardwareProject.example
        project.program = """
        let input = Input(pin: 14, pull: .down)
        let led = Output(pin: 15)
        onChange(input) { led.write(input.value) }
        """
        var simulator = PicoSimulator()
        try simulator.apply(project)
        simulator.input(true)
        #expect(!simulator.state.ledOn)
        try project.connect(id: "return", from: Pin("pico", "3V3"), to: Pin("button", "GND"))
        try simulator.apply(project)
        simulator.input(true)
        #expect(simulator.state.ledOn)
        simulator.input(false, sequence: 2)
        #expect(!simulator.state.ledOn)
    }

    @Test func displayUsesNewWiredLevelWithinTheSameHandler() throws {
        var project = HardwareProject.example
        try project.addDisplay()
        try project.connect(id: "sense", from: Pin("pico", "GP1"), to: Pin("pico", "GP2"))
        try project.connect(id: "data", from: Pin("pico", "GP15"), to: Pin("display", "IN"))
        try project.connect(id: "common", from: Pin("pico", "GND3"), to: Pin("display", "GND"))
        project.program = """
        let button = Input(pin: 14, pull: .up)
        let drive = Output(pin: 1)
        let sense = Input(pin: 2, pull: .down)
        let screen = Output(pin: 15)
        onChange(button) {
            drive.write(!button.value)
            screen.write(sense.value)
        }
        """
        var simulator = PicoSimulator()
        try simulator.apply(project)
        simulator.input(true)
        #expect(simulator.state.displayOn)
        simulator.input(false, sequence: 2)
        #expect(!simulator.state.displayOn)

        project.wires.removeAll { $0.id == "sense" }
        try simulator.apply(project)
        simulator.input(true)
        #expect(!simulator.state.displayOn)
    }

    @Test func aPulseWithinOneHandlerTriggersTheWiredDisplayOnce() throws {
        var project = HardwareProject.example
        try project.addDisplay()
        try project.connect(id: "sense", from: Pin("pico", "GP1"), to: Pin("pico", "GP2"))
        try project.connect(id: "data", from: Pin("pico", "GP15"), to: Pin("display", "IN"))
        try project.connect(id: "common", from: Pin("pico", "GND3"), to: Pin("display", "GND"))
        project.program = """
        let button = Input(pin: 14, pull: .up)
        let drive = Output(pin: 1)
        let sense = Input(pin: 2, pull: .down)
        let screen = Output(pin: 15)
        onPress(button) { drive.write(true); drive.write(false) }
        onPress(sense) { screen.toggle() }
        """
        var simulator = PicoSimulator()
        try simulator.apply(project)
        simulator.input(true)
        #expect(simulator.state.pins[2] == false)
        #expect(simulator.state.displayOn)
        simulator.input(false, sequence: 2)
        #expect(simulator.state.displayOn)
        simulator.input(true, sequence: 3)
        #expect(!simulator.state.displayOn)
    }

    @Test func clearingTheDriveDoesNotCancelAnAlreadyTriggeredPress() throws {
        var project = HardwareProject.example
        try project.connect(id: "sense", from: Pin("pico", "GP1"), to: Pin("pico", "GP2"))
        project.program = """
        let button = Input(pin: 14, pull: .up)
        let drive = Output(pin: 1)
        let sense = Input(pin: 2, pull: .down)
        let led = Output(pin: 15)
        onPress(button) { drive.write(true) }
        onChange(sense) { drive.write(false) }
        onPress(sense) { led.toggle() }
        """
        var simulator = PicoSimulator()
        try simulator.apply(project)
        simulator.input(true)
        #expect(simulator.state.pins[2] == false)
        #expect(simulator.state.ledOn)
    }

    @Test(arguments: [true, false])
    func downstreamPressUsesItsOwnActiveEdge(pullUp: Bool) throws {
        var project = HardwareProject.example
        try project.addDisplay()
        try project.connect(id: "sense", from: Pin("pico", "GP1"), to: Pin("pico", "GP2"))
        try project.connect(id: "data", from: Pin("pico", "GP15"), to: Pin("display", "IN"))
        try project.connect(id: "common", from: Pin("pico", "AGND"), to: Pin("display", "GND"))
        project.program = """
        let button = Input(pin: 14, pull: .up)
        let drive = Output(pin: 1)
        let sense = Input(pin: 2, pull: .\(pullUp ? "up" : "down"))
        let screen = Output(pin: 15)
        onChange(button) { drive.write(\(pullUp ? "!" : "")button.value) }
        onPress(sense) { screen.toggle() }
        """
        var simulator = PicoSimulator()
        try simulator.apply(project)
        simulator.input(true)
        #expect(simulator.state.pins[2] == pullUp)
        #expect(!simulator.state.displayOn)
        simulator.input(false, sequence: 2)
        #expect(simulator.state.pins[2] == !pullUp)
        #expect(simulator.state.displayOn)
        simulator.input(true, sequence: 3)
        #expect(simulator.state.displayOn)
        simulator.input(false, sequence: 4)
        #expect(!simulator.state.displayOn)
    }

    @Test func sharedKeyAndPausePreserveTransitions() throws {
        var simulator = PicoSimulator()
        simulator.input(true)
        let once = simulator.state
        #expect(once.ledOn)
        let duplicate = simulator.input(false)
        let second = simulator.input(true, device: "phone")
        #expect(!duplicate && second)
        simulator.release(deviceID: "mac")
        #expect(simulator.state == once)
        simulator.pause()
        simulator.release(deviceID: "phone")
        #expect(simulator.state.pressed.isEmpty && simulator.state.ledOn)
        simulator.run()
        #expect(!simulator.state.ledOn)

        try simulator.apply(Firmware.toggle)
        let stale = simulator.input(true, revision: 1)
        #expect(!stale)
        simulator.pause()
        simulator.input(true)
        simulator.run()
        #expect(!simulator.state.ledOn)
        simulator.input(false, sequence: 2)
        simulator.input(true, sequence: 3)
        #expect(simulator.state.ledOn)
    }

    @Test func gpioFeedbackIsBoundedAndAtomic() throws {
        var project = HardwareProject.example
        try project.connect(id: "feedback", from: Pin("pico", "GP15"), to: Pin("pico", "GP2"))
        project.program = """
        let button = Input(pin: 14, pull: .up)
        let input = Input(pin: 2, pull: .down)
        let out = Output(pin: 15)
        onChange(button) { out.toggle() }
        onChange(input) { out.toggle() }
        """
        var simulator = PicoSimulator(instructionBudget: 3)
        try simulator.apply(project)
        simulator.input(true)
        #expect(simulator.diagnostic != nil)
        #expect(!simulator.state.isRunning)
        #expect(simulator.state.pins[15] == false && simulator.state.pins[2] == false)
        simulator.reset()
        #expect(simulator.state.isRunning && simulator.diagnostic == nil)
    }

    @Test func panelOutputsFollowMostRecentHeldKeyAcrossDevices() throws {
        var project = HardwareProject.example
        project.product = ProductDesign()
        project.product?.connections = [
            .init(key: "confirm", output: "screen", text: "YES"),
            .init(key: "confirm", output: "led1"),
            .init(key: "reject", output: "screen", text: "NO")
        ]
        var simulator = PicoSimulator()
        try simulator.apply(project)
        let unknown = simulator.input(true)
        let accepted = simulator.input(true, key: "cap_confirm")
        #expect(!unknown && accepted)
        #expect(simulator.state.isLit("module_led1"))
        #expect(simulator.state.text(for: "module_screen") == "YES")
        simulator.input(true, key: "cap_reject", device: "phone")
        #expect(simulator.state.text(for: "module_screen") == "NO")
        #expect(simulator.state.pressed == ["cap_confirm", "cap_reject"])
        let snapshot = try JSONDecoder().decode(HardwareState.self, from: JSONEncoder().encode(simulator.state))
        #expect(snapshot == simulator.state)
        simulator.release(deviceID: "phone")
        #expect(simulator.state.text(for: "module_screen") == "YES")
        simulator.release(deviceID: "mac")
        #expect(simulator.state.text(for: "module_screen") == nil)
        #expect(!simulator.state.isLit("module_led1"))
    }
}

private extension PicoSimulator {
    @discardableResult
    mutating func input(_ down: Bool, key: String = "button", device: String = "mac",
                        sequence: UInt64 = 1, revision: UInt64? = nil) -> Bool {
        handle(ControlEvent(deviceID: device, controlID: key, pressed: down,
                            projectRevision: revision ?? projectRevision, inputSequence: sequence))
    }
}

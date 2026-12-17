import Foundation

public struct ControlEvent: Codable, Equatable, Sendable {
    public let deviceID: String
    public let controlID: String
    public let pressed: Bool
    public let projectRevision: UInt64
    public let inputSequence: UInt64

    public init(deviceID: String, controlID: String, pressed: Bool, projectRevision: UInt64, inputSequence: UInt64) {
        self.deviceID = deviceID
        self.controlID = controlID
        self.pressed = pressed
        self.projectRevision = projectRevision
        self.inputSequence = inputSequence
    }
}

public struct HardwareState: Codable, Equatable, Sendable {
    public var pins: [Int: Bool]
    public var pressed: Set<String>
    public var simulationSequence: UInt64
    public var isRunning: Bool
    /// Component IDs actually receiving a signal, with text for displays.
    /// Legacy peers only sent pin levels and always wired the LED to GP15.
    public var activeOutputs: [String: String]?
    public var ledOn: Bool { isLit("led") }
    public var displayOn: Bool { isLit("display") }
    public var displayText: String { displayOn ? "ON" : "OFF" }

    public func isLit(_ componentID: String) -> Bool {
        guard let activeOutputs else { return componentID == "led" && pins[15] == true }
        return activeOutputs[componentID] != nil
    }

    /// An idle panel display falls back to its printed design legend.
    public func text(for componentID: String) -> String? {
        if componentID == "display" { return displayText }
        guard let text = activeOutputs?[componentID], !text.isEmpty else { return nil }
        return text
    }

    public init(pins: [Int: Bool] = [14: true, 15: false], pressed: Set<String> = [],
                simulationSequence: UInt64 = 0, isRunning: Bool = true) {
        self.pins = pins
        self.pressed = pressed
        self.simulationSequence = simulationSequence
        self.isRunning = isRunning
    }
}

public enum Firmware {
    public static let hold = """
    let button = Input(pin: 14, pull: .up)
    let led = Output(pin: 15)

    onChange(button) {
        led.write(!button.value)
    }
    """
    public static let toggle = """
    let button = Input(pin: 14, pull: .up)
    let led = Output(pin: 15)

    onPress(button) {
        led.toggle()
    }
    """
}

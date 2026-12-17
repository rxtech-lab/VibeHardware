import Foundation

public struct ProgramDiagnostic: LocalizedError, CustomStringConvertible, Equatable, Sendable {
    public let line: Int
    public let message: String
    public var description: String { "Line \(line): \(message)" }
    public var errorDescription: String? { description }
}

/// Validated, finite instructions. No user code is compiled or evaluated by Swift.
struct Program: Sendable {
    enum Value: Sendable {
        case literal(Bool)
        case pin(Int, invert: Bool)

        func read(_ pins: [Int: Bool]) -> Bool {
            switch self {
            case .literal(let value): return value
            case .pin(let number, let invert): return pins[number, default: false] != invert
            }
        }
    }

    struct Write: Sendable {
        let line: Int
        let output: Int
        let value: Value
    }

    struct Handler: Sendable {
        let input: Int
        let pressOnly: Bool
        let writes: [Write]
    }

    let initialPins: [Int: Bool]
    let inputs: Set<Int>
    let handlers: [Handler]

    static func parse(_ source: String) throws -> Program {
        var parser = try Parser(source)
        return try parser.parse()
    }
}

private struct Parser {
    private struct Token {
        let text: String
        let line: Int
    }

    private var tokens: [Token] = []
    private var index = 0
    private var token: Token { tokens[index] }
    private var names: [String: Int] = [:]
    private var pins: [Int: Bool] = [:]
    private var inputs: Set<Int> = []

    init(_ source: String) throws {
        guard source.utf8.count <= 65_536 else {
            throw ProgramDiagnostic(line: 1, message: "Program exceeds the 64 KiB limit.")
        }
        var line = 1
        var rest = source[...]
        while let c = rest.first {
            if c.isWhitespace {
                if c.isNewline { line += 1 }
                rest.removeFirst()
            } else if rest.hasPrefix("//") {
                rest = rest.drop(while: { !$0.isNewline })
            } else {
                let end = c.isWord
                    ? rest.firstIndex(where: { !$0.isWord }) ?? rest.endIndex
                    : rest.index(after: rest.startIndex)
                tokens.append(Token(text: String(rest[..<end]), line: line))
                rest = rest[end...]
            }
        }
        tokens.append(Token(text: "", line: line))
    }

    mutating func parse() throws -> Program {
        while accept("let") {
            try declaration()
            _ = accept(";")
        }
        var handlers: [Program.Handler] = []
        while !token.text.isEmpty {
            let pressOnly = accept("onPress")
            guard pressOnly || accept("onChange") else {
                throw error("Expected onChange or onPress after the pin declarations.")
            }
            try expect("(")
            let input = try pin(input: true)
            try expect(")")
            try expect("{")
            var writes: [Program.Write] = []
            while token.text != "}" {
                guard !token.text.isEmpty else { throw error("Missing closing brace ‘}’.") }
                writes.append(try operation())
                _ = accept(";")
            }
            guard !writes.isEmpty else { throw error("Add a write or toggle operation.") }
            try expect("}")
            handlers.append(.init(input: input, pressOnly: pressOnly, writes: writes))
        }
        guard !handlers.isEmpty else { throw error("Add an onPress or onChange handler.") }
        return Program(initialPins: pins, inputs: inputs, handlers: handlers)
    }

    private mutating func declaration() throws {
        let name = token.text
        guard let first = name.first, first.isWord, !first.isNumber,
              !["true", "false", "let", "onPress", "onChange", "Input", "Output"].contains(name)
        else { throw error("Expected a name for the pin.") }
        guard names[name] == nil else { throw error("‘\(name)’ is already declared.") }
        index += 1
        try expect("=")
        let isInput = accept("Input")
        guard isInput || accept("Output") else { throw error("Use Input or Output.") }
        try expect("(")
        try expect("pin")
        try expect(":")
        guard let number = Int(token.text), (0...22).contains(number) || (26...28).contains(number) else {
            throw error("Use an exposed Pico GPIO pin (0–22 or 26–28).")
        }
        guard pins[number] == nil else { throw error("GP\(number) is already assigned.") }
        index += 1
        var high = false
        if isInput {
            try expect(",")
            try expect("pull")
            try expect(":")
            try expect(".")
            high = accept("up")
            guard high || accept("down") else { throw error("Use .up or .down.") }
            inputs.insert(number)
        }
        try expect(")")
        names[name] = number
        pins[number] = high
    }

    private mutating func operation() throws -> Program.Write {
        let line = token.line
        let output = try pin(input: false)
        try expect(".")
        let value: Program.Value
        if accept("toggle") {
            try expect("(")
            value = .pin(output, invert: true)
        } else if accept("write") {
            try expect("(")
            var invert = false
            while accept("!") { invert.toggle() }
            if accept("true") {
                value = .literal(!invert)
            } else if accept("false") {
                value = .literal(invert)
            } else {
                value = .pin(try pin(), invert: invert)
                try expect(".")
                try expect("value")
            }
        } else {
            throw error("Use write(value) or toggle().")
        }
        try expect(")")
        return .init(line: line, output: output, value: value)
    }

    private mutating func pin(input: Bool? = nil) throws -> Int {
        guard let number = names[token.text] else { throw error("Expected a declared pin name.") }
        if let input, inputs.contains(number) != input {
            throw error(input ? "Handlers require an input." : "Only outputs can be written.")
        }
        index += 1
        return number
    }

    private mutating func accept(_ text: String) -> Bool {
        guard text == token.text else { return false }
        index += 1
        return true
    }

    private mutating func expect(_ text: String) throws {
        guard accept(text) else { throw error("Expected ‘\(text)’.") }
    }

    private func error(_ message: String) -> ProgramDiagnostic {
        .init(line: token.line, message: message)
    }
}

private extension Character {
    var isWord: Bool { isASCII && (isLetter || isNumber || self == "_") }
}

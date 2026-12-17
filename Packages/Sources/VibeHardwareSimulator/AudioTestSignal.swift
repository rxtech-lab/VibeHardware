import Foundation

public enum AudioTestSignal {
    public static let sampleRate: Double = 48_000

    /// Mono C5 and G5, with a short attack and a smooth decay to silence on each note.
    public static func chime() -> [Float] {
        let frames = Int(sampleRate * 0.35)
        let attack = Int(sampleRate * 0.012)
        var samples = [Float]()
        samples.reserveCapacity(2 * frames)
        for frequency in [523.25, 783.99] {
            let step = 2 * Double.pi * frequency / sampleRate
            for frame in 0..<frames {
                let progress = frame < attack
                    ? Double(frame) / Double(attack)
                    : Double(frames - 1 - frame) / Double(frames - 1 - attack)
                let envelope = 0.5 - 0.5 * cos(.pi * progress)
                samples.append(Float(0.14 * envelope * sin(step * Double(frame))))
            }
        }
        return samples
    }

    /// RMS level of one channel in dBFS. The audio callback only needs a scalar.
    public static func decibels(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return -60 }
        var energy = 0.0
        for sample in samples {
            guard sample.isFinite else { return -60 }
            energy += Double(sample) * Double(sample)
        }
        let meanSquare = energy / Double(samples.count)
        guard meanSquare > 1e-6 else { return -60 }
        return Float(min(0, 10 * log10(meanSquare)))
    }
}

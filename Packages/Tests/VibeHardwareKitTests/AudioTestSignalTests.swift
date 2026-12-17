import Testing
import VibeHardwareSimulator

struct AudioTestSignalTests {
    @Test func chimePlaysTwoSoftNotesWithoutAbruptTransitions() throws {
        let samples = AudioTestSignal.chime()
        let rate = AudioTestSignal.sampleRate
        #expect(rate == 48_000)
        try #require(samples.count == Int(rate * 0.7))
        #expect(samples.allSatisfy { abs($0) <= 0.15 })
        #expect(zip(samples, samples.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })

        let middle = samples.count / 2
        for (note, frequency) in [(samples[..<middle], 523.25), (samples[middle...], 783.99)] {
            #expect(note.first == 0 && note.last == 0)
            #expect(note.contains { abs($0) > 0.1 })
            let cycles = zip(note, note.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
            #expect(abs(Double(cycles) - frequency * Double(note.count) / rate) < 1)
        }
    }

    @Test func meterUsesRMSAndBoundsInvalidOrExtremeInput() {
        func level(_ samples: [Float]) -> Float {
            samples.withUnsafeBufferPointer(AudioTestSignal.decibels)
        }
        #expect(abs(level([0.1, -0.1]) + 20) < 0.01)
        #expect(abs(level([0, 1, 0, -1]) + 3.01) < 0.01)
        #expect(level([]) == -60)
        #expect(level([0, 0]) == -60)
        #expect(level([0.0001]) == -60)
        #expect(level([.nan, 1]) == -60)
        #expect(level([.infinity]) == -60)
        #expect(level([1, -1]) == 0)
        #expect(level([.greatestFiniteMagnitude]) == 0)
    }
}

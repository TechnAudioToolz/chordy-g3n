import Accelerate
import Foundation

/// YIN pitch detection, tuned for the range of a guitar.
public struct PitchDetector {
    public let sampleRate: Double
    let minFrequency = 60.0
    let maxFrequency = 1200.0
    let threshold: Float = 0.15
    let silence: Float = 0.002

    public init(sampleRate: Double) { self.sampleRate = sampleRate }

    private var window: Int { Int(sampleRate * 0.06) }
    private var maxLag: Int { Int(sampleRate / minFrequency) }
    /// Samples needed for one reading.
    public var frameSize: Int { window + maxLag + 2 }

    /// The fundamental in Hz, or nil for silence and unpitched noise.
    public func detect(_ input: [Float]) -> Double? {
        guard input.count >= frameSize else { return nil }
        var x = Array(input.suffix(frameSize))
        var mean: Float = 0
        vDSP_meanv(x, 1, &mean, vDSP_Length(x.count))
        var offset = -mean
        vDSP_vsadd(x, 1, &offset, &x, 1, vDSP_Length(x.count))
        var rms: Float = 0
        vDSP_rmsqv(x, 1, &rms, vDSP_Length(x.count))
        guard rms > silence else { return nil }

        let lags = maxLag + 1
        var diff = [Float](repeating: 0, count: lags + 1)
        x.withUnsafeBufferPointer { p in
            for lag in 1...lags {
                vDSP_distancesq(p.baseAddress!, 1, p.baseAddress! + lag, 1, &diff[lag], vDSP_Length(window))
            }
        }
        var normal = [Float](repeating: 1, count: lags + 1)
        var sum: Float = 0
        for lag in 1...lags {
            sum += diff[lag]
            normal[lag] = sum > 0 ? diff[lag] * Float(lag) / sum : 1
        }

        var lag = max(2, Int(sampleRate / maxFrequency))
        while lag < lags, normal[lag] >= threshold { lag += 1 }
        guard lag < lags else { return nil }
        while lag + 1 < lags, normal[lag + 1] < normal[lag] { lag += 1 }

        // Parabolic fit gives sub-sample (sub-cent) resolution.
        let a = Double(diff[lag - 1]), b = Double(diff[lag]), c = Double(diff[lag + 1])
        let bend = a - 2 * b + c
        let shift = bend > 0 ? max(-1, min(1, 0.5 * (a - c) / bend)) : 0
        return sampleRate / (Double(lag) + shift)
    }
}

public enum TuningReading {
    /// The open string closest to a frequency.
    public static func nearestString(to frequency: Double) -> Int {
        let midi = Guitar.midi(frequency: frequency)
        return Guitar.openMidi.indices.min {
            abs(Double(Guitar.openMidi[$0]) - midi) < abs(Double(Guitar.openMidi[$1]) - midi)
        }!
    }
    /// Negative is flat, positive is sharp.
    public static func cents(_ frequency: Double, string: Int) -> Double {
        (Guitar.midi(frequency: frequency) - Double(Guitar.openMidi[string])) * 100
    }
}

/// Karplus–Strong plucked strings.
public enum PluckedString {
    public static func render(frequency: Double, seconds: Double, sampleRate: Double) -> [Float] {
        let period = sampleRate / frequency
        let delay = period - 0.5 // the averaging filter below adds half a sample
        let whole = Int(delay)
        let part = Float(delay - Double(whole))
        let decay = Float(pow(0.001, 1 / (frequency * 4.5)))
        let burst = Int(period) + 3
        var out = [Float](repeating: 0, count: max(burst + 1, Int(seconds * sampleRate)))
        var last: Float = 0
        for i in 0..<burst {
            last = 0.5 * last + 0.5 * Float.random(in: -1...1)
            out[i] = last
        }
        let mean = out[0..<burst].reduce(0, +) / Float(burst)
        for i in 0..<burst { out[i] -= mean }
        for n in burst..<out.count {
            func tap(_ d: Int) -> Float { (1 - part) * out[n - d] + part * out[n - d - 1] }
            out[n] = decay * 0.5 * (tap(whole) + tap(whole + 1))
        }
        let fade = min(out.count, Int(sampleRate * 0.05))
        for i in 0..<fade { out[out.count - 1 - i] *= Float(i) / Float(fade) }
        return out
    }

    /// Notes are struck low to high with a short gap, like a downstroke.
    public static func strum(midi: [Int], gap: Double = 0.035, seconds: Double = 2.8, sampleRate: Double) -> [Float] {
        let step = Int(gap * sampleRate)
        var mix = [Float](repeating: 0, count: Int(seconds * sampleRate) + step * midi.count)
        for (i, note) in midi.enumerated() {
            let voice = render(frequency: Guitar.frequency(midi: Double(note)), seconds: seconds, sampleRate: sampleRate)
            for (j, v) in voice.enumerated() where i * step + j < mix.count { mix[i * step + j] += v }
        }
        let peak = mix.map(abs).max() ?? 0
        return peak > 0 ? mix.map { $0 * 0.6 / peak } : mix
    }
}

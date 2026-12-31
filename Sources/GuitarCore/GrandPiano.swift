import AVFoundation

/// Two channels of sound.
public struct Stereo: Equatable, Sendable {
    public var left: [Float]
    public var right: [Float]
    public var count: Int { left.count }

    public init(left: [Float], right: [Float]) {
        self.left = left
        self.right = right
    }
    public init(mono: [Float]) { self.init(left: mono, right: mono) }
    public static let empty = Stereo(mono: [])
}

/// Plays recordings of a real grand piano: one for every third key, each shifted
/// by at most a semitone to cover its neighbours.
public final class GrandPiano: Sendable {
    /// File name, MIDI note, and the recording engineer's tuning correction in cents.
    static let recordings: [(file: String, midi: Int, cents: Double)] = [
        ("C2", 36, -9), ("Ds2", 39, -11), ("Fs2", 42, -7), ("A2", 45, -4),
        ("C3", 48, 0), ("Ds3", 51, -6), ("Fs3", 54, -3), ("A3", 57, -3),
        ("C4", 60, -6), ("Ds4", 63, -3), ("Fs4", 66, 0), ("A4", 69, -4),
        ("C5", 72, -8), ("Ds5", 75, -8), ("Fs5", 78, -5), ("A5", 81, -7), ("C6", 84, -8),
        ("Ds6", 87, -12), ("Fs6", 90, -13), ("A6", 93, -12), ("C7", 96, -17),
    ]
    private struct Recording: Sendable {
        let midi: Int
        let cents: Double
        let sampleRate: Double
        let sound: Stereo
    }
    private let notes: [Recording]

    /// Longest chord, in seconds. The last part fades out.
    public static let seconds = 6.0

    public init(folder: URL) throws {
        notes = try Self.recordings.map { item in
            let file = try AVAudioFile(forReading: folder.appendingPathComponent(item.file + ".flac"))
            let format = file.processingFormat
            // Enough for the longest chord even when shifted up.
            let wanted = AVAudioFrameCount(min(Double(file.length), format.sampleRate * (Self.seconds + 1)))
            guard format.channelCount == 2, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: wanted) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try file.read(into: buffer, frameCount: wanted)
            let data = buffer.floatChannelData!, count = Int(buffer.frameLength)
            let left = UnsafeBufferPointer(start: data[0], count: count)
            let right = UnsafeBufferPointer(start: data[1], count: count)
            // Skip the quiet before the hammer lands so every key answers at once.
            let peak = max(left.reduce(0) { max($0, abs($1)) }, right.reduce(0) { max($0, abs($1)) })
            let hit = (0..<count).first { max(abs(left[$0]), abs(right[$0])) > peak * 0.02 } ?? 0
            let start = max(0, hit - Int(format.sampleRate * 0.002))
            return Recording(midi: item.midi, cents: item.cents, sampleRate: format.sampleRate,
                             sound: Self.balance(Stereo(left: Array(left[start...]), right: Array(right[start...])), midi: item.midi))
        }
    }

    /// The microphones sat close to the strings, so neighbouring notes jump between
    /// speakers. This places them evenly instead, from slightly left to slightly right.
    private static func balance(_ sound: Stereo, midi: Int) -> Stereo {
        func power(_ x: [Float]) -> Double { x.reduce(0) { $0 + Double($1 * $1) } }
        let l = power(sound.left), r = power(sound.right)
        guard l > 0, r > 0 else { return sound }
        let lean = pow(10, Double(midi - 66) / 18 * 2 / 10) // right over left: -2 dB to +2 dB
        let left = Float((l + r) / (1 + lean) / l).squareRoot()
        let right = Float((l + r) * lean / (1 + lean) / r).squareRoot()
        return Stereo(left: sound.left.map { $0 * left }, right: sound.right.map { $0 * right })
    }

    public func render(midi: [Int], seconds: Double = GrandPiano.seconds, sampleRate: Double) -> Stereo {
        let count = Int(seconds * sampleRate)
        var out = Stereo(mono: [Float](repeating: 0, count: count))
        for note in midi {
            let source = notes.min { abs($0.midi - note) < abs($1.midi - note) }!
            let shift = Double(note - source.midi) + source.cents / 100
            let speed = pow(2, shift / 12) * source.sampleRate / sampleRate
            Self.add(source.sound.left, speed: speed, to: &out.left)
            Self.add(source.sound.right, speed: speed, to: &out.right)
        }
        let release = Int(Double(count) * 0.3), attack = Int(sampleRate * 0.001)
        var peak: Float = 0
        for i in 0..<count {
            let tail = Float(min(1, Double(count - 1 - i) / Double(release)))
            let gain = tail * tail * min(1, Float(i) / Float(attack))
            out.left[i] *= gain
            out.right[i] *= gain
            peak = max(peak, abs(out.left[i]), abs(out.right[i]))
        }
        guard peak > 0 else { return out }
        let level = 0.6 / peak
        for i in 0..<count {
            out.left[i] *= level
            out.right[i] *= level
        }
        return out
    }

    /// Reads `source` at a different speed, smoothly joining its samples (cubic).
    private static func add(_ source: [Float], speed: Double, to out: inout [Float]) {
        source.withUnsafeBufferPointer { s in
            for i in out.indices {
                let place = Double(i) * speed + 1
                let n = Int(place)
                guard n + 2 < s.count else { break }
                let t = Float(place - Double(n))
                let a = s[n - 1], b = s[n], c = s[n + 1], d = s[n + 2]
                out[i] += b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)))
            }
        }
    }
}

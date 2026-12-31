import AVFoundation

/// Plays recordings of a Hammond B3 through a Leslie speaker, one per key, each
/// with a loop so a chord can be held for any length of time.
public final class TonewheelOrgan: Sendable {
    private struct Key: Sendable {
        let sound: Stereo
        let loop: ClosedRange<Int>
    }
    private let keys: [Int: Key]
    public static let sampleRate = 44100.0

    public init(folder: URL) throws {
        let loops = try JSONDecoder().decode([Int: [Int]].self, from: Data(contentsOf: folder.appendingPathComponent("loops.json")))
        var keys: [Int: Key] = [:]
        for midi in Piano.range {
            let file = try AVAudioFile(forReading: folder.appendingPathComponent("\(midi).flac"))
            let format = file.processingFormat
            guard let loop = loops[midi], loop.count == 2, loop[0] < loop[1], loop[1] < Int(file.length),
                  format.channelCount == 2, format.sampleRate == Self.sampleRate,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(loop[1] + 1)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // Nothing after the loop is ever heard.
            try file.read(into: buffer, frameCount: buffer.frameCapacity)
            guard Int(buffer.frameLength) > loop[1] else { throw CocoaError(.fileReadCorruptFile) }
            let data = buffer.floatChannelData!, count = Int(buffer.frameLength)
            keys[midi] = Key(sound: Stereo(left: Array(UnsafeBufferPointer(start: data[0], count: count)),
                                           right: Array(UnsafeBufferPointer(start: data[1], count: count))),
                             loop: loop[0]...loop[1])
        }
        self.keys = keys
    }

    /// Notes that sound until released.
    public func held(_ midi: [Int]) -> [Sequencer.Live] {
        midi.compactMap { note in keys[note].map { Sequencer.Live($0.sound, loop: $0.loop, gain: 0.2, note: note) } }
    }

    public func render(midi: [Int], seconds: Double) -> Stereo {
        let count = Int(seconds * Self.sampleRate)
        var out = Stereo(mono: [Float](repeating: 0, count: count))
        for note in midi {
            guard let key = keys[note] else { continue }
            Self.add(key.sound.left, loop: key.loop, to: &out.left)
            Self.add(key.sound.right, loop: key.loop, to: &out.right)
        }
        let release = min(count, Int(0.06 * Self.sampleRate))
        for i in 0..<release {
            out.left[count - 1 - i] *= Float(i) / Float(release)
            out.right[count - 1 - i] *= Float(i) / Float(release)
        }
        let peak = max(out.left.reduce(0) { max($0, abs($1)) }, out.right.reduce(0) { max($0, abs($1)) })
        guard peak > 0 else { return out }
        // Held notes sound louder than struck ones, so this peaks lower than the piano.
        let level = 0.4 / peak
        for i in 0..<count {
            out.left[i] *= level
            out.right[i] *= level
        }
        return out
    }

    private static func add(_ source: [Float], loop: ClosedRange<Int>, to out: inout [Float]) {
        var place = 0
        for i in out.indices {
            out[i] += source[place]
            place = place == loop.upperBound ? loop.lowerBound : place + 1
        }
    }
}

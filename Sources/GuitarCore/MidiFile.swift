import Foundation

/// Writes the squares as a Standard MIDI File: notes, tempo and timing only, with
/// no instrument chosen, so any instrument can play it.
public enum MidiFile {
    static let ticksPerBeat = 480

    public struct Square {
        let notes: [Int]
        let style: PlayStyle
        public init(notes: [Int], style: PlayStyle = PlayStyle()) {
            self.notes = notes
            self.style = style
        }
    }

    /// One entry per beat; nil is an empty square, which lets the last chord carry on.
    /// Styles are written out note by note, as they are heard.
    public static func data(squares: [Square?], tempo: Double) -> Data {
        var track: [UInt8] = []
        let micros = Int((60_000_000 / tempo).rounded())
        track += [0, 0xFF, 0x51, 3, UInt8(micros >> 16 & 255), UInt8(micros >> 8 & 255), UInt8(micros & 255)]
        track += [0, 0xFF, 0x58, 4, 4, 2, 24, 8] // 4/4

        var now = 0
        func event(at tick: Int, _ bytes: [UInt8]) {
            track += variableLength(tick - now) + bytes
            now = tick
        }
        let perTick = ticksPerBeat / Pattern.ticksPerBeat
        var notes: [(start: Int, end: Int, note: Int, velocity: Int)] = []
        let starts = squares.indices.filter { !(squares[$0]?.notes ?? []).isEmpty }
        for (i, beat) in starts.enumerated() {
            let square = squares[beat]!
            let pattern = Pattern(square.style, notes: square.notes)
            let length = ((i + 1 < starts.count ? starts[i + 1] : squares.count) - beat) * Pattern.ticksPerBeat
            var hits: [Pattern.Hit] = []
            for lap in stride(from: 0, to: length, by: pattern.cycle ?? length) {
                hits += pattern.hits.map { var hit = $0; hit.tick += lap; return hit }.filter { $0.tick < length }
            }
            for (h, hit) in hits.enumerated() {
                let start = beat * ticksPerBeat + hit.tick * perTick
                let end = beat * ticksPerBeat + (h + 1 < hits.count ? hits[h + 1].tick : length) * perTick
                for (n, note) in hit.notes.enumerated() where (0...127).contains(note) {
                    let late = Int(Double(n) * hit.spread * tempo / 60 * Double(ticksPerBeat))
                    notes.append((min(start + late, end - 1), end, note, Int(100 * hit.gain)))
                }
            }
        }
        var events: [(tick: Int, on: Bool, note: Int, velocity: Int)] = []
        for n in notes {
            events.append((n.start, true, n.note, n.velocity))
            events.append((n.end, false, n.note, 0))
        }
        // At the same moment, notes end before new ones begin.
        events.sort { ($0.tick, $0.on ? 1 : 0, $0.note) < ($1.tick, $1.on ? 1 : 0, $1.note) }
        for e in events { event(at: e.tick, [e.on ? 0x90 : 0x80, UInt8(e.note), UInt8(e.velocity)]) }
        event(at: squares.count * ticksPerBeat, [0xFF, 0x2F, 0])

        func big(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).reversed().map { UInt8(value >> ($0 * 8) & 255) } }
        return Data(Array("MThd".utf8) + big(6, 4) + big(0, 2) + big(1, 2) + big(ticksPerBeat, 2)
            + Array("MTrk".utf8) + big(track.count, 4) + track)
    }

    static func variableLength(_ value: Int) -> [UInt8] {
        var bytes = [UInt8(value & 0x7F)]
        var rest = value >> 7
        while rest > 0 {
            bytes.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
            rest >>= 7
        }
        return bytes
    }
}

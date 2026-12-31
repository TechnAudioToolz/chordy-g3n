import Foundation

/// How a chord is played while it lasts.
public struct PlayStyle: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case block = "Block", strum = "Strum", arpeggio = "Arpeggio", pulse = "Pulse", bassChord = "Bass + Chord"
    }
    public enum Direction: String, Codable, CaseIterable, Sendable {
        case up = "Up", down = "Down", random = "Random"
    }
    public var mode = Mode.block
    /// Arpeggio only.
    public var direction = Direction.up
    /// Sixteenth notes instead of eighths, for Arpeggio and Pulse.
    public var fast = false
    /// Slightly loose timing and loudness.
    public var humanize = false

    public init(mode: Mode = .block, direction: Direction = .up, fast: Bool = false, humanize: Bool = false) {
        self.mode = mode
        self.direction = direction
        self.fast = fast
        self.humanize = humanize
    }
}

/// The notes a style plays, on a grid of twelve ticks to the beat.
public struct Pattern {
    public static let ticksPerBeat = 12
    public struct Hit: Equatable {
        public var tick: Int
        /// In the order they are struck.
        public var notes: [Int]
        /// Seconds between one note and the next.
        public var spread = 0.0
        public var gain: Float = 1
        /// Stops what was ringing before.
        public var cuts = true
    }
    /// Ticks before the pattern repeats; nil plays once and rings.
    public var cycle: Int?
    public var hits: [Hit]

    public init(_ style: PlayStyle, notes: [Int]) {
        let notes = Set(notes).sorted()
        let step = style.fast ? 3 : 6
        guard !notes.isEmpty else { cycle = nil; hits = []; return }
        switch style.mode {
        case .block:
            cycle = nil
            hits = [Hit(tick: 0, notes: notes)]
        case .strum:
            // Down, down-up, up-down-up. Upstrokes catch only the higher strings.
            let up = Array(notes.suffix(4).reversed())
            cycle = 48
            hits = [
                Hit(tick: 0, notes: notes, spread: 0.018), Hit(tick: 12, notes: notes, spread: 0.018, gain: 0.8),
                Hit(tick: 18, notes: up, spread: 0.012, gain: 0.55), Hit(tick: 30, notes: up, spread: 0.012, gain: 0.6),
                Hit(tick: 36, notes: notes, spread: 0.018, gain: 0.85), Hit(tick: 42, notes: up, spread: 0.012, gain: 0.55),
            ]
        case .arpeggio:
            // Three notes and the octave fill a bar evenly.
            let run = notes.count == 3 ? notes + [notes[0] + 12] : notes
            let order: [Int] = switch style.direction {
            case .up: run
            case .down: run.reversed()
            case .random: Self.shuffled(run)
            }
            cycle = order.count * step
            hits = order.enumerated().map { Hit(tick: $0.offset * step, notes: [$0.element], cuts: false) }
        case .pulse:
            cycle = 12
            hits = stride(from: 0, to: 12, by: step).map { Hit(tick: $0, notes: notes, gain: $0 == 0 ? 1 : 0.7) }
        case .bassChord:
            // The lowest note alone, then the rest with the root on top.
            let rest = Set(notes.dropFirst() + [notes[0] + 12]).sorted()
            cycle = 24
            hits = [Hit(tick: 0, notes: [notes[0]]), Hit(tick: 12, notes: rest, gain: 0.8, cuts: false)]
        }
    }

    /// Sixteen steps that never repeat a note twice running. The same chord always
    /// gives the same order, so the exported file matches what was heard.
    private static func shuffled(_ notes: [Int]) -> [Int] {
        guard notes.count > 1 else { return notes }
        var seed = notes.reduce(UInt64(17)) { $0 &* 31 &+ UInt64($1) }
        var order: [Int] = []
        while order.count < 16 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let note = notes[Int(seed >> 33) % notes.count]
            if note != order.last, order.count < 15 || note != order.first { order.append(note) }
            if notes.count == 2, order.count == 15 { return Array(order.prefix(14)) }
        }
        return order
    }
}

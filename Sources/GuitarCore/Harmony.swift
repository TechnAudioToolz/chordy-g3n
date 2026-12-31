import Foundation

/// The key of a song: a home note and a seven-note scale.
public struct MusicalKey: Codable, Hashable, Sendable {
    public enum Scale: String, Codable, CaseIterable, Sendable {
        case major = "Major", minor = "Minor", dorian = "Dorian", phrygian = "Phrygian", lydian = "Lydian"
        case mixolydian = "Mixolydian", locrian = "Locrian", harmonicMinor = "Harmonic minor"

        var steps: [Int] {
            switch self {
            case .major: [0, 2, 4, 5, 7, 9, 11]
            case .minor: [0, 2, 3, 5, 7, 8, 10]
            case .dorian: [0, 2, 3, 5, 7, 9, 10]
            case .phrygian: [0, 1, 3, 5, 7, 8, 10]
            case .lydian: [0, 2, 4, 6, 7, 9, 11]
            case .mixolydian: [0, 2, 4, 5, 7, 9, 10]
            case .locrian: [0, 1, 3, 5, 6, 8, 10]
            case .harmonicMinor: [0, 2, 3, 5, 7, 8, 11]
            }
        }
    }
    public var tonic: Int
    public var scale: Scale
    public init(tonic: Int, scale: Scale) {
        self.tonic = tonic
        self.scale = scale
    }

    /// The seven notes, from the home note up.
    public var notes: [Int] { scale.steps.map { (tonic + $0) % 12 } }
    /// The five notes outside the key, from the home note up.
    public var outside: [Int] { (1..<12).map { (tonic + $0) % 12 }.filter { !notes.contains($0) } }

    public func contains(_ chord: Chord) -> Bool { chord.pitchClasses.isSubset(of: notes) }

    /// How to write the twelve notes in this key: one letter for each note of the
    /// scale, from whichever home note needs the fewest sharps or flats.
    public var spelling: [String] {
        // Harmonic minor is written like minor, with its seventh note raised.
        let signature = scale == .harmonicMinor ? Scale.minor.steps : scale.steps
        func shifts(_ home: Int, _ steps: [Int]) -> [Int] {
            (0..<7).map { i in
                let shift = (tonic + steps[i] - Pitch.letterPitch[(home + i) % 7] + 24) % 12
                return shift > 6 ? shift - 12 : shift
            }
        }
        func cost(_ home: Int) -> Int { shifts(home, signature).reduce(0) { $0 + abs($1) } }
        // On a tie, the usual name of the home note.
        let usual = Pitch.letters.firstIndex(of: String(Pitch.names[tonic].prefix(1)))!
        let home = (0..<7).filter { abs(shifts($0, signature)[0]) <= 1 }
            .min { (cost($0), $0 == usual ? 0 : 1) < (cost($1), $1 == usual ? 0 : 1) }!
        let lean = shifts(home, signature).reduce(0, +)
        // For notes outside the scale; with one mark or none, the usual names read best.
        var names = abs(lean) <= 1 ? Pitch.names
            : lean > 0 ? ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
            : ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"]
        // Double sharps and flats are correct on paper but no help in a chord name.
        for (i, shift) in shifts(home, scale.steps).enumerated() where abs(shift) <= 1 {
            names[notes[i]] = Pitch.letters[(home + i) % 7] + Pitch.mark(shift)
        }
        return names
    }

    public struct Degree {
        public let numeral: String
        public let chord: Chord
    }
    /// The chord built on each note of the scale by taking every other note.
    public var degrees: [Degree] {
        let steps = scale.steps
        return (0..<7).map { i in
            func above(_ n: Int) -> Int { (steps[(i + n) % 7] - steps[i] + 12) % 12 }
            let numeral = ["I", "II", "III", "IV", "V", "VI", "VII"][i]
            let (label, text) = switch (above(2), above(4)) {
            case (3, 6): ("Dim", numeral.lowercased() + "°")
            case (4, 8): ("Aug", numeral + "+")
            case (3, _): ("Minor", numeral.lowercased())
            default: ("Major", numeral)
            }
            return Degree(numeral: text, chord: Chord(root: notes[i], quality: ChordQuality.all.first { $0.label == label }!))
        }
    }
}

public enum VoiceLeading {
    /// How far the notes of one chord are from the nearest notes of another.
    public static func distance(_ a: [Int], _ b: [Int]) -> Int {
        func toward(_ x: [Int], _ y: [Int]) -> Int { x.reduce(0) { sum, note in sum + (y.map { abs($0 - note) }.min() ?? 0) } }
        return toward(a, b) + toward(b, a)
    }
}

extension Chord {
    /// The notes that can be lowest, as pitch classes: the root, then each inversion.
    public var bassNotes: [Int] {
        [root] + quality.tones.filter { $0.degree != 1 && $0.degree != 9 }.sorted { $0.degree < $1.degree }
            .map { (root + $0.semitones) % 12 }
    }
    /// Includes the lowest note when it isn't the root, as in C/E.
    public func name(bass: Int?) -> String {
        guard let bass, bass % 12 != root else { return name }
        return name + "/" + noteName(bass % 12)
    }
}

extension Piano {
    /// Every hand position for a chord within some keys, low to high.
    static func positions(for chord: Chord, in keys: ClosedRange<Int>) -> [[Int]] {
        hands(for: chord).flatMap { hand in (-3...4).map { shift in hand.notes.map { $0 + shift * 12 } } }
            .filter { $0.allSatisfy(keys.contains) }
            .sorted { $0[0] < $1[0] }
    }
    /// The next inversion up or down, or nil at the end of the keys.
    public static func inverted(_ notes: [Int], chord: Chord?, by: Int, in keys: ClosedRange<Int>) -> [Int]? {
        if let chord {
            let all = positions(for: chord, in: keys)
            if let now = all.firstIndex(of: notes) { return all.indices.contains(now + by) ? all[now + by] : nil }
        }
        // Not a standard position: move the lowest note to the top, or the reverse.
        guard notes.count > 1 else { return nil }
        let moving = by > 0 ? notes.min()! : notes.max()!
        let moved = moving + (by > 0 ? 12 : -12)
        guard keys.contains(moved), !notes.contains(moved) else { return nil }
        return (notes.filter { $0 != moving } + [moved]).sorted()
    }
    /// The position that moves the hand least from the last chord.
    public static func smoothest(_ chord: Chord, after last: [Int], in keys: ClosedRange<Int>) -> [Int]? {
        guard !last.isEmpty else { return nil }
        return positions(for: chord, in: keys).min { VoiceLeading.distance($0, last) < VoiceLeading.distance($1, last) }
    }
}

extension ChordLibrary {
    /// Shapes with a given inversion's note in the bass; 0 is root position.
    public static func shapes(for chord: Chord, inversion: Int) -> [Voicing] {
        inversion == 0 ? shapes(for: chord) : shapes(for: chord, bass: chord.bassNotes[inversion])
    }
    public static func nearest(_ shapes: [Voicing], to notes: [Int]) -> Voicing? {
        shapes.min { VoiceLeading.distance($0.midi.compactMap { $0 }, notes) < VoiceLeading.distance($1.midi.compactMap { $0 }, notes) }
    }
    /// The nearest shape with the next inversion up or down.
    public static func inverted(_ notes: [Int], chord: Chord, by: Int) -> Voicing? {
        guard let bass = notes.min() else { return nil }
        let next = (chord.bassNotes.firstIndex(of: bass % 12) ?? 0) + by
        guard chord.bassNotes.indices.contains(next) else { return nil }
        return nearest(shapes(for: chord, inversion: next), to: notes)
    }
}

extension Voicing {
    /// Where the hand sits: the average pressed fret.
    public var neckPosition: Double {
        let pressed = frets.compactMap { $0 }.filter { $0 > 0 }
        return pressed.isEmpty ? 0 : Double(pressed.reduce(0, +)) / Double(pressed.count)
    }
}

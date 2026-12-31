import Foundation

/// Standard tuning. String index 0 is the low (thickest) E, 5 is the high E.
public enum Guitar {
    public static let openMidi = [40, 45, 50, 55, 59, 64]
    public static let stringNames = ["E", "A", "D", "G", "B", "E"]
    public static let maxFret = 15

    public static func frequency(midi: Double) -> Double {
        440 * pow(2, (midi - 69) / 12)
    }
    public static func midi(frequency: Double) -> Double {
        69 + 12 * log2(frequency / 440)
    }
}

public enum Pitch {
    public static let names = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    /// How the twelve notes are written now. The song's key sets it, so E major
    /// has G♯ and never A♭. Only names on screen depend on it. Main thread only.
    public static var spelling = names
    static let letters = ["C", "D", "E", "F", "G", "A", "B"]
    static let letterPitch = [0, 2, 4, 5, 7, 9, 11]

    static func mark(_ shift: Int) -> String { String(repeating: shift > 0 ? "♯" : "♭", count: abs(shift)) }

    /// Spells a chord tone by scale degree, so C minor has E♭ and never D♯.
    public static func spell(root: Int, semitones: Int, degree: Int) -> String {
        let rootLetter = letters.firstIndex(of: String(spelling[root].prefix(1)))!
        let letter = (rootLetter + degree - 1) % 7
        var shift = ((root + semitones - letterPitch[letter]) % 12 + 12) % 12
        if shift > 6 { shift -= 12 }
        return letters[letter] + mark(shift)
    }
}

public struct ChordQuality: Hashable, Identifiable {
    public let label: String
    public let suffix: String
    /// (semitones above the root, scale degree)
    public let tones: [Tone]
    public var id: String { label }

    public struct Tone: Hashable {
        public let semitones: Int
        public let degree: Int
    }

    init(_ label: String, _ suffix: String, _ tones: [(Int, Int)]) {
        self.label = label
        self.suffix = suffix
        self.tones = tones.map { Tone(semitones: $0.0, degree: $0.1) }
    }

    public static let all: [ChordQuality] = [
        .init("Major", "", [(0, 1), (4, 3), (7, 5)]),
        .init("Minor", "m", [(0, 1), (3, 3), (7, 5)]),
        .init("7", "7", [(0, 1), (4, 3), (7, 5), (10, 7)]),
        .init("Maj7", "maj7", [(0, 1), (4, 3), (7, 5), (11, 7)]),
        .init("Min7", "m7", [(0, 1), (3, 3), (7, 5), (10, 7)]),
        .init("Sus2", "sus2", [(0, 1), (2, 2), (7, 5)]),
        .init("Sus4", "sus4", [(0, 1), (5, 4), (7, 5)]),
        .init("Power", "5", [(0, 1), (7, 5)]),
        .init("6", "6", [(0, 1), (4, 3), (7, 5), (9, 6)]),
        .init("Min6", "m6", [(0, 1), (3, 3), (7, 5), (9, 6)]),
        .init("Add9", "add9", [(0, 1), (2, 9), (4, 3), (7, 5)]),
        .init("9", "9", [(0, 1), (2, 9), (4, 3), (7, 5), (10, 7)]),
        .init("Dim", "dim", [(0, 1), (3, 3), (6, 5)]),
        .init("Dim7", "dim7", [(0, 1), (3, 3), (6, 5), (9, 7)]),
        .init("Min7♭5", "m7♭5", [(0, 1), (3, 3), (6, 5), (10, 7)]),
        .init("Aug", "aug", [(0, 1), (4, 3), (8, 5)]),
    ]
}

public struct Chord: Hashable {
    public let root: Int
    public let quality: ChordQuality
    public init(root: Int, quality: ChordQuality) {
        self.root = root
        self.quality = quality
    }

    public var name: String { Pitch.spelling[root] + quality.suffix }
    public var pitchClasses: Set<Int> { Set(quality.tones.map { (root + $0.semitones) % 12 }) }
    public var noteNames: [String] {
        quality.tones.sorted { $0.degree < $1.degree }
            .map { Pitch.spell(root: root, semitones: $0.semitones, degree: $0.degree) }
    }
    public func noteName(_ pitchClass: Int) -> String {
        for tone in quality.tones where (root + tone.semitones) % 12 == pitchClass {
            return Pitch.spell(root: root, semitones: tone.semitones, degree: tone.degree)
        }
        return Pitch.spelling[pitchClass]
    }

    /// Tones a voicing cannot leave out. Guitarists routinely drop a perfect
    /// fifth from chords of four or more notes.
    var requiredPitchClasses: Set<Int> {
        let dropFifth = quality.tones.count >= 4
        return Set(quality.tones.filter { !(dropFifth && $0.semitones == 7) }
            .map { (root + $0.semitones) % 12 })
    }
}

/// One way of holding the strings. nil = muted, 0 = open.
public struct Voicing: Hashable {
    public var frets: [Int?]
    public init(_ frets: [Int?]) { self.frets = frets }

    /// Compact form such as "x32010".
    public init(_ text: String) {
        frets = text.map { $0 == "x" ? nil : Int(String($0)) }
    }

    public static let open = Voicing("000000")

    /// Finds a place on the neck for each note, as near the nut as possible.
    public init(placing notes: [Int]) {
        frets = Array(repeating: nil, count: 6)
        for note in notes.sorted(by: >) {
            let free = frets.indices.filter { frets[$0] == nil && (0...Guitar.maxFret).contains(note - Guitar.openMidi[$0]) }
            if let string = free.max() { frets[string] = note - Guitar.openMidi[string] }
        }
    }

    public var midi: [Int?] {
        frets.enumerated().map { i, f in f.map { Guitar.openMidi[i] + $0 } }
    }
    public var text: String { frets.map { $0.map(String.init) ?? "x" }.joined(separator: " ") }
    public var pitchClasses: Set<Int> { Set(midi.compactMap { $0.map { $0 % 12 } }) }
    public var bass: Int? { midi.compactMap { $0 }.min().map { $0 % 12 } }
    public var lowestFret: Int? { frets.compactMap { $0 }.filter { $0 > 0 }.min() }

    public struct Fingering {
        /// Finger 1–4 per string, nil where nothing is pressed.
        public let fingers: [Int?]
        /// The strings covered by an index-finger barre.
        public let barre: ClosedRange<Int>?
    }

    /// A plausible left-hand fingering, or nil if it needs more than four fingers.
    public var fingering: Fingering? {
        let pressed = frets.indices.filter { (frets[$0] ?? 0) > 0 }
        guard let low = lowestFret else { return Fingering(fingers: Array(repeating: nil, count: 6), barre: nil) }
        var fingers: [Int?] = Array(repeating: nil, count: 6)
        var barre: ClosedRange<Int>?
        var rest = pressed
        var next = 1
        if pressed.count > 4 {
            let atLow = pressed.filter { frets[$0] == low }
            let range = atLow.first!...atLow.last!
            guard atLow.count > 1, range.allSatisfy({ (frets[$0] ?? 0) >= low }) else { return nil }
            barre = range
            atLow.forEach { fingers[$0] = 1 }
            rest = pressed.filter { frets[$0] != low }
            next = 2
        }
        guard rest.count <= 5 - next else { return nil }
        for s in rest.sorted(by: { (frets[$0]!, $0) < (frets[$1]!, $1) }) {
            fingers[s] = next
            next += 1
        }
        return Fingering(fingers: fingers, barre: barre)
    }
}

public enum ChordLibrary {
    /// The open shapes every beginner book teaches; always listed first.
    static let common: [String: String] = [
        "C": "x32010", "D": "xx0232", "E": "022100", "F": "133211", "G": "320003", "A": "x02220",
        "Dm": "xx0231", "Em": "022000", "Am": "x02210",
        "C7": "x32310", "D7": "xx0212", "E7": "020100", "G7": "320001", "A7": "x02020", "B7": "x21202",
        "Cmaj7": "x32000", "Dmaj7": "xx0222", "Emaj7": "021100", "Fmaj7": "xx3210",
        "Gmaj7": "320002", "Amaj7": "x02120",
        "Dm7": "xx0211", "Em7": "020000", "Am7": "x02010",
        "Dsus2": "xx0230", "Asus2": "x02200",
        "Dsus4": "xx0233", "Esus4": "022200", "Asus4": "x02230",
        "E5": "022xxx", "A5": "x022xx", "D5": "xx023x", "Cadd9": "x32030",
    ]

    /// The standard E- and A-shape barre chords for this chord, slid to its root.
    private static func barres(for chord: Chord) -> Set<Voicing> {
        var result: Set<Voicing> = []
        for (letter, root) in [("E", 4), ("A", 9)] {
            guard let text = common[letter + chord.quality.suffix] else { continue }
            let slide = (chord.root - root + 12) % 12
            for offset in [slide, slide + 12] where offset > 0 {
                let frets = Voicing(text).frets.map { $0.map { $0 + offset } }
                if frets.compactMap({ $0 }).max()! <= Guitar.maxFret { result.insert(Voicing(frets)) }
            }
        }
        return result
    }

    /// Playable shapes for a chord, at most one per neck position, low to high.
    /// `bass` asks for a different lowest note, as in C/E.
    public static func shapes(for chord: Chord, bass: Int? = nil) -> [Voicing] {
        let bass = bass ?? chord.root
        var result: [Voicing] = []
        if bass == chord.root, let text = common[Pitch.names[chord.root] + chord.quality.suffix] { result.append(Voicing(text)) }
        let standard = barres(for: chord)
        for position in 1...(Guitar.maxFret - 3) {
            if result.first?.lowestFret == position { continue }
            if let best = best(for: chord, bass: bass, position: position, standard: standard) { result.append(best) }
        }
        return result
    }

    private static func best(for chord: Chord, bass: Int, position: Int, standard: Set<Voicing>) -> Voicing? {
        let allowed = chord.pitchClasses
        let required = chord.requiredPitchClasses
        let minimum = chord.quality.tones.count == 2 ? 3 : 4
        let options: [[Int?]] = Guitar.openMidi.map { open in
            var list: [Int?] = [nil]
            if position == 1, allowed.contains(open % 12) { list.append(0) }
            for fret in position...(position + 3) where allowed.contains((open + fret) % 12) { list.append(fret) }
            return list
        }
        var best: (Double, Voicing)?

        func search(_ frets: [Int?]) {
            let s = frets.count
            if s == 6 {
                let shape = Voicing(frets)
                let sounding = frets.indices.filter { frets[$0] != nil }
                guard sounding.count >= minimum,
                      shape.lowestFret == position,
                      shape.bass == bass,
                      required.isSubset(of: shape.pitchClasses),
                      let hand = shape.fingering else { return }
                let used = Set(hand.fingers.compactMap { $0 }).count
                let top = frets.compactMap { $0 }.max()!
                let score = Double(used) + 1.5 * Double(6 - sounding.count) + Double(top - position)
                    + 2 * Double(allowed.subtracting(shape.pitchClasses).count)
                    - (standard.contains(shape) ? 10 : 0)
                if best == nil || score < best!.0 { best = (score, shape) }
                return
            }
            for option in options[s] {
                // Sounding strings must be adjacent so the shape can be strummed.
                if option != nil, s > 0, frets[s - 1] == nil, frets.contains(where: { $0 != nil }) { continue }
                search(frets + [option])
            }
        }
        search([])
        return best?.1
    }

    /// Every chord name that fits the sounding notes, most likely first.
    public static func identify(_ shape: Voicing) -> [(chord: Chord, name: String)] {
        identify(midi: shape.midi.compactMap { $0 })
    }
    public static func identify(midi: [Int]) -> [(chord: Chord, name: String)] {
        guard let bass = midi.min().map({ $0 % 12 }) else { return [] }
        let notes = Set(midi.map { $0 % 12 })
        var found: [(rank: Int, chord: Chord, name: String)] = []
        for root in 0..<12 where notes.contains(root) {
            for (i, quality) in ChordQuality.all.enumerated() {
                let chord = Chord(root: root, quality: quality)
                guard notes.isSubset(of: chord.pitchClasses),
                      chord.requiredPitchClasses.isSubset(of: notes) else { continue }
                let missing = chord.pitchClasses.count - notes.count
                let slash = root == bass ? "" : "/" + chord.noteName(bass)
                found.append(((root == bass ? 0 : 100) + missing * 200 + i, chord, chord.name + slash))
            }
        }
        return found.sorted { $0.rank < $1.rank }.map { ($0.chord, $0.name) }
    }
}

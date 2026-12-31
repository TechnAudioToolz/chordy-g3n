import Foundation

public enum Piano {
    /// Every key that can be played, C2 to C7. Middle C is 60.
    public static let range = 36...96
    /// How far the visible keys can be moved from their usual place.
    public static let octaves = -1...1
    /// The three octaves on screen: C3 to C6 unless moved.
    public static func keys(octave: Int = 0) -> ClosedRange<Int> { (48 + octave * 12)...(84 + octave * 12) }
    public static func isBlack(_ midi: Int) -> Bool { [1, 3, 6, 8, 10].contains(midi % 12) }

    public struct Hand: Hashable {
        public let name: String
        public let notes: [Int]
    }

    /// Root position, then the inversions, for one hand.
    public static func hands(for chord: Chord, octave: Int = 0) -> [Hand] {
        let root = keys(octave: octave).lowerBound + chord.root
        let tones = chord.quality.tones
        // A 9th sits an octave above the 2nd in root position.
        var hands = [Hand(name: "Root position", notes: tones
            .map { root + $0.semitones + ($0.degree == 9 ? 12 : 0) }.sorted())]
        let ordinals = ["1st", "2nd", "3rd"]
        let others = tones.filter { $0.degree != 1 && $0.degree != 9 }.sorted { $0.degree < $1.degree }
        for (i, tone) in others.enumerated() {
            let bass = root + tone.semitones
            let notes = tones.map { bass + ($0.semitones - tone.semitones + 12) % 12 }.sorted()
            hands.append(Hand(name: "\(ordinals[i]) inversion", notes: notes))
        }
        return hands
    }

    /// Suggested right-hand fingers (1 = thumb), or nil if one hand cannot
    /// reasonably cover the notes. `notes` must be sorted.
    public static func fingers(for notes: [Int]) -> [Int]? {
        guard let low = notes.first, let high = notes.last, high - low <= 14 else { return nil }
        let gaps = zip(notes.dropFirst(), notes).map { $0 - $1 }
        switch notes.count {
        case 2: return [1, gaps[0] <= 2 ? 2 : gaps[0] <= 4 ? 3 : gaps[0] <= 6 ? 4 : 5]
        case 3: return [1, gaps[0] - gaps[1] <= -2 ? 2 : gaps[0] - gaps[1] >= 3 ? 4 : 3, 5]
        case 4: return [1, 2, gaps[2] >= 3 ? 3 : 4, 5]
        case 5: return [1, 2, 3, 4, 5]
        default: return nil
        }
    }
}

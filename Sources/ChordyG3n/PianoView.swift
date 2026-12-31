import GuitarCore
import SwiftUI

@MainActor
final class PianoModel: ObservableObject {
    @Published private(set) var chord: Chord
    @Published private(set) var hands: [Piano.Hand]
    /// Highlighted keys as MIDI notes, low to high.
    @Published private(set) var notes: [Int]
    @Published var showsNotes = false
    /// Moves the visible keys, and the chord with them.
    @Published private(set) var octave = 0
    var keys: ClosedRange<Int> { Piano.keys(octave: octave) }
    @Published var style = PlayStyle()
    /// Keeps the chord repeating until it is stopped.
    @Published var loopRate = 1.0
    @Published var loops = false { didSet { if oldValue, !loops { Player.shared.endHold() } } }

    let instrument: ChordClip.Instrument

    /// The organ uses the same keyboard, hand positions and fingering as the piano.
    init(instrument: ChordClip.Instrument) {
        self.instrument = instrument
        let start = Chord(root: 0, quality: ChordQuality.all[0])
        let found = Piano.hands(for: start)
        chord = start
        hands = found
        notes = found[0].notes
    }

    var isLibraryHand: Bool { shownInversion != nil }
    /// Kept from chord to chord. 0 is root position.
    private(set) var inversion = 0
    /// Which position the notes are in, at any height; nil for chords built by hand.
    var shownInversion: Int? { hands.firstIndex(where: isShowing) }
    func isShowing(_ hand: Piano.Hand) -> Bool {
        guard hand.notes.count == notes.count, let shift = zip(notes, hand.notes).map(-).first, shift % 12 == 0 else { return false }
        return hand.notes.map { $0 + shift } == notes
    }
    private func inverted(by: Int) -> [Int]? { Piano.inverted(notes, chord: isLibraryHand ? chord : nil, by: by, in: keys) }
    func canInvert(by: Int) -> Bool { inverted(by: by) != nil }
    func invert(by: Int) {
        guard let next = inverted(by: by) else { return }
        notes = next
        inversion = shownInversion ?? inversion
        play()
    }
    /// The chord used for spelling notes and marking the root.
    var shown: Chord? { isLibraryHand ? chord : ChordLibrary.identify(midi: notes).first?.chord }

    func pick(root: Int? = nil, quality: ChordQuality? = nil) {
        choose(root: root, quality: quality)
        play()
    }
    func choose(root: Int?, quality: ChordQuality?) {
        chord = Chord(root: root ?? chord.root, quality: quality ?? chord.quality)
        hands = Piano.hands(for: chord, octave: octave)
        let near = Harmony.shared.smooth ? Piano.smoothest(chord, after: notes, in: keys) : nil
        notes = near ?? hands[min(inversion, hands.count - 1)].notes
    }
    /// Returns false at the end of the keyboard.
    @discardableResult
    func shiftOctave(by: Int) -> Bool {
        guard Piano.octaves.contains(octave + by) else { return false }
        octave += by
        hands = Piano.hands(for: chord, octave: octave)
        notes = notes.map { $0 + by * 12 }
        return true
    }
    func show(notes: [Int]) { self.notes = notes }
    func pick(_ hand: Piano.Hand) {
        notes = hand.notes
        inversion = shownInversion ?? 0
        play()
    }
    func press(_ key: Int) {
        if notes.contains(key) {
            notes.removeAll { $0 == key }
        } else {
            notes = (notes + [key]).sorted()
            if !loops { Player.shared.preview(note: key, on: instrument) }
        }
        if loops { play() } // the loop follows the chord as it is built
    }
    func clear() { notes = [] }
    func play() { Player.shared.preview(clip, loopRate: loops ? loopRate : nil) }
    var clip: ChordClip {
        isLibraryHand ? ChordClip(instrument: instrument, chord: chord, midi: notes, style: style)
            : ChordClip(instrument: instrument, name: chord.name, midi: notes, style: style)
    }
}

struct PianoView: View {
    @ObservedObject var model: PianoModel
    @ObservedObject private var harmony = Harmony.shared // note names follow the key

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChordPicker(current: model.chord, highlights: model.isLibraryHand, instrument: model.instrument, style: model.style, octave: model.octave, inversion: model.inversion) { model.pick(root: $0, quality: $1) }
            StylePicker(style: $model.style, loops: $model.loops, loopRate: $model.loopRate, play: model.play)
            ChordHeading(chord: model.isLibraryHand ? model.chord : nil, instrument: model.instrument, midi: model.notes, style: model.style,
                         emptyText: "Click some keys", playTitle: "Play",
                         octave: model.octave, shiftOctave: { if model.shiftOctave(by: $0) { model.play() } },
                         showsNotes: $model.showsNotes, clear: model.clear, play: model.play)
            Keyboard(model: model).frame(minHeight: 146, maxHeight: 300)
            VStack(alignment: .leading, spacing: 8) {
                WaysHeader(name: model.chord.name,
                           inversion: InversionControl(inversion: model.shownInversion, canGoDown: model.canInvert(by: -1), canGoUp: model.canInvert(by: 1),
                                                       arrowKeys: true, change: model.invert),
                           hint: "Click any key to build your own chord. Finger numbers are for the right hand; 1 is the thumb.",
                           shortHint: "Click any key to build your own chord. Finger 1 is the thumb.")
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(model.hands, id: \.self) { hand in
                            HandDiagram(hand: hand, keys: model.keys, root: model.chord.root, selected: model.isShowing(hand))
                                .chordCard(ChordClip(instrument: model.instrument, chord: model.chord, midi: hand.notes, style: model.style),
                                           name: model.chord.name(bass: hand.notes[0]), instrument: model.instrument, style: model.style,
                                           label: hand.name, selected: model.isShowing(hand)) { model.pick(hand) }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Where each key sits, for a keyboard of a given size.
struct KeyLayout {
    let size: CGSize
    let whiteKeys: [Int]
    let blackKeys: [Int]
    var white: Double { size.width / Double(whiteKeys.count) }

    init(size: CGSize, keys: ClosedRange<Int>) {
        self.size = size
        whiteKeys = keys.filter { !Piano.isBlack($0) }
        blackKeys = keys.filter(Piano.isBlack)
    }

    func frame(_ key: Int) -> CGRect {
        let whitesBelow = Double(whiteKeys.filter { $0 < key }.count)
        guard Piano.isBlack(key) else {
            return CGRect(x: whitesBelow * white, y: 0, width: white, height: size.height)
        }
        let width = white * 0.62
        return CGRect(x: whitesBelow * white - width / 2, y: 0, width: width, height: size.height * 0.62)
    }
}

struct Keyboard: View {
    @ObservedObject var model: PianoModel
    @ObservedObject private var harmony = Harmony.shared // note names follow the key
    @EnvironmentObject private var typing: KeyboardPlay
    private let footer = 22.0

    var body: some View {
        GeometryReader { geo in
            let layout = KeyLayout(size: CGSize(width: geo.size.width, height: geo.size.height - footer), keys: model.keys)
            ZStack(alignment: .topLeading) {
                // Black keys go last so they sit on top and take their own clicks.
                ForEach(layout.whiteKeys + layout.blackKeys, id: \.self) { key in
                    let frame = layout.frame(key)
                    PianoKey(black: Piano.isBlack(key), pressed: model.notes.contains(key), root: model.shown?.root == key % 12,
                             text: text(key), hint: typing.letter(forNote: key),
                             label: "\(name(key))\(key / 12 - 1)") { model.press(key) }
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX)
                }
                ForEach(layout.whiteKeys, id: \.self) { key in
                    let isC = key % 12 == 0
                    Text(key == 60 ? "Mid C" : isC ? "C\(key / 12 - 1)" : Pitch.names[key % 12])
                        .font(.system(size: 12, weight: isC ? .semibold : .regular))
                        .foregroundStyle(isC ? .white : Theme.muted)
                        .fixedSize()
                        .position(x: layout.frame(key).midX, y: geo.size.height - 8)
                        .accessibilityHidden(true)
                }
            }
        }
    }
    private func text(_ key: Int) -> String {
        guard let index = model.notes.firstIndex(of: key) else { return "" }
        if model.showsNotes { return name(key) }
        guard let fingers = Piano.fingers(for: model.notes) else { return "" }
        return String(fingers[index])
    }
    private func name(_ key: Int) -> String { model.shown?.noteName(key % 12) ?? Pitch.spelling[key % 12] }
}

struct PianoKey: View {
    let black: Bool
    let pressed: Bool
    let root: Bool
    let text: String
    /// The computer key that plays this one.
    var hint: String?
    let label: String
    let action: () -> Void
    @State private var hovering = false

    private var color: Color {
        if pressed { return root ? Theme.fiesta : Theme.surf }
        if black { return Color(white: hovering ? 0.3 : 0.11) }
        return Color(red: 0.95, green: 0.94, blue: 0.91).opacity(hovering ? 0.8 : 1)
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5)
        Button(action: action) {
            shape.fill(color)
                .overlay(shape.stroke(Theme.ink, lineWidth: black ? 2 : 1.5))
                .overlay(alignment: .bottom) {
                    let shown = text.isEmpty ? hint ?? "" : text
                    Text(shown)
                        .font(.system(size: text.isEmpty ? 12 : black ? 14 : 18, weight: text.isEmpty ? .medium : .bold))
                        .foregroundStyle(!text.isEmpty || pressed ? Theme.ink : black ? .white.opacity(0.65) : .black.opacity(0.5))
                        .padding(.bottom, 12)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }
}

/// Small keyboard showing one position of a chord.
struct HandDiagram: View {
    let hand: Piano.Hand
    let keys: ClosedRange<Int>
    let root: Int
    let selected: Bool

    var body: some View {
        VStack(spacing: 7) {
            Canvas { context, size in
                let layout = KeyLayout(size: size, keys: keys)
                for key in layout.whiteKeys + layout.blackKeys {
                    let black = Piano.isBlack(key)
                    let color = hand.notes.contains(key) ? (key % 12 == root ? Theme.fiesta : Theme.surf)
                        : Color(white: black ? 0.11 : 0.9)
                    let path = Path(layout.frame(key))
                    context.fill(path, with: .color(color))
                    context.stroke(path, with: .color(Theme.ink), lineWidth: 0.75)
                }
            }
            .frame(width: 220, height: 66)
            Text(hand.name).font(.system(size: 12)).foregroundStyle(selected ? .white : Theme.muted)
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Theme.surf : .clear, lineWidth: 2))
        .contentShape(Rectangle())
    }
}

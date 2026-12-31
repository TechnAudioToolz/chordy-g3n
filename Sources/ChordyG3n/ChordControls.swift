import GuitarCore
import SwiftUI

/// Root and chord-type buttons, shared by the guitar and piano screens.
struct ChordPicker: View {
    /// The last chord picked; dragging a root keeps its type and the reverse.
    let current: Chord
    /// False while the player is building their own, so nothing is highlighted.
    let highlights: Bool
    let instrument: ChordClip.Instrument
    let style: PlayStyle
    var octave = 0
    var inversion = 0
    let pick: (Int?, ChordQuality?) -> Void
    @EnvironmentObject private var typing: KeyboardPlay
    @ObservedObject private var harmony = Harmony.shared

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                if let key = harmony.key {
                    ForEach(Array(key.degrees.enumerated()), id: \.offset) { _, degree in
                        let chord = degree.chord
                        choice("\(degree.numeral)  \(chord.name)", chord, selected: current.root == chord.root, hint: typing.letter(forRoot: chord.root)) { pick(chord.root, chord.quality) }
                    }
                    ForEach(key.outside, id: \.self) { root in
                        choice(Pitch.spelling[root], Chord(root: root, quality: current.quality), selected: current.root == root, minWidth: 0, fits: false,
                               hint: typing.letter(forRoot: root)) { pick(root, nil) }
                    }
                } else {
                    ForEach(0..<12, id: \.self) { root in
                        choice(Pitch.spelling[root], Chord(root: root, quality: current.quality), selected: current.root == root,
                               hint: typing.letter(forRoot: root)) { pick(root, nil) }
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 6) {
                ForEach(Array(ChordQuality.all.enumerated()), id: \.element) { index, quality in
                    let chord = Chord(root: current.root, quality: quality)
                    choice(quality.label, chord, selected: current.quality == quality, fits: harmony.key?.contains(chord) ?? true,
                           hint: typing.label(forQuality: index)) { pick(nil, quality) }
                }
            }
        }
    }

    private func choice(_ title: String, _ chord: Chord, selected: Bool, minWidth: CGFloat = 40, fits: Bool = true, hint: String?,
                        action: @escaping () -> Void) -> some View {
        ChordChoice(title: title, selected: highlights && selected, minWidth: minWidth, chord: chord, instrument: instrument,
                    style: style, octave: octave, inversion: inversion, smooth: harmony.smooth, hint: hint, action: action)
            .opacity(fits || (highlights && selected) ? 1 : 0.4)
            .help(fits ? "" : "Not in this key, but you can still use it")
    }
}

/// Looks like a ChoiceButton, but can also be dragged into the sequencer.
private struct ChordChoice: View {
    let title: String
    let selected: Bool
    let minWidth: CGFloat
    let chord: Chord
    let instrument: ChordClip.Instrument
    let style: PlayStyle
    let octave: Int
    let inversion: Int
    let smooth: Bool
    let hint: String?
    let action: () -> Void
    @State private var hovering = false

    private var clip: ChordClip {
        var clip = ChordClip(chord: chord, instrument: instrument, style: style, octave: octave, inversion: inversion)
        clip.smooth = smooth
        return clip
    }

    var body: some View {
        ChoiceLabel(title: title, selected: selected, minWidth: minWidth, hovering: hovering)
            .overlay(alignment: .topTrailing) {
                if let hint {
                    Text(hint).font(.system(size: 10, weight: .medium))
                        .foregroundStyle(selected ? Theme.ink.opacity(0.7) : Theme.muted)
                        .padding(.trailing, 6).padding(.top, 3)
                }
            }
            .onHover { hovering = $0 }
            // The notes are worked out only when a drag starts.
            .chordCard(clip, name: chord.name, instrument: instrument, style: style,
                       label: title, selected: selected, action: action)
    }
}

/// Chord name and notes on the left, display and playback controls on the right.
struct ChordHeading: View {
    /// The chosen chord; nil means name whatever `midi` contains.
    let chord: Chord?
    let instrument: ChordClip.Instrument
    let midi: [Int]
    let style: PlayStyle
    let emptyText: String
    let playTitle: String
    /// Set for keyboards, whose keys can be moved up and down.
    var octave: Int?
    var shiftOctave: (Int) -> Void = { _ in }
    @Binding var showsNotes: Bool
    let clear: () -> Void
    let play: () -> Void
    @ObservedObject private var harmony = Harmony.shared // note names follow the key

    var body: some View {
        let matches = ChordLibrary.identify(midi: midi)
        let title = chord?.name(bass: midi.min()) ?? matches.first?.name ?? "No chord name"
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                if midi.isEmpty {
                    Text(title).font(.system(size: 40, weight: .bold))
                } else {
                    dragTitle(title, matches.isEmpty && chord == nil)
                }
                Text(detail(title, matches)).font(.system(size: 14)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer()
            if let octave { OctaveControl(octave: octave, shift: shiftOctave) }
            HStack(spacing: 6) {
                Circle().fill(Theme.fiesta).frame(width: 10)
                Text("Root note").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .fixedSize()
            HStack(spacing: 6) {
                ChoiceButton(title: "Fingers", selected: !showsNotes) { showsNotes = false }
                ChoiceButton(title: "Notes", selected: showsNotes) { showsNotes = true }
            }
            ChoiceButton(title: "Clear", selected: false, action: clear)
            Button(action: play) {
                Label(playTitle, systemImage: "play.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 16).frame(height: 32)
                    .background(Theme.fiesta, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            .help("\(playTitle) (Space)")
        }
    }

    /// The name doubles as a handle, so chords built by hand can be dragged too.
    private func dragTitle(_ title: String, _ unnamed: Bool) -> some View {
        let clip = chord.map { ChordClip(instrument: instrument, chord: $0, midi: midi, style: style) }
            ?? ChordClip(instrument: instrument, name: unnamed ? "Custom" : title, midi: midi, style: style)
        return HStack(spacing: 10) {
            Text(title).font(.system(size: 40, weight: .bold))
            Image(systemName: "line.3.horizontal").font(.system(size: 16)).foregroundStyle(Theme.muted)
        }
        .contentShape(Rectangle())
        .draggable(clip) { ClipTile(clip: clip).frame(width: 60, height: 60) }
        .help("Drag into the sequencer, or out to Finder or a music app as a MIDI file")
    }

    private func detail(_ title: String, _ matches: [(chord: Chord, name: String)]) -> String {
        if let shown = chord ?? matches.first?.chord {
            var text = "Notes: " + shown.noteNames.joined(separator: "  ")
            let others = matches.map(\.name).filter { $0 != title && !$0.hasPrefix(title + "/") }.prefix(3)
            if !others.isEmpty { text += "     Also: " + others.joined(separator: ", ") }
            return text
        }
        let notes = Set(midi.map { $0 % 12 }).sorted().map { Pitch.spelling[$0] }
        return notes.isEmpty ? emptyText : "Notes: " + notes.joined(separator: "  ")
    }
}

struct WaysHeader: View {
    let name: String
    let inversion: InversionControl
    /// Steps through the ways to play, where there are more than the inversions.
    var step: ((Int) -> Void)?
    let hint: String
    let shortHint: String

    var body: some View {
        HStack(spacing: 10) {
            Text("Ways to play \(name)").font(.system(size: 14, weight: .semibold)).lineLimit(1)
            inversion.padding(.leading, 6)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                Text(hint).fixedSize()
                Text(shortHint).fixedSize()
                Color.clear.frame(width: 0, height: 1)
            }
            .font(.system(size: 12)).foregroundStyle(Theme.muted)
            if let step {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: []).accessibilityLabel("Previous way to play")
                Button { step(1) } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: []).accessibilityLabel("Next way to play")
            }
        }
    }
}

/// Moves the keyboard and its chord up or down an octave.
struct OctaveControl: View {
    let octave: Int
    let shift: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text("Octave").font(.system(size: 14, weight: .medium))
            button("−", -1, "Octave down")
            Text(octave == 0 ? "0" : octave > 0 ? "+\(octave)" : "−\(-octave)")
                .font(.system(size: 14, weight: .medium).monospacedDigit()).frame(width: 24)
                .accessibilityLabel("Octave \(octave)")
            button("+", 1, "Octave up")
        }
        .fixedSize()
    }
    private func button(_ title: String, _ by: Int, _ label: String) -> some View {
        let possible = Piano.octaves.contains(octave + by)
        return ChoiceButton(title: title, selected: false) { shift(by) }
            .disabled(!possible)
            .opacity(possible ? 1 : 0.45)
            .accessibilityLabel(label)
            .help("\(label) (\(by < 0 ? "Z" : "X") while playing from the computer keyboard)")
    }
}

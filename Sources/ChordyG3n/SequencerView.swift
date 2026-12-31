import GuitarCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let chordClip = UTType(exportedAs: "local.chordyg3n.chord-clip")
}

/// A chord that can be dragged into the sequencer. It keeps its instrument.
struct ChordClip: Codable, Hashable, Transferable {
    enum Instrument: String, Codable { case guitar, piano, organ }
    let instrument: Instrument
    var name: String
    let midi: [Int]
    var style = PlayStyle()
    /// The square it was dragged from, if any.
    var from: Int?
    /// Which chord this is, unless it was built by hand.
    var root: Int?
    var quality: String?
    /// Revoiced on landing, to sit close to the chord before it.
    var smooth = false

    var chord: Chord? {
        guard let root, let quality = ChordQuality.all.first(where: { $0.label == quality }) else {
            return ChordLibrary.identify(midi: midi).first?.chord
        }
        return Chord(root: root, quality: quality)
    }
    /// The chord with its name written for the song's key.
    var spelled: ChordClip {
        var clip = self
        if let chord = root == nil ? nil : chord { clip.name = chord.name(bass: midi.min()) }
        else if let match = ChordLibrary.identify(midi: midi).first { clip.name = match.name }
        return clip
    }
    /// The same chord with other notes, renamed if the lowest one changes.
    func revoiced(_ notes: [Int]) -> ChordClip {
        guard let chord else { return ChordClip(instrument: instrument, name: name, midi: notes, style: style) }
        return ChordClip(instrument: instrument, chord: chord, midi: notes, style: style)
    }
    func inverted(by: Int) -> ChordClip? {
        if instrument == .guitar {
            guard let chord else { return nil }
            return ChordLibrary.inverted(midi, chord: chord, by: by).map { revoiced($0.midi.compactMap { $0 }) }
        }
        return Piano.inverted(midi, chord: chord, by: by, in: Piano.range).map(revoiced)
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .chordClip)
        // Outside the app it is a MIDI file, handed over the way Finder does, which
        // is what music apps accept.
        ProxyRepresentation(exporting: { (clip: ChordClip) in try clip.midiFile() })
    }

    /// Saves the chord, played in its style for a bar (or its whole pattern, if longer).
    func midiFile() throws -> URL {
        let ticks = max(4 * Pattern.ticksPerBeat, Pattern(style, notes: midi).cycle ?? 0)
        let beats = (ticks + Pattern.ticksPerBeat - 1) / Pattern.ticksPerBeat
        var squares = [MidiFile.Square?](repeating: nil, count: beats)
        squares[0] = .init(notes: midi, style: style)
        let title = (name.isEmpty ? "Chord" : name) + (style.mode == .block ? "" : " " + style.mode.rawValue)
        return try MidiFile.data(squares: squares, tempo: Player.sequencer.tempo).savedForDragging(as: title)
    }
}

/// The whole sequence, dragged out of the app as one MIDI file.
struct SequenceDrag: Transferable {
    let midi: Data

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (drag: SequenceDrag) in try drag.midi.savedForDragging(as: "Chords") })
    }
}

extension Data {
    /// Saves a MIDI file for another app to pick up.
    func savedForDragging(as name: String) throws -> URL {
        // Its own folder, so an earlier drag still in use elsewhere is never overwritten.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Chordy G3n/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-") + ".mid")
        try write(to: url)
        return url
    }
}

extension ChordClip {
    init(instrument: Instrument, chord: Chord, midi: [Int], style: PlayStyle) {
        self.init(instrument: instrument, name: chord.name(bass: midi.min()), midi: midi, style: style,
                  root: chord.root, quality: chord.quality.label)
    }
    /// The first way to play a chord on an instrument, in an inversion if it has it.
    init(chord: Chord, instrument: Instrument, style: PlayStyle = PlayStyle(), octave: Int = 0, inversion: Int = 0) {
        let inversion = min(inversion, chord.bassNotes.count - 1)
        let midi = instrument == .guitar
            ? (ChordLibrary.shapes(for: chord, inversion: inversion).first ?? ChordLibrary.shapes(for: chord)[0]).midi.compactMap { $0 }
            : Piano.hands(for: chord, octave: octave)[inversion].notes
        self.init(instrument: instrument, chord: chord, midi: midi, style: style)
    }
}

@MainActor
final class SequencerModel: ObservableObject {
    static let tempos = 40.0...220.0
    @Published private(set) var squares = [ChordClip?](repeating: nil, count: Sequencer.count)
    @Published private(set) var current: Int?
    @Published var tempo = 120.0 { didSet { Player.shared.tempo = tempo } }

    static let lengths = [4, 8, 12, 16]
    /// Squares in use. Chords beyond them are kept, but not played or exported.
    @Published var length = Sequencer.count { didSet { sequencer.setLength(length) } }
    /// Called when Play or Stop is pressed, so chords looping above can end.
    var onPlayOrStop: () -> Void = {}

    private let sequencer = Player.shared.sequencer
    private var timer: Timer?
    var isPlaying: Bool { current != nil }
    var isEmpty: Bool { squares.allSatisfy { $0 == nil } }
    var canExport: Bool { squares.prefix(length).contains { $0 != nil } }

    func drop(_ clip: ChordClip, on index: Int) {
        var clip = clip
        let from = clip.from
        clip.from = nil
        guard from != index else { return }
        // Dragging between squares moves the chord, swapping if the target is full.
        if let from { put(squares[index], at: from) }
        if clip.smooth { clip = follow(clip, at: index) }
        clip.smooth = false
        put(clip, at: index)
    }
    /// Voices a chord close to the one before it on the same instrument.
    private func follow(_ clip: ChordClip, at index: Int) -> ChordClip {
        guard let last = squares[..<index].compactMap({ $0 }).last(where: { $0.instrument == clip.instrument }),
              let chord = clip.chord else { return clip }
        let notes = clip.instrument == .guitar
            ? ChordLibrary.nearest(ChordLibrary.shapes(for: chord), to: last.midi)?.midi.compactMap { $0 }
            : Piano.smoothest(chord, after: last.midi, in: Piano.range)
        return notes.map(clip.revoiced) ?? clip
    }
    /// Moves a square to its next inversion and plays it.
    func invert(at index: Int, by: Int) {
        guard let clip = squares[index]?.inverted(by: by) else { return }
        put(clip, at: index)
        if !isPlaying { Player.shared.preview(clip) }
    }
    func remove(at index: Int) { put(nil, at: index) }
    func clear() { squares.indices.forEach(remove) }
    func load(_ clips: [ChordClip?]) { for i in squares.indices { put(clips[i], at: i) } }

    var midi: Data { MidiFile.data(squares: squares.prefix(length).map { $0.map { .init(notes: $0.midi, style: $0.style) } }, tempo: tempo) }

    func exportMidi() {
        let panel = NSSavePanel()
        panel.title = "Export MIDI"
        panel.nameFieldStringValue = "Chords.mid"
        panel.allowedContentTypes = [.midi]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try midi.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }

    private func put(_ clip: ChordClip?, at index: Int) {
        squares[index] = clip
        sequencer.set(clip.map { Player.shared.part(for: $0) }, at: index)
    }

    func play() {
        guard Player.shared.startEngine() else { return }
        onPlayOrStop()
        sequencer.setLength(length)
        sequencer.start()
        current = 0
        timer?.invalidate()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let step = self.sequencer.currentStep
                if self.current != step { self.current = step }
            }
        }
        // Common modes keep the highlight moving during drags.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    /// Stops the loop and anything else still sounding.
    func stop() {
        timer?.invalidate()
        timer = nil
        onPlayOrStop()
        Player.shared.silence()
        current = nil
    }
}

struct SequencerView: View {
    @ObservedObject var model: SequencerModel
    var song: SongStore?
    @ObservedObject var effects: EffectsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Squares").font(.system(size: 14, weight: .medium))
                HStack(spacing: 4) {
                    ForEach(SequencerModel.lengths, id: \.self) { count in
                        let selected = model.length == count
                        Button { model.length = count } label: {
                            Text("\(count)").font(.system(size: 13, weight: .medium))
                                .foregroundStyle(selected ? Theme.ink : .white)
                                .frame(width: 40, height: 26)
                                .background(selected ? Theme.surf : Theme.panel, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(count) squares")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .help("How many squares play before starting over")
                Spacer(minLength: 0)
                if let song {
                    SongControls(store: song)
                    Spacer(minLength: 0)
                }
                Text("Drag chords into the squares, or out of the app as MIDI").lineLimit(1).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                control("Play", "play.fill", active: model.isPlaying, action: model.play)
                    .keyboardShortcut(.return, modifiers: [])
                    .help("Play from the first square (Return)")
                control("Stop", "stop.fill", active: false, action: model.stop)
                    .keyboardShortcut(.escape, modifiers: [])
                    .help("Stop all sound (Escape)")
                Text("Tempo").font(.system(size: 14, weight: .medium)).fixedSize().padding(.leading, 6)
                Slider(value: $model.tempo, in: SequencerModel.tempos)
                    .tint(Theme.surf).frame(width: 90)
                    .accessibilityLabel("Tempo")
                Text("\(Int(model.tempo.rounded())) BPM")
                    .font(.system(size: 14).monospacedDigit()).fixedSize().frame(width: 66, alignment: .leading)
                EffectsView(model: effects).padding(.leading, 6)
                Spacer(minLength: 0)
                ExportButton(model: model)
                ChoiceButton(title: "Clear squares", selected: false, action: model.clear)
                    .fixedSize()
                    .disabled(model.isEmpty)
                    .opacity(model.isEmpty ? 0.45 : 1)
            }
            HStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { bar in
                    HStack(spacing: 5) {
                        ForEach(0..<4, id: \.self) { beat in
                            Square(model: model, index: bar * 4 + beat)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.25))
    }

    private func control(_ title: String, _ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? Theme.ink : .white)
                .fixedSize()
                .padding(.horizontal, 14).frame(height: 32)
                .background(active ? Theme.surf : Theme.panel, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Click to save the sequence, or drag it out. Buttons on macOS swallow drags, so
/// this is a tap gesture instead.
private struct ExportButton: View {
    @ObservedObject var model: SequencerModel
    @State private var hovering = false

    var body: some View {
        let label = ChoiceLabel(title: "Export MIDI", selected: false, minWidth: 0, hovering: hovering && model.canExport).fixedSize()
        if model.canExport {
            label
                .onHover { hovering = $0 }
                .onTapGesture(perform: model.exportMidi)
                .draggable(SequenceDrag(midi: model.midi)) {
                    Label("Chords.mid", systemImage: "music.note.list")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                        .padding(8).background(Theme.surf, in: RoundedRectangle(cornerRadius: 7))
                }
                .help("Click to save the squares as a MIDI file, or drag this to Finder or a music app")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Export MIDI")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, model.exportMidi)
        } else {
            label.opacity(0.45).help("Add a chord to the squares first")
        }
    }
}

/// One beat of the sequencer.
private struct Square: View {
    @ObservedObject var model: SequencerModel
    @ObservedObject private var harmony = Harmony.shared // note names follow the key
    let index: Int
    @State private var targeted = false
    @State private var hovering = false

    var body: some View {
        let playing = model.current == index
        let clip = model.squares[index]?.spelled
        ZStack {
            if let clip {
                var moving = clip
                let _ = moving.from = index
                ClipTile(clip: clip)
                    .contentShape(Rectangle())
                    .onTapGesture { Player.shared.preview(clip) }
                    .draggable(moving) { ClipTile(clip: clip).frame(width: 60, height: 60) }
                    .contextMenu {
                        Button("Inversion up") { model.invert(at: index, by: 1) }
                        Button("Inversion down") { model.invert(at: index, by: -1) }
                        Divider()
                        Button("Remove") { model.remove(at: index) }
                    }
                    .overlay(alignment: .leading) {
                        if hovering {
                            VStack {
                                arrow("chevron.up.circle.fill", "Inversion up", 1)
                                Spacer(minLength: 0)
                                arrow("chevron.down.circle.fill", "Inversion down", -1)
                            }
                            .padding(3)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if hovering {
                            Button { model.remove(at: index) } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(.white, Theme.ink)
                                    .padding(3)
                            }
                            .buttonStyle(.plain)
                            .help("Remove")
                        }
                    }
            } else {
                RoundedRectangle(cornerRadius: 7).fill(Theme.panel)
                Text("\(index + 1)").font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 76)
        .opacity(index < model.length ? 1 : 0.3)
        .overlay(RoundedRectangle(cornerRadius: 7)
            .stroke(playing || targeted ? Theme.surf : .clear, lineWidth: 3))
        .onHover { hovering = $0 }
        .dropDestination(for: ChordClip.self) { clips, _ in
            guard let clip = clips.first else { return false }
            model.drop(clip, on: index)
            return true
        } isTargeted: { targeted = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Square \(index + 1), " + (clip.map { "\($0.name) \($0.instrument.rawValue), \($0.style.mode.rawValue)" } ?? "empty") + (index < model.length ? "" : ", not in use"))
    }

    private func arrow(_ icon: String, _ label: String, _ by: Int) -> some View {
        Button { model.invert(at: index, by: by) } label: {
            Image(systemName: icon).font(.system(size: 16)).foregroundStyle(.white, Theme.ink)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Wood for guitar chords, ivory for piano, plum for organ.
struct ClipTile: View {
    let clip: ChordClip

    var body: some View {
        let (icon, color): (String, Color) = switch clip.instrument {
        case .guitar: ("guitars.fill", Color(red: 0.45, green: 0.28, blue: 0.20))
        case .piano: ("pianokeys", Color(red: 0.95, green: 0.94, blue: 0.91))
        case .organ: ("pianokeys.inverse", Color(red: 0.42, green: 0.25, blue: 0.52))
        }
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                if let symbol = clip.style.mode.symbol { Image(systemName: symbol) }
            }
            .font(.system(size: 13))
            Text(clip.name).font(.system(size: 15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(clip.instrument == .piano ? Theme.ink : .white)
        .background(color, in: RoundedRectangle(cornerRadius: 7))
    }
}

extension View {
    /// A card that plays when clicked and can be dragged into the sequencer.
    /// Buttons on macOS swallow drags, so this is a tap gesture instead.
    func chordCard(_ clip: @autoclosure @escaping () -> ChordClip, name: String, instrument: ChordClip.Instrument, style: PlayStyle, label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        onTapGesture(perform: action)
            .draggable(clip()) {
                ClipTile(clip: ChordClip(instrument: instrument, name: name, midi: [], style: style)).frame(width: 60, height: 60)
            }
            .help("Click to play. Drag into the sequencer, or out to Finder or a music app as a MIDI file")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
    }
}

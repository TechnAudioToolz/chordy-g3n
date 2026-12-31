import GuitarCore
import SwiftUI

@MainActor
final class ChordModel: ObservableObject {
    @Published private(set) var chord: Chord
    @Published private(set) var shapes: [Voicing]
    @Published private(set) var shape: Voicing
    @Published var showsNotes = false
    /// Kept from chord to chord. 0 is root position.
    private(set) var inversion = 0
    /// Only for playing from the computer keyboard.
    private(set) var octave = 0
    @Published var style = PlayStyle()
    /// Keeps the chord repeating until it is stopped.
    @Published var loopRate = 1.0
    @Published var loops = false { didSet { if oldValue, !loops { Player.shared.endHold() } } }

    init() {
        let start = Chord(root: 0, quality: ChordQuality.all[0])
        let found = ChordLibrary.shapes(for: start)
        chord = start
        shapes = found
        shape = found[0]
    }

    /// True while the board shows one of the listed shapes, not one the player built.
    var isLibraryShape: Bool { shapes.contains(shape) }
    var matches: [(chord: Chord, name: String)] { ChordLibrary.identify(shape) }
    /// The chord used for spelling notes and marking the root.
    var shown: Chord? { isLibraryShape ? chord : matches.first?.chord }

    func pick(root: Int? = nil, quality: ChordQuality? = nil) {
        choose(root: root, quality: quality)
        strum()
    }
    func choose(root: Int?, quality: ChordQuality?) {
        chord = Chord(root: root ?? chord.root, quality: quality ?? chord.quality)
        let last = shape
        load(inversion: min(inversion, chord.bassNotes.count - 1))
        shape = shapes[0]
        if Harmony.shared.smooth, last.midi.contains(where: { $0 != nil }) {
            shape = shapes.min { abs($0.neckPosition - last.neckPosition) < abs($1.neckPosition - last.neckPosition) }!
        }
    }
    /// Lists the shapes for an inversion, or root position if it has none.
    private func load(inversion: Int) {
        shapes = ChordLibrary.shapes(for: chord, inversion: inversion)
        if shapes.isEmpty { shapes = ChordLibrary.shapes(for: chord) }
    }
    /// Which of the chord's notes is lowest; nil for shapes built by hand.
    var shownInversion: Int? { isLibraryShape ? shape.bass.flatMap { chord.bassNotes.firstIndex(of: $0) } : nil }
    func canInvert(by: Int) -> Bool { shownInversion.map { chord.bassNotes.indices.contains($0 + by) } ?? false }
    func invert(by: Int) {
        guard canInvert(by: by), let now = shownInversion else { return }
        inversion = now + by
        let notes = shape.midi.compactMap { $0 }
        load(inversion: inversion)
        shape = ChordLibrary.nearest(shapes, to: notes)!
        strum()
    }
    @discardableResult
    func shiftOctave(by: Int) -> Bool {
        guard (-1...1).contains(octave + by) else { return false }
        octave += by
        return true
    }
    func show(notes: [Int]) { shape = Voicing(placing: notes) }
    func pick(shape: Voicing) {
        self.shape = shape
        strum()
    }
    func step(_ by: Int) {
        let now = shapes.firstIndex(of: shape) ?? (by > 0 ? -1 : 0)
        pick(shape: shapes[(now + by + shapes.count) % shapes.count])
    }
    func press(string: Int, fret: Int) {
        if fret == 0 {
            shape.frets[string] = shape.frets[string] == 0 ? nil : 0
        } else {
            shape.frets[string] = shape.frets[string] == fret ? 0 : fret
        }
        if loops { return strum() }
        if let midi = shape.midi[string] { Player.shared.preview(note: midi, on: .guitar) }
    }
    func clear() { shape = .open }
    func strum() { Player.shared.preview(clip, loopRate: loops ? loopRate : nil) }
    var clip: ChordClip {
        let midi = shape.midi.compactMap { $0 }
        return isLibraryShape ? ChordClip(instrument: .guitar, chord: chord, midi: midi, style: style)
            : ChordClip(instrument: .guitar, name: chord.name, midi: midi, style: style)
    }
}

struct ChordView: View {
    @ObservedObject var model: ChordModel
    @ObservedObject private var harmony = Harmony.shared // note names follow the key

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChordPicker(current: model.chord, highlights: model.isLibraryShape, instrument: .guitar, style: model.style, inversion: model.inversion) { model.pick(root: $0, quality: $1) }
            StylePicker(style: $model.style, loops: $model.loops, loopRate: $model.loopRate, play: model.strum)
            ChordHeading(chord: model.isLibraryShape ? model.chord : nil, instrument: .guitar, midi: model.shape.midi.compactMap { $0 }, style: model.style,
                         emptyText: "Every string is muted", playTitle: "Play",
                         showsNotes: $model.showsNotes, clear: model.clear, play: model.strum)
            Fretboard(model: model).frame(minHeight: 146, maxHeight: 300)
            shapeList
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var shapeList: some View {
        VStack(alignment: .leading, spacing: 8) {
            WaysHeader(name: model.chord.name(bass: model.shapes[0].bass),
                       inversion: InversionControl(inversion: model.shownInversion, canGoDown: model.canInvert(by: -1), canGoUp: model.canInvert(by: 1),
                                                   arrowKeys: false, change: model.invert),
                       step: model.step,
                       hint: "Click any fret to build your own chord. Click a string's O or X to open or mute it.",
                       shortHint: "Click any fret to build your own chord.")
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(model.shapes, id: \.self) { shape in
                        ChordDiagram(shape: shape, selected: shape == model.shape)
                            .chordCard(ChordClip(instrument: .guitar, chord: model.chord, midi: shape.midi.compactMap { $0 }, style: model.style),
                                       name: model.chord.name(bass: shape.bass), instrument: .guitar, style: model.style,
                                       label: "Shape \(shape.text)", selected: shape == model.shape) { model.pick(shape: shape) }
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }
}

/// Small vertical chord box, as printed in songbooks.
struct ChordDiagram: View {
    let shape: Voicing
    let selected: Bool

    var body: some View {
        let pressed = shape.frets.compactMap { $0 }.filter { $0 > 0 }
        let first = (pressed.max() ?? 0) <= 4 ? 1 : (pressed.min() ?? 1)
        VStack(spacing: 5) {
            Canvas { context, size in
                let left = 22.0, top = 14.0
                let dx = (size.width - left - 8) / 5, dy = (size.height - top - 3) / 4
                var grid = Path()
                for s in 0..<6 {
                    grid.move(to: CGPoint(x: left + Double(s) * dx, y: top))
                    grid.addLine(to: CGPoint(x: left + Double(s) * dx, y: top + 4 * dy))
                }
                for f in 0...4 {
                    grid.move(to: CGPoint(x: left, y: top + Double(f) * dy))
                    grid.addLine(to: CGPoint(x: left + 5 * dx, y: top + Double(f) * dy))
                }
                context.stroke(grid, with: .color(.white.opacity(0.4)))
                if first == 1 {
                    context.fill(Path(CGRect(x: left - 0.5, y: top - 2, width: 5 * dx + 1, height: 3)), with: .color(.white))
                } else {
                    context.draw(Text("\(first)").font(.system(size: 11)).foregroundColor(Theme.muted),
                                 at: CGPoint(x: 9, y: top + dy / 2))
                }
                if let barre = shape.fingering?.barre, let low = shape.lowestFret {
                    let y = top + (Double(low - first) + 0.5) * dy
                    var bar = Path()
                    bar.move(to: CGPoint(x: left + Double(barre.lowerBound) * dx, y: y))
                    bar.addLine(to: CGPoint(x: left + Double(barre.upperBound) * dx, y: y))
                    context.stroke(bar, with: .color(Theme.surf), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                }
                for (s, fret) in shape.frets.enumerated() {
                    let x = left + Double(s) * dx
                    if let fret, fret > 0 {
                        let y = top + (Double(fret - first) + 0.5) * dy
                        context.fill(Path(ellipseIn: CGRect(x: x - 4.5, y: y - 4.5, width: 9, height: 9)), with: .color(Theme.surf))
                    } else {
                        context.draw(Text(fret == nil ? "×" : "○").font(.system(size: 10)).foregroundColor(Theme.muted),
                                     at: CGPoint(x: x, y: 5))
                    }
                }
            }
            .frame(width: 96, height: 84)
            Text(shape.text).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.muted)
        }
        .padding(8)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Theme.surf : .clear, lineWidth: 2))
        .contentShape(Rectangle())
    }
}

/// The neck as the player sees it: nut on the left, high E on top.
struct Fretboard: View {
    @ObservedObject var model: ChordModel
    @ObservedObject private var harmony = Harmony.shared // note names follow the key
    private let gutter = 74.0
    private let footer = 22.0

    var body: some View {
        GeometryReader { geo in
            let board = CGRect(x: gutter, y: 0, width: geo.size.width - gutter, height: geo.size.height - footer)
            let row = board.height / 6
            ZStack {
                Canvas { context, _ in draw(context, board: board) }.accessibilityHidden(true)
                if let barre = model.shape.fingering?.barre, let low = model.shape.lowestFret {
                    Capsule().fill(Theme.surf.opacity(0.45))
                        .frame(width: 16, height: row * Double(barre.count - 1))
                        .position(x: center(low, board),
                                  y: (Double(5 - barre.upperBound) + Double(barre.count) / 2) * row)
                }
                ForEach(0..<6, id: \.self) { string in
                    let y = (Double(5 - string) + 0.5) * row
                    Text(Guitar.stringNames[string])
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.muted)
                        .position(x: 12, y: y)
                    ForEach(0...Guitar.maxFret, id: \.self) { fret in
                        FretCell(content: content(string, fret), label: label(string, fret)) {
                            model.press(string: string, fret: fret)
                        }
                        .frame(width: fret == 0 ? 38 : wire(fret, board) - wire(fret - 1, board), height: row)
                        .position(x: fret == 0 ? 46 : center(fret, board), y: y)
                    }
                }
            }
        }
    }

    /// Real fret spacing: each fret shortens the string by a twelfth of an octave.
    private func wire(_ fret: Int, _ board: CGRect) -> Double {
        let full = 1 - pow(2, -Double(Guitar.maxFret) / 12)
        return board.minX + board.width * (1 - pow(2, -Double(fret) / 12)) / full
    }
    private func center(_ fret: Int, _ board: CGRect) -> Double { (wire(fret, board) + wire(fret - 1, board)) / 2 }

    private func content(_ string: Int, _ fret: Int) -> FretCell.Content {
        let held = model.shape.frets[string]
        if held == nil { return fret == 0 ? .muted : .empty }
        guard held == fret, let midi = model.shape.midi[string] else { return .empty }
        let note = model.shown?.noteName(midi % 12) ?? Pitch.spelling[midi % 12]
        let isRoot = model.shown?.root == midi % 12
        if fret == 0 { return .open(model.showsNotes ? note : "O", isRoot) }
        let finger = model.shape.fingering?.fingers[string].map(String.init)
        return .dot(model.showsNotes ? note : (finger ?? ""), isRoot)
    }
    private func label(_ string: Int, _ fret: Int) -> String {
        let number = 6 - string
        let state: String
        switch content(string, fret) {
        case .muted: state = ", muted"
        case .open: state = ", played open"
        case .dot: state = ", pressed"
        case .empty: state = ""
        }
        return (fret == 0 ? "String \(number) open" : "String \(number) fret \(fret)") + state
    }

    private func draw(_ context: GraphicsContext, board: CGRect) {
        context.fill(Path(roundedRect: board, cornerRadius: 4), with: .linearGradient(
            Gradient(colors: [Color(red: 0.27, green: 0.17, blue: 0.13), Color(red: 0.19, green: 0.115, blue: 0.09)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: board.maxY)))
        let row = board.height / 6
        for fret in [3, 5, 7, 9, 12, 15] {
            let x = center(fret, board)
            for y in fret == 12 ? [row * 2, row * 4] : [row * 3] {
                context.fill(Path(ellipseIn: CGRect(x: x - 7, y: y - 7, width: 14, height: 14)),
                             with: .color(Color(red: 0.86, green: 0.84, blue: 0.78).opacity(0.75)))
            }
            context.draw(Text("\(fret)").font(.system(size: 12)).foregroundColor(Theme.muted),
                         at: CGPoint(x: x, y: board.maxY + 13))
        }
        for fret in 1...Guitar.maxFret {
            context.fill(Path(CGRect(x: wire(fret, board) - 1.5, y: 0, width: 3, height: board.height)),
                         with: .color(Color(white: 0.62)))
        }
        context.fill(Path(CGRect(x: board.minX - 3, y: 0, width: 7, height: board.height)),
                     with: .color(Color(red: 0.93, green: 0.91, blue: 0.85)))
        for string in 0..<6 {
            let y = (Double(5 - string) + 0.5) * row
            let thickness = 4.0 - Double(string) * 0.55
            let sounding = model.shape.frets[string] != nil
            let color = string < 3 ? Color(red: 0.80, green: 0.68, blue: 0.48) : Color(white: 0.85)
            context.fill(Path(CGRect(x: board.minX, y: y - thickness / 2, width: board.width, height: thickness)),
                         with: .color(color.opacity(sounding ? 1 : 0.35)))
        }
    }
}

struct FretCell: View {
    enum Content: Equatable {
        case empty, muted
        case open(String, Bool)
        case dot(String, Bool)
    }
    let content: Content
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Color.clear
                switch content {
                case .empty:
                    if hovering { Circle().fill(.white.opacity(0.3)).frame(width: 26) }
                case .muted:
                    Text("X").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.muted)
                case let .open(text, root):
                    Text(text).font(.system(size: 13, weight: .bold))
                        .foregroundStyle(root ? Theme.fiesta : Theme.surf)
                        .frame(width: 28, height: 28)
                        .overlay(Circle().stroke(root ? Theme.fiesta : Theme.surf, lineWidth: text == "O" ? 0 : 1.5))
                case let .dot(text, root):
                    Circle().fill(root ? Theme.fiesta : Theme.surf).frame(width: 30)
                        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    Text(text).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.ink)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
    }
}

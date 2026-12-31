import AVFoundation
import SwiftUI
import XCTest
@testable import ChordyG3n
@testable import GuitarCore

@MainActor
final class ViewTests: XCTestCase {
    func testBuildingAChordByHand() {
        let model = ChordModel()
        model.clear()
        XCTAssertEqual(model.shape.text, "0 0 0 0 0 0")
        model.press(string: 1, fret: 2)
        model.press(string: 2, fret: 2)
        XCTAssertEqual(model.matches.first?.name, "Em")
        model.press(string: 0, fret: 0)
        XCTAssertNil(model.shape.frets[0])
        model.press(string: 1, fret: 2)
        XCTAssertEqual(model.shape.frets[1], 0)
        model.pick(root: 7)
        model.step(-1)
        XCTAssertEqual(model.shape, model.shapes.last)
    }

    func testPianoByHand() {
        let model = PianoModel(instrument: .piano)
        XCTAssertEqual(model.notes, [48, 52, 55])
        model.press(52)
        model.press(51)
        XCTAssertEqual(model.notes, [48, 51, 55])
        XCTAssertFalse(model.isLibraryHand)
        XCTAssertEqual(ChordLibrary.identify(midi: model.notes).first?.name, "Cm")
        XCTAssertNil(model.shownInversion)
        model.pick(model.hands[1])
        XCTAssertEqual(model.shownInversion, 1)
        XCTAssertEqual(model.clip.name, "C/E")
        model.clear()
        XCTAssertEqual(model.notes, [])
    }

    func testSequencerSquares() throws {
        let model = SequencerModel()
        let piano = ChordClip(instrument: .piano, name: "C", midi: [48, 52, 55])
        let guitar = ChordClip(instrument: .guitar, name: "C", midi: [48, 52, 55])
        model.drop(piano, on: 0)
        model.drop(guitar, on: 5)
        XCTAssertEqual(model.squares[0]?.instrument, .piano)
        XCTAssertEqual(model.squares[5]?.instrument, .guitar)
        var strummed = guitar
        strummed.style = PlayStyle(mode: .strum, humanize: true)
        model.drop(strummed, on: 9)
        XCTAssertEqual(model.squares[9]?.style, strummed.style, "a style travels into the square")
        XCTAssertEqual(try JSONDecoder().decode(ChordClip.self, from: JSONEncoder().encode(strummed)), strummed)
        let c = Chord(root: 0, quality: ChordQuality.all[0])
        XCTAssertEqual(ChordClip(chord: c, instrument: .piano).midi, piano.midi)
        XCTAssertEqual(ChordClip(chord: c, instrument: .piano).name, "C")
        XCTAssertEqual(ChordClip(chord: c, instrument: .guitar).midi, [48, 52, 55, 60, 64])
        XCTAssertEqual(model.tempo, 120)
        var moving = piano
        moving.from = 0
        moving = try JSONDecoder().decode(ChordClip.self, from: JSONEncoder().encode(moving))
        model.drop(moving, on: 5)
        XCTAssertEqual(model.squares[5], piano)
        XCTAssertEqual(model.squares[0], guitar)
        moving.from = 5
        let organ = ChordClip(chord: c, instrument: .organ)
        XCTAssertEqual(organ.midi, piano.midi)
        XCTAssertNotEqual(organ, piano)
        model.drop(moving, on: 7)
        XCTAssertNil(model.squares[5])
        XCTAssertEqual(model.squares[7], piano)
        model.clear()
        XCTAssertTrue(model.isEmpty)
    }

    /// Runs a click through the effects without a sound card.
    private func effectOutput(_ settings: EffectSettings, seconds: Double = 2, level: Float = 0.5) throws -> [Float] {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        let node = AVAudioPlayerNode(), chain = EffectChain()
        engine.attach(node)
        chain.connect(engine, from: node, to: engine.mainMixerNode, format: format)
        chain.apply(settings)
        let click = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 441)!
        click.frameLength = 441
        for c in 0..<2 { for i in 0..<441 { click.floatChannelData![c][i] = level * sin(Float(i) / 441 * .pi * 20) } }
        try engine.start()
        node.scheduleBuffer(click)
        node.play()
        var out: [Float] = []
        let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        while out.count < Int(seconds * 44100) {
            guard try engine.renderOffline(4096, to: block) == .success else { break }
            out += UnsafeBufferPointer(start: block.floatChannelData![0], count: Int(block.frameLength))
        }
        return out
    }

    func testEffects() throws {
        func energy(_ x: [Float], _ from: Double, _ to: Double) -> Float {
            x[Int(from * 44100)..<Int(to * 44100)].reduce(0) { $0 + $1 * $1 }
        }
        func peak(_ x: ArraySlice<Float>) -> Float { x.map(abs).max()! }
        let dry = try effectOutput(EffectSettings())
        XCTAssertEqual(peak(dry[0..<4410]), 0.5, accuracy: 0.03, "all off leaves the sound alone")
        XCTAssertLessThan(energy(dry, 0.05, 1.9), 1e-4)

        let slap = try effectOutput(EffectSettings(slapback: 1))
        XCTAssertGreaterThan(peak(slap[Int(0.115 * 44100)..<Int(0.145 * 44100)]), 0.1, "one echo at 0.12 s")
        XCTAssertLessThan(energy(slap, 0.2, 1.9), 1e-3, "and only one")

        let small = try effectOutput(EffectSettings(reverb: 1, room: 0))
        let large = try effectOutput(EffectSettings(reverb: 1, room: 1))
        let light = try effectOutput(EffectSettings(reverb: 0.2, room: 1))
        XCTAssertGreaterThan(energy(small, 0.03, 0.3), 1e-3)
        XCTAssertGreaterThan(energy(large, 0.8, 1.9), 20 * energy(small, 0.8, 1.9), "a larger room rings longer")
        XCTAssertGreaterThan(energy(large, 0.1, 1.9), 5 * energy(light, 0.1, 1.9), "more amount is more reverb")

        let loud = try effectOutput(EffectSettings(reverb: 1, room: 1, slapback: 1), level: 2)
        XCTAssertLessThanOrEqual(peak(loud[0...]), 1.05, "the limiter prevents distortion")
    }

    func testSwitchingOutput() throws {
        let devices = AudioDevices.shared
        guard let device = devices.outputs.first(where: { $0.uid.hasPrefix("BuiltIn") }) else { throw XCTSkip("no built-in output") }
        defer { devices.outputUID = nil }
        Player.shared.sequencer.start()
        devices.outputUID = device.uid
        XCTAssertEqual(devices.output, device)
        XCTAssertTrue(Player.shared.startEngine())
        devices.outputUID = "unplugged"
        XCTAssertNil(devices.output)
        XCTAssertTrue(Player.shared.startEngine())
        XCTAssertNotNil(Player.shared.sequencer.currentStep, "the loop survives a change of sound card")
        Player.shared.sequencer.stop()
    }

    func testTypingNotesAndChords() {
        let typing = KeyboardPlay(), piano = PianoModel(instrument: .piano), guitar = ChordModel()
        let a: UInt16 = 0, d: UInt16 = 2, g: UInt16 = 5, z: UInt16 = 6, one: UInt16 = 18, two: UInt16 = 19, space: UInt16 = 49
        XCTAssertFalse(typing.enabled)
        typing.capsLock(true)
        XCTAssertTrue(typing.enabled)
        typing.capsLock(true) // Shift and other modifiers also send this event
        XCTAssertTrue(typing.enabled)
        typing.enabled = false // the on-screen button
        typing.capsLock(false)
        XCTAssertTrue(typing.enabled, "Caps Lock always switches")
        typing.capsLock(true, typingText: true)
        XCTAssertTrue(typing.enabled, "but not while naming a file")
        XCTAssertFalse(typing.handle(code: a, down: true), "nothing to play")
        typing.target = piano
        for key in [a, d, g] { XCTAssertTrue(typing.handle(code: key, down: true)) }
        XCTAssertEqual(piano.notes, [60, 64, 67], "A D G is C major from middle C")
        XCTAssertTrue(typing.handle(code: a, down: true, isRepeat: true))
        for key in [a, d, g] { typing.handle(code: key, down: false) }
        XCTAssertEqual(piano.notes, [60, 64, 67], "stays on screen after release")
        XCTAssertEqual(typing.letter(forNote: 60), "A")
        typing.handle(code: z, down: true)
        typing.handle(code: z, down: true)
        typing.handle(code: a, down: true)
        XCTAssertEqual(piano.notes, [48], "Z goes down an octave and stops at the lowest")
        typing.handle(code: a, down: false)
        XCTAssertFalse(typing.handle(code: space, down: true), "Space still plays")
        XCTAssertFalse(typing.handle(code: one, down: true), "numbers do nothing in Notes")

        typing.mode = .chords
        typing.handle(code: g, down: true)
        XCTAssertEqual(piano.chord.name, "G")
        typing.handle(code: two, down: true)
        XCTAssertEqual(piano.chord.name, "Gm")
        typing.handle(code: one, down: true, shift: true)
        XCTAssertEqual(piano.chord.name, "G6")

        typing.target = guitar
        typing.handle(code: d, down: true)
        XCTAssertEqual(guitar.shape.text, "0 2 2 1 0 0")
        typing.mode = .notes
        typing.handle(code: z, down: true)
        typing.handle(code: a, down: true) // C2 is below a guitar
        XCTAssertEqual(guitar.shape.text, "0 2 2 1 0 0")
        typing.handle(code: 7, down: true) // X
        typing.handle(code: a, down: true)
        XCTAssertEqual(guitar.shape.text, "x 3 x x x x")

        typing.enabled = false
        XCTAssertFalse(typing.handle(code: a, down: true))
        XCTAssertNil(typing.letter(forNote: 48))
    }

    func testLoopInEveryStyle() {
        for mode in PlayStyle.Mode.allCases {
            let clip = ChordClip(instrument: .guitar, name: "", midi: [48, 52, 55], style: PlayStyle(mode: mode))
            for loops in [false, true] {
                let s = Sequencer(sampleRate: 44100)
                // Strings ring under three seconds, so sound at 12 s means it repeated.
                s.perform(-1, Player.shared.part(for: clip, loops: loops), limit: loops ? nil : 48)
                var l = [Float](repeating: 0, count: 44100 * 12), r = l
                l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { s.render(left: a, right: $0) } }
                XCTAssertEqual(l.suffix(22050).contains { abs($0) > 0.001 }, loops, "\(mode) loops: \(loops)")
            }
        }
    }

    func testLoopRates() {
        for mode in PlayStyle.Mode.allCases {
            let pattern = Pattern(PlayStyle(mode: mode), notes: [48, 52, 55])
            let hits = Dictionary(uniqueKeysWithValues: pattern.hits.map {
                ($0.tick, Sequencer.Part.Hit(sounds: [.init(Stereo(mono: [1]))], cuts: false))
            })
            for rate in StylePicker.rates {
                let s = Sequencer(sampleRate: 44100, tempo: 120)
                s.perform(-1, .init(cycle: pattern.cycle ?? 48, hits: hits), rate: rate)
                // Four bars at 120 BPM.
                var l = [Float](repeating: 0, count: 44100 * 8 - 100), r = l
                l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { s.render(left: a, right: $0) } }
                let perBar = Double(hits.count) * 48 / Double(pattern.cycle ?? 48)
                XCTAssertEqual(l.filter { $0 != 0 }.count, Int(perBar * 4 * rate), "\(mode) \(rate)")
            }
        }
    }

    func testPlayAndStopTurnOffLoops() {
        let model = SequencerModel()
        var calls = 0
        model.onPlayOrStop = { calls += 1 }
        model.play()
        model.stop()
        XCTAssertEqual(calls, 2)

        model.drop(ChordClip(instrument: .guitar, name: "C", midi: [48]), on: 5)
        let all = model.midi
        XCTAssertTrue(model.canExport)
        model.length = 4
        XCTAssertFalse(model.canExport, "the only chord is outside the active squares")
        XCTAssertNotEqual(model.midi, all)
        XCTAssertNotNil(model.squares[5], "but it is kept")
        model.length = 16
        XCTAssertEqual(model.midi, all)
    }

    func testDragOutAsMidi() async throws {
        let shape = ChordClip(instrument: .guitar, name: "C6", midi: [48, 52, 57, 60, 64])
        var arp = ChordClip(chord: Chord(root: 6, quality: ChordQuality.all[0]), instrument: .piano, style: PlayStyle(mode: .arpeggio, direction: .random))
        for (clip, file) in [(shape, "C6.mid"), (arp, "F♯ Arpeggio.mid")] {
            let provider = NSItemProvider()
            provider.register(clip)
            XCTAssertEqual(provider.registeredTypeIdentifiers.first, "local.chordyg3n.chord-clip", "squares still get the chord itself")
            XCTAssertTrue(provider.hasItemConformingToTypeIdentifier("public.file-url"), "\(provider.registeredTypeIdentifiers)")
            let url = try clip.midiFile()
            XCTAssertEqual(url.lastPathComponent, file)
            XCTAssertEqual(try Data(contentsOf: url).prefix(4), Data("MThd".utf8))
            XCTAssertNotEqual(try clip.midiFile(), url, "an earlier drag is never overwritten")
        }
        XCTAssertGreaterThan(try Data(contentsOf: arp.midiFile()).count, try Data(contentsOf: shape.midiFile()).count)
        arp = ChordClip(instrument: .piano, name: "C/E", midi: [52, 55, 60])
        XCTAssertEqual(try arp.midiFile().lastPathComponent, "C-E.mid")
    }

    func testDragWholeSequence() throws {
        let model = SequencerModel()
        model.drop(ChordClip(instrument: .guitar, name: "C", midi: [48, 52, 55], style: PlayStyle(mode: .arpeggio)), on: 0)
        model.drop(ChordClip(instrument: .piano, name: "G", midi: [55, 59, 62]), on: 6)
        for length in [4, 8] {
            model.length = length
            let midi = model.midi
            let provider = NSItemProvider()
            provider.register(SequenceDrag(midi: midi))
            XCTAssertTrue(provider.hasItemConformingToTypeIdentifier("public.file-url"))
            XCTAssertFalse(provider.hasItemConformingToTypeIdentifier("local.chordyg3n.chord-clip"), "cannot be dropped on a square")
            let url = try SequenceDrag(midi: midi).midi.savedForDragging(as: "Chords")
            XCTAssertEqual(url.lastPathComponent, "Chords.mid")
            XCTAssertEqual(try Data(contentsOf: url), midi, "same as the saved file")
        }
        model.length = 16
    }

    func testInversionButtons() {
        let keys = PianoModel(instrument: .organ)
        XCTAssertFalse(keys.canInvert(by: -1))
        keys.invert(by: 1)
        XCTAssertEqual(keys.notes, [52, 55, 60])
        keys.choose(root: 5, quality: nil)
        XCTAssertEqual(keys.shownInversion, 1, "the next chord keeps the inversion")
        XCTAssertEqual(keys.clip.name, "F/A")
        for _ in 0..<2 { keys.invert(by: 1) }
        XCTAssertEqual(keys.shownInversion, 0, "past the last inversion comes the root, an octave up")
        XCTAssertEqual(keys.notes, [65, 69, 72])
        keys.shiftOctave(by: 1)
        XCTAssertEqual(keys.shownInversion, 0)

        let guitar = ChordModel()
        guitar.invert(by: 1)
        XCTAssertEqual(guitar.shape.bass, 4)
        XCTAssertEqual(guitar.clip.name, "C/E")
        guitar.choose(root: 7, quality: nil)
        XCTAssertEqual(guitar.clip.name, "G/B")
        guitar.invert(by: 1)
        XCTAssertFalse(guitar.canInvert(by: 1))
        guitar.invert(by: -1)
        guitar.invert(by: -1)
        XCTAssertEqual(guitar.clip.name, "G")
        XCTAssertFalse(guitar.canInvert(by: -1))
        guitar.clear()
        XCTAssertFalse(guitar.canInvert(by: 1), "nothing to invert on a shape that isn't this chord")

        // On filled squares.
        let squares = SequencerModel()
        let c = Chord(root: 0, quality: ChordQuality.all[0])
        for (i, instrument) in [ChordClip.Instrument.guitar, .piano].enumerated() {
            let style = PlayStyle(mode: .arpeggio)
            squares.drop(ChordClip(chord: c, instrument: instrument, style: style), on: i)
            squares.invert(at: i, by: 1)
            XCTAssertEqual(squares.squares[i]?.name, "C/E")
            XCTAssertEqual(squares.squares[i]?.style, style)
            squares.invert(at: i, by: 1)
            XCTAssertEqual(squares.squares[i]?.name, "C/G")
            squares.invert(at: i, by: -1)
            squares.invert(at: i, by: -1)
            XCTAssertEqual(squares.squares[i]?.name, "C")
        }
        squares.drop(ChordClip(instrument: .piano, name: "Custom", midi: [60, 61, 62]), on: 3)
        squares.invert(at: 3, by: 1)
        XCTAssertEqual(squares.squares[3]?.midi, [61, 62, 72])
        squares.invert(at: 9, by: 1) // empty: nothing happens
        XCTAssertNil(squares.squares[9])
        Player.shared.silence()
    }

    func testSmooth() throws {
        Harmony.shared.smooth = true
        defer { Harmony.shared.smooth = false }
        let model = PianoModel(instrument: .piano)
        model.choose(root: 9, quality: ChordQuality.all[1])
        XCTAssertEqual(model.notes, [48, 52, 57])
        XCTAssertEqual(model.clip.name, "Am/C")
        let guitar = ChordModel()
        guitar.pick(shape: Voicing("x35553"))
        guitar.choose(root: 5, quality: nil)
        XCTAssertEqual(guitar.shape.neckPosition, 4, accuracy: 2.5, "stays near the third fret")

        // Chord buttons dropped in a row follow one another; exact cards do not change.
        let squares = SequencerModel()
        func button(_ root: Int, _ q: Int) -> ChordClip {
            var clip = ChordClip(chord: Chord(root: root, quality: ChordQuality.all[q]), instrument: .piano)
            clip.smooth = true
            return clip
        }
        squares.drop(try JSONDecoder().decode(ChordClip.self, from: JSONEncoder().encode(button(0, 0))), on: 0)
        squares.drop(button(9, 1), on: 4)
        XCTAssertEqual(squares.squares[0]?.midi, [48, 52, 55])
        XCTAssertEqual(squares.squares[4]?.midi, [48, 52, 57])
        XCTAssertEqual(squares.squares[4]?.name, "Am/C")
        let card = ChordClip(chord: Chord(root: 5, quality: ChordQuality.all[0]), instrument: .piano)
        squares.drop(card, on: 8)
        XCTAssertEqual(squares.squares[8], card)
        Player.shared.silence()
    }

    func testTypingInAKey() {
        defer { Harmony.shared.setTonic(nil); Harmony.shared.setScale(.major) }
        let typing = KeyboardPlay(), piano = PianoModel(instrument: .piano)
        typing.enabled = true
        typing.mode = .chords
        typing.target = piano
        Harmony.shared.setTonic(9)
        Harmony.shared.setScale(.dorian)
        var played: [String] = []
        for code: UInt16 in [0, 1, 2, 3, 5, 4, 38] { // A S D F G H J
            typing.handle(code: code, down: true)
            played.append(piano.chord.name)
            typing.handle(code: code, down: false)
        }
        XCTAssertEqual(played, ["Am", "Bm", "C", "D", "Em", "F♯dim", "G"])
        XCTAssertEqual(typing.letter(forRoot: 9), "A")
        XCTAssertEqual(typing.letter(forRoot: 6), "H")
        XCTAssertEqual(Set((0..<12).compactMap { typing.letter(forRoot: $0) }).count, 12)
        typing.handle(code: 13, down: true) // W: the first root outside the key
        XCTAssertEqual(piano.chord.name, "B♭")
        Harmony.shared.setTonic(nil)
        XCTAssertEqual(typing.letter(forRoot: 0), "A", "back to plain roots")
        Player.shared.silence()
    }

    func testSongs() throws {
        defer { Harmony.shared.setTonic(nil); Harmony.shared.setScale(.major); Harmony.shared.smooth = false; Player.shared.silence() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = folder.appendingPathComponent("made/session.json"), file = folder.appendingPathComponent("Tune.chordy")

        let store = SongStore(session: session)
        XCTAssertFalse(store.isEdited)
        let chord = Chord(root: 8, quality: ChordQuality.all[1])
        store.sequencer.drop(ChordClip(chord: chord, instrument: .guitar, style: PlayStyle(mode: .strum, humanize: true)), on: 0)
        store.sequencer.drop(ChordClip(chord: chord, instrument: .piano, inversion: 1), on: 5)
        store.sequencer.tempo = 97
        store.sequencer.length = 8
        store.effects.settings.reverb = 0.4
        Harmony.shared.setScale(.dorian)
        Harmony.shared.setTonic(4)
        Harmony.shared.smooth = true
        let song = store.song
        RunLoop.main.run(until: Date().addingTimeInterval(0.8)) // kept without being asked
        XCTAssertTrue(store.isEdited)

        store.startOver()
        XCTAssertTrue(store.sequencer.isEmpty)
        XCTAssertNil(Harmony.shared.key)
        XCTAssertEqual(Player.shared.tempo, 120)
        store.song = song
        store.keep()

        // Quit and reopen, never having saved.
        let again = SongStore(session: session)
        XCTAssertEqual(again.song, song)
        XCTAssertTrue(again.isEdited)
        XCTAssertNil(again.file)
        try again.write(to: file)
        XCTAssertFalse(again.isEdited)
        XCTAssertEqual(again.title, "Tune")
        again.sequencer.tempo = 100
        again.keep()
        XCTAssertTrue(again.isEdited)
        let third = SongStore(session: session)
        XCTAssertEqual(third.file, file)
        XCTAssertTrue(third.isEdited, "still knows it differs from the file")
        XCTAssertEqual(third.sequencer.tempo, 100)
        try third.read(from: file)
        XCTAssertEqual(third.song, song)
        XCTAssertFalse(third.isEdited)

        // Names follow the key; notes don't.
        XCTAssertEqual(third.sequencer.squares[0]?.spelled.name, "G♯m")
        Harmony.shared.setTonic(3)
        XCTAssertEqual(third.sequencer.squares[0]?.spelled.name, "A♭m")

        // Damaged files change nothing, and a damaged session is put aside.
        let before = third.song, bad = folder.appendingPathComponent("bad.chordy")
        try Data("{".utf8).write(to: bad)
        XCTAssertThrowsError(try third.read(from: bad))
        XCTAssertEqual(third.song, before)
        try Data("{".utf8).write(to: session)
        XCTAssertNil(SongStore(session: session).file)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: session.deletingLastPathComponent().path).contains { $0.contains("unreadable") })

        // Values out of range are repaired, not played.
        var odd = song
        odd.tempo = 9000
        odd.length = 5
        odd.key?.tonic = 40
        odd.squares = [ChordClip(instrument: .piano, name: "?", midi: [500])]
        let fixed = try Song(data: odd.data)
        XCTAssertEqual(fixed.tempo, 220)
        XCTAssertEqual(fixed.length, 16)
        XCTAssertNil(fixed.key)
        XCTAssertEqual(fixed.squares, Array(repeating: nil, count: 16))
        odd.version = 2
        XCTAssertThrowsError(try Song(data: odd.data))
    }

    func testOctaveButtons() {
        for instrument in [ChordClip.Instrument.piano, .organ] {
            let model = PianoModel(instrument: instrument)
            XCTAssertEqual(model.notes, [48, 52, 55])
            XCTAssertTrue(model.shiftOctave(by: 1))
            XCTAssertFalse(model.shiftOctave(by: 1), "stops at the top")
            XCTAssertEqual(model.notes, [60, 64, 67])
            XCTAssertEqual(model.clip.midi, [60, 64, 67], "drags at the new octave")
            XCTAssertTrue(model.isLibraryHand)
            XCTAssertEqual(ChordClip(chord: model.chord, instrument: instrument, octave: model.octave).midi, [60, 64, 67], "so do the chord buttons")
            model.choose(root: 7, quality: nil)
            XCTAssertEqual(model.notes, [67, 71, 74], "the next chord stays in that octave")
            model.show(notes: [61, 90])
            model.shiftOctave(by: -1)
            XCTAssertTrue(model.shiftOctave(by: -1))
            XCTAssertFalse(model.shiftOctave(by: -1), "stops at the bottom")
            XCTAssertEqual(model.notes, [37, 66], "a chord built by hand moves too")
            XCTAssertEqual(model.keys, 36...72)

            // Z and X move the same octave, in both modes.
            let typing = KeyboardPlay()
            typing.enabled = true
            typing.target = model
            typing.mode = .chords
            typing.handle(code: 7, down: true)
            XCTAssertEqual(model.octave, 0)
            typing.handle(code: 0, down: true)
            XCTAssertEqual(model.notes, [48, 52, 55])
            typing.releaseAll()
        }
        Player.shared.silence()
    }

    /// Makes the pictures in README.md: DOCS_DIR=docs swift test --filter testReadmePictures
    func testReadmePictures() throws {
        guard let dir = ProcessInfo.processInfo.environment["DOCS_DIR"] else { throw XCTSkip("set DOCS_DIR to write pictures") }
        defer { Harmony.shared.setTonic(nil); Harmony.shared.smooth = false }
        func save(_ view: some View, _ name: String, _ size: CGSize = CGSize(width: 1200, height: 900), then: () -> Void = {}) throws {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            then()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        let key = MusicalKey(tonic: 0, scale: .major)
        Harmony.shared.setTonic(0)
        Harmony.shared.smooth = true
        let squares = SequencerModel()
        let styles: [PlayStyle] = [.init(mode: .strum), .init(mode: .arpeggio), .init(mode: .strum), .init(mode: .bassChord)]
        for (i, degree) in [0, 5, 3, 4].enumerated() {
            var clip = ChordClip(chord: key.degrees[degree].chord, instrument: i % 2 == 0 ? .guitar : .piano, style: styles[i])
            clip.smooth = true
            squares.drop(clip, on: i * 4)
        }
        let guitar = ChordModel(), piano = PianoModel(instrument: .piano), keyboard = KeyboardPlay()
        guitar.style = PlayStyle(mode: .strum, humanize: true)
        piano.style = PlayStyle(mode: .arpeggio, fast: true)
        piano.choose(root: 9, quality: ChordQuality.all[1])
        try save(RootView(screen: .guitar, chords: guitar, song: SongStore(sequencer: squares)), "guitar.png")
        try save(RootView(screen: .piano, piano: piano, song: SongStore(sequencer: squares), keyboard: keyboard), "piano.png") {
            keyboard.enabled = true
            keyboard.mode = .chords
        }
        let tuner = TunerModel(usesMicrophone: false)
        tuner.receive(109); tuner.receive(109)
        try save(RootView(screen: .tuner, tuner: tuner), "tuner.png", CGSize(width: 1200, height: 700))
    }

    func testStylesAreSimilarlyLoud() {
        for instrument in [ChordClip.Instrument.guitar, .piano, .organ] where instrument != .organ || Player.hasOrgan {
            for mode in PlayStyle.Mode.allCases {
                let clip = ChordClip(chord: Chord(root: 0, quality: ChordQuality.all[0]), instrument: instrument, style: PlayStyle(mode: mode, fast: true))
                let s = Sequencer(sampleRate: 44100)
                s.set(Player.shared.part(for: clip), at: 0)
                s.start()
                var l = [Float](repeating: 0, count: 44100 * 2), r = l
                l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { s.render(left: a, right: $0) } }
                let peak = max(l.map(abs).max()!, r.map(abs).max()!)
                let power = zip(l, r).reduce(Float(0)) { $0 + $1.0 * $1.0 + $1.1 * $1.1 } / Float(l.count * 2)
                let level = 10 * log10(power)
                print("LEVEL \(instrument) \(mode.rawValue): peak \(peak) rms \(level) dB")
                XCTAssertLessThan(peak, 1, "\(instrument) \(mode)")
                XCTAssertTrue((-26 ... -18).contains(level), "\(instrument) \(mode) \(level)")
            }
        }
    }

    func testTunerReadings() {
        let tuner = TunerModel()
        let start = Date()
        tuner.receive(108, at: start)
        XCTAssertNil(tuner.cents, "one reading is not enough")
        tuner.receive(108, at: start)
        XCTAssertEqual(tuner.string, 1)
        XCTAssertLessThan(tuner.cents!, -5)
        tuner.receive(329.63, at: start)
        tuner.receive(329.63, at: start)
        XCTAssertEqual(tuner.string, 5)
        XCTAssertTrue(tuner.isInTune)
        tuner.receive(nil, at: start.addingTimeInterval(1))
        XCTAssertNotNil(tuner.cents)
        tuner.receive(nil, at: start.addingTimeInterval(2))
        XCTAssertNil(tuner.cents)
        tuner.lock(0)
        tuner.receive(100, at: start)
        tuner.receive(100, at: start)
        XCTAssertEqual(tuner.string, 0)
    }

    /// Set SNAPSHOT_DIR to write pictures of the screens.
    func testSnapshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR not set") }
        let typing = KeyboardPlay()
        typing.enabled = true
        func save(_ view: some View, _ name: String, _ size: CGSize) throws {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
                .background(Theme.background).foregroundStyle(.white).environment(\.colorScheme, .dark).environmentObject(typing))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        let chords = ChordModel()
        try save(ChordView(model: chords), "c.png", CGSize(width: 1160, height: 700))
        chords.pick(root: 5); chords.showsNotes = true
        try save(ChordView(model: chords), "f-small.png", CGSize(width: 1000, height: 643))
        let piano = PianoModel(instrument: .piano)
        try save(PianoView(model: piano), "piano.png", CGSize(width: 1160, height: 700))
        piano.pick(root: 11, quality: ChordQuality.all[11]); piano.showsNotes = true
        try save(PianoView(model: piano), "piano-small.png", CGSize(width: 1000, height: 643))
        func page(_ top: some View, _ s: SequencerModel) -> some View {
            VStack(spacing: 0) { Spacer().frame(height: 57); top; SequencerView(model: s, effects: EffectsModel()) }
        }
        let sequencer = SequencerModel()
        for i in stride(from: 0, to: 16, by: 3) {
            sequencer.drop(ChordClip(instrument: i % 2 == 0 ? .guitar : .piano, name: ["C", "F♯m7♭5", "Am"][i % 3 == 0 ? i / 3 % 3 : 0],
                                     midi: [48, 52, 55]), on: i)
        }
        try save(page(PianoView(model: piano), sequencer), "seq-piano-min.png", CGSize(width: 1000, height: 826))
        sequencer.length = 8
        try save(page(ChordView(model: chords), sequencer), "seq-guitar-min.png", CGSize(width: 1000, height: 826))
        try save(page(ChordView(model: chords), sequencer), "seq-guitar.png", CGSize(width: 1160, height: 920))
        try save(SettingsPanel(devices: .shared), "settings.png", CGSize(width: 330, height: 240))
        let organ = PianoModel(instrument: .organ)
        sequencer.drop(ChordClip(chord: Chord(root: 7, quality: ChordQuality.all[2]), instrument: .organ), on: 1)
        try save(page(PianoView(model: organ), sequencer), "seq-organ.png", CGSize(width: 1160, height: 920))
        organ.shiftOctave(by: -1)
        organ.loops = true
        organ.loopRate = 0.5
        organ.style = PlayStyle(mode: .arpeggio, direction: .random, fast: true, humanize: true)
        for (i, mode) in PlayStyle.Mode.allCases.enumerated() {
            sequencer.drop(ChordClip(instrument: [.guitar, .piano, .organ][i % 3], name: "Dm7", midi: [50, 53, 57, 60], style: PlayStyle(mode: mode)), on: i + 4)
        }
        typing.target = organ
        try save(page(PianoView(model: organ), sequencer), "typing-notes.png", CGSize(width: 1160, height: 920))
        typing.mode = .chords
        try save(page(PianoView(model: organ), sequencer), "typing-chords.png", CGSize(width: 1160, height: 920))
        try save(PianoView(model: organ), "style-min.png", CGSize(width: 1000, height: 620))
        try save(RootView(), "root-min.png", CGSize(width: 1000, height: 826))
        Harmony.shared.setScale(.harmonicMinor)
        Harmony.shared.setTonic(6)
        Harmony.shared.smooth = true
        let e = SequencerModel()
        for i in 0..<4 { e.drop(ChordClip(chord: MusicalKey(tonic: 4, scale: .major).degrees[[0, 5, 2, 6][i]].chord, instrument: i == 1 ? .piano : .guitar), on: i * 4) }
        let store = SongStore(sequencer: e)
        try store.write(to: URL(fileURLWithPath: dir).appendingPathComponent("A long name for my second song.chordy"))
        e.tempo = 90
        store.keep()
        Harmony.shared.setScale(.major)
        Harmony.shared.setTonic(4)
        try save(RootView(song: store), "song-min.png", CGSize(width: 1000, height: 826))
        Harmony.shared.setScale(.harmonicMinor)
        Harmony.shared.setTonic(6)
        try save(RootView(), "key-guitar-min.png", CGSize(width: 1000, height: 826))
        organ.choose(root: 6, quality: ChordQuality.all[14])
        try save(page(PianoView(model: organ), sequencer), "key-organ-min.png", CGSize(width: 1000, height: 826))
        Harmony.shared.setTonic(nil)
        Harmony.shared.smooth = false
        let tuner = TunerModel(usesMicrophone: false)
        tuner.receive(108); tuner.receive(108)
        try save(TunerView(model: tuner), "tuner.png", CGSize(width: 1000, height: 643))
    }
}

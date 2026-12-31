import AudioToolbox
import XCTest
@testable import GuitarCore

final class CoreTests: XCTestCase {
    // Split by root so `swift test --parallel` can spread the work.
    func testChordsCToD() { checkChords(0..<3) }
    func testChordsEFlatToF() { checkChords(3..<6) }
    func testChordsFSharpToAFlat() { checkChords(6..<9) }
    func testChordsAToB() { checkChords(9..<12) }

    private func checkChords(_ roots: Range<Int>) {
        for root in roots {
            for quality in ChordQuality.all {
                let chord = Chord(root: root, quality: quality)
                let shapes = ChordLibrary.shapes(for: chord)
                XCTAssertGreaterThanOrEqual(shapes.count, 2, chord.name)
                XCTAssertEqual(Set(shapes).count, shapes.count, chord.name)
                for shape in shapes {
                    XCTAssertEqual(shape.frets.count, 6)
                    XCTAssertTrue(shape.pitchClasses.isSubset(of: chord.pitchClasses), "\(chord.name) \(shape.text)")
                    XCTAssertTrue(chord.requiredPitchClasses.isSubset(of: shape.pitchClasses), "\(chord.name) \(shape.text)")
                    XCTAssertEqual(shape.bass, root, "\(chord.name) \(shape.text)")
                    XCTAssertNotNil(shape.fingering, "\(chord.name) \(shape.text)")
                    XCTAssertTrue(ChordLibrary.identify(shape).contains { $0.chord == chord }, "\(chord.name) \(shape.text)")
                }
            }
        }
    }

    // Split by root so the work spreads across processors.
    func testGuitarInversionsCToF() { checkInversions(0..<6) }
    func testGuitarInversionsFSharpToB() { checkInversions(6..<12) }
    private func checkInversions(_ roots: Range<Int>) {
        for root in roots { for quality in ChordQuality.all {
            let chord = Chord(root: root, quality: quality)
            for (i, bass) in chord.bassNotes.enumerated() where i > 0 {
                let shapes = ChordLibrary.shapes(for: chord, inversion: i)
                XCTAssertFalse(shapes.isEmpty, "\(chord.name) inversion \(i)")
                for shape in shapes {
                    XCTAssertEqual(shape.bass, bass)
                    XCTAssertTrue(shape.pitchClasses.isSubset(of: chord.pitchClasses))
                    XCTAssertTrue(chord.requiredPitchClasses.isSubset(of: shape.pitchClasses))
                    XCTAssertNotNil(shape.fingering)
                }
            }
        } }
    }

    func testKeys() {
        func text(_ tonic: Int, _ scale: MusicalKey.Scale) -> String {
            let key = MusicalKey(tonic: tonic, scale: scale)
            Pitch.spelling = key.spelling
            defer { Pitch.spelling = Pitch.names }
            return key.degrees.map { "\($0.numeral) \($0.chord.name)" }.joined(separator: ", ")
        }
        XCTAssertEqual(text(0, .major), "I C, ii Dm, iii Em, IV F, V G, vi Am, vii° Bdim")
        XCTAssertEqual(text(9, .minor), "i Am, ii° Bdim, III C, iv Dm, v Em, VI F, VII G")
        XCTAssertEqual(text(9, .dorian), "i Am, ii Bm, III C, IV D, v Em, vi° F♯dim, VII G")
        XCTAssertEqual(text(9, .harmonicMinor), "i Am, ii° Bdim, III+ Caug, iv Dm, V E, VI F, vii° G♯dim")
        XCTAssertEqual(text(4, .major), "I E, ii F♯m, iii G♯m, IV A, V B, vi C♯m, vii° D♯dim")
        XCTAssertEqual(text(3, .major), "I E♭, ii Fm, iii Gm, IV A♭, V B♭, vi Cm, vii° Ddim")
        XCTAssertEqual(text(1, .major), "I D♭, ii E♭m, iii Fm, IV G♭, V A♭, vi B♭m, vii° Cdim")
        XCTAssertEqual(text(1, .minor), "i C♯m, ii° D♯dim, III E, iv F♯m, v G♯m, VI A, VII B")
        XCTAssertEqual(text(6, .major), "I F♯, ii G♯m, iii A♯m, IV B, V C♯, vi D♯m, vii° E♯dim")
        XCTAssertEqual(text(7, .minor), "i Gm, ii° Adim, III B♭, iv Cm, v Dm, VI E♭, VII F")
        Pitch.spelling = MusicalKey(tonic: 4, scale: .major).spelling
        XCTAssertEqual(Chord(root: 8, quality: ChordQuality.all[1]).noteNames, ["G♯", "B", "D♯"])
        let respelled = ChordLibrary.shapes(for: Chord(root: 10, quality: ChordQuality.all[0]))
        Pitch.spelling = Pitch.names
        XCTAssertEqual(respelled, ChordLibrary.shapes(for: Chord(root: 10, quality: ChordQuality.all[0])), "spelling never changes shapes")
        for tonic in 0..<12 { for scale in MusicalKey.Scale.allCases {
            let key = MusicalKey(tonic: tonic, scale: scale)
            XCTAssertEqual(Set(key.notes + key.outside), Set(0..<12))
            XCTAssertEqual(key.outside.count, 5)
            XCTAssertEqual(Set(key.spelling).count, 12, "every note has its own name")
            for (note, name) in key.spelling.enumerated() {
                let shift = name.dropFirst().reduce(0) { $0 + ($1 == "♯" ? 1 : -1) }
                XCTAssertEqual((Pitch.letterPitch[Pitch.letters.firstIndex(of: String(name.prefix(1)))!] + shift + 12) % 12, note, "\(key) \(name)")
            }
            XCTAssertTrue(key.degrees.allSatisfy { key.contains($0.chord) }, "\(key)")
        } }
        let c = MusicalKey(tonic: 0, scale: .major)
        func fits(_ root: Int, _ label: String) -> Bool { c.contains(Chord(root: root, quality: ChordQuality.all.first { $0.label == label }!)) }
        XCTAssertTrue(fits(0, "Maj7")); XCTAssertTrue(fits(7, "7")); XCTAssertFalse(fits(0, "7")); XCTAssertFalse(fits(2, "Major"))
    }

    func testInversionsAndSmooth() {
        let q = ChordQuality.all, c = Chord(root: 0, quality: q[0])
        XCTAssertEqual(c.name(bass: 52), "C/E")
        XCTAssertEqual(c.name(bass: 48), "C")
        XCTAssertEqual(Chord(root: 0, quality: q[1]).name(bass: 51), "Cm/E♭")
        // Up through every position on the visible keys, and back down the same way.
        for root in 0..<12 { for quality in q {
            let chord = Chord(root: root, quality: quality)
            var path = [Piano.hands(for: chord)[0].notes]
            while let next = Piano.inverted(path.last!, chord: chord, by: 1, in: Piano.keys()) { path.append(next) }
            XCTAssertGreaterThanOrEqual(path.count, chord.bassNotes.count, chord.name)
            XCTAssertTrue(zip(path, path.dropFirst()).allSatisfy { $0[0] < $1[0] })
            XCTAssertTrue(path.allSatisfy { Set($0.map { $0 % 12 }) == chord.pitchClasses })
            for (low, high) in zip(path, path.dropFirst()) {
                XCTAssertEqual(Piano.inverted(high, chord: chord, by: -1, in: Piano.keys()), low)
            }
        } }
        XCTAssertEqual(Piano.inverted([48, 52, 55], chord: c, by: 1, in: Piano.keys()), [52, 55, 60])
        XCTAssertNil(Piano.inverted([48, 52, 55], chord: c, by: -1, in: Piano.keys()), "nothing lower on screen")
        XCTAssertEqual(Piano.inverted([50, 51, 61], chord: nil, by: 1, in: Piano.keys()), [51, 61, 62], "works for chords built by hand")

        // C F G C: the textbook smooth version barely moves the hand.
        var last = [48, 52, 55], moved = 0, jumped = 0
        for root in [5, 7, 0] {
            let chord = Chord(root: root, quality: q[0])
            let next = Piano.smoothest(chord, after: last, in: Piano.keys())!
            moved += VoiceLeading.distance(last, next)
            last = next
        }
        for (a, b) in [([48, 52, 55], [53, 57, 60]), ([53, 57, 60], [55, 59, 62]), ([55, 59, 62], [48, 52, 55])] { jumped += VoiceLeading.distance(a, b) }
        XCTAssertLessThan(moved, jumped)
        XCTAssertEqual(Piano.smoothest(Chord(root: 9, quality: q[1]), after: [48, 52, 55], in: Piano.keys()), [48, 52, 57], "C to Am moves one finger")
    }

    func testCommonNamesAllMatchARealChord() {
        let names = Set((0..<12).flatMap { r in ChordQuality.all.map { Chord(root: r, quality: $0).name } })
        XCTAssertTrue(Set(ChordLibrary.common.keys).isSubset(of: names))
    }

    func testKnownBarreShapes() {
        func shapes(_ root: Int, _ q: Int) -> [String] {
            ChordLibrary.shapes(for: Chord(root: root, quality: ChordQuality.all[q])).map(\.text)
        }
        XCTAssertTrue(shapes(11, 1).contains("x 2 4 4 3 2"), "\(shapes(11, 1))")
        XCTAssertTrue(shapes(6, 1).contains("2 4 4 2 2 2"), "\(shapes(6, 1))")
        XCTAssertTrue(shapes(0, 0).contains("x 3 5 5 5 3"), "\(shapes(0, 0))")
        XCTAssertTrue(shapes(0, 0).contains("8 10 10 9 8 8"), "\(shapes(0, 0))")
    }

    func testIdentify() {
        func name(_ s: String) -> String? { ChordLibrary.identify(Voicing(s)).first?.name }
        XCTAssertEqual(name("320003"), "G")
        XCTAssertEqual(name("x02210"), "Am")
        XCTAssertEqual(name("x02010"), "Am7")
        XCTAssertEqual(name("332010"), "C/G")
        XCTAssertEqual(name("200232"), "D/F♯")
        XCTAssertEqual(name("x02200"), "Asus2")
        XCTAssertNil(name("xxxxxx"))
        XCTAssertNil(name("0xxxxx"))
        XCTAssertNil(name("012345"))
    }

    func testPianoChords() {
        for root in 0..<12 {
            for quality in ChordQuality.all {
                let chord = Chord(root: root, quality: quality)
                for octave in Piano.octaves {
                    let up = Piano.hands(for: chord, octave: octave)
                    XCTAssertEqual(up.map(\.notes), Piano.hands(for: chord).map { $0.notes.map { $0 + octave * 12 } })
                    XCTAssertTrue(up.flatMap(\.notes).allSatisfy(Piano.keys(octave: octave).contains), chord.name)
                    XCTAssertTrue(Piano.range.contains(Piano.keys(octave: octave)))
                }
                let hands = Piano.hands(for: chord)
                XCTAssertEqual(hands[0].notes[0] % 12, root)
                XCTAssertEqual(Set(hands.map { $0.notes[0] % 12 }).count, hands.count, chord.name)
                for hand in hands {
                    XCTAssertEqual(Set(hand.notes.map { $0 % 12 }), chord.pitchClasses, chord.name)
                    XCTAssertEqual(hand.notes, hand.notes.sorted())
                    XCTAssertTrue(hand.notes.allSatisfy(Piano.keys().contains), "\(chord.name) \(hand)")
                    XCTAssertEqual(Piano.fingers(for: hand.notes)?.count, hand.notes.count, "\(chord.name) \(hand)")
                    XCTAssertTrue(ChordLibrary.identify(midi: hand.notes).contains { $0.chord == chord })
                }
            }
        }
        let c = Piano.hands(for: Chord(root: 0, quality: ChordQuality.all[0]))
        XCTAssertEqual(c.map(\.notes), [[48, 52, 55], [52, 55, 60], [55, 60, 64]])
        XCTAssertEqual(c.map { Piano.fingers(for: $0.notes)! }, [[1, 3, 5], [1, 2, 5], [1, 3, 5]])
    }

    private func grandPiano() throws -> GrandPiano {
        try GrandPiano(folder: URL(fileURLWithPath: #filePath).appendingPathComponent("../../../Resources/Piano").standardizedFileURL)
    }

    func testEveryPianoKeyIsInTune() throws {
        let piano = try grandPiano()
        // The detector is made for a guitar's range, so the highest keys are measured at
        // half speed. They then have to read exactly an octave low.
        let normal = PitchDetector(sampleRate: 44100), half = PitchDetector(sampleRate: 22050)
        var worst = 0.0
        for note in Piano.range {
            let sound = piano.render(midi: [note], seconds: 0.6, sampleRate: 44100)
            let d = note > 84 ? half : normal
            let got = d.detect(Array(sound.left[8820..<(8820 + d.frameSize)]))
            func power(_ x: [Float]) -> Float { x.reduce(0) { $0 + $1 * $1 } }
            XCTAssertEqual(10 * log10(power(sound.right) / power(sound.left)), 0, accuracy: 6, "key \(note) sits near the middle")
            let error = (Guitar.midi(frequency: got ?? 1) + (note > 84 ? 12 : 0) - Double(note)) * 100
            worst = max(worst, abs(error))
            XCTAssertEqual(error, 0, accuracy: 12, "key \(note)") // concert grands are stretched a little
        }
        print("WORST PIANO KEY: \(worst) cents")
    }

    func testOrgan() throws {
        let folder = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../Resources/Organ").standardizedFileURL
        guard FileManager.default.fileExists(atPath: folder.path) else { throw XCTSkip("no organ recordings") }
        let organ = try TonewheelOrgan(folder: folder)
        // A key sounds several pitches at once, so compare how strongly it contains its own
        // drawbar tones (16', 5 1/3', 8', 4') with those of the keys on either side.
        func strength(_ x: ArraySlice<Float>, key: Int) -> Double {
            [-12, 7, 0, 12].reduce(0) { total, drawbar in
                let step = 2 * Double.pi * Guitar.frequency(midi: Double(key + drawbar)) / 44100
                var re = 0.0, im = 0.0
                for (i, v) in x.enumerated() {
                    re += Double(v) * cos(step * Double(i))
                    im += Double(v) * sin(step * Double(i))
                }
                return total + (re * re + im * im).squareRoot()
            }
        }
        for note in Piano.range {
            let part = organ.render(midi: [note], seconds: 0.8).left[11025..<33075]
            let own = strength(part, key: note)
            XCTAssertGreaterThan(own, 3 * strength(part, key: note - 1), "key \(note)")
            XCTAssertGreaterThan(own, 3 * strength(part, key: note + 1), "key \(note)")
        }
        // Held past every loop: still sounding, no clicks where loops join.
        let long = organ.render(midi: [60, 64, 67], seconds: 14)
        XCTAssertEqual(max(long.left.map(abs).max()!, long.right.map(abs).max()!), 0.4, accuracy: 0.001)
        func jump(_ r: Range<Int>) -> Float { zip(long.left[r], long.left[r].dropFirst()).reduce(0) { max($0, abs($1.0 - $1.1)) } }
        XCTAssertLessThan(jump(88200..<600_000), 2 * jump(22050..<88200))
        for second in 1..<13 {
            XCTAssertGreaterThan(long.left[(second * 44100)..<(second * 44100 + 4410)].map(abs).max()!, 0.05)
        }
        XCTAssertEqual(long.left.last!, 0, accuracy: 0.0001)
    }

    func testPianoChordSound() throws {
        let sound = try grandPiano().render(midi: [48, 52, 55], sampleRate: 44100)
        XCTAssertEqual(sound.count, Int(GrandPiano.seconds * 44100))
        XCTAssertEqual(max(sound.left.map(abs).max()!, sound.right.map(abs).max()!), 0.6, accuracy: 0.001)
        XCTAssertNotEqual(sound.left, sound.right, "real stereo")
        XCTAssertGreaterThan(sound.left[0..<2205].map(abs).max()!, 0.05, "answers at once")
        XCTAssertGreaterThan(sound.left[88200..<92610].map(abs).max()!, 0.02, "still ringing after two seconds")
        XCTAssertEqual(sound.left.last!, 0, accuracy: 0.0001)
    }

    func testSequencerTiming() {
        let s = Sequencer(sampleRate: 44100, tempo: 130)
        func run(_ frames: Int, chunk: Int = 512) -> [Float] {
            var out: [Float] = []
            while out.count < frames {
                var block = [Float](repeating: 9, count: min(chunk, frames - out.count))
                var other = block
                block.withUnsafeMutableBufferPointer { l in other.withUnsafeMutableBufferPointer { s.render(left: l, right: $0) } }
                XCTAssertEqual(block, other)
                out += block
            }
            return out
        }
        for i in 0..<16 { s.set(block([Float(i + 1)]), at: i) } // one-sample clicks
        XCTAssertTrue(run(5000).allSatisfy { $0 == 0 }, "silent until started")
        s.start()
        let beat = 44100.0 * 60 / 130
        let clicks = run(Int(beat * 33)).enumerated().filter { $0.element != 0 }
        XCTAssertEqual(clicks.count, 33)
        for (i, click) in clicks.enumerated() {
            XCTAssertEqual(click.element, Float(i % 16 + 1), "loops back to square 1")
            XCTAssertEqual(Double(click.offset), Double(i) * beat, accuracy: 1.5)
        }

        // Empty squares let a chord ring; the next chord cuts it off.
        for i in 0..<16 { s.set(nil, at: i) }
        s.setTempo(120)
        s.set(block([Float](repeating: 1, count: 200_000)), at: 0)
        s.set(block([Float](repeating: 0.5, count: 200_000)), at: 2)
        s.stop()
        _ = run(2000)
        s.start()
        let held = run(22050 * 3)
        XCTAssertEqual(held[22050 + 11000], 1)
        XCTAssertEqual(held[44100 + 2000], 0.5)
        XCTAssertEqual(s.currentStep, 2)
        s.stop()
        XCTAssertNil(s.currentStep)
        XCTAssertEqual(run(2000).last, 0)
    }

    func testStylesExportAsHeard() {
        var squares = [MidiFile.Square?](repeating: nil, count: 16)
        squares[0] = .init(notes: [48, 52, 55], style: PlayStyle(mode: .arpeggio))
        squares[2] = .init(notes: [48, 52, 55], style: PlayStyle(mode: .bassChord))
        squares[4] = .init(notes: [50, 53, 57], style: PlayStyle(mode: .pulse, fast: true))
        squares[5] = .init(notes: [40, 47, 52, 56, 59, 64], style: PlayStyle(mode: .strum))
        XCTAssertEqual(Sequencer(sampleRate: 44100, tempo: 97).tempo, 97, accuracy: 0.001)
        let notes = parse(MidiFile.data(squares: squares, tempo: 120)).notes
        XCTAssertEqual(notes.filter { $0[0] < 2 }, [[0, 48, 0.5], [0.5, 52, 0.5], [1, 55, 0.5], [1.5, 60, 0.5]])
        XCTAssertEqual(notes.filter { (2..<4).contains($0[0]) }, [[2, 48, 1], [3, 52, 1], [3, 55, 1], [3, 60, 1]])
        XCTAssertEqual(notes.filter { (4..<5).contains($0[0]) }.map { $0[0] }, [4, 4.25, 4.5, 4.75].flatMap { [$0, $0, $0] })
        let down = notes.filter { (5..<6).contains($0[0]) }
        XCTAssertEqual(down.map { $0[1] }, [40, 47, 52, 56, 59, 64], "a downstroke runs low to high")
        XCTAssertEqual(down.last![0], 5 + 5 * 0.018 * 2, accuracy: 0.01, "with its slight timing offsets")
    }

    func testPatterns() {
        let c = [48, 52, 55]
        for mode in PlayStyle.Mode.allCases { for direction in PlayStyle.Direction.allCases { for fast in [false, true] {
            for notes in [[48], [48, 55], c, [40, 47, 52, 56, 59, 64]] {
                let p = Pattern(PlayStyle(mode: mode, direction: direction, fast: fast), notes: notes)
                XCTAssertEqual(p.hits.first?.tick, 0)
                XCTAssertTrue(p.hits.allSatisfy { !$0.notes.isEmpty && $0.tick < (p.cycle ?? 1) })
                XCTAssertEqual(Set(p.hits.map(\.tick)).count, p.hits.count)
                XCTAssertTrue(p.hits.flatMap(\.notes).allSatisfy { n in notes.contains(n) || n == notes[0] + 12 })
            }
        } } }
        XCTAssertEqual(Pattern(PlayStyle(mode: .arpeggio, direction: .down), notes: c).hits.map(\.notes), [[60], [55], [52], [48]])
        let random = Pattern(PlayStyle(mode: .arpeggio, direction: .random), notes: c).hits.map(\.notes)
        XCTAssertEqual(random, Pattern(PlayStyle(mode: .arpeggio, direction: .random), notes: c).hits.map(\.notes), "export matches playback")
        XCTAssertTrue(zip(random, random.dropFirst()).allSatisfy { $0 != $1 })
        XCTAssertTrue(Pattern(PlayStyle(mode: .strum), notes: []).hits.isEmpty)
    }

    func testActiveSquares() {
        let s = Sequencer(sampleRate: 44100, tempo: 120)
        func run(_ frames: Int) -> [Float] {
            var l = [Float](repeating: 0, count: frames), r = l
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { s.render(left: a, right: $0) } }
            return l
        }
        for i in 0..<16 { s.set(block([Float(i + 1)]), at: i) }
        for length in [4, 8, 12, 16] {
            s.setLength(length)
            s.start()
            // Twenty beats, stopping just short of the next.
            XCTAssertEqual(run(22050 * 20 - 100).filter { $0 != 0 }, (0..<20).map { Float($0 % length + 1) }, "\(length) squares")
        }
        // Shortened past the playhead: finishes the beat, then starts over.
        s.setLength(16)
        s.start()
        _ = run(22050 * 10 - 100)
        s.setLength(4)
        XCTAssertEqual(run(22050 * 5).filter { $0 != 0 }, [1, 2, 3, 4, 1])

        // Play means only the squares: a chord looping above ends.
        (0..<16).forEach { s.set(nil, at: $0) }
        s.perform(-1, .init(cycle: 12, hits: [0: .init(sounds: [.init(Stereo(mono: [9, 9]), loop: 0...1)], cuts: true)]))
        XCTAssertEqual(run(30000).last, 9)
        s.start()
        _ = run(2000)
        XCTAssertTrue(run(88200).allSatisfy { $0 == 0 })
    }

    func testPatternsPlayInTime() {
        let s = Sequencer(sampleRate: 44100, tempo: 120)
        func run(_ frames: Int) -> [Float] {
            var l = [Float](repeating: 0, count: frames), r = l
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { s.render(left: a, right: $0) } }
            return l
        }
        func clicks(_ x: [Float]) -> [Int] { x.indices.filter { x[$0] != 0 } }
        func click(_ v: Float, loop: ClosedRange<Int>? = nil) -> Sequencer.Part.Hit { .init(sounds: [.init(Stereo(mono: [v]), loop: loop)], cuts: true) }
        let eighths = Sequencer.Part(cycle: 12, hits: [0: click(1), 6: click(2)])
        s.set(eighths, at: 0)
        s.start()
        // It carries on through the empty squares, every quarter of a second.
        let heard = clicks(run(44100 * 2))
        XCTAssertEqual(heard.count, 8)
        for (i, at) in heard.enumerated() { XCTAssertEqual(Double(at), Double(i) * 11025, accuracy: 1.5) }
        s.silence()
        XCTAssertNil(s.currentStep)
        _ = run(2000)
        XCTAssertTrue(clicks(run(44100)).isEmpty, "Escape stops everything")

        // By hand: a bar, then it stops; a held sound ends with it.
        s.perform(-1, eighths, limit: 48)
        XCTAssertEqual(clicks(run(44100 * 4)).count, 8)
        s.perform(-1, .init(cycle: nil, hits: [0: click(1, loop: 0...0)]), limit: 12)
        let held = run(44100)
        XCTAssertEqual(held[20000], 1)
        XCTAssertEqual(held[24000], 0)
        s.perform(-1, eighths)
        XCTAssertEqual(clicks(run(44100 * 4)).count, 16, "keeps going while a key is held")
        s.end(-1)
        XCTAssertTrue(clicks(run(44100)).isEmpty)

        // Humanize: late by at most 22 ms, never early, and not all alike.
        s.perform(-1, .init(cycle: 6, hits: [0: click(1)], humanize: true))
        let loose = run(44100 * 4)
        let late = clicks(loose).enumerated().map { $0.element - $0.offset * 11025 }
        XCTAssertEqual(late.count, 16)
        XCTAssertTrue(late.allSatisfy { (0...980).contains($0) }, "\(late)")
        XCTAssertGreaterThan(Set(late).count, 8)
    }

    func testHeldNotes() {
        let s = Sequencer(sampleRate: 44100)
        func run(_ frames: Int) -> [Float] {
            var l = [Float](repeating: 0, count: frames), r = l
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { s.render(left: a, right: $0) } }
            return l
        }
        // Plays 1, then loops 2 3 for as long as the key is down.
        s.press(5, [.init(Stereo(mono: [1, 2, 3, 99]), loop: 1...2, gain: 0.5)])
        XCTAssertEqual(run(6), [0.5, 1, 1.5, 1, 1.5, 1])
        s.start()
        XCTAssertEqual(run(2000).last, 0, "Play means only the squares")
        s.press(5, [.init(Stereo(mono: [1, 2, 3, 99]), loop: 1...2, gain: 0.5)])
        XCTAssertGreaterThan(run(2000).last!, 0.9, "but you can play along once it runs")
        s.end(5)
        XCTAssertEqual(run(2000).last, 0)
        // A struck note ends by itself; releasing held notes leaves it ringing.
        s.press(6, [.init(Stereo(mono: [Float](repeating: 1, count: 3000)))])
        s.endAll()
        XCTAssertEqual(run(2000).last, 1)
        XCTAssertEqual(run(2000).last, 0)
        XCTAssertEqual(Voicing(placing: [48, 52, 55]).text, "x 3 2 0 x x")
        XCTAssertEqual(Set(Voicing(placing: [48, 52, 55]).midi.compactMap { $0 }), [48, 52, 55])
    }

    private func block(_ x: [Float]) -> Sequencer.Part {
        .init(cycle: nil, hits: [0: .init(sounds: [.init(Stereo(mono: x))], cuts: true)])
    }

    /// Reads a MIDI file with Apple's own parser: [beat, note, length in beats].
    private func parse(_ data: Data) -> (notes: [[Double]], tempo: Double) {
        var sequence: MusicSequence?
        NewMusicSequence(&sequence)
        XCTAssertEqual(MusicSequenceFileLoadData(sequence!, data as CFData, .midiType, []), noErr)
        var track: MusicTrack?
        MusicSequenceGetIndTrack(sequence!, 0, &track)
        var tempoTrack: MusicTrack?
        MusicSequenceGetTempoTrack(sequence!, &tempoTrack)
        var notes: [[Double]] = [], tempo = 0.0
        for t in [track!, tempoTrack!] {
            var iterator: MusicEventIterator?
            NewMusicEventIterator(t, &iterator)
            var has: DarwinBoolean = false
            MusicEventIteratorHasCurrentEvent(iterator!, &has)
            while has.boolValue {
                var time = 0.0, type: MusicEventType = 0, pointer: UnsafeRawPointer?, size: UInt32 = 0
                MusicEventIteratorGetEventInfo(iterator!, &time, &type, &pointer, &size)
                if type == kMusicEventType_MIDINoteMessage {
                    let n = pointer!.load(as: MIDINoteMessage.self)
                    notes.append([time, Double(n.note), Double(n.duration)])
                }
                if type == kMusicEventType_ExtendedTempo { tempo = pointer!.load(as: ExtendedTempoEvent.self).bpm }
                XCTAssertNotEqual(type, kMusicEventType_MIDIChannelMessage, "no instrument may be chosen")
                MusicEventIteratorNextEvent(iterator!)
                MusicEventIteratorHasCurrentEvent(iterator!, &has)
            }
        }
        return (notes, tempo)
    }

    func testMidiExport() throws {
        var beats = [[Int]?](repeating: nil, count: 16)
        beats[0] = [48, 52, 55]
        beats[4] = [55, 59, 62]
        beats[15] = [48, 48]
        let (notes, tempo) = parse(MidiFile.data(squares: beats.map { $0.map { .init(notes: $0) } }, tempo: 90))
        XCTAssertEqual(tempo, 90, accuracy: 0.01)
        XCTAssertEqual(notes, [[0, 48, 4], [0, 52, 4], [0, 55, 4], [4, 55, 11], [4, 59, 11], [4, 62, 11], [15, 48, 1]])
        XCTAssertEqual(MidiFile.variableLength(480), [0x83, 0x60])
    }

    func testSpellingAndFingers() {
        XCTAssertEqual(Chord(root: 0, quality: ChordQuality.all[1]).noteNames, ["C", "E♭", "G"])
        XCTAssertEqual(Chord(root: 6, quality: ChordQuality.all[0]).noteNames, ["F♯", "A♯", "C♯"])
        XCTAssertEqual(Voicing("133211").fingering?.fingers, [1, 3, 4, 2, 1, 1])
        XCTAssertEqual(Voicing("133211").fingering?.barre, 0...5)
        XCTAssertEqual(Voicing("x32010").fingering?.fingers, [nil, 3, 2, nil, 1, nil])
    }

    /// Guitar-like tone: harmonics (low E gets a fundamental weaker than its overtones), decay and noise.
    private func tone(_ f: Double, rate: Double, count: Int) -> [Float] {
        let level = [0.4, 1.0, 0.7, 0.4, 0.25, 0.1]
        return (0..<count).map { n in
            let t = Double(n) / rate
            let v = level.enumerated().reduce(0.0) { $0 + $1.element * sin(2 * .pi * f * Double($1.offset + 1) * t + Double($1.offset)) }
            return Float(0.05 * v * exp(-t) + Double.random(in: -0.002...0.002))
        }
    }

    func testTunerAccuracy() {
        var worst = 0.0
        for rate in [44100.0, 48000, 96000] {
            let detector = PitchDetector(sampleRate: rate)
            for string in 0..<6 {
                for cents in stride(from: -90.0, through: 90, by: 15) {
                    let f = Guitar.frequency(midi: Double(Guitar.openMidi[string]) + cents / 100)
                    guard let got = detector.detect(tone(f, rate: rate, count: detector.frameSize)) else {
                        XCTFail("no pitch: string \(string) \(cents) at \(rate)"); continue
                    }
                    XCTAssertEqual(TuningReading.nearestString(to: got), string)
                    worst = max(worst, abs(TuningReading.cents(got, string: string) - cents))
                }
            }
        }
        print("WORST TUNER ERROR: \(worst) cents")
        XCTAssertLessThan(worst, 2)
    }

    func testTunerIgnoresSilenceAndNoise() {
        let d = PitchDetector(sampleRate: 48000)
        XCTAssertNil(d.detect([Float](repeating: 0, count: d.frameSize)))
        XCTAssertNil(d.detect([]))
        for _ in 0..<20 { XCTAssertNil(d.detect((0..<d.frameSize).map { _ in Float.random(in: -0.2...0.2) })) }
    }

    func testReferenceNotesAreInTune() {
        let d = PitchDetector(sampleRate: 44100)
        for s in 0..<6 {
            let note = PluckedString.strum(midi: [Guitar.openMidi[s]], sampleRate: 44100)
            let got = d.detect(Array(note[22050..<(22050 + d.frameSize)]))
            XCTAssertNotNil(got)
            XCTAssertEqual(TuningReading.cents(got ?? 1, string: s), 0, accuracy: 3)
        }
    }
}

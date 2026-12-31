import AVFoundation
import GuitarCore

/// Plays synthesized strings, a recorded grand piano and organ, and hosts the sequencer's sound.
@MainActor
final class Player {
    static let shared = Player()
    nonisolated static let sequencer = Sequencer(sampleRate: 44100)
    var sequencer: Sequencer { Self.sequencer }
    private var engine = AVAudioEngine()
    /// For the tuner's reference notes, which skip the effects.
    private var dryNode = AVAudioPlayerNode()
    private var chain = EffectChain()
    var effects = EffectSettings() { didSet { chain.apply(effects) } }
    var tempo = 120.0 { didSet { sequencer.setTempo(tempo) } }
    private var observer: NSObjectProtocol?
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    private var sounds: [SoundKey: Stereo] = [:]

    private init() {
        buildEngine()
        AudioDevices.shared.onOutputChange = { Player.shared.changeOutput() }
    }

    /// Moves to the picked sound card without losing the sequencer's place.
    private func changeOutput() {
        let wasRunning = engine.isRunning || sequencer.currentStep != nil
        engine.stop()
        buildEngine()
        if wasRunning { _ = startEngine() }
    }

    private func buildEngine() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        engine = AVAudioEngine()
        dryNode = AVAudioPlayerNode()
        chain = EffectChain()
        let mix = AVAudioMixerNode()
        // Left alone, the engine follows the system's output by itself.
        if let device = AudioDevices.shared.output { engine.outputNode.use(device.id) }
        let source = Self.source(for: sequencer, format: format)
        engine.attach(source)
        engine.attach(dryNode)
        engine.attach(mix)
        engine.connect(source, to: mix, format: format)
        chain.connect(engine, from: mix, to: engine.mainMixerNode, format: format)
        chain.apply(effects)
        engine.connect(dryNode, to: engine.mainMixerNode, format: format)
        // A change such as plugging in headphones stops the engine; carry on if a loop is playing.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if Player.shared.sequencer.currentStep != nil { _ = Player.shared.startEngine() }
                }
            }
    }

    /// Outside the main actor because the block runs on the sound thread.
    private nonisolated static func source(for sequencer: Sequencer, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, _, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            sequencer.render(left: UnsafeMutableBufferPointer<Float>(buffers[0]),
                             right: UnsafeMutableBufferPointer<Float>(buffers[1]))
            return noErr
        }
    }

    func startEngine() -> Bool {
        if engine.isRunning { return true }
        do { try engine.start() } catch { return false }
        return true
    }

    /// One plain string, with no effects, to tune by ear.
    func playReference(midi: Int) {
        let samples = Stereo(mono: PluckedString.strum(midi: [midi], sampleRate: format.sampleRate))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), startEngine() else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (channel, side) in [samples.left, samples.right].enumerated() {
            side.withUnsafeBufferPointer { buffer.floatChannelData![channel].update(from: $0.baseAddress!, count: side.count) }
        }
        dryNode.stop()
        dryNode.scheduleBuffer(buffer)
        dryNode.play()
    }

    /// Previews and chords from the computer keyboard replace one another.
    private static let hand = -1

    /// Plays a chord in its style for a bar, or until `endHold` if it loops.
    func preview(_ clip: ChordClip, loopRate: Double? = nil) {
        if let loopRate { return hold(clip, loopRate: loopRate) }
        guard !clip.midi.isEmpty, startEngine() else { return }
        // A held organ chord would never end by itself.
        let ticks = clip.style.mode == .block ? Int(2.5 * tempo / 60 * Double(Pattern.ticksPerBeat)) : 4 * Pattern.ticksPerBeat
        sequencer.perform(Self.hand, part(for: clip), limit: ticks)
    }
    /// Plays a single note.
    func preview(note: Int, on instrument: ChordClip.Instrument) {
        preview(ChordClip(instrument: instrument, name: "", midi: [note]))
    }
    /// Plays a chord in its style until `endHold`.
    func hold(_ clip: ChordClip, loopRate: Double? = nil) {
        guard !clip.midi.isEmpty, startEngine() else { return endHold() }
        sequencer.perform(Self.hand, part(for: clip, loops: loopRate != nil), rate: loopRate ?? 1)
    }
    func endHold() { sequencer.end(Self.hand) }

    /// Plays one note from the computer keyboard. Organ notes last until `release`.
    func press(_ note: Int, on instrument: ChordClip.Instrument) {
        guard startEngine() else { return }
        // Several can overlap, so each is quieter than a full chord.
        sequencer.press(note, single(note, on: instrument).map { instrument == .organ ? $0 : $0.scaled(0.6) })
    }
    func release(_ note: Int) { sequencer.end(note) }

    private func single(_ note: Int, on instrument: ChordClip.Instrument) -> [Sequencer.Live] {
        if instrument == .organ { return Self.organ?.held([note]) ?? [] }
        return [Sequencer.Live(sound(instrument, [note]), note: note)]
    }

    /// Evens out loudness between styles, measured against a plain chord. Ringing
    /// notes pile up in some, most of all in piano arpeggios.
    private static func trim(_ instrument: ChordClip.Instrument, _ mode: PlayStyle.Mode) -> Float {
        switch (instrument, mode) {
        case (_, .block): 1
        case (.guitar, .arpeggio): 0.55
        case (.guitar, .pulse): 0.8
        case (.guitar, _): 1
        case (.piano, .arpeggio): 0.33
        case (.piano, .pulse): 0.55
        case (.piano, _): 0.7
        case (.organ, .pulse): 1.7
        case (.organ, _): 1.3
        }
    }

    /// Turns a chord and its style into sounds for the sequencer. Looping makes a
    /// plain chord repeat every bar; the other styles already repeat.
    func part(for clip: ChordClip, loops: Bool = false) -> Sequencer.Part {
        let pattern = Pattern(clip.style, notes: clip.midi)
        let organ = clip.instrument == .organ
        var hits: [Int: Sequencer.Part.Hit] = [:]
        var rests: Set<Int> = []
        for hit in pattern.hits {
            let sounds: [Sequencer.Live]
            if clip.style.mode == .block, !organ {
                sounds = [Sequencer.Live(sound(clip.instrument, clip.midi))]
            } else {
                // More notes at once means each is quieter.
                let level = hit.gain * Self.trim(clip.instrument, clip.style.mode) * (organ ? (hit.notes.count == 1 ? 1.6 : 1) : 0.85 / Float(hit.notes.count).squareRoot())
                sounds = hit.notes.enumerated().flatMap { i, note in
                    single(note, on: clip.instrument).map { $0.scaled(level, delay: Int(Double(i) * hit.spread * format.sampleRate)) }
                }
            }
            // Organ notes never fade, so each hit has to end the one before.
            hits[hit.tick] = .init(sounds: sounds, cuts: hit.cuts || organ)
            if organ, clip.style.mode == .pulse { rests.insert(hit.tick + (clip.style.fast ? 2 : 4)) }
        }
        return Sequencer.Part(cycle: pattern.cycle ?? (loops ? 4 * Pattern.ticksPerBeat : nil), hits: hits, rests: rests, humanize: clip.style.humanize)
    }

    private struct SoundKey: Hashable {
        let instrument: ChordClip.Instrument
        let midi: [Int]
    }
    private func sound(_ instrument: ChordClip.Instrument, _ midi: [Int]) -> Stereo {
        let key = SoundKey(instrument: instrument, midi: midi)
        if let made = sounds[key] { return made }
        let made = instrument == .guitar
            ? Stereo(mono: PluckedString.strum(midi: midi, sampleRate: format.sampleRate))
            : Self.piano?.render(midi: midi, sampleRate: format.sampleRate) ?? .empty
        if sounds.count >= 48 { sounds = [:] } // the sequencer keeps the ones it needs
        sounds[key] = made
        return made
    }

    /// Loaded once; `loadPiano` does it ahead of time so the first chord is instant.
    private nonisolated static let piano = try? GrandPiano(folder: folder("Piano"))
    private nonisolated static let organ = try? TonewheelOrgan(folder: folder("Organ"))
    nonisolated static let hasOrgan = FileManager.default.fileExists(atPath: folder("Organ").path)

    private nonisolated static func folder(_ name: String) -> URL {
        let bundled = Bundle.main.resourceURL!.appendingPathComponent(name)
        #if DEBUG
        if !FileManager.default.fileExists(atPath: bundled.path) { // tests run outside the app
            return URL(fileURLWithPath: #filePath).appendingPathComponent("../../../Resources/\(name)").standardizedFileURL
        }
        #endif
        return bundled
    }
    nonisolated static func loadPiano() {
        Task.detached {
            // Using the value matters: an unused read is optimized away in release builds.
            if piano == nil { NSLog("The piano recordings could not be loaded from %@", folder("Piano").path) }
        }
    }
    nonisolated static func loadOrgan() {
        Task.detached {
            if organ == nil { NSLog("The organ recordings could not be loaded from %@", folder("Organ").path) }
        }
    }

    /// Stops every sound at once, echoes included.
    func silence() {
        sequencer.silence()
        dryNode.stop()
        chain.silence()
    }
}

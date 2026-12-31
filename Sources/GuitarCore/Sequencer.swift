import Foundation

/// Loops through a row of squares, one beat each, and plays chords by hand. Audio is
/// produced on the sound thread, so timing does not depend on how busy the interface is.
public final class Sequencer: @unchecked Sendable {
    public static let count = 16
    private static let ticks = Pattern.ticksPerBeat

    /// One sound, optionally looping until it is cut.
    public struct Live {
        let sound: Stereo
        let loop: ClosedRange<Int>?
        var gain: Float
        /// Striking the same note again replaces it.
        var note: Int?
        /// Samples to wait before it starts.
        var delay = 0
        public init(_ sound: Stereo, loop: ClosedRange<Int>? = nil, gain: Float = 1, note: Int? = nil, delay: Int = 0) {
            self.sound = sound
            self.loop = loop
            self.gain = gain
            self.note = note
            self.delay = delay
        }
        public func scaled(_ factor: Float, delay: Int = 0) -> Live {
            var copy = self
            copy.gain *= factor
            copy.delay = delay
            return copy
        }
    }

    /// A pattern turned into sounds.
    public struct Part {
        public struct Hit {
            var sounds: [Live]
            var cuts: Bool
            public init(sounds: [Live], cuts: Bool) {
                self.sounds = sounds
                self.cuts = cuts
            }
        }
        let cycle: Int?
        let hits: [Int: Hit]
        /// Ticks at which everything stops, for instruments that would otherwise hold.
        let rests: Set<Int>
        let humanize: Bool
        public init(cycle: Int?, hits: [Int: Hit], rests: Set<Int> = [], humanize: Bool = false) {
            self.cycle = cycle
            self.hits = hits
            self.rests = rests
            self.humanize = humanize
        }
    }

    private struct Voice {
        var live: Live
        var position = 0
        /// Samples left before a cut-off voice is silent; nil while it rings.
        var fade: Int?
        /// nil for the loop; otherwise the key that started it.
        var key: Int?
    }
    /// A part being played by hand.
    private struct Performance {
        let key: Int
        let part: Part
        let limit: Int?
        /// Ticks played for each tick of the tempo.
        let rate: Double
        var tick = 0
        var untilTick = 0.0
    }

    private let sampleRate: Double
    private let fadeLength: Int
    private let lock = NSLock()
    private var tickLength: Double
    private var voices: [Voice] = []
    private var random: UInt64 = 1

    private var squares = [Part?](repeating: nil, count: Sequencer.count)
    private var length = Sequencer.count
    private var step: Int?
    private var position = 0
    private var untilTick = 0.0
    private var playing: Part?
    private var playingTick = 0
    private var performance: Performance?

    public init(sampleRate: Double, tempo: Double = 120) {
        self.sampleRate = sampleRate
        fadeLength = Int(sampleRate * 0.012)
        tickLength = sampleRate * 60 / tempo / Double(Self.ticks)
        voices.reserveCapacity(64)
    }

    /// The square being played, or nil when stopped.
    public var currentStep: Int? { lock.withLock { step } }

    public func set(_ part: Part?, at index: Int) { lock.withLock { squares[index] = part } }

    /// How many squares play before going back to the first.
    public func setLength(_ squares: Int) { lock.withLock { length = min(max(squares, 1), Self.count) } }

    public var tempo: Double { lock.withLock { sampleRate * 60 / tickLength / Double(Self.ticks) } }

    public func setTempo(_ tempo: Double) {
        lock.withLock {
            let new = sampleRate * 60 / tempo / Double(Self.ticks)
            untilTick *= new / tickLength // keep the place within the current tick
            performance?.untilTick *= new / tickLength
            tickLength = new
        }
    }
    /// Plays from the first square, and nothing else: chords played by hand stop.
    public func start() {
        lock.withLock {
            performance = nil
            cut { _ in true }
            position = 0
            untilTick = 0
            playing = nil
            step = 0
        }
    }
    public func stop() {
        lock.withLock {
            step = nil
            playing = nil
            cut { $0.key == nil }
        }
    }

    /// Plays a part by hand, replacing whatever `key` was playing. It repeats for
    /// `limit` ticks, or until `end`. A `rate` of 2 plays it twice as fast as the tempo.
    public func perform(_ key: Int, _ part: Part, limit: Int? = nil, rate: Double = 1) {
        lock.withLock {
            cut { $0.key == key }
            performance = Performance(key: key, part: part, limit: limit, rate: rate)
        }
    }
    /// Stops a part. Held sounds end; struck ones ring out.
    public func end(_ key: Int) {
        lock.withLock {
            if performance?.key == key { performance = nil }
            cut { $0.key == key && $0.live.loop != nil }
        }
    }
    /// Starts sounds under a key, replacing whatever that key was playing.
    public func press(_ key: Int, _ sounds: [Live]) {
        lock.withLock {
            cut { $0.key == key }
            add(sounds, key: key)
        }
    }
    public func endAll() {
        lock.withLock {
            performance = nil
            cut { $0.key != nil && $0.live.loop != nil }
        }
    }
    /// Stops the loop and every sound.
    public func silence() {
        lock.withLock {
            step = nil
            playing = nil
            performance = nil
            cut { _ in true }
        }
    }

    // Everything below runs with the lock held.

    private func cut(where match: (Voice) -> Bool) {
        for i in voices.indices where voices[i].fade == nil && match(voices[i]) {
            voices[i].fade = voices[i].live.delay > 0 ? 0 : fadeLength
        }
    }
    private func add(_ sounds: [Live], key: Int?) {
        for live in sounds where live.sound.count > 0 {
            if let note = live.note { cut { $0.key == key && $0.live.note == note } }
            voices.append(Voice(live: live, key: key))
        }
    }
    private func chance() -> Double {
        random = random &* 6364136223846793005 &+ 1442695040888963407
        return Double(random >> 40) / Double(1 << 24)
    }
    private func play(_ part: Part, tick: Int, key: Int?) {
        let now = part.cycle.map { tick % $0 } ?? tick
        if part.rests.contains(now) { cut { $0.key == key } }
        guard let hit = part.hits[now] else { return }
        if hit.cuts { cut { $0.key == key } }
        guard part.humanize else { return add(hit.sounds, key: key) }
        let late = chance() * 0.016, soft = Float(0.75 + 0.25 * chance())
        add(hit.sounds.map { live in
            live.scaled(soft * Float(0.9 + 0.1 * chance()), delay: live.delay + Int((late + chance() * 0.006) * sampleRate))
        }, key: key)
    }

    public func render(left: UnsafeMutableBufferPointer<Float>, right: UnsafeMutableBufferPointer<Float>) {
        lock.lock()
        defer { lock.unlock() }
        left.update(repeating: 0)
        right.update(repeating: 0)
        let count = min(left.count, right.count)
        var start = 0
        while start < count {
            if step != nil, untilTick < 1 {
                if position % Self.ticks == 0 {
                    if position >= length * Self.ticks { position = 0 }
                    step = position / Self.ticks
                    // An empty square lets the previous chord carry on.
                    if let part = squares[position / Self.ticks] {
                        cut { $0.key == nil }
                        playing = part
                        playingTick = 0
                    }
                }
                if let playing { play(playing, tick: playingTick, key: nil) }
                playingTick += 1
                position += 1
                untilTick += tickLength
            }
            if var now = performance, now.untilTick < 1 {
                if let limit = now.limit, now.tick >= limit {
                    performance = nil
                    cut { $0.key == now.key && $0.live.loop != nil }
                } else {
                    play(now.part, tick: now.tick, key: now.key)
                    now.tick += 1
                    now.untilTick += tickLength / now.rate
                    performance = now
                }
            }
            var length = count - start
            if step != nil { length = min(length, Int(untilTick)) }
            if let performance { length = min(length, Int(performance.untilTick)) }
            for v in voices.indices { mix(&voices[v], left, right, from: start, length: length) }
            voices.removeAll { $0.position >= $0.live.sound.count || $0.fade == 0 }
            if step != nil { untilTick -= Double(length) }
            performance?.untilTick -= Double(length)
            start += length
        }
    }

    private func mix(_ voice: inout Voice, _ left: UnsafeMutableBufferPointer<Float>,
                     _ right: UnsafeMutableBufferPointer<Float>, from start: Int, length: Int) {
        var done = min(voice.live.delay, length)
        voice.live.delay -= done
        let live = voice.live
        while done < length, voice.fade != 0 {
            let end = live.loop.map { $0.upperBound + 1 } ?? live.sound.count
            var n = min(length - done, end - voice.position)
            if let fade = voice.fade { n = min(n, fade) }
            guard n > 0 else { return }
            for i in 0..<n {
                let gain = live.gain * (voice.fade.map { Float($0 - i) / Float(fadeLength) } ?? 1)
                left[start + done + i] += live.sound.left[voice.position + i] * gain
                right[start + done + i] += live.sound.right[voice.position + i] * gain
            }
            voice.position += n
            done += n
            if let fade = voice.fade { voice.fade = fade - n }
            if let loop = live.loop, voice.position == end { voice.position = loop.lowerBound }
        }
    }
}

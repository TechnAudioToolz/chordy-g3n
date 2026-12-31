import AVFoundation
import GuitarCore
import SwiftUI

/// Reads the microphone and reports pitch on the main queue. The audio tap runs
/// off the main thread, so this stays outside the main actor.
final class PitchInput {
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    /// Returns false if no microphone could be opened.
    func start(device: AudioDeviceID?, onPitch: @escaping (Double?) -> Void, onDeviceChange: @escaping () -> Void) -> Bool {
        stop()
        let engine = AVAudioEngine()
        if let device { engine.inputNode.use(device) }
        let format = engine.inputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return false }
        var detector = PitchDetector(sampleRate: format.sampleRate)
        var history: [Float] = []
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            if buffer.format.sampleRate != detector.sampleRate {
                detector = PitchDetector(sampleRate: buffer.format.sampleRate)
                history = []
            }
            // Add the channels up: a guitar may be in any input of an interface.
            var mono = [Float](repeating: 0, count: Int(buffer.frameLength))
            for channel in 0..<Int(buffer.format.channelCount) {
                for i in mono.indices { mono[i] += data[channel][i * buffer.stride] }
            }
            history.append(contentsOf: mono)
            if history.count > detector.frameSize { history.removeFirst(history.count - detector.frameSize) }
            let pitch = detector.detect(history)
            DispatchQueue.main.async { onPitch(pitch) }
        }
        do { try engine.start() } catch {
            engine.inputNode.removeTap(onBus: 0)
            return false
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in onDeviceChange() }
        self.engine = engine
        return true
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}

@MainActor
final class TunerModel: ObservableObject {
    enum Status { case idle, listening, denied, noInput }
    @Published private(set) var status = Status.idle
    /// The string being tuned; nil lets the tuner choose the nearest one.
    @Published private(set) var locked: Int?
    @Published private(set) var string: Int?
    @Published private(set) var cents: Double?
    @Published private(set) var frequency: Double?

    private let input = PitchInput()
    private let usesMicrophone: Bool
    private var visible = false
    private var recent: [Double] = []
    private var lastHeard = Date.distantPast
    private var ignoreUntil = Date.distantPast

    static let inTune = 5.0
    var isInTune: Bool { cents.map { abs($0) <= Self.inTune } ?? false }

    /// Tests pass false to drive the tuner with made-up readings.
    init(usesMicrophone: Bool = true) { self.usesMicrophone = usesMicrophone }

    private func changeInput() {
        guard visible, status == .listening || status == .noInput else { return }
        clear()
        listen()
    }

    func appear() {
        guard usesMicrophone else { status = .listening; return }
        visible = true
        AudioDevices.shared.onInputChange = { [weak self] in self?.changeInput() }
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard visible else { return }
            if allowed { listen() } else { status = .denied }
        }
    }
    func disappear() {
        visible = false
        input.stop()
        Player.shared.silence()
        clear()
        status = .idle
    }
    private func listen() {
        let started = input.start(
            device: AudioDevices.shared.input?.id,
            onPitch: { [weak self] pitch in MainActor.assumeIsolated { self?.receive(pitch) } },
            onDeviceChange: { [weak self] in MainActor.assumeIsolated {
                guard let self, self.visible else { return }
                self.listen()
            } })
        status = started ? .listening : .noInput
    }
    func retry() { listen() }

    func lock(_ string: Int?) {
        locked = string
        clear()
    }
    func playReference(_ string: Int) {
        clear()
        // Otherwise the tuner would hear its own note and report it as in tune.
        ignoreUntil = Date().addingTimeInterval(3)
        Player.shared.playReference(midi: Guitar.openMidi[string])
    }

    func receive(_ pitch: Double?, at now: Date = Date()) {
        guard now >= ignoreUntil else { return }
        guard let pitch else {
            if now.timeIntervalSince(lastHeard) > 1.5 { clear() }
            return
        }
        lastHeard = now
        // A jump of more than a semitone is a new note, so start averaging again.
        if let last = recent.last, abs(12 * log2(pitch / last)) > 1 { recent = [] }
        recent = Array((recent + [pitch]).suffix(5))
        // One stray reading should not move the needle.
        guard recent.count >= 2 else { return }
        let steady = recent.sorted()[recent.count / 2]
        let target = locked ?? TuningReading.nearestString(to: steady)
        string = target
        frequency = steady
        cents = TuningReading.cents(steady, string: target)
    }
    private func clear() {
        recent = []
        string = nil
        cents = nil
        frequency = nil
    }
}

struct TunerView: View {
    @ObservedObject var model: TunerModel

    var body: some View {
        VStack(spacing: 26) {
            Spacer(minLength: 0)
            switch model.status {
            case .denied:
                problem("The tuner needs your microphone",
                        "Turn on Chordy G3n in System Settings, under Privacy & Security, Microphone. Then reopen the app.",
                        "Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }
            case .noInput:
                problem("No microphone found", "Connect a microphone or audio interface, then try again.", "Try again") { model.retry() }
            case .idle, .listening:
                meter
            }
            Spacer(minLength: 0)
            strings
        }
        .padding(28)
        .onAppear { model.appear() }
        .onDisappear { model.disappear() }
    }

    private var accent: Color { model.isInTune ? Theme.surf : Theme.fiesta }

    private var instruction: String {
        guard let cents = model.cents else {
            if let locked = model.locked { return "Play the \(name(locked)) string" }
            return "Play one string"
        }
        if model.isInTune { return "In tune" }
        return cents < 0 ? "Too low. Tighten the string" : "Too high. Loosen the string"
    }
    private func name(_ string: Int) -> String {
        string == 0 ? "low E" : string == 5 ? "high E" : Guitar.stringNames[string]
    }

    private var meter: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .bottom) {
                Gauge(cents: model.cents, accent: accent)
                    .animation(.easeOut(duration: 0.12), value: model.cents)
                    .frame(maxWidth: 620)
                    .aspectRatio(2, contentMode: .fit)
                Text(model.string.map { Guitar.stringNames[$0] } ?? "–")
                    .font(.system(size: 110, weight: .bold))
                    .foregroundStyle(model.cents == nil ? Theme.muted : accent)
            }
            Text(instruction).font(.system(size: 22, weight: .semibold))
            Text(reading).font(.system(size: 14).monospacedDigit()).foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
    }
    private var reading: String {
        guard let f = model.frequency, let c = model.cents, let s = model.string else { return "Listening" }
        return String(format: "%.1f Hz    %+.0f cents    target %.1f Hz", f, c, Guitar.frequency(midi: Double(Guitar.openMidi[s])))
    }

    private var strings: some View {
        HStack(alignment: .top, spacing: 14) {
            ChoiceButton(title: "Auto", selected: model.locked == nil) { model.lock(nil) }
                .frame(height: 56)
                .help("Detect which string you are playing")
            ForEach(0..<6, id: \.self) { s in
                VStack(spacing: 8) {
                    Button { model.lock(s) } label: {
                        Text(Guitar.stringNames[s])
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(model.locked == s ? Theme.ink : .white)
                            .frame(width: 56, height: 56)
                            .background(model.locked == s ? Theme.surf : Theme.panel, in: Circle())
                            .overlay(Circle().stroke(model.string == s ? accent : .clear, lineWidth: 3))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tune \(name(s)) string")
                    .accessibilityAddTraits(model.locked == s ? .isSelected : [])
                    Button { model.playReference(s) } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .foregroundStyle(Theme.muted)
                            .frame(width: 44, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Hear this string in tune")
                    .accessibilityLabel("Hear \(name(s)) string in tune")
                }
            }
        }
    }

    private func problem(_ title: String, _ text: String, _ button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Text(title).font(.system(size: 24, weight: .bold))
            Text(text).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 420)
            ChoiceButton(title: button, selected: true, action: action)
        }
    }
}

/// Half-circle dial covering ±50 cents.
struct Gauge: View, Animatable {
    private var value: Double
    private let active: Bool
    private let accent: Color

    init(cents: Double?, accent: Color) {
        value = max(-50, min(50, cents ?? 0))
        active = cents != nil
        self.accent = accent
    }
    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height)
            let radius = min(size.width / 2, size.height) - 24
            func point(_ cents: Double, _ r: Double) -> CGPoint {
                let angle = (cents * 1.5 - 90) * .pi / 180
                return CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
            }
            for cents in stride(from: -50.0, through: 50, by: 5) {
                let major = cents.truncatingRemainder(dividingBy: 25) == 0
                let good = abs(cents) <= TunerModel.inTune
                var tick = Path()
                tick.move(to: point(cents, radius))
                tick.addLine(to: point(cents, radius - (major ? 26 : 15)))
                context.stroke(tick, with: .color(good ? Theme.surf : .white.opacity(major ? 0.7 : 0.35)),
                               style: StrokeStyle(lineWidth: good ? 4 : 2, lineCap: .round))
            }
            context.draw(Text("♭").font(.system(size: 22)).foregroundColor(Theme.muted), at: point(-50, radius - 46))
            context.draw(Text("♯").font(.system(size: 22)).foregroundColor(Theme.muted), at: point(50, radius - 46))
            guard active else { return }
            var needle = Path()
            needle.move(to: point(value, radius - 110))
            needle.addLine(to: point(value, radius - 6))
            context.stroke(needle, with: .color(accent), style: StrokeStyle(lineWidth: 6, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

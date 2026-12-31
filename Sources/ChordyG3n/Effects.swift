import AVFoundation
import SwiftUI

/// Slider positions, 0 to 1.
struct EffectSettings: Codable, Equatable {
    var reverb = 0.0
    var room = 0.35
    var slapback = 0.0
}

@MainActor
final class EffectsModel: ObservableObject {
    @Published var settings = EffectSettings() { didSet { Player.shared.effects = settings } }
}

/// Slapback, then reverb, then a limiter that only acts if the mix would distort.
struct EffectChain {
    static let echoTime = 0.12
    private let delay = AVAudioUnitDelay()
    private let reverb = AVAudioUnitEffect(audioComponentDescription: Self.apple(kAudioUnitSubType_Reverb2))
    private let limiter = AVAudioUnitEffect(audioComponentDescription: Self.apple(kAudioUnitSubType_PeakLimiter))

    private static func apple(_ type: OSType) -> AudioComponentDescription {
        AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: type,
                                  componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    }

    func connect(_ engine: AVAudioEngine, from input: AVAudioNode, to output: AVAudioNode, format: AVAudioFormat) {
        let nodes = [delay, reverb, limiter]
        nodes.forEach(engine.attach)
        for (a, b) in zip([input] + nodes, nodes + [output]) { engine.connect(a, to: b, format: format) }
    }

    func apply(_ settings: EffectSettings) {
        // One clear repeat, slightly dull like a tape echo.
        delay.delayTime = Self.echoTime
        delay.feedback = 0
        delay.lowPassCutoff = 6000
        delay.wetDryMix = Float(settings.slapback * 45)

        let room = settings.room
        set(kReverb2Param_DryWetMix, settings.reverb * 55)
        set(kReverb2Param_MinDelayTime, 0.004 + 0.016 * room)
        set(kReverb2Param_MaxDelayTime, 0.02 + 0.08 * room)
        let decay = 0.3 * pow(15, room) // from a small room (0.3 s) to a hall (4.5 s)
        set(kReverb2Param_DecayTimeAt0Hz, decay)
        set(kReverb2Param_DecayTimeAtNyquist, decay * 0.4)
    }
    private func set(_ parameter: AudioUnitParameterID, _ value: Double) {
        AudioUnitSetParameter(reverb.audioUnit, parameter, kAudioUnitScope_Global, 0, Float(value), 0)
    }

    /// Cuts off any sound still ringing.
    func silence() {
        delay.reset()
        reverb.reset()
    }
}

struct EffectsView: View {
    @ObservedObject var model: EffectsModel

    var body: some View {
        HStack(spacing: 10) {
            slider("Reverb", $model.settings.reverb, "How much reverb you hear")
            slider("Room size", $model.settings.room, "From a small room to a large hall")
            slider("Slapback", $model.settings.slapback, "Volume of a single quick echo")
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ help: String) -> some View {
        VStack(spacing: 1) {
            HStack(spacing: 0) {
                Text(title)
                Spacer(minLength: 2)
                Text("\(Int((value.wrappedValue * 100).rounded()))").monospacedDigit().foregroundStyle(Theme.muted)
            }
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            Slider(value: value, in: 0...1)
                .controlSize(.mini).tint(Theme.surf)
                .accessibilityLabel(title)
        }
        .frame(width: 80)
        .help(help)
    }
}

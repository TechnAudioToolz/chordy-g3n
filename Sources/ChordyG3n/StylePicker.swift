import GuitarCore
import SwiftUI

extension PlayStyle.Mode {
    /// Marks the style on a square; plain chords need no mark.
    var symbol: String? {
        switch self {
        case .block: nil
        case .strum: "arrow.up.arrow.down"
        case .arpeggio: "stairs"
        case .pulse: "ellipsis"
        case .bassChord: "square.stack.3d.up.fill"
        }
    }
    var help: String {
        switch self {
        case .block: "All the notes together, left to ring"
        case .strum: "Down and up strokes in a steady rhythm"
        case .arpeggio: "One note at a time"
        case .pulse: "The whole chord, repeated"
        case .bassChord: "The low note, then the rest of the chord"
        }
    }
}

/// How chords are played, below the chord buttons.
struct StylePicker: View {
    @Binding var style: PlayStyle
    @Binding var loops: Bool
    @Binding var loopRate: Double
    let play: () -> Void
    @State private var hoveringRate = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PlayStyle.Mode.allCases, id: \.self) { mode in
                ChoiceButton(title: mode.rawValue, selected: style.mode == mode) { change { $0.mode = mode } }
                    .help(mode.help)
            }
            if style.mode == .arpeggio {
                gap
                ForEach(PlayStyle.Direction.allCases, id: \.self) { direction in
                    ChoiceButton(title: direction.rawValue, selected: style.direction == direction) { change { $0.direction = direction } }
                }
            }
            if style.mode == .arpeggio || style.mode == .pulse {
                gap
                ChoiceButton(title: "1/8", selected: !style.fast) { change { $0.fast = false } }.help("Two to a beat")
                ChoiceButton(title: "1/16", selected: style.fast) { change { $0.fast = true } }.help("Four to a beat")
            }
            gap
            ChoiceButton(title: "Loop", selected: loops) {
                loops.toggle()
                if loops { play() }
            }
            .help("Keep repeating until you turn this off or press Escape")
            Menu {
                ForEach(Self.rates, id: \.self) { rate in
                    Toggle(rateName(rate), isOn: Binding(get: { loopRate == rate }, set: { _ in
                        loopRate = rate
                        loops = true
                        play()
                    }))
                }
            } label: {
                ChoiceLabel(title: Self.short(loopRate), selected: loops, minWidth: 0, hovering: hoveringRate)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .onHover { hoveringRate = $0 }
            .accessibilityLabel("Loop rate").accessibilityValue(rateName(loopRate))
            .help("How fast the loop repeats")
            Spacer(minLength: 0)
            ChoiceButton(title: "Humanize", selected: style.humanize) { change { $0.humanize.toggle() } }
                .help("Slightly loose timing and loudness, as if played by a person")
        }
        .lineLimit(1)
    }
    private var gap: some View { Divider().frame(height: 20).padding(.horizontal, 1) }

    static let rates = [0.5, 1, 2, 4]
    static func short(_ rate: Double) -> String { rate == 0.5 ? "½×" : "\(Int(rate))×" }
    private func rateName(_ rate: Double) -> String {
        // A plain chord comes round once a bar; the others have a rhythm to speed up.
        let block = [0.5: "every 2 bars", 1: "every bar", 2: "every 2 beats", 4: "every beat"]
        let rhythm = [0.5: "half speed", 1: "normal speed", 2: "double speed", 4: "four times as fast"]
        return "\(Self.short(rate))  \((style.mode == .block ? block : rhythm)[rate]!)"
    }

    /// Plays the chord so each style can be heard as it is picked.
    private func change(_ edit: (inout PlayStyle) -> Void) {
        edit(&style)
        play()
    }
}

import GuitarCore
import SwiftUI

/// The song's key and the Smooth switch, shared by every instrument.
@MainActor
final class Harmony: ObservableObject {
    static let shared = Harmony()
    /// nil shows every chord.
    @Published var key: MusicalKey? { didSet { Pitch.spelling = key?.spelling ?? Pitch.names } }
    /// Picks the voicing nearest to the last chord.
    @Published var smooth = false
    private(set) var lastScale = MusicalKey.Scale.major

    func setTonic(_ tonic: Int?) { key = tonic.map { MusicalKey(tonic: $0, scale: lastScale) } }
    func setScale(_ scale: MusicalKey.Scale) {
        lastScale = scale
        key?.scale = scale
    }
}

/// Key and scale menus, at the top left.
struct KeyPicker: View {
    @ObservedObject private var harmony = Harmony.shared
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text("Key").font(.system(size: 14, weight: .medium))
            menu(harmony.key.map { $0.spelling[$0.tonic] } ?? "Off", "Key") {
                item("Off", harmony.key == nil) { harmony.setTonic(nil) }
                Divider()
                ForEach(0..<12, id: \.self) { note in
                    item(name(note), harmony.key?.tonic == note) { harmony.setTonic(note) }
                }
            }
            .help("Pick a key to see the chords that fit it")
            if let key = harmony.key {
                menu(key.scale.rawValue, "Scale") {
                    ForEach(MusicalKey.Scale.allCases, id: \.self) { scale in
                        item(scale.rawValue, key.scale == scale) { harmony.setScale(scale) }
                    }
                }
            }
        }
        .fixedSize()
    }
    /// The home note as its own key would write it, such as D♭ major but C♯ minor.
    private func name(_ note: Int) -> String {
        harmony.key.map { MusicalKey(tonic: note, scale: $0.scale).spelling[note] } ?? Pitch.names[note]
    }
    private func item(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { on }, set: { _ in action() }))
    }
    private func menu(_ title: String, _ label: String, @ViewBuilder _ items: () -> some View) -> some View {
        Menu(content: items) { ChoiceLabel(title: title, selected: harmony.key != nil, minWidth: 0, hovering: false) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(label).accessibilityValue(title)
    }
}

/// Steps through inversions, with the Smooth switch beside it.
struct InversionControl: View {
    /// 0 is root position; nil when the chord isn't a standard one.
    let inversion: Int?
    let canGoDown: Bool
    let canGoUp: Bool
    /// Uses the left and right arrow keys.
    let arrowKeys: Bool
    let change: (Int) -> Void
    @ObservedObject private var harmony = Harmony.shared

    var body: some View {
        HStack(spacing: 6) {
            Text("Inversion").font(.system(size: 13, weight: .medium))
            button("chevron.down", -1, canGoDown, "Inversion down", .leftArrow)
            Text(inversion.map { ["Root", "1st", "2nd", "3rd"][$0] } ?? "–")
                .font(.system(size: 13, weight: .medium)).frame(width: 34)
            button("chevron.up", 1, canGoUp, "Inversion up", .rightArrow)
            small(Text("Smooth"), on: harmony.smooth) { harmony.smooth.toggle() }
                .accessibilityAddTraits(harmony.smooth ? .isSelected : [])
                .help("Play each new chord in the position nearest to the last one")
                .padding(.leading, 4)
        }
        .fixedSize()
    }
    @ViewBuilder
    private func button(_ icon: String, _ by: Int, _ possible: Bool, _ label: String, _ key: KeyEquivalent) -> some View {
        let view = small(Image(systemName: icon), on: false) { change(by) }
            .disabled(!possible).opacity(possible ? 1 : 0.45)
            .accessibilityLabel(label)
        if arrowKeys { view.keyboardShortcut(key, modifiers: []).help("\(label) (\(by < 0 ? "←" : "→"))") } else { view.help(label) }
    }
    private func small(_ label: some View, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label.font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? Theme.ink : .white)
                .padding(.horizontal, 9).frame(height: 24)
                .background(on ? Theme.surf : Theme.panel, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

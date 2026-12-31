import SwiftUI

@main
struct ChordyG3nApp: App {
    @StateObject private var song = SongStore(session: SongStore.sessionFile)
    init() { Player.loadPiano() }

    var body: some Scene {
        Window("Chordy G3n", id: "main") {
            RootView(song: song)
                .frame(minWidth: 1000, minHeight: 826)
                .preferredColorScheme(.dark)
                .navigationTitle(song.file == nil ? "Chordy G3n" : song.title)
                .onOpenURL { song.open($0) }
        }
        .defaultSize(width: 1200, height: 920)
        .windowResizability(.contentMinSize)
        .commands { SongCommands(store: song) }
    }
}

enum Theme {
    static let background = Color(red: 0.09, green: 0.11, blue: 0.12)
    static let panel = Color(red: 0.14, green: 0.165, blue: 0.175)
    static let line = Color.white.opacity(0.1)
    static let surf = Color(red: 0.55, green: 0.83, blue: 0.74)
    static let fiesta = Color(red: 0.95, green: 0.42, blue: 0.35)
    static let ink = Color(red: 0.06, green: 0.08, blue: 0.08)
    static let muted = Color.white.opacity(0.62)
}

/// The one button style used for every choice in the app.
struct ChoiceButton: View {
    let title: String
    let selected: Bool
    var minWidth: CGFloat = 0
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) { ChoiceLabel(title: title, selected: selected, minWidth: minWidth, hovering: hovering) }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ChoiceLabel: View {
    let title: String
    let selected: Bool
    let minWidth: CGFloat
    let hovering: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(selected ? Theme.ink : .white)
            .padding(.horizontal, 12)
            .frame(minWidth: minWidth, minHeight: 32)
            .frame(maxWidth: minWidth > 0 ? .infinity : nil)
            .background(selected ? Theme.surf : (hovering ? Color.white.opacity(0.14) : Theme.panel),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
    }
}

struct RootView: View {
    enum Screen: String, CaseIterable { case guitar = "Guitar", piano = "Piano", organ = "Organ", tuner = "Tuner" }
    @State private var screen: Screen
    @StateObject private var chords: ChordModel
    @StateObject private var piano: PianoModel
    @StateObject private var organ = PianoModel(instrument: .organ)
    @StateObject private var song: SongStore
    @StateObject private var keyboard: KeyboardPlay
    @StateObject private var tuner: TunerModel

    /// The arguments let tests and screenshots start somewhere particular.
    init(screen: Screen = .guitar, chords: ChordModel? = nil,
         piano: PianoModel? = nil,
         song: SongStore? = nil,
         keyboard: KeyboardPlay? = nil,
         tuner: TunerModel? = nil) {
        _screen = State(initialValue: screen)
        _chords = StateObject(wrappedValue: chords ?? ChordModel())
        _piano = StateObject(wrappedValue: piano ?? PianoModel(instrument: .piano))
        _song = StateObject(wrappedValue: song ?? SongStore())
        _keyboard = StateObject(wrappedValue: keyboard ?? KeyboardPlay())
        _tuner = StateObject(wrappedValue: tuner ?? TunerModel())
    }

    /// The organ recordings can't be shared, so copies of the app made for others lack them.
    private var screens: [Screen] { Screen.allCases.filter { $0 != .organ || Player.hasOrgan } }

    private var playable: (any Playable)? {
        switch screen {
        case .guitar: chords
        case .piano: piano
        case .organ: organ
        case .tuner: nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Array(screens.enumerated()), id: \.element) { i, item in
                    ChoiceButton(title: item.rawValue, selected: screen == item, minWidth: 96) { screen = item }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
            .fixedSize()
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) { if screen != .tuner { KeyPicker() } }
            .overlay(alignment: .trailing) {
                HStack(spacing: 8) {
                    if screen != .tuner { KeyboardControls(keyboard: keyboard) }
                    SettingsButton()
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 22)
            Divider().overlay(Theme.line)
            switch screen {
            case .guitar: ChordView(model: chords)
            case .piano: PianoView(model: piano)
            case .organ: PianoView(model: organ).onAppear { Player.loadOrgan() }
            case .tuner: TunerView(model: tuner)
            }
            if screen != .tuner {
                Divider().overlay(Theme.line)
                SequencerView(model: song.sequencer, song: song, effects: song.effects)
            }
        }
        .environmentObject(keyboard)
        .onAppear {
            keyboard.target = playable
            keyboard.start()
            song.sequencer.onPlayOrStop = { [chords, piano, organ] in
                chords.loops = false
                piano.loops = false
                organ.loops = false
            }
        }
        // The tuner would otherwise hear the loop.
        .onChange(of: screen) {
            keyboard.target = playable 
            if screen == .tuner {
                song.sequencer.stop()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .foregroundStyle(.white)
    }
}

import AppKit
import GuitarCore
import SwiftUI

/// A screen that can be played from the computer keyboard.
@MainActor
protocol Playable: AnyObject {
    var instrument: ChordClip.Instrument { get }
    /// Every note the instrument can show.
    var range: ClosedRange<Int> { get }
    var chord: Chord { get }
    /// The note under the A key.
    var typingBase: Int { get }
    /// What is on the fretboard or keys now, with its style.
    var clip: ChordClip { get }
    var loops: Bool { get }
    var loopRate: Double { get }
    func show(notes: [Int])
    @discardableResult func shiftOctave(by: Int) -> Bool
    /// Picks a chord without playing it.
    func choose(root: Int?, quality: ChordQuality?)
}

extension ChordModel: Playable {
    var instrument: ChordClip.Instrument { .guitar }
    var range: ClosedRange<Int> { Guitar.openMidi[0]...(Guitar.openMidi[5] + Guitar.maxFret) }
    var typingBase: Int { 48 + octave * 12 }
}
extension PianoModel: Playable {
    var range: ClosedRange<Int> { Piano.range }
    var typingBase: Int { keys.lowerBound + 12 }
}

/// Plays from the computer keyboard, laid out as in Ableton Live: A to ; are white
/// keys, the row above holds the black keys, Z and X change octave.
@MainActor
final class KeyboardPlay: ObservableObject {
    enum Mode: String, CaseIterable { case notes = "Notes", chords = "Chords" }
    @Published var enabled = false { didSet { releaseAll() } }
    @Published var mode = Mode.notes { didSet { releaseAll() } }
    weak var target: (any Playable)? { didSet { if target !== oldValue { releaseAll(from: oldValue) } } }

    /// Physical key code: (semitones above C, letter shown on screen).
    private static let piano: [UInt16: (step: Int, letter: String)] = [
        0: (0, "A"), 13: (1, "W"), 1: (2, "S"), 14: (3, "E"), 2: (4, "D"), 3: (5, "F"), 17: (6, "T"), 5: (7, "G"),
        16: (8, "Y"), 4: (9, "H"), 32: (10, "U"), 38: (11, "J"), 40: (12, "K"), 31: (13, "O"), 37: (14, "L"), 35: (15, "P"), 41: (16, ";"),
    ]
    private static let numbers: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7]

    /// Keys held down in Notes mode, and the note each started.
    private var held: [UInt16: Int] = [:]
    /// The key whose chord is sounding in Chords mode.
    private var chordKey: UInt16?
    private var observers: [Any] = []
    /// Whether the Caps Lock light was on when last seen.
    private var caps = false

    func start() {
        guard observers.isEmpty else { return }
        caps = NSEvent.modifierFlags.contains(.capsLock)
        enabled = caps
        observers.append(NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated {
                // Caps Lock keeps its usual job while a file name is being typed.
                self?.capsLock(event.modifierFlags.contains(.capsLock), typingText: NSApp.modalWindow != nil)
            }
            return event
        } as Any)
        // Catch up if Caps Lock changed while another app was in front.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let light = NSEvent.modifierFlags.contains(.capsLock)
                    if light != self.caps {
                        self.caps = light
                        self.enabled = light
                    }
                }
            })
        observers.append(NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, NSApp.modalWindow == nil, !(event.window?.firstResponder is NSText),
                      event.modifierFlags.isDisjoint(with: [.command, .control, .option]) || event.type == .keyUp else { return false }
                return self.handle(code: event.keyCode, down: event.type == .keyDown,
                                   shift: event.modifierFlags.contains(.shift), isRepeat: event.type == .keyDown && event.isARepeat)
            }
            return handled ? nil : event
        } as Any)
        // Key-up events never arrive once another app is in front.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseAll() }
            })
    }

    /// Every press of Caps Lock switches playing on or off, even if the on-screen
    /// button was used in between.
    func capsLock(_ light: Bool, typingText: Bool = false) {
        guard light != caps else { return }
        caps = light
        if !typingText { enabled.toggle() }
    }

    /// Returns true if the key belongs to this feature.
    @discardableResult
    func handle(code: UInt16, down: Bool, shift: Bool = false, isRepeat: Bool = false) -> Bool {
        guard enabled, let target else { return false }
        if let key = Self.piano[code] {
            guard !isRepeat else { return true }
            switch mode {
            case .notes: down ? noteDown(code, target.typingBase + key.step, target) : noteUp(code, target)
            case .chords:
                if down {
                    let (root, quality) = Self.chord(step: key.step % 12)
                    target.choose(root: root, quality: quality)
                    playChord(code, target)
                } else {
                    chordUp(code, target)
                }
            }
            return true
        }
        // Z and X. Guitar chords have no octaves, only shapes.
        if mode == .notes || target.instrument != .guitar, code == 6 || code == 7 {
            guard down, !isRepeat, target.shiftOctave(by: code == 6 ? -1 : 1) else { return true }
            if !held.isEmpty { target.show(notes: Set(held.values).sorted()) } // still sounding where they were
            return true
        }
        if mode == .chords, let number = Self.numbers[code] {
            guard !isRepeat else { return true }
            if down {
                target.choose(root: nil, quality: ChordQuality.all[number + (shift ? 8 : 0)])
                playChord(code, target)
            } else {
                chordUp(code, target)
            }
            return true
        }
        return false
    }

    private func noteDown(_ code: UInt16, _ note: Int, _ target: any Playable) {
        guard target.range.contains(note) else { return }
        held[code] = note
        // The last notes played stay on screen, so they can be named and dragged.
        target.show(notes: Set(held.values).sorted())
        Player.shared.press(note, on: target.instrument)
    }
    private func noteUp(_ code: UInt16, _ target: any Playable) {
        guard let note = held.removeValue(forKey: code) else { return }
        if target.instrument == .organ { Player.shared.release(note) }
    }
    private func playChord(_ code: UInt16, _ target: any Playable) {
        chordKey = code
        Player.shared.hold(target.clip, loopRate: target.loops ? target.loopRate : nil)
    }
    private func chordUp(_ code: UInt16, _ target: any Playable) {
        guard chordKey == code else { return }
        chordKey = nil
        if !target.loops { Player.shared.endHold() }
    }
    func releaseAll() { releaseAll(from: target) }
    /// Lets go of any keys that are down. A looping chord carries on.
    private func releaseAll(from target: (any Playable)?) {
        held.values.forEach(Player.shared.release)
        held = [:]
        if chordKey != nil, target?.loops != true { Player.shared.endHold() }
        chordKey = nil
    }

    private static let white = [0, 2, 4, 5, 7, 9, 11], black = [1, 3, 6, 8, 10]
    /// In a key, A to J play its seven chords and W E T Y U the roots outside it.
    private static func chord(step: Int) -> (root: Int, quality: ChordQuality?) {
        guard let key = Harmony.shared.key else { return (step, nil) }
        if let i = white.firstIndex(of: step) { return (key.degrees[i].chord.root, key.degrees[i].chord.quality) }
        return (key.outside[black.firstIndex(of: step)!], nil)
    }

    // Labels that show which key does what.
    func letter(forNote midi: Int) -> String? {
        guard enabled, mode == .notes, let target else { return nil }
        return Self.piano.values.first { $0.step == midi - target.typingBase }?.letter
    }
    func letter(forRoot root: Int) -> String? {
        guard enabled, mode == .chords else { return nil }
        return Self.piano.values.first { $0.step < 12 && Self.chord(step: $0.step).root == root }?.letter
    }
    func label(forQuality index: Int) -> String? {
        guard enabled, mode == .chords else { return nil }
        return index < 8 ? "\(index + 1)" : "⇧\(index - 7)"
    }
}

/// The Notes/Chords switch and the on/off button, at the top right.
struct KeyboardControls: View {
    @ObservedObject var keyboard: KeyboardPlay

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(KeyboardPlay.Mode.allCases, id: \.self) { mode in
                    ChoiceButton(title: mode.rawValue, selected: keyboard.enabled && keyboard.mode == mode) { keyboard.mode = mode }
                }
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 7))
            .disabled(!keyboard.enabled)
            .opacity(keyboard.enabled ? 1 : 0.45)
            .help(keyboard.mode == .notes
                ? "A to ; play the white keys, W E T Y U O P the black keys. Z and X change octave."
                : "A to K pick the root. 1 to 8 pick the chord type; hold Shift for the second row. Z and X change octave on piano and organ.")
            Button { keyboard.enabled.toggle() } label: {
                Image(systemName: "keyboard")
                    .font(.system(size: 16))
                    .foregroundStyle(keyboard.enabled ? Theme.ink : .white)
                    .frame(width: 40, height: 32)
                    .background(keyboard.enabled ? Theme.surf : Theme.panel, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(keyboard.enabled ? "Stop playing from the computer keyboard (Caps Lock)" : "Play from the computer keyboard (Caps Lock)")
            .accessibilityLabel("Play from the computer keyboard")
            .accessibilityAddTraits(keyboard.enabled ? .isSelected : [])
        }
        .fixedSize()
    }
}

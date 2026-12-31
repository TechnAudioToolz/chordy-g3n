import AppKit
import Combine
import GuitarCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let song = UTType(exportedAs: "local.chordyg3n.song", conformingTo: .json)
}

/// Everything a saved song holds.
struct Song: Codable, Equatable {
    var version = 1
    var squares = [ChordClip?](repeating: nil, count: Sequencer.count)
    var length = Sequencer.count
    var tempo = 120.0
    var key: MusicalKey?
    var smooth = false
    var effects = EffectSettings()

    /// Reads a song, repairing anything the app could not play.
    init(data: Data) throws {
        self = try JSONDecoder().decode(Song.self, from: data)
        guard version <= Song().version else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "This song was saved by a newer version of Chordy G3n."])
        }
        squares = (0..<Sequencer.count).map { i in
            guard i < squares.count, var clip = squares[i], !clip.midi.isEmpty, clip.midi.allSatisfy((21...108).contains) else { return nil }
            clip.from = nil
            clip.smooth = false
            if let root = clip.root, !(0..<12).contains(root) { clip.root = nil }
            return clip
        }
        if !SequencerModel.lengths.contains(length) { length = Sequencer.count }
        tempo = min(max(tempo, SequencerModel.tempos.lowerBound), SequencerModel.tempos.upperBound)
        if let tonic = key?.tonic, !(0..<12).contains(tonic) { key = nil }
        func unit(_ x: Double) -> Double { min(max(x, 0), 1) }
        effects = EffectSettings(reverb: unit(effects.reverb), room: unit(effects.room), slapback: unit(effects.slapback))
    }
    init() {}

    var data: Data {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(self)
        }
    }
}

/// The open song. It is kept on disk as it changes, so quitting loses nothing,
/// and can be saved to files of its own.
@MainActor
final class SongStore: ObservableObject {
    let sequencer: SequencerModel
    let effects: EffectsModel
    private let harmony = Harmony.shared
    /// The file ⌘S writes to.
    @Published private(set) var file: URL?
    /// Differs from that file, or has chords that were never saved.
    @Published private(set) var isEdited = false
    private var saved = Song()
    private let session: URL?
    private var changes: Set<AnyCancellable> = []

    /// What is kept between launches.
    private struct Session: Codable {
        var song: Song
        var saved: Song
        var file: URL?
    }

    /// `session` is where to keep the open song; nil keeps nothing.
    init(sequencer: SequencerModel? = nil, effects: EffectsModel? = nil, session: URL? = nil) {
        self.sequencer = sequencer ?? SequencerModel()
        self.effects = effects ?? EffectsModel()
        self.session = session
        restore()
        Publishers.MergeMany(
            self.sequencer.$squares.map { _ in }.eraseToAnyPublisher(), self.sequencer.$length.map { _ in }.eraseToAnyPublisher(),
            self.sequencer.$tempo.map { _ in }.eraseToAnyPublisher(), self.effects.$settings.map { _ in }.eraseToAnyPublisher(),
            harmony.$key.map { _ in }.eraseToAnyPublisher(), harmony.$smooth.map { _ in }.eraseToAnyPublisher())
            .debounce(for: .seconds(0.3), scheduler: RunLoop.main)
            .sink { [weak self] in self?.keep() }
            .store(in: &changes)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.keep() } }
            .store(in: &changes)
    }

    static let sessionFile = URL.applicationSupportDirectory.appendingPathComponent("Chordy G3n/Open song.json")

    var title: String { file?.deletingPathExtension().lastPathComponent ?? "Untitled" }

    /// The song as it is on screen.
    var song: Song {
        get {
            var song = Song()
            song.squares = sequencer.squares
            song.length = sequencer.length
            song.tempo = sequencer.tempo
            song.key = harmony.key
            song.smooth = harmony.smooth
            song.effects = effects.settings
            return song
        }
        set {
            sequencer.load(newValue.squares)
            sequencer.length = newValue.length
            sequencer.tempo = newValue.tempo
            effects.settings = newValue.effects
            if let key = newValue.key { harmony.setScale(key.scale) }
            harmony.setTonic(newValue.key?.tonic)
            harmony.smooth = newValue.smooth
        }
    }

    // MARK: Keeping the open song

    private func restore() {
        guard let session, let data = try? Data(contentsOf: session) else { return }
        do {
            let last = try JSONDecoder().decode(Session.self, from: data)
            song = try Song(data: last.song.data)
            saved = last.saved
            // A file deleted since must not look saved.
            if let file = last.file, FileManager.default.fileExists(atPath: file.path) { self.file = file } else if last.file != nil { saved = Song() }
            isEdited = hasChanges
        } catch {
            // Put aside rather than overwritten.
            NSLog("The last song could not be read: %@", "\(error)")
            let aside = session.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: session, to: aside)
        }
    }

    private var hasChanges: Bool { file == nil ? !sequencer.isEmpty : song != saved }

    /// Writes the open song to disk, and updates `isEdited`.
    func keep() {
        if isEdited != hasChanges { isEdited = hasChanges }
        guard let session else { return }
        do {
            try FileManager.default.createDirectory(at: session.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Session(song: song, saved: saved, file: file)).write(to: session, options: .atomic)
        } catch { NSLog("The open song could not be kept: %@", "\(error)") }
    }

    // MARK: Files

    func write(to url: URL) throws {
        let song = song
        try song.data.write(to: url, options: .atomic)
        saved = song
        file = url
        keep()
    }
    func read(from url: URL) throws {
        let opened = try Song(data: Data(contentsOf: url))
        sequencer.stop()
        song = opened
        saved = opened
        file = url
        keep()
    }
    func startOver() {
        sequencer.stop()
        song = Song()
        saved = Song()
        file = nil
        keep()
    }

    /// False if the user cancelled or it failed.
    @discardableResult
    func save() -> Bool { file.map(attempt) ?? saveAs() }
    @discardableResult
    func saveAs() -> Bool {
        let panel = NSSavePanel()
        panel.title = "Save Song"
        panel.nameFieldStringValue = file == nil ? "My Song" : title
        panel.allowedContentTypes = [.song]
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return attempt(url)
    }
    private func attempt(_ url: URL) -> Bool {
        do { try write(to: url) } catch { NSAlert(error: error).runModal(); return false }
        return true
    }
    func new() { if mayReplace() { startOver() } }
    func open() {
        let panel = NSOpenPanel()
        panel.title = "Open Song"
        panel.allowedContentTypes = [.song]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }
    func open(_ url: URL) {
        guard mayReplace() else { return }
        do { try read(from: url) } catch { NSAlert(error: error).runModal() }
    }

    /// Offers to save chords that would be lost.
    private func mayReplace() -> Bool {
        guard hasChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes to “\(title)”?"
        alert.informativeText = "They will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
}

/// The song's name with New, Open and Save, above the squares.
struct SongControls: View {
    @ObservedObject var store: SongStore

    var body: some View {
        HStack(spacing: 4) {
            Text(store.title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 130, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            Circle().fill(Theme.fiesta).frame(width: 6).opacity(store.isEdited ? 1 : 0).padding(.trailing, 4)
                .help("Not saved to a file yet")
                .accessibilityHidden(!store.isEdited).accessibilityLabel("Not saved")
            button("New", "Start a new song (⌘N)", store.new)
            button("Open", "Open a saved song (⌘O)", store.open)
            button("Save", "Save this song (⌘S)") { store.save() }
        }
    }
    private func button(_ title: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium)).fixedSize()
                .padding(.horizontal, 10).frame(height: 26)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// New, Open, Save and Save As in the File menu.
struct SongCommands: Commands {
    let store: SongStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Song") { store.new() }.keyboardShortcut("n")
            Button("Open…") { store.open() }.keyboardShortcut("o")
        }
        CommandGroup(before: .saveItem) {
            Button("Save") { store.save() }.keyboardShortcut("s")
            Button("Save As…") { store.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
        }
    }
}

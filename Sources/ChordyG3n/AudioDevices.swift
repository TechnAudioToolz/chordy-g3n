import AVFoundation
import CoreAudio
import SwiftUI

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

/// The Mac's sound cards and which ones the player picked. nil follows the system setting.
@MainActor
final class AudioDevices: ObservableObject {
    static let shared = AudioDevices()
    @Published private(set) var outputs: [AudioDevice] = []
    @Published private(set) var inputs: [AudioDevice] = []
    @Published var outputUID = UserDefaults.standard.string(forKey: "outputDevice") {
        didSet { UserDefaults.standard.set(outputUID, forKey: "outputDevice"); onOutputChange?() }
    }
    @Published var inputUID = UserDefaults.standard.string(forKey: "inputDevice") {
        didSet { UserDefaults.standard.set(inputUID, forKey: "inputDevice"); onInputChange?() }
    }
    var onOutputChange: (() -> Void)?
    var onInputChange: (() -> Void)?

    /// The picked device, or nil to use the system's (also when it is unplugged).
    var output: AudioDevice? { outputs.first { $0.uid == outputUID } }
    var input: AudioDevice? { inputs.first { $0.uid == inputUID } }

    private init() {
        refresh()
        var address = Self.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            MainActor.assumeIsolated { AudioDevices.shared.devicesChanged() }
        }
    }

    private func devicesChanged() {
        let before = (output, input)
        refresh()
        if before.0 != output { onOutputChange?() }
        if before.1 != input { onInputChange?() }
    }

    private func refresh() {
        var address = Self.address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        var ids: [AudioDeviceID] = []
        if AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr {
            ids = Array(repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
            if AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) != noErr { ids = [] }
        }
        func list(_ scope: AudioObjectPropertyScope) -> [AudioDevice] {
            ids.compactMap { id in
                var streams = Self.address(kAudioDevicePropertyStreams, scope)
                var bytes: UInt32 = 0
                guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr, bytes > 0,
                      let uid = Self.text(id, kAudioDevicePropertyDeviceUID),
                      let name = Self.text(id, kAudioObjectPropertyName),
                      // Private helper devices that macOS makes for its own use.
                      !uid.hasPrefix("CADefaultDeviceAggregate") else { return nil }
                return AudioDevice(id: id, uid: uid, name: name)
            }
        }
        outputs = list(kAudioObjectPropertyScopeOutput)
        inputs = list(kAudioObjectPropertyScopeInput)
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func text(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

extension AVAudioIONode {
    /// Points this end of an engine at a sound card. Call before the engine starts.
    @discardableResult
    func use(_ device: AudioDeviceID) -> Bool {
        guard let audioUnit else { return false }
        var id = device
        return AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
    }
}

/// The gear at the top right.
struct SettingsButton: View {
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 16))
                .frame(width: 36, height: 32)
                .background(hovering || open ? Color.white.opacity(0.14) : Theme.panel, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut(",", modifiers: .command)
        .help("Settings")
        .accessibilityLabel("Settings")
        .popover(isPresented: $open, arrowEdge: .bottom) { SettingsPanel(devices: .shared) }
    }
}

struct SettingsPanel: View {
    @ObservedObject var devices: AudioDevices

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sound card").font(.system(size: 15, weight: .semibold))
            picker("Output", "Plays chords and the sequencer", $devices.outputUID, devices.outputs)
            picker("Input", "What the tuner listens to", $devices.inputUID, devices.inputs)
            Divider()
            Text("Piano recordings: [Salamander Grand Piano](https://github.com/sfzinstruments/SalamanderGrandPiano) by Alexander Holm, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), shortened and retuned.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if Player.hasOrgan {
                Text("Organ recordings: [Real Rotor Organ](https://www.indiginus.com/real-rotor-organ) © 2024 A. Tracy Collins. For your own use only: don't share this copy of the app.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 330)
    }

    private func picker(_ title: String, _ note: String, _ choice: Binding<String?>, _ list: [AudioDevice]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .medium))
            Picker(title, selection: choice) {
                Text("System default").tag(String?.none)
                Divider()
                ForEach(list) { Text($0.name).tag(String?.some($0.uid)) }
                if let uid = choice.wrappedValue, !list.contains(where: { $0.uid == uid }) {
                    Text("Not connected (using system default)").tag(String?.some(uid))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            Text(note).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

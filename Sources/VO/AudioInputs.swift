import CoreAudio
import Foundation

struct AudioInput: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Micros disponibles. Le choix est retenu par UID CoreAudio, jamais par numéro.
final class AudioInputs: ObservableObject {
    @Published private(set) var all: [AudioInput] = []
    @Published var selectedUID: String? {
        didSet { UserDefaults.standard.set(selectedUID, forKey: "inputUID") }
    }

    var selectionMissing: Bool {
        guard let selectedUID else { return false }
        return !all.contains { $0.id == selectedUID }
    }

    private var listener: AudioObjectPropertyListenerBlock?
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    init() {
        selectedUID = UserDefaults.standard.string(forKey: "inputUID")
        refresh()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        listener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
    }

    deinit {
        if let listener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
    }

    private func refresh() {
        all = CoreAudioDevice.all
            .filter { $0.inputChannels > 0 }
            .compactMap { device in
                guard let uid = device.uid, let name = device.name else { return nil }
                return AudioInput(id: uid, name: name)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct CoreAudioDevice {
    let id: AudioDeviceID

    static var all: [CoreAudioDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.map(CoreAudioDevice.init)
    }

    static func withUID(_ uid: String) -> CoreAudioDevice? {
        all.first { $0.uid == uid && $0.inputChannels > 0 }
    }

    var uid: String? { string(kAudioDevicePropertyDeviceUID) }
    var name: String? { string(kAudioObjectPropertyName) }

    var inputChannels: Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func string(_ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

extension CoreAudioDevice {
    /// Retard entre le son et son horodatage : appareil + flux d'entrée.
    var inputLatency: Double {
        let input = kAudioObjectPropertyScopeInput
        let rate: Double = value(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 48_000)
        let device: UInt32 = value(kAudioDevicePropertyLatency, input, 0)
        let stream: AudioStreamID = value(kAudioDevicePropertyStreams, input, 0)
        let streamLatency: UInt32 = stream == 0 ? 0
            : CoreAudioDevice(id: stream).value(kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal, 0)
        return Double(device + streamLatency) / rate
    }

    /// Première valeur de la propriété, ou `fallback` si l'appareil ne la donne pas.
    private func value<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ fallback: T) -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var result = fallback
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result)
        return status == noErr ? result : fallback
    }
}

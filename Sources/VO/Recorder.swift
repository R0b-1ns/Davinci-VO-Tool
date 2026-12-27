import AVFoundation
import CoreAudio

enum RecorderError: LocalizedError {
    case inputMissing
    case cannotOpen(OSStatus)

    var errorDescription: String? {
        switch self {
        case .inputMissing: "Ce micro n'est pas branché."
        case .cannotOpen(let status): "Impossible d'ouvrir ce micro (erreur \(status))."
        }
    }
}

final class Recorder: ObservableObject {
    @Published private(set) var level: Float = 0
    /// Appelé sur le fil audio.
    var onBuffer: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?
    var onDisconnect: (() -> Void)?

    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    /// Ouvre exactement ce micro, ou échoue : jamais de repli sur un autre.
    func start(inputUID: String) throws {
        stop()
        guard let device = CoreAudioDevice.withUID(inputUID) else { throw RecorderError.inputMissing }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        guard let unit = input.audioUnit else { throw RecorderError.cannotOpen(-1) }
        var id = device.id
        let status = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
            &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else { throw RecorderError.cannotOpen(status) }

        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.cannotOpen(-2) }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, time in
            self?.handle(buffer, time)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.stop()
            self?.onDisconnect?()
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        level = 0
    }

    private func handle(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
        onBuffer?(buffer, time)
        guard let data = buffer.floatChannelData else { return }
        var peak: Float = 0
        for channel in 0..<Int(buffer.format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[channel][frame])) }
        }
        DispatchQueue.main.async { self.level = min(peak, 1) }
    }
}

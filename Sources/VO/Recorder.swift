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

/// Capture directe d'un seul micro par CoreAudio.
/// Pas d'AVAudioEngine : il ouvre d'abord le micro par défaut (les AirPods passent alors en qualité
/// d'appel) et se coupe quand on change d'appareil.
final class Recorder: ObservableObject {
    @Published private(set) var level: Float = 0
    /// Appelé sur une file dédiée à l'audio, avec l'instant réel de capture du premier échantillon.
    var onBuffer: ((AVAudioPCMBuffer, _ host: Double) -> Void)? {
        get { queue.sync { bufferHandler } }
        set { queue.sync { bufferHandler = newValue } }
    }
    /// Le même son, pour le retour casque.
    var onMonitor: ((AVAudioPCMBuffer) -> Void)? {
        get { queue.sync { monitorHandler } }
        set { queue.sync { monitorHandler = newValue } }
    }
    /// Appelé sur le fil principal.
    var onDisconnect: (() -> Void)?

    private let queue = DispatchQueue(label: "local.vo.recorder", qos: .userInteractive)
    private var bufferHandler: ((AVAudioPCMBuffer, Double) -> Void)?
    private var monitorHandler: ((AVAudioPCMBuffer) -> Void)?
    private(set) var format: AVAudioFormat?
    private var device: AudioDeviceID?
    private var procID: AudioDeviceIOProcID?
    private var aliveListener: AudioObjectPropertyListenerBlock?
    private var aliveAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsAlive,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    deinit { stop() }

    /// Ouvre exactement ce micro, ou échoue : jamais de repli sur un autre.
    func start(inputUID: String) throws {
        stop()
        guard let device = CoreAudioDevice.withUID(inputUID)?.id else { throw RecorderError.inputMissing }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &description))
        guard let format = AVAudioFormat(streamDescription: &description),
              format.commonFormat == .pcmFormatFloat32 else { throw RecorderError.cannotOpen(-1) }

        let latency = CoreAudioDevice(id: device).inputLatency
        var procID: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, device, queue) { [weak self] _, input, inputTime, _, _ in
            self?.handle(input, AVAudioTime.seconds(forHostTime: inputTime.pointee.mHostTime) - latency, format)
        })
        self.device = device
        self.format = format
        self.procID = procID
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.device != nil else { return }
            self.stop()
            self.onDisconnect?()
        }
        aliveListener = listener
        AudioObjectAddPropertyListenerBlock(device, &aliveAddress, .main, listener)
        do {
            try check(AudioDeviceStart(device, procID))
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        guard let device else { return }
        if let procID {
            AudioDeviceStop(device, procID)
            AudioDeviceDestroyIOProcID(device, procID)
        }
        if let aliveListener {
            AudioObjectRemovePropertyListenerBlock(device, &aliveAddress, .main, aliveListener)
        }
        self.device = nil
        format = nil
        procID = nil
        aliveListener = nil
        level = 0
    }

    private func check(_ status: OSStatus) throws {
        guard status == noErr else { throw RecorderError.cannotOpen(status) }
    }

    private func handle(_ input: UnsafePointer<AudioBufferList>, _ host: Double, _ format: AVAudioFormat) {
        let bytes = input.pointee.mBuffers.mDataByteSize
        let frames = bytes / format.streamDescription.pointee.mBytesPerFrame
        guard frames > 0, let source = input.pointee.mBuffers.mData,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        buffer.frameLength = frames
        guard let target = buffer.mutableAudioBufferList.pointee.mBuffers.mData else { return }
        memcpy(target, source, Int(bytes))

        bufferHandler?(buffer, host)
        monitorHandler?(buffer)

        let samples = target.assumingMemoryBound(to: Float.self)
        var peak: Float = 0
        for i in 0..<Int(bytes) / MemoryLayout<Float>.size { peak = max(peak, abs(samples[i])) }
        DispatchQueue.main.async { self.level = self.device == nil ? 0 : min(peak, 1) }
    }
}

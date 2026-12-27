import AVFoundation
import CoreAudio
import VOCore

/// Le micro dans le casque. N'ouvre que la sortie : la prise n'est pas concernée.
@MainActor
final class Monitor {
    /// La sortie a changé : on se tait plutôt que de passer sur les haut-parleurs.
    var onOutputChange: (() -> Void)?
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func start(_ recorder: Recorder) throws {
        stop()
        guard let rate = recorder.format?.sampleRate,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
        let buffer = MonitorBuffer()
        let source = AVAudioSourceNode(format: format) { _, _, _, list in
            for output in UnsafeMutableAudioBufferListPointer(list) { buffer.pull(into: UnsafeMutableBufferPointer(output)) }
            return noErr
        }
        let engine = AVAudioEngine()
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        try engine.start()
        self.engine = engine
        recorder.onMonitor = { buffer.push($0) }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onOutputChange?() }
        }
    }

    func stop(_ recorder: Recorder? = nil) {
        recorder?.onMonitor = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        engine = nil
    }

    /// Vrai si le son sort des haut-parleurs du Mac : le micro se reprendrait lui-même.
    static var playsOnMacSpeakers: Bool {
        var device = AudioDeviceID(0), source = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        address.mSelector = kAudioDevicePropertyDataSource
        address.mScope = kAudioObjectPropertyScopeOutput
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &source) == noErr else { return false }
        return source == 0x6973_706B   // 'ispk'
    }
}

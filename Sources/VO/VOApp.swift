import AVFoundation
import SwiftUI

@main
struct VOApp: App {
    #if VO_PROBE
    init() { Probe.runIfRequested() }
    #endif

    var body: some Scene {
        Window("VO", id: "main") { MicrophoneCheckView() }
    }
}

struct MicrophoneCheckView: View {
    @StateObject private var inputs = AudioInputs()
    @StateObject private var recorder = Recorder()
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Micro", selection: $inputs.selectedUID) {
                Text("Choisir…").tag(String?.none)
                ForEach(inputs.all) { Text($0.name).tag(Optional($0.id)) }
            }
            ProgressView(value: Double(recorder.level))
                .accessibilityLabel("Niveau du micro")
            Text(message)
        }
        .padding(24)
        .frame(width: 460)
        .task(id: inputs.selectedUID) { await listen() }
    }

    private func listen() async {
        recorder.stop()
        guard let uid = inputs.selectedUID else { message = "Choisis ton micro."; return }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            message = "VO n'a pas accès au micro."
            return
        }
        do {
            try recorder.start(inputUID: uid)
            message = "Parle : la barre doit bouger."
        } catch {
            message = error.localizedDescription
        }
    }
}

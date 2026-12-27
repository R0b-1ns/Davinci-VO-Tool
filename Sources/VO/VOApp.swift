import SwiftUI

@main
struct VOApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    #if VO_PROBE
    init() { Probe.runIfRequested() }
    #endif

    var body: some Scene {
        Window("VO", id: "main") {
            RootView(model: delegate.model, inputs: delegate.model.inputs)
        }
        .defaultSize(width: 1100, height: 780)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitter pendant une prise, un envoi ou une pose : on finit de les noter d'abord.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.phase != .idle || model.finishing != nil else { return .terminateNow }
        Task {
            await model.quit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        // Resolve ou le réseau ne répondent plus : on quitte quand même.
        Task {
            try? await Task.sleep(for: .seconds(30))
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

extension Color {
    static let brand = Color(red: 0.06, green: 0.48, blue: 0.37)
    static let panel = Color(red: 0.137, green: 0.145, blue: 0.161)
}

extension View {
    func panel() -> some View { padding(12).background(Color.panel, in: RoundedRectangle(cornerRadius: 12)) }
}

private struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var inputs: AudioInputs

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).textSelection(.enabled)
            }
            switch model.screen {
            case .setup: SetupView(model: model)
            case .record: RecordView(model: model)
            case .finish: FinishView(model: model)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.09, green: 0.094, blue: 0.106))
        .tint(.brand)
        .preferredColorScheme(.dark)
        .frame(minWidth: 900, minHeight: 680)
        .task(id: "\(inputs.selectedUID ?? "") \(inputs.selectionMissing)") { await model.listen() }
    }
}

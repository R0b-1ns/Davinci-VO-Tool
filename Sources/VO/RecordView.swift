import AVFoundation
import SwiftUI
import VOCore

struct RecordView: View {
    @ObservedObject var model: AppModel

    private var session: Session { model.saved?.session ?? Session(blocks: []) }

    var body: some View {
        HStack(spacing: 16) {
            VStack(spacing: 12) {
                VideoView(player: model.take.player)
                    .overlay(alignment: .topLeading) { status.padding(12) }
                    .overlay { countdown }
                    .frame(minHeight: 200)
                prompter
                MicrophoneBar(model: model, inputs: model.inputs, recorder: model.recorder)
                controls
            }
            blockList.frame(width: 260)
        }
        .background(KeyCatcher(model: model))
    }

    private var prompter: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                Text(text(model.block)).font(.system(size: 34, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(model.block)
            Text(text(model.block + 1)).font(.title2).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 170)
    }

    private func text(_ block: Int) -> String { session.blocks.indices.contains(block) ? session.blocks[block] : "" }

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.phase == .running { badge("● REC", .red) }
            if let runUp = model.runUp { badge("Reprise dans \(runUp)…", .orange) }
            if model.noSound { badge("Aucun son capté. Vérifie ton micro.", .red) }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.headline).foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 5)
            .background(color, in: Capsule())
    }

    @ViewBuilder private var countdown: some View {
        if case .countdown(let n) = model.phase {
            Text("\(n)").font(.system(size: 110, weight: .bold)).foregroundStyle(.white).shadow(radius: 8)
        }
    }

    private var controls: some View {
        HStack {
            if model.phase == .idle {
                Button("● REC") { model.record() }.controlSize(.large).tint(.red).buttonStyle(.borderedProminent)
                Text("Bloc \(model.block + 1) sur \(session.blocks.count)").foregroundStyle(.secondary)
                Spacer()
                Button("Réexporter l'aperçu") { Task { await model.reexport() } }.disabled(model.isBusy)
                Button("Terminer…") { model.screen = .finish }.disabled(session.takes.isEmpty || model.isBusy)
            } else {
                Button("Arrêter") { Task { await model.stop() } }.controlSize(.large)
                if model.phase == .running {
                    Text("Espace : bloc suivant · R : reprendre ce bloc · Échap : arrêter").foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private var blockList: some View {
        let overflows = session.overflows()
        return ScrollViewReader { proxy in
            List(session.blocks.indices, id: \.self) { block in
                HStack {
                    Button { model.chosenBlock = block } label: {
                        VStack(alignment: .leading) {
                            Text("\(block + 1). \(session.blocks[block])").lineLimit(2)
                            Text(state(block, overflows)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if session.selectedTake(for: block) != nil {
                        Button { model.replay(block) } label: { Image(systemName: "play.circle") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Réécouter le bloc \(block + 1)")
                    }
                }
                .listRowBackground(block == model.block ? Color.accentColor.opacity(0.2) : nil)
            }
            .onChange(of: model.block) { proxy.scrollTo(model.block) }
        }
        .disabled(model.isBusy)
    }

    private func state(_ block: Int, _ overflows: Set<Int>) -> String {
        guard let take = session.selectedTake(for: block) else { return "À faire" }
        if !take.complete { return "Interrompu" }
        if overflows.contains(block) { return "Fait · déborde sur le suivant" }
        return take.videoEnd > model.previewDuration + 0.05 ? "Fait · dépasse la vidéo" : "Fait"
    }
}

private struct VideoView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.backgroundColor = .black
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// Espace, R et Échap, seulement pendant une prise. Avalés avant les boutons, qui réagissent aussi à Espace.
private struct KeyCatcher: NSViewRepresentable {
    let model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {}

    @MainActor final class Coordinator {
        private var monitor: Any?

        init(_ model: AppModel) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return event }
                let code = event.keyCode, letter = event.charactersIgnoringModifiers?.lowercased(), isRepeat = event.isARepeat
                let handled = MainActor.assumeIsolated { Self.handle(code, letter, isRepeat, model) }
                return handled ? nil : event
            }
        }

        private static func handle(_ code: UInt16, _ letter: String?, _ isRepeat: Bool, _ model: AppModel) -> Bool {
            guard model.phase != .idle else { return false }
            if isRepeat { return true }
            switch (code, letter) {
            case (53, _): Task { await model.stop() }
            case (49, _): model.nextBlock()
            case (_, "r"): model.restartBlock()
            default: return false
            }
            return true
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

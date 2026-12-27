import AVFoundation
import SwiftUI
import VOCore

struct RecordView: View {
    @ObservedObject var model: AppModel
    @State private var videoSize = CGSize(width: 16, height: 9)
    @State private var editing = false
    @AppStorage("showsBlocks") private var showsBlocks = true

    private var session: Session { model.saved?.session ?? Session(blocks: []) }
    private var isPortrait: Bool { videoSize.height >= videoSize.width }

    var body: some View {
        VStack(spacing: 14) {
            header
            HStack(spacing: 16) {
                // Un seul calque vidéo pour les deux dispositions.
                let layout = isPortrait ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 16))
                layout {
                    VideoView(player: model.take.player)
                        .aspectRatio(videoSize, contentMode: .fit)
                        .overlay(alignment: .topLeading) { status.padding(12) }
                        .overlay { countdown }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .layoutPriority(1)
                    prompter
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsBlocks { blockList.frame(width: 250) }
            }
            HStack(spacing: 14) {
                recordButton
                MicrophoneBar(model: model, inputs: model.inputs, recorder: model.recorder)
            }
            .panel()
        }
        .background(KeyCatcher(model: model))
        .sheet(isPresented: $editing) { ScriptEditor(model: model, text: session.blocks.joined(separator: "\n\n")) }
        .onReceive(model.take.player.publisher(for: \.currentItem?.presentationSize).receive(on: RunLoop.main)) { size in
            if let size, size.width > 0, size.height > 0 { videoSize = size }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(model.saved?.export.info.timelineName ?? "").font(.headline).lineLimit(1)
            Spacer()
            Button { editing = true } label: { Label("Modifier le texte", systemImage: "pencil") }.disabled(model.isBusy)
            Button("Réexporter l'aperçu") { Task { await model.reexport() } }.disabled(model.isBusy)
            Toggle(isOn: $showsBlocks) { Label("Blocs", systemImage: "sidebar.right") }.toggleStyle(.button)
            Button("Terminer…") { model.screen = .finish }
                .buttonStyle(.borderedProminent).disabled(session.takes.isEmpty || model.isBusy)
        }
    }

    private var prompter: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Bloc \(model.block + 1) sur \(session.blocks.count)").monospacedDigit()
                if model.phase == .running {
                    Text("Espace : suivant · R : reprendre · Échap : arrêter").lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    step(-1, "chevron.left", "Bloc précédent")
                    step(1, "chevron.right", "Bloc suivant")
                }
            }
            .font(.callout).foregroundStyle(.secondary).frame(height: 24)
            ScrollView {
                Text(text(model.block)).font(.system(size: 34, weight: .semibold)).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(model.block)
            if session.blocks.indices.contains(model.block + 1) {
                Text("Ensuite : \(text(model.block + 1))").font(.title3).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(minWidth: 280, maxWidth: .infinity, minHeight: 170, maxHeight: .infinity, alignment: .leading)
    }

    private func step(_ offset: Int, _ image: String, _ label: String) -> some View {
        Button { model.chosenBlock = model.block + offset } label: { Image(systemName: image) }
            .accessibilityLabel(label).help(label)
            .disabled(model.isBusy || !session.blocks.indices.contains(model.block + offset))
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

    @ViewBuilder private var recordButton: some View {
        if model.phase == .idle {
            Button { model.record() } label: { Label("REC", systemImage: "record.circle") }
                .controlSize(.large).tint(.red).buttonStyle(.borderedProminent).disabled(model.isBusy)
        } else {
            Button { Task { await model.stop() } } label: { Label("Arrêter", systemImage: "stop.fill") }.controlSize(.large)
        }
    }

    private var blockList: some View {
        let overflows = session.overflows()
        let done = session.blocks.indices.filter { session.selectedTake(for: $0)?.complete == true }.count
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(done) sur \(session.blocks.count) faits").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12)
            ScrollViewReader { proxy in
                List(session.blocks.indices, id: \.self) { block in
                    row(block, overflows).listRowBackground(block == model.block ? Color.brand.opacity(0.35) : Color.clear)
                }
                .scrollContentBackground(.hidden)
                .onAppear { proxy.scrollTo(model.block, anchor: .center) }
                .onChange(of: model.block) { proxy.scrollTo(model.block) }
            }
            .disabled(model.isBusy)
        }
        .padding(.top, 12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ block: Int, _ overflows: Set<Int>) -> some View {
        let take = session.selectedTake(for: block), state = state(block, overflows)
        return HStack(spacing: 8) {
            Button { model.chosenBlock = block } label: {
                HStack(spacing: 8) {
                    Text("\(block + 1)").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 22, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.blocks[block]).lineLimit(1)
                        if take != nil, state != "Fait" { Text(state).font(.caption).foregroundStyle(.orange) }
                    }
                    Spacer(minLength: 0)
                    if state == "Fait" { Image(systemName: "checkmark").foregroundStyle(.green) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(session.blocks[block])
            .accessibilityLabel("Bloc \(block + 1), \(state). \(session.blocks[block])")
            if take != nil {
                Button { model.replay(block) } label: { Image(systemName: "play.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Réécouter le bloc \(block + 1)")
            }
        }
    }

    private func state(_ block: Int, _ overflows: Set<Int>) -> String {
        guard let take = session.selectedTake(for: block) else { return "À faire" }
        if !take.complete { return "Interrompu" }
        if session.textChanged(block) { return "Texte modifié" }
        if overflows.contains(block) { return "Fait · déborde sur le suivant" }
        return take.videoEnd > model.previewDuration + 0.05 ? "Fait · dépasse la vidéo" : "Fait"
    }
}

private struct ScriptEditor: View {
    @ObservedObject var model: AppModel
    @State var text: String
    @Environment(\.dismiss) private var dismiss

    private var blockCount: Int { ScriptParser.blocks(from: text).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Modifier le texte").font(.title2)
            TextEditor(text: $text)
                .font(.title3)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Ton texte")
                .panel()
            Text("Une ligne vide sépare deux blocs. Tes prises suivent leur bloc ; aucune n'est effacée.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Text("\(blockCount) bloc\(blockCount > 1 ? "s" : "")").foregroundStyle(.secondary)
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Enregistrer") { if model.editScript(text) { dismiss() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut("s").disabled(blockCount == 0)
            }
        }
        .padding(20)
        .frame(width: 640, height: 520)
        .tint(.brand)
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

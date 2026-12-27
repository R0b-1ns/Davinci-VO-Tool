import SwiftUI
import UniformTypeIdentifiers
import VOCore

struct SetupView: View {
    @ObservedObject var model: AppModel
    @State private var importing = false

    private var blockCount: Int { ScriptParser.blocks(from: model.script).count }

    var body: some View {
        if let resumable = model.resumable {
            resumeChoice(resumable.saved, date: resumable.dir.lastPathComponent)
        } else {
            form.task { if model.newExport == nil { await model.exportPreview() } }
        }
    }

    private func resumeChoice(_ saved: SavedSession, date: String) -> some View {
        VStack(spacing: 16) {
            Text("Reprendre la dernière session ?").font(.title2)
            Text("\(saved.export.info.projectName) · \(saved.export.info.timelineName)\n\(date)")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            HStack {
                Button("Nouvelle") { model.startOver() }
                Button("Reprendre la dernière session") { model.resume() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).panel()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            preview
            HStack {
                Text("Ton texte").font(.headline)
                Spacer()
                Button("Importer un .txt…") { importing = true }
            }
            TextEditor(text: $model.script)
                .font(.title3)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Ton texte")
                .panel()
            Text(blockCount == 0 ? "Laisse une ligne vide entre deux blocs." : "\(blockCount) bloc\(blockCount > 1 ? "s" : "")")
                .foregroundStyle(.secondary)
            MicrophoneBar(model: model, inputs: model.inputs, recorder: model.recorder).panel()
            HStack {
                Spacer()
                Button("Continuer") { model.startSession() }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.newExport == nil || blockCount == 0)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText]) { result in
            guard case .success(let url) = result else { return }
            if let data = try? Data(contentsOf: url), let text = ScriptParser.decode(data) {
                model.script = text
            } else {
                model.message = "Ce fichier est illisible."
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let percent = model.exportProgress {
            ProgressView(value: Double(percent), total: 100) { Text("Export de l'aperçu depuis Resolve…") }
        } else if let info = model.newExport?.info {
            Label("Aperçu prêt : \(info.projectName) · \(info.timelineName)", systemImage: "checkmark.circle")
        } else {
            Button("Réessayer l'aperçu") { Task { await model.exportPreview() } }
        }
    }
}

struct MicrophoneBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var inputs: AudioInputs
    @ObservedObject var recorder: Recorder

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "mic.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                Picker("Micro", selection: $inputs.selectedUID) {
                    if inputs.selectedUID == nil { Text("Choisir…").tag(String?.none) }
                    if inputs.selectionMissing { Text("\(model.inputName) (débranché)").tag(inputs.selectedUID) }
                    ForEach(inputs.all) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .frame(maxWidth: 220)
                .disabled(model.phase != .idle)
                ProgressView(value: Double(recorder.level)).accessibilityLabel("Niveau du micro")
                Toggle(isOn: Binding { model.hearsMic } set: { model.setHearsMic($0) }) {
                    Label("Retour micro", systemImage: "headphones")
                }
                .help("T'entendre dans ton casque, de préférence filaire. L'enregistrement ne change pas.")
                Toggle(isOn: $model.hearsVideo) { Label("Son vidéo", systemImage: "speaker.wave.2") }
                    .help("Avec un casque : sinon le micro reprend le son de la vidéo.")
            }
            .toggleStyle(.button)
            .fixedSize(horizontal: false, vertical: true)
            if model.microphoneDenied {
                HStack {
                    Text("VO n'a pas accès au micro.").foregroundStyle(.red)
                    Link("Ouvrir le réglage", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }
            }
        }
    }
}

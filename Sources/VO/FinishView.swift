import SwiftUI
import VOCore

struct FinishView: View {
    @ObservedObject var model: AppModel
    @State private var hasKey = Keychain.load() != nil
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Nettoyer et poser").font(.title2)
            missingBlocks
            if let minutes = model.billedMinutes {
                Text(minutes == 0 ? "Son déjà envoyé à Cleanvoice : rien de plus ne sera facturé." : "Durée facturée : \(minutes) min")
            }
            if hasKey {
                HStack {
                    Text("Ta voix sera envoyée à Cleanvoice.").foregroundStyle(.secondary)
                    Button("Changer de clé") { store { try Keychain.delete() }; hasKey = false }.buttonStyle(.link)
                }
            } else {
                keyField
            }
            if let step = model.finishing {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(step)
                    if model.isCleaning { Button("Arrêter d'attendre") { model.stopWaiting() } }
                }
            } else if model.timelineChanged {
                Text("Le montage a changé depuis l'enregistrement.")
                HStack {
                    Button("Réexporter") { Task { await model.reexport() } }
                    Button("Poser quand même") { model.placeAnyway() }
                }
            } else {
                HStack {
                    Button("Nettoyer et poser la VO") { model.finish(cleaning: true) }
                        .buttonStyle(.borderedProminent).disabled(!hasKey)
                    Button("Poser le son brut") { model.finish(cleaning: false) }
                }
                .controlSize(.large)
            }
            if let percent = model.exportProgress {
                ProgressView(value: Double(percent), total: 100) { Text("Export de l'aperçu depuis Resolve…") }
            }
            if model.isPlaced {
                Label("La VO est posée sur une nouvelle piste.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            Divider()
            Button("Retour aux blocs") { model.screen = .record }.disabled(model.isBusy)
        }
        .frame(width: 520, alignment: .leading)
        .padding(16).panel()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .disabled(model.exportProgress != nil)
    }

    @ViewBuilder private var missingBlocks: some View {
        if let session = model.saved?.session {
            let missing = session.blocks.indices.filter { session.selectedTake(for: $0)?.complete != true }
            if !missing.isEmpty {
                Label("Blocs pas finis : \(missing.map { String($0 + 1) }.joined(separator: ", "))", systemImage: "exclamationmark.triangle")
            }
        }
    }

    private var keyField: some View {
        VStack(alignment: .leading) {
            HStack {
                SecureField("Clé API Cleanvoice", text: $key).frame(maxWidth: 320).onSubmit(saveKey)
                Button("Enregistrer la clé", action: saveKey).disabled(key.isEmpty)
            }
            Text("Elle reste dans le trousseau de ce Mac. Ta voix est envoyée à Cleanvoice pour être nettoyée.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func saveKey() {
        defer { key = "" }
        guard let clean = CleanvoiceClient.cleanKey(key) else {
            model.message = "Ce n'est pas une clé entière. Copie-la avec le bouton de copie de Cleanvoice, pas les points « •••• »."
            return
        }
        model.message = nil
        store { try Keychain.save(clean); hasKey = true }
    }

    private func store(_ action: () throws -> Void) {
        do { try action() } catch { model.message = "Le trousseau a refusé : \(error.localizedDescription)" }
    }
}

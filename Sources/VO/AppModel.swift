import AVFoundation
import Combine
import VOCore

@MainActor
final class AppModel: ObservableObject {
    enum Screen { case setup, record, finish }
    enum Phase: Equatable { case idle, countdown(Int), running, replaying }

    @Published var screen = Screen.setup
    @Published private(set) var saved: SavedSession?
    @Published private(set) var sessionDir: URL?
    @Published var message: String?

    // Préparation
    @Published private(set) var resumable: (dir: URL, saved: SavedSession)?
    @Published private(set) var exportProgress: Int?
    @Published private(set) var newExport: ExportResult?
    @Published var script = ""
    @Published private(set) var microphoneDenied = false

    // Enregistrement
    @Published private(set) var phase = Phase.idle
    /// Bloc choisi dans la liste, sinon celui de la session.
    @Published var chosenBlock: Int?
    /// Secondes avant le début du bloc, pendant l'élan.
    @Published private(set) var runUp: Int?
    @Published private(set) var noSound = false
    @Published var hearsVideo = UserDefaults.standard.bool(forKey: "hearsVideo") {
        didSet {
            UserDefaults.standard.set(hearsVideo, forKey: "hearsVideo")
            take.player.isMuted = !hearsVideo
        }
    }

    /// Retour micro. Jamais retenu : au lancement, le casque n'est peut-être pas branché.
    @Published private(set) var hearsMic = false

    // Fin
    @Published private(set) var finishing: String?
    @Published private(set) var timelineChanged = false
    @Published private(set) var isPlaced = false

    let inputs = AudioInputs()
    let recorder = Recorder()
    let take: TakeController
    private let monitor = Monitor()
    private let store = SessionStore(root: URL.moviesDirectory.appendingPathComponent("VO", isDirectory: true))
    private let bridge = ResolveBridge(script: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/resolve_bridge.py"))
    private var peak: Float = 0
    private var peakObserver: AnyCancellable?
    private var activity: Task<Void, Never>?   // décompte, réécoute ou nettoyage en cours
    private var ticker: Task<Void, Never>?

    init() {
        take = TakeController(recorder: recorder)
        take.player.isMuted = !hearsVideo
        peakObserver = recorder.$level.sink { [weak self] level in self?.peak = max(self?.peak ?? 0, level) }
        recorder.onDisconnect = { [weak self] in self?.microphoneLost() }
        monitor.onOutputChange = { [weak self] in
            guard let self, hearsMic else { return }
            setHearsMic(false)
            message = "La sortie son a changé : le retour micro est coupé."
        }
        resumable = (try? store.latest()).flatMap { $0 }.map { (dir: $0.0, saved: $0.1) }
    }

    var isBusy: Bool { phase != .idle || finishing != nil || exportProgress != nil }

    // MARK: Micro

    var inputName: String {
        inputs.all.first { $0.id == inputs.selectedUID }?.name ?? UserDefaults.standard.string(forKey: "inputName") ?? "Le micro"
    }

    func listen() async {
        guard phase == .idle || phase == .replaying else { return }
        recorder.stop()
        guard let uid = inputs.selectedUID, !inputs.selectionMissing else { return }
        UserDefaults.standard.set(inputName, forKey: "inputName")
        microphoneDenied = await !AVCaptureDevice.requestAccess(for: .audio)
        guard !microphoneDenied else { return }
        do {
            try recorder.start(inputUID: uid)
            message = nil   // « débranché » ne s'applique plus
            if hearsMic { try monitor.start(recorder) }
        } catch { message = Self.describe(error) }
    }

    func setHearsMic(_ on: Bool) {
        monitor.stop(recorder)
        hearsMic = false
        guard on else { return }
        guard recorder.format != nil else { message = "Choisis ton micro."; return }
        guard !Monitor.playsOnMacSpeakers else {
            message = "Branche un casque : sur les haut-parleurs du Mac, le retour micro sifflerait."
            return
        }
        do {
            try monitor.start(recorder)
            hearsMic = true
            message = nil
        } catch { message = "Le retour micro n'a pas démarré : \(error.localizedDescription)" }
    }

    private func microphoneLost() {
        guard phase != .idle, phase != .replaying else { return }
        let recording = phase == .running
        Task {
            await stop()
            message = "\(inputName) a été débranché." + (recording ? " Ce qui est enregistré est gardé." : "")
        }
    }

    // MARK: Préparation

    func exportPreview() async {
        guard exportProgress == nil else { return }
        exportProgress = 0
        message = nil
        defer { exportProgress = nil }
        do { newExport = try await export(to: .temporaryDirectory) } catch { message = Self.describe(error) }
    }

    private func export(to dir: URL) async throws -> ExportResult {
        try await bridge.export(to: dir) { [weak self] percent in
            Task { @MainActor in if self?.exportProgress != nil { self?.exportProgress = percent } }
        }
    }

    func startSession() {
        guard let export = newExport else { return }
        do {
            var saved = SavedSession(session: Session(blocks: ScriptParser.blocks(from: script)), export: export)
            let dir = try store.create(saved, date: Date())
            let preview = dir.appendingPathComponent("apercu.mp4")
            try FileManager.default.moveItem(at: URL(fileURLWithPath: export.previewPath), to: preview)
            saved.export = ExportResult(info: export.info, previewPath: preview.path)
            try store.save(saved, in: dir)
            open(saved, in: dir)
        } catch { message = Self.describe(error) }
    }

    func resume() {
        guard let resumable else { return }
        open(resumable.saved, in: resumable.dir)
    }

    func startOver() { resumable = nil }

    private func open(_ saved: SavedSession, in dir: URL) {
        self.saved = saved
        sessionDir = dir
        isPlaced = false
        message = nil
        for file in Set(saved.session.takes.map(\.file)) { try? WAVWriter.repair(dir.appendingPathComponent(file)) }
        take.load(URL(fileURLWithPath: saved.export.previewPath))
        screen = .record
    }

    // MARK: Enregistrement

    var block: Int { chosenBlock ?? saved?.session.currentBlock ?? 0 }

    var previewDuration: Double {
        guard let info = saved?.export.info, let fps = FrameRate(resolve: info.fps) else { return .infinity }
        return fps.seconds(at: info.rangeEnd - info.rangeStart)
    }

    func record() {
        guard phase == .idle, saved != nil else { return }
        guard recorder.format != nil else {
            message = inputs.selectionMissing ? "\(inputName) n'est pas branché." : "Choisis ton micro."
            return
        }
        message = nil
        startRun(at: chosenBlock, countdown: true)
    }

    private func startRun(at block: Int?, countdown: Bool) {
        phase = .countdown(3)
        activity = Task {
            guard let dir = sessionDir, var session = saved?.session else { phase = .idle; return }
            let file = store.newRunFile(in: dir)
            let plan = session.beginRun(at: block, file: file.lastPathComponent)
            if countdown || plan.blockStart - plan.playFrom < 1 {
                for n in [3, 2, 1] {
                    phase = .countdown(n)
                    guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                }
            }
            do {
                try await take.startRun(file: file, videoTime: plan.playFrom)
                guard !Task.isCancelled else { try? await take.stopRun(); return }
                saved?.session = session
                chosenBlock = nil
                phase = .running
                watch(plan)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .idle
                message = Self.describe(error)
            }
        }
    }

    /// Élan, absence de son et disque plein.
    private func watch(_ plan: RunPlan) {
        peak = 0
        noSound = false
        ticker?.cancel()
        ticker = Task {
            while !Task.isCancelled, phase == .running {
                let elapsed = take.videoTime - plan.blockStart
                runUp = elapsed < 0 ? Int((-elapsed).rounded(.up)) : nil
                noSound = elapsed >= 3 && peak < 0.001   // -60 dBFS
                if let failure = take.writeFailure {
                    await stop()
                    message = "L'enregistrement s'est arrêté : \(failure.localizedDescription)"
                    return
                }
                if take.silence > 1 {
                    await stop()
                    message = "\(inputName) n'envoie plus de son. Ce qui est enregistré est gardé."
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Espace.
    func nextBlock() {
        guard phase == .running else { return }
        let step = saved?.session.advance(fileTime: take.fileTime, videoTime: take.videoTime)
        if step != .ignored { save() }
        if step == .stopRun { Task { await endRun() } }
    }

    /// R.
    func restartBlock() {
        guard phase == .running else { return }
        saved?.session.restartBlock(fileTime: take.fileTime, videoTime: take.videoTime)
        save()
        Task {
            await endRun()
            if message == nil, recorder.format != nil { startRun(at: nil, countdown: false) }
        }
    }

    /// Échap, micro débranché ou fermeture de l'app.
    func stop() async {
        activity?.cancel()
        activity = nil
        if phase == .running {
            saved?.session.interrupt(fileTime: take.fileTime, videoTime: take.videoTime)
            save()
            await endRun()
        }
        phase = .idle
    }

    func quit() async {
        let pending = finishing == nil ? nil : activity
        await stop()
        await pending?.value
    }

    private func endRun() async {
        phase = .idle
        ticker?.cancel()
        runUp = nil
        noSound = false
        do { try await take.stopRun() } catch { message = Self.describe(error) }
    }

    /// Faux si rien n'a été enregistré : la fenêtre reste ouverte.
    func editScript(_ text: String) -> Bool {
        let blocks = ScriptParser.blocks(from: text)
        guard !isBusy, !blocks.isEmpty, var new = saved else { return false }
        if let chosenBlock { new.session.select(chosenBlock) }
        new.session.edit(blocks: blocks)
        do { try update(new) } catch {
            message = "La session n'a pas pu être sauvée : \(error.localizedDescription)"
            return false
        }
        chosenBlock = nil
        return true
    }

    func replay(_ block: Int) {
        guard phase == .idle, let dir = sessionDir, let chosen = saved?.session.selectedTake(for: block) else { return }
        chosenBlock = block
        phase = .replaying
        activity = Task {
            do { try await take.replay(chosen, from: dir) } catch {
                if !Task.isCancelled { message = Self.describe(error) }
            }
            if !Task.isCancelled { phase = .idle }
        }
    }

    private func save() {
        guard let saved, let sessionDir else { return }
        do { try store.save(saved, in: sessionDir) } catch { message = "La session n'a pas pu être sauvée : \(error.localizedDescription)" }
    }

    private func update(_ new: SavedSession) throws {
        guard let sessionDir else { return }
        try store.save(new, in: sessionDir)
        saved = new
    }

    // MARK: Fin

    /// Minutes facturées par Cleanvoice, ou 0 si ces prises sont déjà payées.
    var billedMinutes: Int? {
        guard let saved, let plan = try? Assembler.plan(saved.session, info: saved.export.info) else { return nil }
        let paid = saved.assembledTakes == plan.takeIDs && (saved.editID != nil || saved.cleanedFile != nil)
        return paid ? 0 : Assembler.billedMinutes(plan.duration)
    }

    func finish(cleaning: Bool, force: Bool = false) {
        guard finishing == nil, phase == .idle, let sessionDir, let start = saved else { return }
        guard let key = cleaning ? Keychain.load() : "" else { message = "Entre ta clé Cleanvoice."; return }
        message = nil
        timelineChanged = false
        isPlaced = false
        lastFinishCleaned = cleaning
        finishing = cleaning ? Self.cleaningStep : "Préparation du son…"
        activity = Task {
            defer { finishing = nil }
            do {
                let finisher = Finisher(dir: sessionDir)
                let (current, plan) = try finisher.assemble(start)
                try update(current)
                var ready = current
                if cleaning {
                    ready = try await finisher.clean(current, client: CleanvoiceClient(apiKey: key), save: update)
                }
                guard let file = cleaning ? ready.cleanedFile : ready.assemblyFile else { return }
                finishing = "Pose sur la timeline…"
                ready.placed = try await bridge.place(PlaceRequest(
                    file: sessionDir.appendingPathComponent(file).path, clips: plan.clips,
                    expected: ready.export.info, previous: ready.placed, force: force))
                try update(ready)
                isPlaced = true
            } catch let error as BridgeError where error.code == "timeline_changed" {
                timelineChanged = true
            } catch {
                if !Task.isCancelled { message = Self.describe(error) }
            }
        }
    }

    private static let cleaningStep = "Nettoyage par Cleanvoice…"
    /// La pose, elle, ne s'interrompt pas.
    var isCleaning: Bool { finishing == Self.cleaningStep }
    private var lastFinishCleaned = true
    func placeAnyway() { finish(cleaning: lastFinishCleaned, force: true) }

    /// L'envoi déjà payé reste noté : le prochain essai le reprend.
    func stopWaiting() { activity?.cancel() }

    /// Refait l'aperçu du même montage et garde les prises.
    func reexport() async {
        guard !isBusy, let sessionDir, let saved else { return }
        exportProgress = 0
        message = nil
        defer { exportProgress = nil }
        do {
            let expected = saved.export.info
            guard try await bridge.info().timelineID == expected.timelineID else {
                throw BridgeError(code: "wrong_timeline", detail: expected.timelineName)
            }
            let export = try await export(to: sessionDir)
            try update(Finisher(dir: sessionDir).reexported(saved, export))
            take.load(URL(fileURLWithPath: export.previewPath))
            timelineChanged = false
            screen = .record
        } catch { message = Self.describe(error) }
    }

    static func describe(_ error: Error) -> String {
        guard let error = error as? BridgeError else { return error.localizedDescription }
        switch error.code {
        case "resolve_unavailable":
            return "DaVinci Resolve ne répond pas. Ouvre-le, puis réessaie."
        case "no_timeline":
            return "Ouvre une timeline dans Resolve, puis réessaie."
        case "wrong_timeline":
            return "Ouvre la timeline « \(error.detail) » dans Resolve, puis réessaie."
        case "render_busy":
            return "Resolve est en train d'exporter. Attends la fin, puis réessaie."
        case "render_failed":
            return "L'aperçu n'a pas pu être exporté. \(error.detail)"
        case "place_failed":
            return "La VO n'a pas été posée. Le fichier est gardé. \(error.detail)"
        default:
            return "Le lien avec Resolve a échoué. \(error.detail)"
        }
    }
}

import SwiftUI
import UIKit
import PhotosUI
import AVKit
import Photos
import UniformTypeIdentifiers

struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent("original_\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dst)
            return PickedMovie(url: dst)
        }
    }
}

/// foto ou vídeo escolhido para B-roll, logo ou mídias extras (copiado para a pasta do app)
struct PickedMedia: Transferable {
    let url: URL
    static func keep(_ src: URL) throws -> PickedMedia {
        let name = src.lastPathComponent.isEmpty ? "midia_\(UUID().uuidString.prefix(6))" : src.lastPathComponent
        let dst = IrixSettings.mediaDir.appendingPathComponent("\(UUID().uuidString.prefix(6))_\(name)")
        try FileManager.default.copyItem(at: src, to: dst)
        return PickedMedia(url: dst)
    }
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { try keep($0.file) }
        FileRepresentation(contentType: .image) { SentTransferredFile($0.url) } importing: { try keep($0.file) }
    }
}

struct VersionInfo: Identifiable {
    let id: String
    var label: String
    var url: URL
    var summary: String
    var decisions: [Decision]
    var timeline: Timeline
    var plan: EditPlan
    var params: EditParams
    var duration: Double
    var notes: [String]
    var revision = 0
    var history: [VersionInfo] = []      // estados anteriores (para desfazer)
    var autoFixes: [String] = []
    var qa: [QACheck] = []
}

struct PendingChange: Identifiable {
    let id = UUID()
    var label: String
    var screen: Bool                       // edição feita na tela: aplicada sozinha ~2,5 s depois
    var apply: (inout EditParams) -> Void
}

struct ChatMessage: Identifiable {
    let id = UUID()
    var fromUser: Bool
    var text: String
}

/// Orquestração (porte de pipeline.py): preparar → criar versão (diretor, timeline, B-roll, mídias, logo, texto do gancho,
/// efeitos, áudio, vídeo, revisor) → ajustes por chat na mesma versão ou em versão nova, com desfazer.
@MainActor
final class Studio: ObservableObject {
    @Published var sourceURL: URL?
    @Published var loadingSource = false
    @Published var busy = false
    @Published var stage = ""
    @Published var progress = 0.0
    @Published var prepared = false
    @Published var params = EditParams()
    @Published var versions: [VersionInfo] = []
    @Published var currentId: String?
    @Published var player: AVPlayer?
    @Published var errorMessage: String? { didSet { if let e = errorMessage { IrixLog.add("ERRO: \(e)") } } }
    @Published var savedToPhotos = false
    @Published var hooks: [HookCandidate] = []
    @Published var analysisNote = ""
    @Published var burnedText = false
    @Published var chat: [ChatMessage] = []
    @Published var changes: [PendingChange] = []
    /// edição ao vivo: a timeline com as suas mexidas, tocando no player antes de salvar (nada renderizado)
    @Published var liveTl: Timeline?
    /// edição que parou no meio (app fechado, tela bloqueada, celular quente): dá para retomar
    @Published var interrupted: PendingRender?
    /// a edição parou porque você saiu do app: retoma sozinha quando você voltar
    var resumeOnActive = false
    @Published var liveUpdating = false
    private var liveTask: Task<Void, Never>?
    /// a timeline que você está vendo (a ao vivo, se houver mexidas não salvas)
    var editTl: Timeline? { liveTl ?? current?.timeline }
    var liveCount: Int { changes.filter { $0.screen }.count }
    /// desfazer/refazer da edição ao vivo: cada passo guarda a timeline e a lista de mudanças de antes
    struct LiveStep { var tl: Timeline?; var changes: [PendingChange] }
    @Published var liveUndo: [LiveStep] = []
    @Published var liveRedo: [LiveStep] = []
    @Published var pendingBranch = false
    @Published var projectId: String?
    @Published var projects: [ProjectSummary] = []
    @Published var presets: [Preset] = []
    private var autoTask: Task<Void, Never>?

    @Published var activeProfile = Presets.activeProfile
    /// fila de vídeos: edita um depois do outro
    @Published var queueTotal = 0
    @Published var queueDone = 0

    init() {
        if let start = Presets.startParams() { params = start }
        presets = Presets.all()
        refreshProjects()
    }

    /// pedidos do chat e do painel (esperam o botão)
    var pending: [String] { changes.filter { !$0.screen }.map(\.label) }
    /// parâmetros com todas as alterações pendentes aplicadas
    var pendingParams: EditParams? {
        guard !changes.isEmpty else { return nil }
        var p = current?.params ?? params
        for c in changes { c.apply(&p) }
        return p
    }

    let settings = IrixSettings.shared
    private(set) var tr: Transcript?
    private(set) var an: Analysis?
    private(set) var vision: VisionData?
    private var samples16k: [Float] = []
    private var source48k: [[Float]]?
    private var windDetected: Bool?
    private var mediaIndex: [String: MediaInfo] = [:]
    private var logoCache: [String: (file: String, w: Int, h: Int, removed: Bool)] = [:]

    var current: VersionInfo? { versions.first { $0.id == currentId } }
    var projectKey: String { projectId ?? BrollNet.sha(sourceURL?.lastPathComponent ?? "") }
    var projectDir: URL? { projectId.map { ProjectStore.dir($0) } }
    var sentences: [Sentence] { an?.sentences ?? [] }

    func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        loadingSource = true; errorMessage = nil
        defer { loadingSource = false }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { errorMessage = "Não consegui abrir esse vídeo."; return }
            await loadFile(movie.url)
        } catch {
            errorMessage = "Não consegui abrir esse vídeo: \(error.localizedDescription)"
        }
    }

    /// vídeo gravado, juntado ou escolhido: vira um projeto novo e é analisado
    func loadFile(_ url: URL) async {
        reset()
        // vídeo novo começa no perfil escolhido (estilo, logo, cores, trilha, efeitos)
        if !activeProfile.isEmpty, let p = Presets.params(activeProfile) { params = p }
        params.cardsManual = nil      // cartões editados valem só para o vídeo em que foram feitos
        let id = "p" + String(Int(Date().timeIntervalSince1970)) + "_" + String(UUID().uuidString.prefix(4))
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
        let dst = ProjectStore.dir(id).appendingPathComponent("original.\(ext)")
        do { try FileManager.default.moveItem(at: url, to: dst) } catch { try? FileManager.default.copyItem(at: url, to: dst) }
        projectId = id
        sourceURL = FileManager.default.fileExists(atPath: dst.path) ? dst : url
        await prepare()
    }

    /// montagem do dia: a IA escolhe os melhores takes, ordena pelo horário, cria capítulos e monta com dissolves
    var montageSilent = false
    func montage(_ items: [PhotosPickerItem], _ o: Montage.Options) async {
        guard items.count >= 2 else { await mergeAndLoad(items); return }
        loadingSource = true; errorMessage = nil; busy = true
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundWork.shared.begin("Montagem do dia")
        var urls: [URL] = []
        setProgress("Montagem do dia: abrindo \(items.count) vídeos", 0.01)
        for it in items { if let m = try? await it.loadTransferable(type: PickedMovie.self) { urls.append(m.url) } }
        let takes = await Montage.analyze(urls, listen: o.listen) { msg, pr in Task { @MainActor in self.setProgress("Montagem do dia: \(msg)", 0.02 + 0.3 * pr) } }
        guard takes.count >= 2 else {
            busy = false; loadingSource = false; UIApplication.shared.isIdleTimerDisabled = false; BackgroundWork.shared.end(success: false)
            errorMessage = "Montagem do dia: preciso de pelo menos 2 vídeos válidos."; return
        }
        setProgress("Montagem do dia: escolhendo os melhores trechos", 0.33)
        let (chosen, notes) = await Montage.choose(takes, o)
        setProgress("Montagem do dia: a IA está organizando os capítulos", 0.36)
        let plan = await Montage.organize(chosen, o, llm: settings.llm, notes: notes)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("montagem_\(UUID().uuidString.prefix(6)).mov")
        let cards: [MotionCard]
        do {
            cards = try await Montage.render(plan, o, to: out) { pr in Task { @MainActor in self.setProgress("Montagem do dia: juntando os takes com transições", 0.38 + 0.3 * pr) } }
        } catch {
            busy = false; loadingSource = false; UIApplication.shared.isIdleTimerDisabled = false; BackgroundWork.shared.end(success: false)
            errorMessage = "Montagem do dia: \(error.localizedDescription)"; return
        }
        for u in urls { try? FileManager.default.removeItem(at: u) }
        IrixLog.add("montagem do dia: \(takes.count) takes analisados, \(plan.takes.count) usados, \(plan.chapters.count) capítulos")
        busy = false; loadingSource = false; UIApplication.shared.isIdleTimerDisabled = false; BackgroundWork.shared.end(success: true)
        let hasSpeech = plan.takes.contains { $0.speech }
        montageSilent = true
        await loadFile(out)
        montageSilent = false
        guard prepared else { return }
        var p = params
        p.cutMode = "tudo"; p.hookMode = "off"; p.coldOpen = "off"; p.hookTitle = false; p.hookCaptionTop = false
        p.broll = "off"; p.extraMedia = []; p.cards = true; p.cardsManual = cards; p.fx = false; p.styles = false; p.stickers = false
        p.faceTracking = false; p.sfx = "off"; p.transitions = "off"; p.endCard = ""; p.progressBar = false; p.bgMode = ""
        p.music = true; p.musicLevelDb = hasSpeech ? -18 : -15
        p.captions = hasSpeech; p.captionStyle = "minima"; p.captionKeywords = true; p.captionKeyColor = "#E8B931"
        p.grade = "neutral"; p.removeFillers = false; p.targetDuration = nil; p.speed = 1
        await createVersion(label: "Montagem do dia", with: p)
        let caps = plan.chapters.map { "\($0.title)" }.joined(separator: " · ")
        chat.append(ChatMessage(fromUser: false, text: "Montagem do dia: usei \(plan.takes.count) de \(takes.count) takes, em ordem de horário" + (caps.isEmpty ? "" : ", com os capítulos \(caps)") + ". " + plan.notes.joined(separator: " ") + " Para mudar título, capítulos, horário ou o texto final, toque em Figurinha."))
    }

    /// junta vários vídeos (na ordem escolhida) e abre como um só
    func mergeAndLoad(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        loadingSource = true; errorMessage = nil
        defer { loadingSource = false }
        var urls: [URL] = []
        for it in items { if let m = try? await it.loadTransferable(type: PickedMovie.self) { urls.append(m.url) } }
        guard !urls.isEmpty else { errorMessage = "Não consegui abrir esses vídeos."; return }
        if urls.count == 1 { await loadFile(urls[0]); return }
        busy = true
        setProgress("Juntando \(urls.count) vídeos", 0.01)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("juntos_\(UUID().uuidString.prefix(6)).mov")
        do {
            try await VideoMerge.merge(urls, to: out) { p in Task { @MainActor in self.setProgress("Juntando \(urls.count) vídeos", p) } }
            for u in urls { try? FileManager.default.removeItem(at: u) }
            busy = false
            await loadFile(out)
        } catch {
            busy = false
            errorMessage = error.localizedDescription
        }
    }

    // MARK: outros formatos e capa
    func exportFormats(_ aspects: [Aspect]) async {
        guard let base = current?.params else { return }
        for a in aspects where a != base.aspect {
            var p = base; p.aspect = a
            await createVersion(label: a.label, with: p)
        }
        params = base
    }

    func coverTitle() -> String {
        if let t = current?.timeline.title?.text, !t.isEmpty { return t }
        if let an, let h = current?.plan.hookId ?? hooks.first?.sid, let s = an.sentences.first(where: { $0.id == h }) { return HookTitle.headline(s.text) }
        return ""
    }
    func coverTimes() -> [Double] { CoverMaker.bestTimes(vision, duration: tr?.duration ?? 10) }
    func coverImage(at t: Double, title: String) async -> UIImage? {
        guard let src = sourceURL else { return nil }
        let p = current?.params ?? params
        let (w, h) = p.aspect.size
        let fx = vision?.faceFocus(t - 0.5, t + 0.5)?.0 ?? 0.5
        return await CoverMaker.make(source: src, at: t, focusX: fx, size: CGSize(width: w, height: h), title: title, style: p.hookTitleStyle, bg: p.hookTitleBg, fg: p.hookTitleFg)
    }
    func saveImageToPhotos(_ img: UIImage, album: String = "Editto · Carrosséis") async -> Bool {
        // redesenha para garantir uma imagem de verdade (com pixels), e grava como JPEG
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let flat = UIGraphicsImageRenderer(size: img.size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: img.size)) }
        guard let data = flat.jpegData(compressionQuality: 0.92) else { errorMessage = "Não consegui preparar a imagem."; return false }
        let ok = await Self.saveToAlbum(album) { req in req.addResource(with: .photo, data: data, options: nil) } != nil
        if !ok { errorMessage = "Não consegui salvar a imagem nas Fotos. Confira em Ajustes do iPhone → Editto → Fotos." }
        return ok
    }

    /// grava uma foto ou vídeo nas Fotos, dentro de um álbum do Editto (se o acesso for só "adicionar", vai para Recentes)
    nonisolated static func saveToAlbum(_ album: String, _ add: @escaping (PHAssetCreationRequest) -> Void) async -> String? {
        var st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if st == .notDetermined { st = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        let full = st == .authorized || st == .limited
        if !full {
            let a = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard a == .authorized || a == .limited else { return nil }
        }
        var newId: String?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                add(req)
                newId = req.placeholderForCreatedAsset?.localIdentifier
                guard full, st == .authorized, let ph = req.placeholderForCreatedAsset else { return }
                var col: PHAssetCollection?
                PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { c, _, stop in if c.localizedTitle == album { col = c; stop.pointee = true } }
                if let col { PHAssetCollectionChangeRequest(for: col)?.addAssets([ph] as NSArray) }
                else { PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: album).addAssets([ph] as NSArray) }
            }
            return newId ?? ""
        } catch {
            IrixLog.add("não salvou nas Fotos: \(error.localizedDescription)")
            return nil
        }
    }

    func reset() {
        player?.pause()
        projectId = nil
        versions = []; currentId = nil; player = nil; prepared = false; hooks = []; chat = []; changes = []
        interrupted = nil; resumeOnActive = false; liveTl = nil; liveUndo = []; liveRedo = []
        tr = nil; an = nil; vision = nil; samples16k = []; source48k = nil; savedToPhotos = false; windDetected = nil
        // logo e mídias valem só para o vídeo atual
        params.hookSid = nil; params.captionEdits = [:]; params.textFixes = [:]; params.dropRanges = []; params.cutGaps = []
        params.forceDrop = []; params.forceKeep = []; params.manualBroll = []; params.brollSkip = []; params.extraMedia = []; params.logoPath = nil; params.cardsManual = nil
        params.logoPos = "auto"; params.logoScale = 1; params.sfxSkip = []
    }

    func setProgress(_ s: String, _ p: Double) {
        let q = queueTotal > 0 ? "Vídeo \(queueDone + 1) de \(queueTotal) · " : ""
        if stage != q + s { IrixLog.add("etapa: \(q + s)") }
        stage = q + s; progress = p; BackgroundWork.shared.update(p, q + s)
    }

    /// fila: cada vídeo vira um projeto, é analisado e editado no perfil escolhido, um depois do outro
    func processQueue(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty, queueTotal == 0 else { return }
        BackgroundWork.askNotifications()
        queueTotal = items.count; queueDone = 0
        var ok = 0
        var failed: [Int] = []
        for (k, it) in items.enumerated() {
            queueDone = k
            if k > 0 { closeProject() }
            guard let m = try? await it.loadTransferable(type: PickedMovie.self) else { failed.append(k + 1); continue }
            await loadFile(m.url)
            guard prepared else { failed.append(k + 1); continue }
            await createVersion(label: activeProfile.isEmpty ? "" : activeProfile)
            if current != nil && errorMessage == nil { ok += 1 } else { failed.append(k + 1) }
            saveProject()
        }
        queueDone = queueTotal
        let total = queueTotal
        queueTotal = 0
        refreshProjects()
        let msg = "Fila pronta: \(ok) de \(total) vídeo(s) editado(s)" + (failed.isEmpty ? "." : ". Não deu certo: vídeo(s) \(failed.map(String.init).joined(separator: ", ")).") + " Estão todos em Meus vídeos."
        chat.append(ChatMessage(fromUser: false, text: msg))
        BackgroundWork.notify("Fila pronta", msg)
    }

    func prepare() async {
        guard let src = sourceURL else { return }
        busy = true; errorMessage = nil
        UIApplication.shared.isIdleTimerDisabled = true
        BackgroundWork.askNotifications()
        BackgroundWork.shared.begin("Analisando o vídeo")
        defer { busy = false; UIApplication.shared.isIdleTimerDisabled = false; BackgroundWork.shared.end(success: prepared) }
        do {
            setProgress("Extraindo o áudio", 0.02)
            let audio = try await AudioAnalysis.load(from: src)
            samples16k = audio.samples
            setProgress("Transcrevendo a fala", 0.05)
            var heard = try await Transcriber.transcribe(audio) { p in Task { @MainActor in self.setProgress("Transcrevendo a fala", 0.05 + 0.55 * p) } }
            // montagem do dia sem nenhuma fala: segue com uma marca vazia (nada é cortado e não há legenda)
            if heard.isEmpty && montageSilent { heard = [Word(text: "…", start: 0.1, end: 0.35)] }
            guard !heard.isEmpty else { throw IrixError.noSpeech }
            // o que você já corrigiu antes sai certo sozinho
            let (words, vocabFixes) = Vocabulary.apply(heard)
            let transcript = Transcript(words: words, duration: audio.duration)
            setProgress("Analisando conteúdo e ritmo", 0.62)
            let sem = await Task.detached { Semantic.analyze(transcript) }.value
            var analysis = Analysis(sentences: sem.sentences, pauses: sem.pauses, visual: VisualInfo(), topic: sem.topic, mainMessage: sem.main, keywords: sem.keywords)
            var engine = "heurística"
            if let llm = settings.llm {
                setProgress("IA externa refinando a análise", 0.63)
                (analysis, engine) = await LLMRefine.refine(analysis, llm: llm)
            }
            setProgress("Analisando rostos, nitidez e enquadramento", 0.65)
            let (vd, vi) = try await VisionAnalyzer.analyze(url: src) { p in Task { @MainActor in self.setProgress("Analisando rostos, nitidez e enquadramento", 0.65 + 0.3 * p) } }
            analysis.visual = vi
            setProgress("Medindo a voz e escolhendo ganchos", 0.96)
            let samples = samples16k
            let finished = await Task.detached { () -> Analysis in
                var a = analysis
                a.voiced = VoiceActivity.voicedIntervals(samples: samples, sr: 16000, words: transcript.words)
                a.hooks = Hooks.rank(transcript, a, samples: samples, sr: 16000, vision: vd)
                return a
            }.value
            setProgress("Verificando se o vídeo já tem legendas gravadas", 0.98)
            let bt = await BurnedText.detect(src, transcript)
            burnedText = bt.detected
            tr = transcript; an = finished; vision = vd; hooks = finished.hooks
            let faces = vd.frames.filter { $0.face != nil }.count
            analysisNote = "\(transcript.words.count) palavras, \(finished.sentences.count) frases. Rosto em \(vd.frames.isEmpty ? 0 : faces * 100 / vd.frames.count)% dos quadros. Tema: \(finished.topic.isEmpty ? "n/d" : finished.topic). Análise: \(engine).\(vocabFixes > 0 ? " Dicionário: \(vocabFixes) correção(ões) suas aplicadas." : "")\(bt.detected ? " O vídeo já tem legenda gravada: as legendas do Editto ficam desligadas (peça \"com legenda\" para forçar)." : "")"
            prepared = true
            setProgress("Análise concluída", 1)
            saveProject()
            if let d = projectDir { await ProjectStore.makeThumb(src, to: d.appendingPathComponent("capa.jpg")) }
            refreshProjects()
            BackgroundWork.notify("Análise pronta", "O Editto entendeu o seu vídeo. Toque para escolher as opções e editar.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: versões
    func createVersion(label: String = "", with given: EditParams? = nil, inPlace: String? = nil, chatLabel: String = "", depth: Int = 0, carryFixes: [String] = []) async {
        guard let src = sourceURL, let tr, let an else { return }
        busy = true; errorMessage = nil; savedToPhotos = false
        player?.pause()
        UIApplication.shared.isIdleTimerDisabled = true
        IrixLog.add("edição começou (\(inPlace ?? "nova versão"), profundidade \(depth))\(chatLabel.isEmpty ? "" : ": " + chatLabel)")
        if depth == 0 {
            BackgroundWork.shared.begin("Editando o vídeo")
            markRender(PendingRender(projectId: projectId ?? "", label: label, params: (try? JSONEncoder().encode(given ?? params)) ?? Data(), inPlace: inPlace, chatLabel: chatLabel, started: Date(), reason: ""))
        }
        defer { busy = false; UIApplication.shared.isIdleTimerDisabled = false }
        let vid = inPlace ?? "v\((versions.map { Int($0.id.dropFirst()) ?? 0 }.max() ?? 0) + 1)"
        var p = given ?? params
        let vision = self.vision
        var notes: [String] = []
        if burnedText && p.captions && !p.captionsForce {
            p.captions = false
            notes.append("Legendas do Editto desligadas: o vídeo original já tem legendas gravadas na imagem.")
        }
        do {
            setProgress("\(vid): Diretor criativo planejando a edição", 0.02)
            if samples16k.isEmpty, let src = sourceURL, let audio = try? await AudioAnalysis.load(from: src) { samples16k = audio.samples }
            let samples = samples16k
            // versões antigas guardavam em "manter" as frases que o revisor trazia de volta (inclusive tentativas erradas):
            // com "escolher a melhor parte", essas marcas antigas são descartadas uma vez
            if p.retakesStrict && p.keepMarksV2 != true { p.forceKeep = [] }
            p.keepMarksV2 = true
            // nada do que você gravou pode sumir: frase tirada como repetição sem ter outra versão volta para o vídeo
            // (só nesta edição; não fica gravado como "manter", para não prender uma tentativa errada nas próximas)
            var autoKeep: [Int] = []
            if p.cutMode != "inteiro" {
                let lost = QA.lostSpeech(tr, an, Director.buildPlan(tr, an, p, vision: vision))
                if !lost.isEmpty {
                    autoKeep = lost.map(\.sid).filter { !p.forceKeep.contains($0) }
                    let names = lost.map { "\"" + String($0.text.prefix(60)) + "\"" }.joined(separator: ", ")
                    notes.append("Revisor: \(lost.count == 1 ? "a frase" : "as frases") \(names) ia sumir (tratada como repetição, mas não aparece em outro ponto). Mantida no vídeo.")
                    chat.append(ChatMessage(fromUser: false, text: notes.last!))
                }
            }
            let pKept: EditParams = { var q = p; q.forceKeep += autoKeep; return q }()
            let built = await Task.detached { () -> (EditPlan, Timeline, [String]) in
                let p = pKept
                let plan = Director.buildPlan(tr, an, p, vision: vision)
                var t = TimelineBuilder.build(tr, an, plan, vision: vision, version: vid)
                // revisor antes do render: palavras inteiras, cortes sobre som e planos longos
                let fixes = QA.prefix(tr, an, plan, &t, samples: samples, sr: 16000, vision: vision)
                return (plan, t, fixes)
            }.value
            let plan = built.0
            var tl = built.1
            let preFixes = built.2
            // B-roll automático, suas mídias, B-roll manual, logo e texto do gancho
            let srcs = Broll.sources(settings)
            if p.broll != "off" && !srcs.isEmpty {
                setProgress("\(vid): Buscando B-roll", 0.04)
                if PhotoLibrarySource.enabled && PhotoLibrarySource.authorized {
                    setProgress("Lendo a galeria para B-roll", 0.42)
                    await PhotoLibrarySource.updateIndex(budget: 300)
                }
                tl.broll = p.brollRhythm == "palavra"
                    ? await Broll.planWords(tr, an, plan, tl, sources: srcs, llm: settings.llm, projectKey: projectKey, log: &notes)
                    : await Broll.plan(tr, an, plan, tl, sources: srcs, llm: settings.llm, projectKey: projectKey, log: &notes)
                Broll.recordUsage(tl.broll, projectKey: projectKey)
                if p.brollVersus {
                    setProgress("\(vid): Procurando comparações (A ou B)", 0.045)
                    let vs = await Broll.versus(tr, an, plan, tl, sources: srcs, log: &notes)
                    if !vs.isEmpty {
                        tl.broll = tl.broll.filter { b in !vs.contains { b.outStart < $0.outEnd && $0.outStart < b.outEnd } }
                        tl.broll = (tl.broll + vs).sorted { $0.outStart < $1.outStart }
                    }
                }
            } else if p.broll == "on" {
                notes.append("B-roll automático pedido, mas não há fonte: coloque a chave do Pixabay em Ajustes ou ligue o Openverse.")
            }
            if !p.extraMedia.isEmpty {
                for (i, path) in p.extraMedia.enumerated() where mediaIndex[path] == nil && FileManager.default.fileExists(atPath: path) {
                    setProgress("\(vid): Analisando suas mídias (\(i + 1)/\(p.extraMedia.count))", 0.05)
                    mediaIndex[path] = await MediaMatch.describe(path)
                }
                let medias = p.extraMedia.compactMap { mediaIndex[$0] }
                let items = MediaMatch.plan(tr, an, plan, tl, medias: medias, log: &notes)
                if !items.isEmpty {
                    tl.broll = tl.broll.filter { b in !items.contains { b.outStart < $0.outEnd + 0.3 && $0.outStart < b.outEnd + 0.3 } }
                    tl.broll = (tl.broll + items).sorted { $0.outStart < $1.outStart }
                    notes.append("\(items.count) mídia(s) suas encaixadas: " + items.map { "\($0.query) → \($0.reason.prefix(60))" }.joined(separator: "; "))
                }
            }
            if !p.manualBroll.isEmpty { await Broll.applyManual(&tl, p, sources: srcs, log: &notes) }
            // reagir: o conteúdo comentado ocupa o vídeo todo (as outras imagens saem)
            if let rp = p.reactPath, FileManager.default.fileExists(atPath: rp) {
                tl.broll = [BrollItem(file: rp, kind: p.reactKind, outStart: 0, outEnd: tl.duration, query: "reagir", provider: "você", credit: "", page: "",
                                      react: p.reactLayout, manual: true, reason: "conteúdo comentado")]
                tl.brollLayout = "full"
            }
            var musicSamples: [[Float]]? = nil
            if let mp = p.musicPath, FileManager.default.fileExists(atPath: mp) { musicSamples = try? await AudioEngine.readSource(URL(fileURLWithPath: mp)) }
            if p.beatSync, p.music, !tl.broll.isEmpty {
                let spec = tl.audio.music, ms = musicSamples, dur = tl.duration
                let beats = await Task.detached { Beats.times(spec: spec, music: ms, duration: dur) }.value
                let moved = Beats.snap(&tl, beats: beats)
                if moved > 0 { notes.append("Ritmo: \(moved) imagem(ns) levada(s) para a batida da trilha.") }
            }
            TimelineBuilder.bandPush(&tl, vision: vision)
            // fundo atrás de você (qualquer vídeo)
            switch p.bgMode {
            case "blur": tl.bg = "blur"
            case "color": tl.bg = "color:" + p.bgColor
            case "image": tl.bg = p.bgImage.flatMap { FileManager.default.fileExists(atPath: $0) ? "image:" + $0 : nil }
            default: tl.bg = nil
            }
            tl.retouch = p.retouch > 0.01 ? p.retouch : nil
            tl.faceLight = p.faceLight ? true : nil
            if p.progressBar { tl.progressBar = CaptionRenderer.color(hex: p.captionKeyColor) != nil ? p.captionKeyColor : "#FFD500" }
            if p.stickers {
                var st = StickerPlanner.plan(tr, an, tl)
                // reagir com você no quadro (canto de cima à direita): figurinhas do lado esquerdo
                if p.reactPath != nil && p.reactLayout == "pip" { for k in st.indices { st[k].x = 0.26 } }
                tl.stickers = st
                if !st.isEmpty { notes.append("Figurinhas: " + st.map(\.text).joined(separator: " ")) }
            }
            let nTrans = TransitionPlanner.apply(&tl, mode: p.transitions)
            tl.transitionColor = p.transitionColor; if tl.cardColor == nil { tl.cardColor = p.cardColor }
            if nTrans > 0 { notes.append("\(nTrans) transição(ões) nos cortes entre frases.") }
            // tela final com chamada
            let endText = p.endCard.trimmingCharacters(in: .whitespaces)
            if !endText.isEmpty {
                let d = tl.duration
                tl.cta = TitleOverlay(bg: p.hookTitleBg, fg: p.hookTitleFg, text: endText, start: max(0, d - 2.6), end: d, y: 0.14, h: 0.09, style: p.hookTitleStyle)
            }
            if let lp = p.logoPath, FileManager.default.fileExists(atPath: lp) {
                do {
                    let lg = try logoCache[lp] ?? Logo.prepare(lp)
                    logoCache[lp] = lg
                    tl.logo = Logo.place(tl, aspect: p.aspect, logo: lg, vision: vision, pos: p.logoPos, scale: p.logoScale, opacity: p.logoOpacity)
                } catch { notes.append("Logo: \(error.localizedDescription)") }
            }
            if p.hookTitle, var t = HookTitle.place(tl, plan, an, vision: vision) {
                if let lg = tl.logo {
                    let lh = min(0.12, lg.w * Double(tl.width) / Double(tl.height))
                    let o = HookTitle.overlap((0.08, t.y, 0.92, t.y + t.h), (lg.x, lg.y, lg.x + lg.w, lg.y + lh)) / (0.84 * t.h)
                    if o > 0.02 { t.hideLogoUntil = t.end }
                }
                tl.title = t
            }
            if p.hookCaptionTop {
                // legenda sobe para o topo durante o gancho (no lugar do título)
                let firstEnd = an.sentences.sorted { $0.start < $1.start }.first.flatMap { tl.mapTime($0.end - 0.02) } ?? 3
                tl.hookTopUntil = ((tl.title?.end ?? min(4.5, firstEnd + 0.1)) * 1000).rounded() / 1000
                tl.title = nil
            }
            let diary = p.illustrations || !p.seriesTag.trimmingCharacters(in: .whitespaces).isEmpty || p.ctaPill
            if p.cards || p.fx || (diary && p.cardsManual != nil) {
                setProgress("\(vid): Criando os cartões animados", 0.07)
                var cards: [MotionCard]
                if let m = p.cardsManual { cards = m.filter { $0.start < tl.duration - 0.5 }.map { var c = $0; c.end = min(c.end, tl.duration); return c } }
                else if !p.cards && !p.fx { cards = [] }
                else { cards = await MotionCards.plan(tr, an, tl, llm: settings.llm, fx: p.fx, onlyFx: !p.cards, live: false, log: &notes) }
                // números reais da edição para o painel de análise
                let errs = plan.decisions.filter { $0.action == "drop" || $0.action == "remove_range" || $0.action == "remove_filler" }.count
                let cutsN = max(0, tl.clips.count - 1)
                let statStr = String(format: "%.1f|%.1f|%d|%d|%d", tr.duration, tl.duration, cutsN, errs, max(0, cutsN - errs))
                for k in cards.indices where cards[k].kind == "ui_analise" { cards[k].top = statStr }
                for k in cards.indices where cards[k].kind == "orbita" && (cards[k].media ?? []).isEmpty {
                    setProgress("\(vid): Buscando B-rolls para a órbita", 0.075)
                    cards[k].media = await MotionCards.orbitMedia(cards[k].items, settings: settings)
                }
                cards.removeAll { LiveUIRenderer.kinds.contains($0.kind) }   // estilo editor ao vivo retirado
                if !cards.isEmpty {
                    // o cartão manda no topo: imagens automáticas que cruzam com ele saem
                    tl.broll.removeAll { b in !b.manual && b.react == nil && cards.contains { b.outStart < $0.end + 0.2 && $0.start < b.outEnd + 0.2 } }
                    tl.cards = cards
                    tl.cardColor = p.cardColor
                    tl.transitionColor = p.transitionColor
                    MotionCards.applyPush(&tl, vision: vision)
                    notes.append("Cartões animados: " + cards.map { "\($0.kind) \"\($0.title.isEmpty ? $0.items.joined(separator: ", ") : $0.title)\"" }.joined(separator: "; "))
                }
            }
            if p.styles && p.cardsManual == nil {
                setProgress("\(vid): Escolhendo os estilos de cada momento", 0.078)
                let st = await StylePlanner.plan(an, tl, llm: settings.llm, log: &notes)
                if !st.isEmpty { tl.cards = ((tl.cards ?? []) + st).sorted { $0.start < $1.start } }
            }
            if diary && p.cardsManual == nil {
                setProgress("\(vid): Criando selo, ilustrações e chamada final", 0.079)
                let dc = await DiaryPlanner.plan(tr, an, tl, p, llm: settings.llm, log: &notes)
                if !dc.isEmpty {
                    if p.ctaPill { tl.cta = nil }
                    tl.cards = ((tl.cards ?? []) + dc).sorted { $0.start < $1.start }
                    // a ilustração ocupa a tela toda: imagens automáticas que cruzam com ela saem
                    tl.broll.removeAll { b in !b.manual && b.react == nil && dc.contains { $0.kind == "st_il" && b.outStart < $0.end && $0.start < b.outEnd } }
                }
            }
            if false {
                tl.liveHud = true
                if tl.cardColor == nil { tl.cardColor = p.cardColor }
                tl.transitionColor = p.transitionColor
                var n = 0
                for k in tl.clips.indices where ["flash", "zoom", "glitch"].contains(tl.clips[k].transitionIn) { n += 1; if n % 3 == 1 { tl.clips[k].transitionIn = "cor"; tl.clips[k].transitionDur = 0.16 } }
            }
            tl.sfx = SFXPlanner.plan(tr, an, plan, tl)
            if p.sfx != "off", let cs = tl.cards {
                for c in cs {
                    let kind = c.kind == "comando" ? "typing" : c.kind == "numero" && c.title.range(of: #"R\$|REAIS|MIL"#, options: .regularExpression) != nil ? "cash" : "swoosh"
                    tl.sfx.removeAll { abs($0.t - c.start) < 0.45 }
                    tl.sfx.append(SfxEvent(t: (max(0, c.start - 0.04) * 1000).rounded() / 1000, kind: kind, gainDb: ((p.sfxLevelDb + (SFXPlanner.baseGain[kind] ?? -6)) * 10).rounded() / 10, reason: "cartão animado"))
                }
                tl.sfx.sort { $0.t < $1.t }
            }
            if !p.sfxSkip.isEmpty {
                let tl0 = tl
                tl.sfx = tl.sfx.filter { e in guard let st = tl0.outToSrc(e.t) else { return true }; return p.sfxSkip.allSatisfy { abs(st - $0) > 0.35 } }
            }
            if source48k == nil {
                setProgress("\(vid): Lendo o áudio original", 0.08)
                source48k = try await AudioEngine.readSource(src)
            }
            if p.wind == "on" { tl.audio.wind = true }
            else if p.wind == "auto", let s48 = source48k {
                if windDetected == nil { windDetected = await Task.detached { AudioEngine.detectWind(s48) }.value }
                tl.audio.wind = windDetected ?? false
                if tl.audio.wind { notes.append("Vento detectado no áudio: redução de vento ligada.") }
            }
            let music = musicSamples
            setProgress("\(vid): Tratando a voz, trilha, efeitos e volume (-14 LUFS)", 0.1)
            let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("irix_\(vid)_\(UUID().uuidString.prefix(6)).caf")
            let srcAudio = source48k!
            let tlAudio = tl
            _ = try await Task.detached { try AudioEngine.render(tlAudio, source: srcAudio, music: music, to: audioURL) }.value
            setProgress("\(vid): Montando o vídeo (cortes, rosto, zoom, B-roll, cor, legendas)", 0.2)
            let out = (projectDir ?? FileManager.default.temporaryDirectory).appendingPathComponent("IRIX_\(vid)_\(Int(Date().timeIntervalSince1970)).mp4")
            let finalTl = try await VideoRenderer.export(tl, source: src, audio: audioURL, to: out) { pr in
                Task { @MainActor in self.setProgress("\(vid): Montando o vídeo (cortes, rosto, zoom, B-roll, cor, legendas)", 0.2 + 0.7 * pr) }
            }
            try? FileManager.default.removeItem(at: audioURL)
            setProgress("\(vid): Revisor verificando a edição", 0.92)
            let stats = AudioEngine.lastStats
            let review = await QA.review(tr, an, plan, finalTl, videoURL: out, vision: vision, retranscribe: settings.qaAuto, audioStats: stats)
            if let c = review.first(where: { $0.name == "mensagem_preservada" }), !c.passed {
                chat.append(ChatMessage(fromUser: false, text: "Revisor (\(vid)): comparei o vídeo pronto com o que você gravou e pode estar faltando fala. \(c.measured). Se ouvir algo cortado, me diga a frase que eu mantenho."))
            }
            let styleName = Styles.all[p.style]?.name ?? p.style
            var v = VersionInfo(id: vid, label: label.isEmpty ? "\(p.style) — \(styleName)" : label, url: out, summary: plan.summary, decisions: plan.decisions,
                                timeline: finalTl, plan: plan, params: p, duration: finalTl.duration, notes: notes, autoFixes: carryFixes + preFixes.map { "(antes do render) \($0)" }, qa: review)
            if let i = versions.firstIndex(where: { $0.id == vid }) {
                var old = versions[i]
                let hist = old.history
                old.history = []
                v.history = hist + [old]
                v.revision = old.revision + 1
                v.label = old.label
                versions[i] = v
            } else {
                versions.append(v)
            }
            params = p
            // correções que dependem do vídeo pronto: refaz uma vez, na mesma versão
            var p2 = p
            var done: [String] = []
            for c in review where !c.passed {
                switch c.fix {
                case .gamma(let f): p2.qaGamma = (p2.qaGamma * f * 1000).rounded() / 1000; done.append(String(format: "Gama ajustada (×%.2f) para a exposição", f))
                case .shiftCaptions(let sh): p2.captionShift = ((p2.captionShift + sh) * 1000).rounded() / 1000; done.append(String(format: "Legendas deslocadas %+.0f ms", sh * 1000))
                case .musicDb(let d): p2.musicLevelDb = ((p2.musicLevelDb + d) * 10).rounded() / 10; done.append(String(format: "Trilha reduzida para %.1f dB", p2.musicLevelDb))
                case nil: break
                }
            }
            if !done.isEmpty && depth == 0 && settings.qaAuto {
                chat.append(ChatMessage(fromUser: false, text: "Revisor: " + done.joined(separator: "; ") + ". Refazendo \(vid)…"))
                busy = false
                await createVersion(label: label, with: p2, inPlace: vid, chatLabel: chatLabel, depth: 1, carryFixes: done.map { "(revisão automática) \($0)" })
                return
            }
            select(vid)
            IrixLog.add("edição pronta: \(vid), \(String(format: "%.1f s", v.duration)), revisor \(v.qa.filter(\.passed).count)/\(v.qa.count)")
            clearRender()
            Presets.remember(p)
            saveProject()
            refreshProjects()
            BackgroundWork.shared.end(success: true)
            BackgroundWork.notify("Vídeo pronto", String(format: "%@ ficou com %.0f s. Toque para ver.", vid, v.duration))
            if !chatLabel.isEmpty {
                chat.append(ChatMessage(fromUser: false, text: "\(vid) pronta" + (v.revision > 0 ? " (ajuste \(v.revision))" : "") + String(format: ": %.1f s.", v.duration)))
            }
        } catch {
            errorMessage = error.localizedDescription
            let inBackground = UIApplication.shared.applicationState != .active
            if var r = loadRender() {
                r.reason = inBackground ? "o iPhone pausou o Editto quando você saiu do app" : error.localizedDescription
                markRender(r); interrupted = r
                resumeOnActive = inBackground
            }
            BackgroundWork.shared.end(success: false)
            BackgroundWork.notify("Não deu certo", "A edição parou: \(error.localizedDescription)")
        }
    }

    // MARK: edição interrompida
    private func renderMarker(_ pid: String) -> URL { ProjectStore.dir(pid).appendingPathComponent("render_pendente.json") }
    private func markRender(_ r: PendingRender) {
        guard !r.projectId.isEmpty, let d = try? JSONEncoder().encode(r) else { return }
        try? d.write(to: renderMarker(r.projectId), options: .atomic)
    }
    private func loadRender() -> PendingRender? {
        guard let pid = projectId, let d = try? Data(contentsOf: renderMarker(pid)) else { return nil }
        return try? JSONDecoder().decode(PendingRender.self, from: d)
    }
    func clearRender() {
        if let pid = projectId { try? FileManager.default.removeItem(at: renderMarker(pid)) }
        interrupted = nil; resumeOnActive = false
    }
    /// ao abrir um projeto: houve edição que não terminou?
    func checkInterrupted() {
        guard var r = loadRender() else { interrupted = nil; return }
        if r.reason.isEmpty { r.reason = "o Editto foi fechado no meio da edição" }
        interrupted = r
    }
    /// projeto com edição interrompida (para avisar na tela inicial)
    static func projectWithPendingRender() -> String? {
        let root = ProjectStore.root
        for id in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where FileManager.default.fileExists(atPath: root.appendingPathComponent(id).appendingPathComponent("render_pendente.json").path) {
            return id
        }
        return nil
    }
    func resumeInterrupted() async {
        guard let r = interrupted, !busy, let p = EditParams.lenient(r.params) else { return }
        interrupted = nil; resumeOnActive = false
        let inPlace = r.inPlace.flatMap { id in versions.contains { $0.id == id } ? id : nil }
        chat.append(ChatMessage(fromUser: false, text: "Retomando a edição que tinha parado (\(r.reason))."))
        await createVersion(label: r.label, with: p, inPlace: inPlace, chatLabel: r.chatLabel)
    }

    // MARK: projetos ("Meus vídeos")
    func refreshProjects() { projects = ProjectStore.list() }

    func saveProject() {
        guard let id = projectId, let tr, let an, let src = sourceURL else { return }
        let enc = JSONEncoder()
        let saved = versions.map { v in
            SavedVersion(id: v.id, label: v.label, file: v.url.lastPathComponent, summary: v.summary, decisions: v.decisions, timeline: v.timeline,
                         params: (try? enc.encode(v.params)) ?? Data(), duration: v.duration, notes: v.notes, autoFixes: v.autoFixes, qa: v.qa)
        }
        let title = tr.words.prefix(7).map(\.text).joined(separator: " ")
        let old = ProjectStore.load(id)
        let proj = SavedProject(id: id, created: old?.created ?? Date(), updated: Date(), title: title.isEmpty ? "Vídeo" : title, sourceFile: src.lastPathComponent,
                                sourceDuration: tr.duration, transcript: tr, analysis: an, vision: vision, burnedText: burnedText, analysisNote: analysisNote,
                                params: (try? enc.encode(params)) ?? Data(), versions: saved, currentId: currentId)
        ProjectStore.save(proj)
    }

    func openProject(_ id: String) async {
        guard let pr = ProjectStore.load(id) else { errorMessage = "Não consegui abrir esse projeto."; refreshProjects(); return }
        reset()
        let dir = ProjectStore.dir(id)
        let src = dir.appendingPathComponent(pr.sourceFile)
        guard FileManager.default.fileExists(atPath: src.path) else { errorMessage = "O vídeo original desse projeto não está mais no iPhone."; return }
        projectId = id
        sourceURL = src
        tr = pr.transcript; an = pr.analysis; vision = pr.vision; hooks = pr.analysis.hooks
        burnedText = pr.burnedText; analysisNote = pr.analysisNote
        if let p = EditParams.lenient(pr.params) { params = p }
        var list: [VersionInfo] = []
        for sv in pr.versions {
            let url = dir.appendingPathComponent(sv.file)
            guard FileManager.default.fileExists(atPath: url.path), let p = EditParams.lenient(sv.params) else { continue }
            let plan = Director.buildPlan(pr.transcript, pr.analysis, p, vision: pr.vision)
            list.append(VersionInfo(id: sv.id, label: sv.label, url: url, summary: sv.summary, decisions: sv.decisions, timeline: sv.timeline, plan: plan,
                                    params: p, duration: sv.duration, notes: sv.notes, autoFixes: sv.autoFixes, qa: sv.qa))
        }
        versions = list
        // limpa vídeos antigos que nenhuma versão usa
        let keep = Set(list.map { $0.url.lastPathComponent } + [pr.sourceFile, "projeto.json", "capa.jpg"])
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(f) && f.hasPrefix("IRIX_") {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
        prepared = true
        if let c = pr.currentId, list.contains(where: { $0.id == c }) { select(c) } else if let l = list.last { select(l.id) }
        if let audio = try? await AudioAnalysis.load(from: src) { samples16k = audio.samples }
        checkInterrupted()
    }

    func deleteProject(_ id: String) {
        if id == projectId { reset(); sourceURL = nil }
        ProjectStore.delete(id)
        refreshProjects()
    }

    func closeProject() {
        saveProject()
        reset(); sourceURL = nil
        refreshProjects()
    }

    // MARK: predefinições
    func savePreset(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        Presets.save(n, params); presets = Presets.all()
    }
    func applyPreset(_ name: String) {
        guard let p = Presets.params(name) else { return }
        var q = p
        // mantém o que é deste vídeo
        let cur = params
        q.hookSid = cur.hookSid; q.hookRange = cur.hookRange; q.hookRangeText = cur.hookRangeText; q.captionEdits = cur.captionEdits; q.textFixes = cur.textFixes
        q.dropRanges = cur.dropRanges; q.cutGaps = cur.cutGaps; q.forceDrop = cur.forceDrop; q.forceKeep = cur.forceKeep; q.manualBroll = cur.manualBroll
        q.brollSkip = cur.brollSkip; q.extraMedia = cur.extraMedia; q.sfxSkip = cur.sfxSkip; q.sfxManual = cur.sfxManual; q.preservePhrases = cur.preservePhrases
        params = q
    }
    func deletePreset(_ name: String) { Presets.delete(name); presets = Presets.all(); activeProfile = Presets.activeProfile }
    /// escolhe o perfil dos próximos vídeos ("" = últimas escolhas)
    func setProfile(_ name: String) {
        activeProfile = name; Presets.activeProfile = name
        if sourceURL == nil, let p = Presets.startParams() { params = p }
    }

    func variants(base: EditParams) async {
        for s in ["A", "B", "C"] {
            var p = base
            p.style = s
            await createVersion(with: p)
        }
    }

    func select(_ id: String) {
        guard let v = versions.first(where: { $0.id == id }) else { return }
        player?.pause()
        currentId = id
        liveTask?.cancel(); liveTl = nil; liveUpdating = false; liveUndo = []; liveRedo = []
        saveProject()
        savedToPhotos = false
        let item = AVPlayerItem(url: v.url)
        item.audioTimePitchAlgorithm = .spectral
        AudioRoute.playback()
        player = AVPlayer(playerItem: item)
        // vídeo acelerado: o arquivo de trabalho fica em 1× (para editar no tempo certo) e toca na velocidade escolhida
        player?.defaultRate = Float(max(1, v.params.speed))
        player?.play()
    }

    /// arquivo para salvar/postar: na velocidade escolhida (gera a versão acelerada na primeira vez)
    func deliverableURL() async -> URL? {
        guard let v = current else { return nil }
        let sp = v.params.speed
        guard sp > 1.01 else { return v.url }
        let fast = v.url.deletingPathExtension().appendingPathExtension("vel\(Int((sp * 100).rounded())).mp4")
        if FileManager.default.fileExists(atPath: fast.path) { return fast }
        busy = true; defer { busy = false }
        setProgress(String(format: "Acelerando para %.1f×", sp), 0.1)
        do {
            try await VideoRenderer.changeSpeed(v.url, to: fast, speed: sp) { pr in Task { @MainActor in self.setProgress(String(format: "Acelerando para %.1f×", sp), 0.1 + 0.85 * pr) } }
            return fast
        } catch {
            errorMessage = "Não consegui acelerar: \(error.localizedDescription)"
            return v.url
        }
    }

    func undo() {
        guard let i = versions.firstIndex(where: { $0.id == currentId }), var prev = versions[i].history.last else { return }
        var hist = versions[i].history
        hist.removeLast()
        prev.history = hist
        versions[i] = prev
        params = prev.params
        select(prev.id)
        chat.append(ChatMessage(fromUser: false, text: "Desfeito: \(prev.id) voltou ao ajuste \(prev.revision)."))
    }

    func useHook(_ sid: Int) { params.hookSid = sid; params.hookRange = nil; params.hookRangeText = "" }

    struct HookMatch: Identifiable { var id: Int { first }; var first: Int; var last: Int; var sid: Int; var text: String; var start: Double; var score: Double }

    /// acha na fala o trecho mais parecido com o que você digitou (aceita erro de digitação e palavras faltando)
    func findHook(_ query: String) -> [HookMatch] {
        guard let tr, let an else { return [] }
        let qt = QA.toks([query]).filter { !$0.isEmpty }
        guard !qt.isEmpty else { return [] }
        let wt = tr.words.map { QA.toks([$0.text]).joined(separator: " ") }
        let sidOf = TimelineBuilder.wordSentenceMap(an)
        var res: [HookMatch] = []
        let n = qt.count
        for i in wt.indices {
            for len in Swift.max(1, n - 2)...(n + 2) where i + len <= wt.count {
                let win = Array(wt[i..<(i + len)])
                let m = SeqTokens.blocks(win, qt).reduce(0) { $0 + $1.size }
                // nota: quanto da frase digitada aparece, menos as palavras sobrando
                let sc = Double(m) / Double(n) - 0.08 * Double(Swift.max(0, len - m))
                guard sc >= 0.5, win.first.map({ qt.contains($0) }) == true, win.last.map({ qt.contains($0) }) == true else { continue }
                res.append(HookMatch(first: i, last: i + len - 1, sid: sidOf[i] ?? -1, text: tr.words[i..<(i + len)].map(\.text).joined(separator: " "), start: tr.words[i].start, score: sc))
            }
        }
        var out: [HookMatch] = []
        for m in res.sorted(by: { $0.score > $1.score }) where !out.contains(where: { $0.first <= m.last && m.first <= $0.last }) {
            out.append(m); if out.count >= 3 { break }
        }
        return out
    }

    func useHookRange(_ m: HookMatch) {
        params.hookSid = m.sid >= 0 ? m.sid : nil
        params.hookRange = [m.first, m.last]
        params.hookRangeText = m.text
        if params.hookMode == "off" { params.hookMode = "teaser" }
    }

    // MARK: prévias sem renderizar
    private var previewPlayer: AVAudioPlayer?

    /// tempo do original no cursor do player (ou o começo)
    var cursorSrc: Double {
        guard let v = current, let t = player?.currentTime().seconds else { return 0 }
        return v.timeline.outToSrc(t) ?? 0
    }

    func previewEQ() async {
        guard let src = sourceURL else { return }
        if source48k == nil { source48k = try? await AudioEngine.readSource(src) }
        guard let s = source48k else { return }
        player?.pause()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ouvir.caf")
        let p = params, t0 = cursorSrc
        do {
            if p.wind == "auto" && windDetected == nil { windDetected = await Task.detached { AudioEngine.detectWind(s) }.value }
            let w = p.wind == "on" || (p.wind == "auto" && windDetected == true)
            try await Task.detached { try AudioEngine.preview(s, from: t0, eq: p.eqBands, denoise: p.denoise, gain: p.voiceGainDb, wind: w, to: url) }.value
            AudioRoute.playback()
            previewPlayer = try AVAudioPlayer(contentsOf: url)
            previewPlayer?.play()
        } catch { errorMessage = "Não consegui tocar a prévia: \(error.localizedDescription)" }
    }

    /// quadro do original com a cor escolhida, sem renderizar
    func previewColor() async -> UIImage? {
        guard let src = sourceURL, let an else { return nil }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: src))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 540, height: 960)
        guard let (cg, _) = try? await gen.image(at: CMTime(seconds: cursorSrc, preferredTimescale: 600)) else { return nil }
        let g = TimelineBuilder.computeGrade(an, params, Styles.resolve(params))
        let img = CIImage(cgImage: cg)
        let out = FrameRenderer.applyGrade(img, g, W: img.extent.width, H: img.extent.height)
        guard let res = CIContext().createCGImage(out, from: img.extent) else { return nil }
        return UIImage(cgImage: res)
    }

    // MARK: chat com fila de alterações
    var context: ChatContext { ChatContext(sentences: an?.sentences ?? [], timeline: current?.timeline, words: tr?.words ?? []) }

    func send(_ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        chat.append(ChatMessage(fromUser: true, text: t))
        let base = pendingParams ?? current?.params ?? params
        let ctx = context
        var res = Chat.interpret(t, base: base, context: ctx)
        var llmParams: EditParams? = nil
        if !res.understood, let llm = settings.llm {
            do { res = try await Chat.interpretLLM(t, base: base, llm: llm); llmParams = res.params }
            catch { res.reply = "Não entendi esse pedido sozinho, e a IA externa não respondeu: \(error.localizedDescription)" }
        }
        chat.append(ChatMessage(fromUser: false, text: res.reply))
        guard res.understood else { return }
        if res.variants {
            changes = []
            await variants(base: res.params)
            return
        }
        // a alteração é refeita sobre os parâmetros do momento em que for aplicada (não desfaz edições feitas na tela)
        if let lp = llmParams { changes.append(PendingChange(label: res.changes.joined(separator: ", "), screen: false) { $0 = lp }) }
        else { changes.append(PendingChange(label: res.changes.joined(separator: ", "), screen: false) { $0 = Chat.interpret(t, base: $0, context: ctx).params }) }
        if res.branch { pendingBranch = true }
    }

    /// ajuste vindo do painel: entra na fila e espera o botão SOLICITAR ALTERAÇÕES
    func queue(_ label: String, _ change: @escaping (inout EditParams) -> Void) {
        changes.append(PendingChange(label: label, screen: false, apply: change))
    }

    /// edição feita na tela (timeline, legenda na tela, posicionar): aplicada sozinha ~2,5 s depois da última mexida
    func screenEdit(_ label: String, _ change: @escaping (inout EditParams) -> Void) {
        liveUndo.append(LiveStep(tl: liveTl, changes: changes)); liveRedo = []
        if liveUndo.count > 60 { liveUndo.removeFirst() }
        changes.append(PendingChange(label: label, screen: true, apply: change))
        scheduleAutoApply()
    }

    var holdAutoApply = false { didSet { if !holdAutoApply { scheduleAutoApply() } } }

    func scheduleAutoApply() {
        autoTask?.cancel()
        guard changes.contains(where: { $0.screen }) else { return }
        guard liveTl == nil else { return }                 // ao vivo: só renderiza quando você tocar em Salvar vídeo
        autoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, !Task.isCancelled, !self.holdAutoApply, !self.busy else { return }
            await self.applyScreenEdits()
        }
    }

    func applyScreenEdits() async {
        let screen = changes.filter { $0.screen }
        guard !screen.isEmpty, let cur = current else { return }
        var p = cur.params
        for c in screen { c.apply(&p) }
        changes.removeAll { $0.screen }
        await createVersion(with: p, inPlace: cur.id, chatLabel: screen.map(\.label).joined(separator: "; "))
    }

    func applyPending() async {
        guard let p = pendingParams else { return }
        autoTask?.cancel()
        let label = changes.map(\.label).joined(separator: "; ")
        let inPlace = pendingBranch ? nil : currentId
        let branch = pendingBranch
        changes = []; pendingBranch = false
        await createVersion(label: branch ? "Nova versão: \(label.prefix(50))" : "", with: p, inPlace: inPlace, chatLabel: label)
    }

    func discardPending() { changes = []; pendingBranch = false; autoTask?.cancel() }

    // MARK: edição ao vivo na pré-visualização
    /// aplica a mexida direto no player (sem renderizar); o vídeo final sai quando você tocar em Salvar vídeo
    func live(_ change: (inout Timeline) -> Void) {
        guard var t = editTl else { return }
        change(&t)
        liveTl = t
        autoTask?.cancel()
        refreshLive()
    }

    private func refreshLive() {
        liveTask?.cancel()
        guard let t = liveTl, let src = sourceURL else { return }
        let at = player?.currentTime() ?? .zero
        let s48 = source48k
        let musicPath = current?.params.musicPath
        liveUpdating = true
        liveTask = Task { @MainActor [weak self] in
            // som tratado (voz, trilha e efeitos) como no vídeo final; se não der, usa o som original
            var audioURL: URL? = nil
            if let s48 {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("irix_live_\(UUID().uuidString.prefix(6)).caf")
                let ok: Bool = await Task.detached {
                    var music: [[Float]]? = nil
                    if let mp = musicPath, FileManager.default.fileExists(atPath: mp) { music = try? await AudioEngine.readSource(URL(fileURLWithPath: mp)) }
                    return (try? AudioEngine.render(t, source: s48, music: music, to: url)) != nil
                }.value
                if ok { audioURL = url }
            }
            guard let self, !Task.isCancelled else { return }
            do {
                let item = try await VideoRenderer.previewItem(t, source: src, audio: audioURL)
                item.audioTimePitchAlgorithm = .spectral
                guard !Task.isCancelled else { return }
                AudioRoute.playback()
                if let p = self.player { p.replaceCurrentItem(with: item) } else { self.player = AVPlayer(playerItem: item) }
                await self.player?.seek(to: CMTimeMinimum(at, CMTime(seconds: max(0, t.duration - 0.1), preferredTimescale: 600)), toleranceBefore: .zero, toleranceAfter: .zero)
            } catch {
                self.errorMessage = "Prévia ao vivo: \(error.localizedDescription)"
            }
            self.liveUpdating = false
        }
    }

    /// gera o vídeo final com as mexidas feitas ao vivo
    func saveLive() async {
        liveTask?.cancel()
        await applyScreenEdits()
    }

    /// desfaz a última mexida (volta a prévia e a lista de mudanças ao passo anterior)
    func undoLive() {
        guard let st = liveUndo.popLast() else { return }
        liveRedo.append(LiveStep(tl: liveTl, changes: changes))
        restoreLive(st)
    }
    func redoLive() {
        guard let st = liveRedo.popLast() else { return }
        liveUndo.append(LiveStep(tl: liveTl, changes: changes))
        restoreLive(st)
    }
    private func restoreLive(_ st: LiveStep) {
        changes = st.changes
        autoTask?.cancel()
        if let t = st.tl { liveTl = t; refreshLive() }
        else {
            // voltou ao vídeo salvo
            liveTask?.cancel(); liveTl = nil; liveUpdating = false
            if let v = current {
                let at = player?.currentTime() ?? .zero
                player?.replaceCurrentItem(with: AVPlayerItem(url: v.url))
                player?.seek(to: at)
            }
        }
    }

    /// desfaz as mexidas ao vivo e volta para o vídeo salvo
    func discardLive() {
        liveUndo = []; liveRedo = []
        changes.removeAll { $0.screen }
        autoTask?.cancel()
        if let id = currentId { select(id) }
    }

    /// trecho [a, b] do vídeo editado → faixas do vídeo original a tirar (palavras inteiras) e vãos sem fala a cortar
    nonisolated static func manualCut(_ tl: Timeline, _ words: [Word], _ a: Double, _ b: Double) -> (drops: [[Double]], gaps: [[Double]]) {
        var rngs: [[Double]] = []
        for (c, o) in zip(tl.clips, tl.clipOutStarts()) {
            let oa = max(a, o), ob = min(b, o + c.duration)
            if ob - oa > 0.03 { rngs.append([c.srcIn + (oa - o), c.srcIn + (ob - o)]) }
        }
        var gaps: [[Double]] = []
        for r in rngs {
            let ga = ([r[0]] + words.filter { ($0.start + $0.end) / 2 < r[0] && $0.end > r[0] }.map { $0.end + 0.02 }).max()!
            let gb = ([r[1]] + words.filter { ($0.start + $0.end) / 2 > r[1] && $0.start < r[1] }.map { $0.start - 0.02 }).min()!
            if gb - ga > 0.05 { gaps.append([ga, gb]) }
        }
        let snapped: [[Double]] = rngs.compactMap { r in
            let inside = words.filter { r[0] <= ($0.start + $0.end) / 2 && ($0.start + $0.end) / 2 <= r[1] }
            guard let f = inside.first, let l = inside.last else { return nil }
            return [f.start - 0.01, l.end + 0.01]
        }
        return (snapped, gaps)
    }

    // MARK: edições na tela (porte de main_window: drop_out_range, move_broll_item, delete_caption, remove_sfx)
    func dropOutRange(_ a: Double, _ b: Double, _ desc: String) {
        guard let tl = editTl, let words = tr?.words else { return }
        let teaser = zip(tl.clips, tl.clipOutStarts()).contains { $0.0.label == "teaser" && $0.1 < b - 0.05 && a < $0.1 + $0.0.duration - 0.05 }
        if teaser { screenEdit("remover o gancho de abertura") { $0.hookMode = "off" }; return }
        let (snapped, gaps) = Studio.manualCut(tl, words, a, b)
        guard !snapped.isEmpty || !gaps.isEmpty else { return }
        screenEdit(desc) { p in
            for x in snapped where !p.dropRanges.contains(x) { p.dropRanges.append(x) }
            for x in gaps where !p.cutGaps.contains(x) { p.cutGaps.append(x) }
        }
        live { $0.removeOut(a, b) }
    }

    /// volta palavras que estavam fora do vídeo (cortadas por você ou tiradas como repetição)
    func restoreWords(_ r: ClosedRange<Int>) {
        guard let words = tr?.words, let an, r.upperBound < words.count else { return }
        let s0 = words[r.lowerBound].start, s1 = words[r.upperBound].end
        let sids = an.sentences.filter { snt in snt.wordIdx.contains { r.contains($0) } }.map(\.id)
        let txt = r.map { words[$0].text }.joined(separator: " ")
        screenEdit("voltar \"\(txt.prefix(40))\"") { p in
            p.dropRanges.removeAll { $0.count == 2 && $0[0] < s1 && s0 < $0[1] }
            p.cutGaps.removeAll { $0.count == 2 && $0[0] < s1 && s0 < $0[1] }
            p.forceDrop.removeAll { sids.contains($0) }
            for id in sids where !p.forceKeep.contains(id) { p.forceKeep.append(id) }
        }
    }

    /// traduz as legendas (com a IA grátis) e aplica direto na prévia; fica salvo como correção de legenda
    func translateCaptions(to lang: String) async -> String {
        guard let llm = settings.llm else { return "Para traduzir, ligue a IA em Ajustes (Gemini, Groq ou a IA do iPhone)." }
        guard let tl = editTl else { return "" }
        let evs = tl.captions.filter { $0.wi >= 0 && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !evs.isEmpty else { return "Este vídeo não tem legendas." }
        let name = lang == "en" ? "inglês" : "espanhol"
        var result: [Int: String] = [:]
        for chunk in stride(from: 0, to: evs.count, by: 50).map({ Array(evs[$0..<min($0 + 50, evs.count)]) }) {
            let items = chunk.map { ["i": $0.wi, "t": $0.text] as [String: Any] }
            guard let data = try? JSONSerialization.data(withJSONObject: items), let list = String(data: data, encoding: .utf8) else { continue }
            let sys = "Você traduz legendas curtas de vídeos do Instagram do português do Brasil para o \(name). Mantenha o sentido e o tom falado, frases curtas, sem explicações. Siglas e nomes próprios ficam como estão."
            let user = "Traduza cada item mantendo o mesmo \"i\". Responda só com JSON no formato {\"items\": [{\"i\": 0, \"t\": \"...\"}]}.\nItens: \(list)"
            guard let js = try? await llm.completeJSON(system: sys, user: user), let arr = js["items"] as? [[String: Any]] else {
                return result.isEmpty ? "A IA não respondeu agora. Tente de novo em instantes." : "Traduzi só uma parte (\(result.count) de \(evs.count))."
            }
            for it in arr {
                let i = (it["i"] as? Int) ?? Int(it["i"] as? String ?? "") ?? -1
                if i >= 0, let t = it["t"] as? String, !t.trimmingCharacters(in: .whitespaces).isEmpty { result[i] = t.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        guard !result.isEmpty else { return "A IA não devolveu a tradução." }
        let tr2 = result
        screenEdit("legendas em \(name)") { p in for (k, v) in tr2 { p.captionEdits[String(k)] = v } }
        live { t in for (k, v) in tr2 { t.setCaption(wi: k, text: v) } }
        return "\(result.count) legenda(s) em \(name). Confira na prévia e toque em Salvar vídeo (dica: use \"Criar como nova versão\" para ter as duas)."
    }

    func moveBroll(_ b: BrollItem, to a: Double, end e: Double) {
        guard let tl = editTl, let st = tl.outToSrc(a + 0.01) else { return }
        let f = b.manual ? b.page : b.file
        guard !f.isEmpty else { return }
        let item = ManualBroll(file: FileManager.default.fileExists(atPath: f) ? f : b.file, query: nil, srcT: st, dur: max(0.5, e - a), kind: b.kind, srcIn: b.srcIn)
        screenEdit(String(format: "mover mídia \"%@\" para %.1fs (%.1fs)", b.query, a, e - a)) { p in
            if b.manual {
                if let s0 = b.srcT { p.manualBroll.removeAll { abs($0.srcT - s0) <= 0.05 } }
                p.extraMedia.removeAll { $0 == b.page || $0 == b.file }
            } else if let sid = b.sentenceId, !p.brollSkip.contains(sid) { p.brollSkip.append(sid) }
            p.manualBroll.removeAll { abs($0.srcT - item.srcT) <= 0.05 }
            p.manualBroll.append(item)
        }
        live { $0.moveBrollItem(file: b.file, from: b.outStart, to: a, end: e) }
    }

    func editCaption(_ ev: CaptionEvent, text: String) {
        guard ev.wi >= 0 else { return }
        let new = text.trimmingCharacters(in: .whitespaces)
        screenEdit(new.isEmpty ? "remover legenda \"\(ev.text)\"" : "legenda \"\(ev.text)\" → \"\(new)\"") { $0.captionEdits[String(ev.wi)] = new }
        if !new.isEmpty { Vocabulary.learn(old: ev.text, new: new) }
        live { $0.setCaption(wi: ev.wi, text: new) }
    }

    /// efeito escolhido por você no ponto do cursor
    func addSfx(_ kind: String, atOut t: Double) {
        guard let st = editTl?.outToSrc(t) else { return }
        let s = (st * 1000).rounded() / 1000
        screenEdit(String(format: "efeito \"%@\" em %.1fs", SFXPlanner.kinds[kind] ?? kind, t)) { p in
            p.sfxManual.append(ManualSfx(srcT: s, kind: kind))
            p.sfxSkip.removeAll { abs($0 - s) < 0.35 }
        }
        let lvl = current?.params.sfxLevelDb ?? -16
        live { $0.sfx.append(SfxEvent(t: (t * 1000).rounded() / 1000, kind: kind, gainDb: lvl, reason: "colocado por você")); $0.sfx.sort { $0.t < $1.t } }
    }

    private var sfxPlayer: AVAudioPlayer?
    /// toca o efeito para você ouvir antes
    func previewSfx(_ kind: String) {
        let snd = AudioEngine.synth(kind)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sfx_\(kind).caf")
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioEngine.sr, channels: 2, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(snd[0].count)) else { return }
        buf.frameLength = AVAudioFrameCount(snd[0].count)
        for c in 0..<2 { snd[c].withUnsafeBufferPointer { buf.floatChannelData![c].update(from: $0.baseAddress!, count: snd[c].count) } }
        try? FileManager.default.removeItem(at: url)
        guard let f = try? AVAudioFile(forWriting: url, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false), (try? f.write(from: buf)) != nil else { return }
        AudioRoute.playback()
        sfxPlayer = try? AVAudioPlayer(contentsOf: url)
        sfxPlayer?.play()
    }

    func removeSfx(_ e: SfxEvent) {
        guard let st = editTl?.outToSrc(e.t) else { return }
        screenEdit(String(format: "remover efeito \"%@\" em %.1fs", e.kind, e.t)) { p in
            if e.reason == "colocado por você" { p.sfxManual.removeAll { abs($0.srcT - st) < 0.35 && $0.kind == e.kind } }
            else if !p.sfxSkip.contains(st) { p.sfxSkip.append(st) }
        }
        live { $0.sfx.removeAll { x in abs(x.t - e.t) < 0.01 && x.kind == e.kind } }
    }

    // MARK: mídias, logo, trilha
    func addExtraMedia(_ items: [PhotosPickerItem]) async {
        var paths: [String] = []
        for it in items { if let m = try? await it.loadTransferable(type: PickedMedia.self) { paths.append(m.url.path) } }
        guard !paths.isEmpty else { return }
        params.extraMedia += paths
    }

    func setBackgroundImage(_ item: PhotosPickerItem?) async {
        guard let item, let m = try? await item.loadTransferable(type: PickedMedia.self) else { return }
        params.bgImage = m.url.path; params.bgMode = "image"
    }

    /// vídeo ou foto que você vai comentar (reagir)
    func setReactMedia(_ item: PhotosPickerItem?) async {
        guard let item, let m = try? await item.loadTransferable(type: PickedMedia.self) else { return }
        let ext = m.url.pathExtension.lowercased()
        params.reactKind = ["mov", "mp4", "m4v", "avi", "hevc"].contains(ext) ? "video" : "image"
        params.reactPath = m.url.path
    }

    /// vários Reels de um vídeo longo: cada trecho bom vira uma versão, com nota
    func makeClips(count: Int) async {
        guard let tr, let an else { return }
        let picks = ClipFinder.find(tr, an, count: count)
        guard !picks.isEmpty else {
            chat.append(ChatMessage(fromUser: false, text: "Não achei trechos de 20 a 60 s com começo e fim bons neste vídeo. Ele precisa ter pelo menos uns 2 minutos de fala."))
            return
        }
        chat.append(ChatMessage(fromUser: false, text: "Achei \(picks.count) trecho(s): " + picks.enumerated().map { String(format: "%d) %@ (%.0f s, nota %.1f)", $0.offset + 1, $0.element.title, $0.element.end - $0.element.start, $0.element.score) }.joined(separator: "; ") + ". Editando um por um."))
        let base = current?.params ?? params
        let all = an.sentences.map(\.id)
        for (k, c) in picks.enumerated() {
            var p = base
            p.dropRanges = []; p.cutGaps = []; p.forceKeep = []; p.targetDuration = nil; p.hookRange = nil; p.hookRangeText = ""
            p.forceDrop = all.filter { !c.sids.contains($0) }
            p.hookSid = c.sids.first
            p.manualBroll = []; p.brollSkip = []; p.sfxSkip = []; p.sfxManual = []; p.cardsManual = nil
            await createVersion(label: String(format: "Corte %d · nota %.1f", k + 1, c.score), with: p, chatLabel: "corte \(k + 1)")
        }
    }

    /// narração com a voz do iPhone: vira um projeto novo, com imagens em todas as frases
    func narrate(_ text: String, voice: String?, rate: Float, images: [String] = [], logo: String? = nil, fit: Bool = true) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        loadingSource = true; errorMessage = nil
        do {
            let audio = try await Narration.speak(t, voice: voice, rate: rate)
            if !images.isEmpty {
                loadingSource = false
                await narratedVideo(audio: audio, images: images, logo: logo, fit: fit, label: "Narração")
                try? FileManager.default.removeItem(at: audio)
                return
            }
            let video = try await Narration.makeVideo(audio: audio)
            try? FileManager.default.removeItem(at: audio)
            loadingSource = false
            await loadFile(video)
            guard prepared else { return }
            var p = params
            p.broll = "on"; p.brollAmount = 1; p.bgMode = ""
            if p.brollRhythm != "palavra" { p.brollRhythm = "frase" }
            if let logo { p.logoPath = logo }
            await createVersion(label: "Narração", with: p)
        } catch {
            loadingSource = false
            errorMessage = "Narração: \(error.localizedDescription)"
        }
    }

    /// seu áudio (ou a voz do iPhone) + suas imagens, cada uma no tempo certo da fala, com a logo; depois segue a edição normal (legendas, áudio, trilha)
    func narratedVideo(audio: URL, images: [String], logo: String?, fit: Bool, label: String = "Áudio + imagens") async {
        loadingSource = true; errorMessage = nil; busy = true
        setProgress("Montando as imagens no tempo do áudio…", 0.02)
        do {
            let video = try await Slideshow.make(audio: audio, images: images, fit: fit) { [weak self] p in
                Task { @MainActor in self?.setProgress("Montando as imagens no tempo do áudio…", 0.02 + 0.2 * p) }
            }
            loadingSource = false; busy = false
            await loadFile(video)
            guard prepared else { return }
            var p = params
            p.broll = "off"; p.bgMode = ""; p.faceTracking = false
            if let logo { p.logoPath = logo }
            await createVersion(label: label, with: p)
        } catch {
            loadingSource = false; busy = false
            errorMessage = "\(label): \(error.localizedDescription)"
        }
    }

    func setLogo(_ item: PhotosPickerItem?) async {
        guard let item, let m = try? await item.loadTransferable(type: PickedMedia.self) else { return }
        params.logoPath = m.url.path
    }

    func setMusic(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let dst = IrixSettings.mediaDir.appendingPathComponent("trilha_\(UUID().uuidString.prefix(6))_\(url.lastPathComponent)")
        do {
            try FileManager.default.copyItem(at: url, to: dst)
            params.musicPath = dst.path; params.music = true
        } catch { errorMessage = "Não consegui abrir a trilha: \(error.localizedDescription)" }
    }

    /// insere uma mídia sua (ou uma busca no banco) no ponto pausado do vídeo editado
    func insertBroll(_ item: PhotosPickerItem?, query: String? = nil, dur: Double) async {
        guard let v = current, let player else { return }
        let outT = player.currentTime().seconds
        guard let srcT = v.timeline.outToSrc(outT) else { errorMessage = "Pause o vídeo num ponto com fala para inserir."; return }
        if let q = query, !q.trimmingCharacters(in: .whitespaces).isEmpty {
            queue("B-roll \"\(q)\" em \(String(format: "%.1f", outT))s") { $0.manualBroll.append(ManualBroll(query: q, srcT: srcT, dur: dur)) }
        } else if let item, let m = try? await item.loadTransferable(type: PickedMedia.self) {
            queue("sua mídia em \(String(format: "%.1f", outT))s") { $0.manualBroll.append(ManualBroll(file: m.url.path, srcT: srcT, dur: dur, kind: Broll.mediaKind(m.url.path))) }
        }
    }

    /// insere no ponto pausado uma imagem/vídeo escolhido na busca de B-roll e aplica
    func insertBrollCandidate(_ c: BrollCandidate, from src: BrollSource, dur: Double = 3) async -> Bool {
        guard let v = current, let player else { return false }
        let outT = player.currentTime().seconds
        guard let srcT = v.timeline.outToSrc(outT) else { errorMessage = "Pause o vídeo num ponto com fala para inserir."; return false }
        do {
            var path = c.path ?? ""
            if path.isEmpty { path = try await src.fetch(c) }
            if c.kind == "image" { path = Broll.prepareImage(path) }
            let item = ManualBroll(file: path, query: nil, srcT: (srcT * 1000).rounded() / 1000, dur: dur, kind: c.kind, srcIn: 0)
            // entra na prévia na hora; a versão nova só é gerada quando você tocar em Salvar vídeo
            screenEdit("B-roll em \(String(format: "%.1f", outT))s") { p in p.manualBroll.removeAll { abs($0.srcT - item.srcT) <= 0.05 }; p.manualBroll.append(item); if p.broll == "off" { p.broll = "on" } }
            let end = min(v.timeline.duration, outT + dur)
            live { t in
                t.broll.removeAll { $0.outStart < end && outT < $0.outEnd && $0.react == nil }
                t.broll.append(BrollItem(file: path, kind: c.kind, outStart: (outT * 1000).rounded() / 1000, outEnd: (end * 1000).rounded() / 1000, query: c.tags, provider: c.provider, credit: c.credit, page: c.page, manual: true, reason: "inserido por você", srcT: item.srcT))
                t.broll.sort { $0.outStart < $1.outStart }
            }
            return true
        } catch {
            errorMessage = "Não consegui baixar essa opção: \(error.localizedDescription)"
            return false
        }
    }

    /// frase falada no ponto pausado (para o texto dos efeitos combinar com a fala)
    func sentenceAt(_ outT: Double) -> String {
        guard let an, let tl = editTl else { return "" }
        let ss = an.sentences.sorted { $0.start < $1.start }
        var best: (String, Double)? = nil
        for s in ss {
            guard let a = tl.mapTime(s.start + 0.02) else { continue }
            let e = tl.mapTime(s.end - 0.02) ?? a + 3
            let d = outT < a ? a - outT : outT > e ? outT - e : 0
            if best == nil || d < best!.1 { best = (s.text, d) }
        }
        return best?.0 ?? ""
    }

    /// preenche o texto do efeito com o que você está falando naquele ponto (IA grátis; sem IA, palavras-chave da frase)
    func fxFromSpeech(_ kind: String) async -> MotionCard {
        let t = player?.currentTime().seconds ?? 0
        let said = sentenceAt(t)
        let words = said.split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }.filter { $0.count > 3 && !MotionCards.stop.contains($0.lowercased()) }
        var c = MotionCard(kind: kind, start: 0, end: 4, push: 0)
        if let llm = settings.llm, !said.isEmpty {
            let sys = """
            Crie o texto de um efeito visual de vídeo curto a partir da frase falada, em português do Brasil, usando só palavras e ideias da frase (não invente números ou nomes).
            Efeito "\(kind)". Regras: holofote → "titulo" com 1 a 3 palavras de impacto; documentario → "itens" com 2 a 3 frases curtíssimas (até 3 palavras, terminando com ponto) e "destaque" (uma delas); vidro → "titulo" (número ou palavra grande), "texto" (legenda curta) e "itens" com 3 "Rótulo: valor" tirados da fala; orbita → "itens" com 3 a 5 coisas concretas e visuais da frase (1 ou 2 palavras cada), que viram a busca dos B-rolls nas telas girando em volta da pessoa; checklist → "itens" com 3 a 4 etapas curtas (até 3 palavras) na ordem em que aparecem na frase e "titulo" opcional. st_atras → "titulo" com 1 a 3 palavras fortes da frase (vão gigantes atrás da pessoa) e "destaque" com uma palavra curta dele para riscar, só se fizer sentido; st_titulo → "titulo" com 1 a 2 palavras, "texto" com uma palavrinha de ligação (ex.: "das", "do", "com") e "destaque" com a palavra final; st_recorte e st_colagem → "titulo" com 1 a 2 palavras de impacto; st_sol → "texto" com 2 a 4 palavras calmas da frase; st_faixa → "titulo" com 2 a 3 palavras e "texto" com uma frase curta; st_nuvem → "itens" com 5 a 7 palavras soltas da frase e "titulo" com 2 palavras; st_contorno → "titulo" com 2 a 4 palavras, como se fossem escritas à mão; st_ondas → "itens" com 3 nomes de sons em caixa alta que combinem com a frase (ex.: WHOOSH, IMPACTO, POP, VIDRO, TORCIDA); st_dedo → "titulo" com um único emoji que combine com a frase.
            Responda {"titulo":"","destaque":"","texto":"","itens":[]}
            """
            if let out = try? await llm.completeJSON(system: sys, user: "Frase: \(said)") {
                c.title = (out["titulo"] as? String) ?? ""; c.highlight = (out["destaque"] as? String) ?? ""; c.sub = (out["texto"] as? String) ?? ""
                c.items = ((out["itens"] as? [String]) ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(5).map { $0 }
            }
        }
        let kw = Array(NSOrderedSet(array: words.sorted { $0.count > $1.count }.prefix(5).map { $0.capitalized }).array as? [String] ?? [])
        switch kind {
        case "orbita":
            if c.items.count < 3 { c.items = kw.count >= 3 ? Array(kw.prefix(5)) : kw + ["Vídeo", "Ideia", "Dica"].prefix(3 - kw.count) }
            c.media = await MotionCards.orbitMedia(c.items, settings: settings)
        case "checklist": if c.items.count < 3 { c.items = kw.count >= 3 ? Array(kw.prefix(4)) : kw + ["Passo 1", "Passo 2", "Passo 3"].prefix(3 - kw.count) }; c.end = 5
        case "documentario": if c.items.count < 2 { c.items = kw.prefix(3).map { $0.uppercased() + "." } }
        case "vidro": if c.title.isEmpty { c.title = said.range(of: #"\d+([.,]\d+)?"#, options: .regularExpression).map { String(said[$0]) } ?? (kw.first ?? "1") }; if c.items.count < 3 { c.items = kw.prefix(3).map { "\($0): ✓" } }
        case "st_titulo":
            if c.title.isEmpty { c.title = kw.first ?? "O estilo" }
            if c.sub.isEmpty { c.sub = c.highlight.isEmpty ? "" : "das" }
            c.top = c.highlight.isEmpty ? (kw.dropFirst().first ?? "") : c.highlight
            c.tag = "1"
        case "st_sol": if c.title.isEmpty { c.title = c.sub.isEmpty ? kw.prefix(3).joined(separator: " ").lowercased() : c.sub }; c.sub = ""
        case "st_nuvem": if c.items.count < 4 { c.items = kw.map { $0.uppercased() } + ["IDEIA", "RITMO", "ATENÇÃO"].prefix(max(0, 4 - kw.count)) }; if c.title.isEmpty { c.title = kw.first ?? "" }
        case "st_ondas": if c.items.isEmpty { c.items = [] }
        case "st_dolly", "st_rosto", "st_corpo", "st_explosao", "st_painel": c.title = ""
        case "st_dedo":
            if let ch = c.title.first, ch.unicodeScalars.first?.properties.isEmojiPresentation == true { c.title = String(ch) } else { c.title = ""; c.icon = "robo" }
        default: if c.title.isEmpty { c.title = kw.first ?? "Editto" }
        }
        if c.kind == "st_dolly" { c.end = 3 } else if c.kind == "st_explosao" { c.end = 3 } else if c.kind.hasPrefix("st_") { c.end = 4 }
        return c
    }

    /// coloca um cartão ou efeito no ponto pausado (aparece na prévia na hora e fica guardado nas próximas edições)
    func addCardHere(_ c0: MotionCard, whole: Bool = false) {
        guard let tl = editTl else { return }
        let t = max(0.2, player?.currentTime().seconds ?? 0)
        var c = c0
        let d = max(1.5, c0.end - c0.start)
        c.start = (t * 10).rounded() / 10; c.end = min(tl.duration, c.start + d)
        if whole { c.start = 0; c.end = tl.duration }
        // efeitos do pacote são outra camada: só substituem efeitos do pacote no mesmo trecho
        func layer(_ k: String) -> Int { PackFxRenderer.isPack(k) ? 1 : StyleFxRenderer.isStyle(k) ? 2 : 0 }
        let lay = layer(c.kind)
        var list = (tl.cards ?? []).filter { layer($0.kind) != lay || $0.end <= c.start - 0.1 || $0.start >= c.end + 0.1 }
        list.append(c); list.sort { $0.start < $1.start }
        let final = list
        screenEdit("efeito \(c.kind) em \(String(format: "%.1f", t))s") { $0.cardsManual = final; $0.cards = true }
        live { $0.cards = final; if $0.cardColor == nil { $0.cardColor = self.params.cardColor } }
    }

    /// troca um B-roll por uma das opções escolhidas na lista
    func replaceBroll(_ b: BrollItem, with c: BrollCandidate, from src: BrollSource) async -> Bool {
        guard let tl = editTl, let st = tl.outToSrc(b.outStart + 0.01) else { return false }
        do {
            var path = c.path ?? ""
            if path.isEmpty { path = try await src.fetch(c) }
            if c.kind == "image" { path = Broll.prepareImage(path) }
            let item = ManualBroll(file: path, query: nil, srcT: (st * 1000).rounded() / 1000, dur: max(0.5, b.outEnd - b.outStart), kind: c.kind, srcIn: 0)
            screenEdit(String(format: "trocar a imagem de %.1fs", b.outStart)) { p in
                if b.manual, let s0 = b.srcT { p.manualBroll.removeAll { abs($0.srcT - s0) <= 0.05 } }
                p.manualBroll.removeAll { abs($0.srcT - item.srcT) <= 0.05 }
                p.manualBroll.append(item)
            }
            live { t in
                if let k = t.broll.firstIndex(where: { $0.file == b.file && abs($0.outStart - b.outStart) < 0.05 }) {
                    t.broll[k].file = path; t.broll[k].kind = c.kind; t.broll[k].srcIn = 0
                }
            }
            return true
        } catch {
            errorMessage = "Não consegui baixar essa opção: \(error.localizedDescription)"
            return false
        }
    }

    func postText(useAI: Bool) async -> String {
        guard let tr, let an, let v = current else { return "" }
        if useAI, let llm = settings.llm, let t = try? await PostText.withLLM(tr, an, v, llm: llm) { return t }
        return PostText.heuristic(tr, an, v)
    }

    /// pedido em palavras para o B-roll (um, vários ou todos); refaz a versão atual com a mudança
    func brollCommand(_ text: String) async -> String {
        guard let cur = current, let tl = editTl else { return "Abra um vídeo editado primeiro." }
        guard let r = await BrollAI.interpret(text, tl: tl, sentences: an?.sentences ?? [], llm: settings.llm) else {
            return settings.llm == nil ? "Não entendi. Sem IA ligada, eu entendo: \"trocar todos por …\", \"sem textos\", \"mais imagens\", \"menos imagens\", \"sem B-roll\"." : "A IA não entendeu o pedido. Tente dizer quais imagens (pelo tempo ou pelo assunto) e o que fazer."
        }
        var p = cur.params
        for c in changes where c.screen { c.apply(&p) }
        changes.removeAll { $0.screen }
        r.apply(&p)
        liveTask?.cancel(); liveTl = nil
        await createVersion(with: p, inPlace: cur.id, chatLabel: r.label)
        return r.message
    }

    func removeBroll(_ b: BrollItem) {
        screenEdit(String(format: "remover B-roll \"%@\" (%.1fs)", b.query, b.outStart)) { p in
            if b.manual {
                if let st = b.srcT { p.manualBroll.removeAll { abs($0.srcT - st) <= 0.05 } }
                p.extraMedia.removeAll { $0 == b.page || $0 == b.file }
            } else if let sid = b.sentenceId, !p.brollSkip.contains(sid) { p.brollSkip.append(sid) }
        }
        live { $0.removeBrollItem(file: b.file, at: b.outStart) }
    }

    /// identificador na galeria do último vídeo salvo (para abrir direto no Instagram)
    private var savedAsset: (url: URL, id: String)?

    @discardableResult
    /// guarda a gravação original (sem cortes) num álbum "Editto · Gravações" nas Fotos
    nonisolated static func saveRawToPhotos(_ url: URL) async {
        let st = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard st == .authorized || st == .limited else {
            if await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized {
                try? await PHPhotoLibrary.shared().performChanges { _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            }
            try? FileManager.default.removeItem(at: url); return
        }
        let name = "Editto · Gravações"
        do {
            try await PHPhotoLibrary.shared().performChanges {
                guard let ph = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)?.placeholderForCreatedAsset else { return }
                let found = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
                var album: PHAssetCollection?
                found.enumerateObjects { c, _, stop in if c.localizedTitle == name { album = c; stop.pointee = true } }
                if let album { PHAssetCollectionChangeRequest(for: album)?.addAssets([ph] as NSArray) }
                else { PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name).addAssets([ph] as NSArray) }
            }
            IrixLog.add("gravação original salva nas Fotos (\(name))")
        } catch { IrixLog.add("não salvou a gravação original: \(error.localizedDescription)") }
        try? FileManager.default.removeItem(at: url)
    }

    func saveToPhotos() async -> String? {
        // mexidas na timeline que ainda não viraram vídeo (trecho excluído, aparado…): grava o vídeo novo antes de exportar
        while busy { try? await Task.sleep(nanoseconds: 300_000_000) }
        if changes.contains(where: { $0.screen }) {
            autoTask?.cancel(); liveTask?.cancel()
            await applyScreenEdits()
            while busy { try? await Task.sleep(nanoseconds: 300_000_000) }
        }
        guard current != nil, let url = await deliverableURL() else { errorMessage = "Não achei o vídeo pronto para salvar."; return nil }
        if savedToPhotos, let s = savedAsset, s.url == url { return s.id }
        // copia para um nome fixo (o arquivo de trabalho pode ser trocado durante a gravação nas Fotos)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("IRIX_\(Int(Date().timeIntervalSince1970)).\(url.pathExtension.isEmpty ? "mp4" : url.pathExtension)")
        try? FileManager.default.removeItem(at: tmp)
        let src = (try? FileManager.default.copyItem(at: url, to: tmp)) != nil ? tmp : url
        let newId = await Self.saveToAlbum("Editto · Vídeos") { req in req.addResource(with: .video, fileURL: src, options: nil) }
        if src == tmp { try? FileManager.default.removeItem(at: tmp) }
        guard let newId else { errorMessage = "Não consegui salvar nas Fotos. Confira em Ajustes do iPhone → Editto → Fotos se o acesso está liberado."; savedToPhotos = false; return nil }
        savedToPhotos = true
        savedAsset = (url, newId)
        IrixLog.add("vídeo salvo nas Fotos (Editto · Vídeos)")
        return newId
    }

    /// copia o texto do post, salva o vídeo na galeria e abre o Instagram já com ele; devolve false se o Instagram não abriu
    func postToInstagram(text: String) async -> Bool {
        UIPasteboard.general.string = text
        guard let id = await saveToPhotos(),
              let enc = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let ig = URL(string: "instagram://library?LocalIdentifier=\(enc)") else { return false }
        return await UIApplication.shared.open(ig)
    }
}

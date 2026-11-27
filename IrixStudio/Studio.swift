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

struct VersionInfo: Identifiable {
    let id: String
    var label: String
    var url: URL
    var summary: String
    var decisions: [Decision]
    var timeline: Timeline
    var params: EditParams
    var duration: Double
    var sfxCount: Int
}

/// Orquestração (porte de pipeline.py): preparar (fala, análise, rostos, voz, ganchos) → criar versão
/// (diretor → timeline → efeitos → texto do gancho → áudio → vídeo).
@MainActor
final class Studio: ObservableObject {
    @Published var sourceURL: URL?
    @Published var sourcePlayer: AVPlayer?
    @Published var loadingSource = false
    @Published var busy = false
    @Published var stage = ""
    @Published var progress = 0.0
    @Published var prepared = false
    @Published var params = EditParams()
    @Published var versions: [VersionInfo] = []
    @Published var currentId: String?
    @Published var player: AVPlayer?
    @Published var errorMessage: String?
    @Published var savedToPhotos = false
    @Published var hooks: [HookCandidate] = []
    @Published var analysisNote = ""

    private var tr: Transcript?
    private var an: Analysis?
    private var vision: VisionData?
    private var samples16k: [Float] = []
    private var source48k: [[Float]]?

    var current: VersionInfo? { versions.first { $0.id == currentId } }

    func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        loadingSource = true; errorMessage = nil
        defer { loadingSource = false }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { errorMessage = "Não consegui abrir esse vídeo."; return }
            reset()
            sourceURL = movie.url
            sourcePlayer = AVPlayer(url: movie.url)
            await prepare()
        } catch {
            errorMessage = "Não consegui abrir esse vídeo: \(error.localizedDescription)"
        }
    }

    func reset() {
        player?.pause()
        versions = []; currentId = nil; player = nil; prepared = false; hooks = []
        tr = nil; an = nil; vision = nil; samples16k = []; source48k = nil; savedToPhotos = false
        params.hookSid = nil; params.captionEdits = [:]; params.textFixes = [:]; params.dropRanges = []; params.forceDrop = []; params.forceKeep = []
    }

    private func setProgress(_ s: String, _ p: Double) { stage = s; progress = p }

    func prepare() async {
        guard let src = sourceURL else { return }
        busy = true; errorMessage = nil
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = false; UIApplication.shared.isIdleTimerDisabled = false }
        do {
            setProgress("Extraindo o áudio", 0.02)
            let audio = try await AudioAnalysis.load(from: src)
            samples16k = audio.samples
            setProgress("Transcrevendo a fala", 0.05)
            let words = try await Transcriber.transcribe(audio) { p in Task { @MainActor in self.setProgress("Transcrevendo a fala", 0.05 + 0.55 * p) } }
            guard !words.isEmpty else { throw IrixError.noSpeech }
            let transcript = Transcript(words: words, duration: audio.duration)
            setProgress("Analisando conteúdo e ritmo", 0.62)
            let sem = await Task.detached { Semantic.analyze(transcript) }.value
            var analysis = Analysis(sentences: sem.sentences, pauses: sem.pauses, visual: VisualInfo(), topic: sem.topic, mainMessage: sem.main, keywords: sem.keywords)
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
            tr = transcript; an = finished; vision = vd; hooks = finished.hooks
            let faces = vd.frames.filter { $0.face != nil }.count
            analysisNote = "\(transcript.words.count) palavras, \(finished.sentences.count) frases. Rosto em \(vd.frames.isEmpty ? 0 : faces * 100 / vd.frames.count)% dos quadros. Tema: \(finished.topic.isEmpty ? "n/d" : finished.topic)."
            prepared = true
            setProgress("Análise concluída", 1)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createVersion(label: String = "") async {
        guard let src = sourceURL, let tr, let an else { return }
        busy = true; errorMessage = nil; savedToPhotos = false
        player?.pause()
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = false; UIApplication.shared.isIdleTimerDisabled = false }
        let vid = "v\(versions.count + 1)"
        let p = params
        let vision = self.vision
        do {
            setProgress("\(vid): Diretor criativo planejando a edição", 0.02)
            let built = await Task.detached { () -> (EditPlan, Timeline) in
                let plan = Director.buildPlan(tr, an, p, vision: vision)
                var tl = TimelineBuilder.build(tr, an, plan, vision: vision, version: vid)
                tl.sfx = SFXPlanner.plan(tr, an, plan, tl)
                if p.hookTitle { tl.title = HookTitle.place(tl, plan, an, vision: vision) }
                return (plan, tl)
            }.value
            let (plan, tl) = built
            if source48k == nil {
                setProgress("\(vid): Lendo o áudio original", 0.06)
                source48k = try await AudioEngine.readSource(src)
            }
            setProgress("\(vid): Tratando a voz, efeitos e volume (-14 LUFS)", 0.1)
            let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("irix_\(vid)_\(UUID().uuidString.prefix(6)).caf")
            let srcAudio = source48k!
            _ = try await Task.detached { try AudioEngine.render(tl, source: srcAudio, to: audioURL) }.value
            setProgress("\(vid): Montando o vídeo (cortes, rosto, zoom, cor, legendas)", 0.2)
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("IRIX_\(vid)_\(Int(Date().timeIntervalSince1970)).mp4")
            let finalTl = try await VideoRenderer.export(tl, source: src, audio: audioURL, to: out) { pr in
                Task { @MainActor in self.setProgress("\(vid): Montando o vídeo (cortes, rosto, zoom, cor, legendas)", 0.2 + 0.8 * pr) }
            }
            try? FileManager.default.removeItem(at: audioURL)
            let styleName = Styles.all[p.style]?.name ?? p.style
            let v = VersionInfo(id: vid, label: label.isEmpty ? "\(p.style) — \(styleName)" : label, url: out, summary: plan.summary,
                                decisions: plan.decisions, timeline: finalTl, params: p, duration: finalTl.duration, sfxCount: finalTl.sfx.count)
            versions.append(v)
            select(vid)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func select(_ id: String) {
        guard let v = versions.first(where: { $0.id == id }) else { return }
        player?.pause()
        currentId = id
        savedToPhotos = false
        player = AVPlayer(url: v.url)
        player?.play()
    }

    func useHook(_ sid: Int) { params.hookSid = sid }

    func saveToPhotos() async {
        guard let url = current?.url else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { errorMessage = IrixError.photosDenied.localizedDescription; return }
        do {
            try await PHPhotoLibrary.shared().performChanges { _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url) }
            savedToPhotos = true
        } catch {
            errorMessage = "Não consegui salvar: \(error.localizedDescription)"
        }
    }
}

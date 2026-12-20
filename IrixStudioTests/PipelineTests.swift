import XCTest
import AVFoundation
import UIKit
import CoreImage
@testable import IrixStudio

final class PipelineTests: XCTestCase {
    /// frases com falso começo, regravação, hesitação e pausa
    func transcript() -> Transcript {
        let script: [(String, Double)] = [
            ("Errei,", 0.3), ("vou", 0.3), ("de", 0.2), ("novo.", 0.6),
            ("Você", 0.3), ("sabia", 0.3), ("que", 0.2), ("três", 0.3), ("hábitos", 0.4), ("mudaram", 0.4), ("minha", 0.3), ("vida?", 0.8),
            ("O", 0.2), ("primeiro", 0.3), ("hábito", 0.3), ("é", 0.2), ("acordar", 0.3), ("cedo.", 0.9),
            ("O", 0.2), ("primeiro", 0.3), ("hábito", 0.3), ("é", 0.2), ("acordar", 0.3), ("cedo", 0.3), ("todos", 0.3), ("os", 0.2), ("dias.", 0.7),
            ("ãh", 0.5),
            ("O", 0.2), ("segundo", 0.3), ("é", 0.2), ("beber", 0.3), ("água.", 0.7),
            ("E", 0.2), ("o", 0.2), ("terceiro", 0.3), ("é", 0.2), ("treinar.", 0.9),
            ("Comenta", 0.3), ("aqui", 0.3), ("embaixo.", 0.5),
        ]
        var t = 0.3
        var words: [Word] = []
        for (w, d) in script {
            let gap = w.hasSuffix(".") || w.hasSuffix("?") ? 0.55 : 0.06
            words.append(Word(text: w, start: t, end: t + d * 0.8))
            t += d * 0.8 + gap
        }
        return Transcript(words: words, duration: t + 0.5)
    }

    func analysis(_ tr: Transcript, w: Int = 720, h: Int = 1280) -> Analysis {
        let sem = Semantic.analyze(tr)
        var an = Analysis(sentences: sem.sentences, pauses: sem.pauses, visual: VisualInfo(width: w, height: h, fps: 30, lumaAvg: 90, satAvg: 30, contrast: 150), topic: sem.topic, mainMessage: sem.main, keywords: sem.keywords)
        an.hooks = Hooks.rank(tr, an, samples: nil, sr: 16000, vision: nil)
        return an
    }

    func testDirectorRemovesRetakesAndFalseStart() {
        let tr = transcript()
        let an = analysis(tr)
        XCTAssertTrue(an.sentences[0].has("false_start"), "comentário de gravação deveria ser detectado")
        XCTAssertTrue(an.sentences.contains { $0.has("retake") }, "regravação deveria ser detectada")
        var pc = EditParams(); pc.removeFillers = true        // limpeza só quando pedida
        let plan = Director.buildPlan(tr, an, pc, vision: nil)
        let dropped = plan.decisions.filter { $0.action == "drop" }
        XCTAssertGreaterThanOrEqual(dropped.count, 2)
        XCTAssertFalse(plan.order.contains(0))
        var p = EditParams(); p.style = "B"; p.removeFillers = true
        let planB = Director.buildPlan(tr, an, p, vision: nil)
        let tl = TimelineBuilder.build(tr, an, planB, vision: nil, version: "v1")
        XCTAssertGreaterThan(tl.clips.count, 1)
        XCTAssertFalse(tl.captions.isEmpty)
        XCTAssertLessThan(tl.duration, tr.duration)
        print("RESUMO:", planB.summary)
        for d in planB.decisions { print("DECISAO", Director.fmtTime(d.start), d.action, d.reason) }
        print("GANCHOS:", an.hooks.map { "\($0.score) \($0.text)" })
        XCTAssertEqual(HookTitle.headline("Então, você sabia que três hábitos mudaram minha vida e a vida de muita gente?"), "VOCÊ SABIA QUE TRÊS HÁBITOS MUDARAM MINHA VIDA…")
    }

    func testNewOptions() {
        let tr = transcript()
        let an = analysis(tr)
        // tamanho da legenda em todos os estilos
        for style in ["karaoke", "moderna", "classica", "elegante", "auto"] {
            var heights: [CGFloat] = []
            for sc in [0.7, 1.5] {
                var p = EditParams(); p.captionStyle = style; p.captionScale = sc
                let plan = Director.buildPlan(tr, an, p, vision: nil)
                let tl = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1")
                let ev = tl.captions[1]
                let img = CaptionRenderer(tl).overlay(at: ev.outStart + 0.2)
                heights.append(img?.extent.height ?? 0)
                print("LEGENDA_TAMANHO", style, tl.captionStyle, sc, img?.extent.width ?? 0, img?.extent.height ?? 0)
            }
            XCTAssertGreaterThan(heights[1], heights[0] * 1.3, "tamanho da legenda não mudou no estilo \(style)")
        }
        // vídeo inteiro: nenhuma frase sai
        var pw = EditParams(); pw.cutMode = "inteiro"; pw.hookMode = "off"
        let planW = Director.buildPlan(tr, an, pw, vision: nil)
        XCTAssertEqual(planW.order.count, an.sentences.count)
        XCTAssertTrue(planW.decisions.filter { $0.action == "drop" || $0.action == "remove_filler" }.isEmpty)
        // melhor tentativa: fica a frase completa ("... cedo todos os dias")
        var ps = EditParams(); ps.retakesStrict = true
        let planS = Director.buildPlan(tr, an, ps, vision: nil)
        let keptText = planS.order.map { sid in an.sentences.first { $0.id == sid }!.text }
        print("TAKES", keptText)
        XCTAssertTrue(keptText.contains { $0.contains("todos os dias") })
        XCTAssertFalse(keptText.contains { $0.hasSuffix("acordar cedo.") })
        // recomeço no meio da frase
        var ws: [Word] = []; var t = 0.2
        for w in ["eu", "fui", "no", "eu", "fui", "no", "mercado", "ontem.", "Não", "é", "sobre", "dinheiro.", "Não", "é", "sobre", "fama."] { ws.append(Word(text: w, start: t, end: t + 0.25)); t += 0.32 }
        let rs = Director.restarts(Transcript(words: ws, duration: t + 0.5), protected: [])
        print("RECOMECOS", rs)
        XCTAssertEqual(rs.count, 1); XCTAssertEqual(rs.first?.0, 0); XCTAssertEqual(rs.first?.1, 2)
        // errou uma palavra no meio e refez sem pausa de frase
        func words(_ list: [String], pauseAt: Int = -1) -> Transcript {
            var ws: [Word] = []; var t = 0.2
            for (k, w) in list.enumerated() { if k == pauseAt { t += 0.6 }; ws.append(Word(text: w, start: t, end: t + 0.25)); t += 0.32 }
            return Transcript(words: ws, duration: t + 0.5)
        }
        let r2 = Director.restarts(words(["eu", "fui", "no", "supermercado", "eu", "fui", "no", "mercado", "comprar", "pão."], pauseAt: 4), protected: [])
        print("RECOMECO_TROCA", r2); XCTAssertEqual(r2.first?.0, 0); XCTAssertEqual(r2.first?.1, 3)
        let r3 = Director.restarts(words(["hoje", "eu", "vou", "mostrar", "errei", "hoje", "eu", "vou", "te", "mostrar", "três", "dicas."]), protected: [])
        print("RECOMECO_ERREI", r3); XCTAssertEqual(r3.first?.0, 0); XCTAssertEqual(r3.first?.1, 4)
        // frases separadas: a errada, "errei", e a certa (com palavra trocada)
        var wsE: [Word] = []; var tE = 0.2
        for (w, d) in [("Hoje", 0.3), ("eu", 0.2), ("vou", 0.2), ("falar", 0.3), ("dos", 0.2), ("benefícios", 0.4), ("da", 0.2), ("caminhada.", 0.9),
                       ("Errei.", 0.9),
                       ("Hoje", 0.3), ("eu", 0.2), ("vou", 0.2), ("falar", 0.3), ("dos", 0.2), ("benefícios", 0.4), ("da", 0.2), ("corrida", 0.3), ("pela", 0.2), ("manhã.", 0.9),
                       ("Corra", 0.3), ("devagar.", 0.9)] as [(String, Double)] {
            wsE.append(Word(text: w, start: tE, end: tE + d * 0.8)); tE += d
        }
        let trE = Transcript(words: wsE, duration: tE + 0.5)
        let anE = analysis(trE)
        var pe = EditParams(); pe.retakesStrict = true; pe.hookMode = "off"
        let planE = Director.buildPlan(trE, anE, pe, vision: nil)
        let keptE = planE.order.map { sid in anE.sentences.first { $0.id == sid }!.text }
        print("TAKES_ERRO", keptE, QA.lostSpeech(trE, anE, planE))
        XCTAssertFalse(keptE.contains { $0.contains("caminhada") })
        XCTAssertTrue(keptE.contains { $0.contains("corrida") })
        XCTAssertTrue(QA.lostSpeech(trE, anE, planE).isEmpty, "a tentativa errada não pode voltar pelo revisor")
        // também no modo "toda a fala fica"
        var pw2 = pe; pw2.cutMode = "inteiro"
        let keptW = Director.buildPlan(trE, anE, pw2, vision: nil).order.map { sid in anE.sentences.first { $0.id == sid }!.text }
        print("TAKES_INTEIRO", keptW)
        XCTAssertFalse(keptW.contains { $0.contains("caminhada") })
        // marcas antigas de "manter" não seguram a tentativa errada
        var po = pe; po.forceKeep = [anE.sentences.first { $0.text.contains("caminhada") }!.id]
        print("TAKES_MARCA_ANTIGA (só some depois da migração no Studio)", Director.buildPlan(trE, anE, po, vision: nil).order)
        // gancho digitado: só o trecho abre o vídeo
        let sid = an.sentences.first { $0.text.contains("sabia") }!.id
        let wi = tr.words.firstIndex { $0.text == "três" }!
        var ph = EditParams(); ph.hookSid = sid; ph.hookRange = [wi, wi + 2]; ph.hookRangeText = "três hábitos mudaram"; ph.hookMode = "teaser"
        let planH = Director.buildPlan(tr, an, ph, vision: nil)
        let tlH = TimelineBuilder.build(tr, an, planH, vision: nil, version: "v1")
        print("TEASER", planH.teaserSid as Any, tlH.clips.first as Any)
        XCTAssertEqual(tlH.clips.first?.label, "teaser")
        XCTAssertLessThan(tlH.clips.first!.duration, 2.5)
        // efeitos virais
        var pv = EditParams(); pv.sfxPack = "viral"; pv.sfx = "on"
        let planV = Director.buildPlan(tr, an, pv, vision: nil)
        var tlV = TimelineBuilder.build(tr, an, planV, vision: nil, version: "v1")
        pv.sfxManual = [ManualSfx(srcT: tr.words[10].start, kind: "cash")]
        let planV2 = Director.buildPlan(tr, an, pv, vision: nil)
        tlV.sfx = SFXPlanner.plan(tr, an, planV2, tlV)
        print("SFX", tlV.sfx.map { "\($0.t) \($0.kind) \($0.reason)" })
        XCTAssertTrue(tlV.sfx.contains { $0.kind == "cash" })
        for k in SFXPlanner.menu { XCTAssertGreaterThan(AudioEngine.synth(k)[0].count, 1000, k) }
        // volume da voz muda o volume final
        var pg = EditParams(); pg.voiceGainDb = 4
        XCTAssertEqual(TimelineBuilder.build(tr, an, Director.buildPlan(tr, an, pg, vision: nil), vision: nil, version: "v1").audio.lufs, -10, accuracy: 0.01)
    }

    func testChat() {
        let tr = transcript()
        let an = analysis(tr)
        var r = Chat.interpret("deixe mais impactante e legendas maiores, 30 segundos para reels", base: EditParams(), context: ChatContext(sentences: an.sentences))
        XCTAssertTrue(r.understood)
        XCTAssertEqual(r.params.intensity, 1)
        XCTAssertEqual(r.params.captionScale, 1.15, accuracy: 0.001)
        XCTAssertEqual(r.params.targetDuration, 30)
        r = Chat.interpret("corte a frase \"o segundo é beber água\" e destaque verde", base: EditParams(), context: ChatContext(sentences: an.sentences))
        XCTAssertEqual(r.params.forceDrop.count, 1)
        XCTAssertEqual(r.params.captionHighlight, "verde")
        r = Chat.interpret("sem teaser, com trilha discreta, voz mais clara", base: EditParams())
        XCTAssertEqual(r.params.hookMode, "off"); XCTAssertTrue(r.params.music); XCTAssertEqual(r.params.musicLevelDb, -21); XCTAssertEqual(r.params.eqBands, [-2, -2, 0, 3, 2])
        r = Chat.interpret("escolha a melhor parte quando eu errar a gravação", base: EditParams())
        XCTAssertTrue(r.params.retakesStrict)
        print("CHAT:", r.reply)
        XCTAssertEqual(BrollConcepts.conceptFor("eu parei de fumar há dois anos")?.name, "parar de fumar")
        XCTAssertNil(BrollConcepts.conceptFor("comenta aqui embaixo"))
    }

    /// vídeo sintético 360x640 em retrato (gravado deitado com rotação de 90°, como o iPhone) com tom de áudio
    func makeVideo(duration: Double) async throws -> URL {
        let dir = FileManager.default.temporaryDirectory
        let vURL = dir.appendingPathComponent("v_\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: vURL, fileType: .mov)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        vIn.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 360, ty: 0)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360])
        writer.add(vIn)
        writer.startWriting(); writer.startSession(atSourceTime: .zero)
        let frames = Int(duration * 30)
        var spins = 0
        var frame = 0
        while frame < frames {
            if !vIn.isReadyForMoreMediaData { spins += 1; if spins > 30000 { break }; try await Task.sleep(nanoseconds: 2_000_000); continue }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            CVPixelBufferLockBaseAddress(pb!, [])
            let base = CVPixelBufferGetBaseAddress(pb!)!.assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(pb!)
            for y in 0..<360 { for x in 0..<640 {
                let o = y * bpr + x * 4
                let stripe = ((x + frame * 4) / 40) % 2 == 0
                base[o] = stripe ? 200 : 60; base[o + 1] = UInt8((y * 255) / 360); base[o + 2] = UInt8((x * 255) / 640); base[o + 3] = 255
            } }
            CVPixelBufferUnlockBaseAddress(pb!, [])
            adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
            frame += 1
        }
        XCTAssertLessThan(spins, 30000, "gravador travou")
        vIn.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "")
        // áudio: tom de 220 Hz com pausas a cada segundo
        let aURL = dir.appendingPathComponent("a_\(UUID().uuidString).caf")
        let sr = 48000.0
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 1, interleaved: false)!
        let n = Int(duration * sr)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
        buf.frameLength = AVAudioFrameCount(n)
        for k in 0..<n { let t = Double(k) / sr; buf.floatChannelData![0][k] = t.truncatingRemainder(dividingBy: 1) < 0.7 ? Float(0.3 * sin(2 * .pi * 220 * t)) : 0 }
        do { let f = try AVAudioFile(forWriting: aURL, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false); try f.write(from: buf) }
        // junta vídeo + áudio num .mov
        let comp = AVMutableComposition()
        let va = AVURLAsset(url: vURL), aa = AVURLAsset(url: aURL)
        let vt = try await va.loadTracks(withMediaType: .video).first!
        let at = try await aa.loadTracks(withMediaType: .audio).first!
        let vd = try await va.load(.duration)
        let ct = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try ct.insertTimeRange(CMTimeRange(start: .zero, duration: vd), of: vt, at: .zero)
        ct.preferredTransform = try await vt.load(.preferredTransform)
        let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(vd, try await aa.load(.duration))), of: at, at: .zero)
        let out = dir.appendingPathComponent("teste_\(UUID().uuidString).mov")
        let exp = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality)!
        exp.outputURL = out; exp.outputFileType = .mov
        await exp.export()
        XCTAssertEqual(exp.status, .completed, exp.error?.localizedDescription ?? "")
        return out
    }

    func testFullRender() async throws {
        let tr = transcript()
        let src = try await makeVideo(duration: tr.duration)
        var an = analysis(tr)
        let (vd, vi) = try await VisionAnalyzer.analyze(url: src) { _ in }
        XCTAssertEqual(vi.width, 360); XCTAssertEqual(vi.height, 640)
        print("VISION frames=\(vd.frames.count) luma=\(vi.lumaAvg) cenas=\(vi.sceneChanges.count)")
        an.visual = vi
        // rosto falso no centro para testar recorte, zoom e posição da legenda
        var vision = vd
        for i in vision.frames.indices { vision.frames[i].face = [0.5, 0.35, 0.3, 0.2, 0.9] }
        var p = EditParams(); p.style = "A"; p.hookTitle = true; p.sfx = "on"
        let plan = Director.buildPlan(tr, an, p, vision: vision)
        var tl = TimelineBuilder.build(tr, an, plan, vision: vision, version: "v1")
        tl.sfx = SFXPlanner.plan(tr, an, plan, tl)
        tl.title = HookTitle.place(tl, plan, an, vision: vision)
        _ = QA.prefix(tr, an, plan, &tl, samples: [], sr: 16000, vision: vision)
        // B-roll: uma foto e um vídeo; logo com fundo liso (removido); trilha gerada
        let dir = FileManager.default.temporaryDirectory
        let photo = dir.appendingPathComponent("foto.png")
        try UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).image { c in UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 800, height: 600)); UIColor.white.setFill(); c.fill(CGRect(x: 200, y: 150, width: 400, height: 300)) }.pngData()!.write(to: photo)
        let logoFile = dir.appendingPathComponent("logo.png")
        let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = true
        try UIGraphicsImageRenderer(size: CGSize(width: 300, height: 120), format: fmt).image { c in UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 300, height: 120)); UIColor.red.setFill(); c.fill(CGRect(x: 40, y: 30, width: 220, height: 60)) }.pngData()!.write(to: logoFile)
        let lg = try Logo.prepare(logoFile.path)
        XCTAssertTrue(lg.removed, "fundo liso da logo deveria sair")
        tl.logo = Logo.place(tl, aspect: .vertical, logo: lg, vision: vision, pos: "auto", scale: 1, opacity: 1)
        let mid = tl.duration / 2
        tl.broll = [BrollItem(file: Broll.prepareImage(photo.path), kind: "image", outStart: 3.2, outEnd: 5.2, query: "foto", provider: "teste", credit: "", page: "", manual: true),
                    BrollItem(file: src.path, srcIn: 1, kind: "video", outStart: mid + 0.5, outEnd: mid + 2.5, query: "video", provider: "teste", credit: "", page: "", manual: true)]
        tl.audio.music = "auto:A"
        print("LOGO", tl.logo!.pos, tl.logo!.reason)
        print("TIMELINE clips=\(tl.clips.count) dur=\(tl.duration) dissolves=\(tl.clips.filter { $0.transitionIn == "dissolve" }.count) sfx=\(tl.sfx.map(\.kind)) title=\(tl.title?.text ?? "-") capY=\(tl.captionPos.y ?? -1)")
        let source = try await AudioEngine.readSource(src)
        let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("a_\(UUID().uuidString).caf")
        let adur = try AudioEngine.render(tl, source: source, to: audioURL)
        let check = try await AudioEngine.readSource(audioURL)
        let lufs = AudioEngine.integratedLoudness(check)
        print(String(format: "AUDIO dur=%.3f lufs=%.2f", adur, lufs))
        XCTAssertEqual(lufs, -14, accuracy: 1.5)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("saida_\(UUID().uuidString).mp4")
        let start = Date()
        let finalTl = try await VideoRenderer.export(tl, source: src, audio: audioURL, to: out) { _ in }
        let outAsset = AVURLAsset(url: out)
        let d = try await outAsset.load(.duration).seconds
        print(String(format: "VIDEO dur=%.3f esperado=%.3f tempo=%.1fs", d, finalTl.duration, Date().timeIntervalSince(start)))
        XCTAssertEqual(d, finalTl.duration, accuracy: 0.15)
        let vt = try await outAsset.loadTracks(withMediaType: .video).first!
        let size = try await vt.load(.naturalSize)
        XCTAssertEqual(size.width, 1080); XCTAssertEqual(size.height, 1920)
        // quadros de amostra no log (base64) para conferência visual
        let gen = AVAssetImageGenerator(asset: outAsset)
        gen.maximumSize = CGSize(width: 270, height: 480)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        let ev = finalTl.captions.first { $0.outStart > (finalTl.title?.end ?? 0) + 0.3 } ?? finalTl.captions[0]
        for (name, t) in [("inicio", 0.5), ("legenda", (ev.outStart + ev.outEnd) / 2), ("broll", 4.0), ("fim", finalTl.duration - 1.0)] {
            let (img, _) = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
            let data = UIImage(cgImage: img).jpegData(compressionQuality: 0.6)!
            print("FRAME_\(name)_BEGIN" + data.base64EncodedString() + "FRAME_END")
        }
    }

    /// edição ao vivo: cortar um trecho e corrigir legenda direto na timeline, e a prévia toca sem renderizar
    func testLiveEdit() async throws {
        let tr = transcript()
        let src = try await makeVideo(duration: tr.duration)
        let an = analysis(tr)
        let plan = Director.buildPlan(tr, an, EditParams(), vision: nil)
        var tl = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1")
        let d0 = tl.duration
        let n0 = tl.captions.count
        let cut = (1.0, 2.0)
        tl.removeOut(cut.0, cut.1)
        XCTAssertEqual(tl.duration, d0 - 1.0, accuracy: 0.05)
        let lastEnd0 = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1").captions.map(\.outEnd).max() ?? 0
        XCTAssertTrue(tl.captions.allSatisfy { $0.outStart < $0.outEnd }, "legenda com tempo invertido")
        XCTAssertEqual(tl.captions.map(\.outEnd).max() ?? 0, lastEnd0 - 1.0, accuracy: 0.05)
        XCTAssertLessThanOrEqual(tl.captions.count, n0)
        if let ev = tl.captions.last {
            tl.setCaption(wi: ev.wi, text: "texto corrigido aqui")
            XCTAssertEqual(tl.captions.last?.text, "texto corrigido aqui")
            XCTAssertEqual(tl.captions.last?.words.count, 3)
            tl.setCaption(wi: ev.wi, text: "")
            XCTAssertFalse(tl.captions.contains { $0.wi == ev.wi })
        }
        let item = try await VideoRenderer.previewItem(tl, source: src, audio: nil)
        let gen = AVAssetImageGenerator(asset: item.asset)
        gen.videoComposition = item.videoComposition
        gen.maximumSize = CGSize(width: 270, height: 480)
        let (img, _) = try await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))
        XCTAssertEqual(img.width, 270)
        let dur = try await item.asset.load(.duration).seconds
        print(String(format: "LIVE dur=%.3f esperado=%.3f", dur, tl.duration))
        XCTAssertEqual(dur, tl.duration, accuracy: 0.15)
        // nada some: repetição só sai se a fala estiver em outra frase
        XCTAssertTrue(QA.lostSpeech(tr, an, plan).isEmpty, "frases perdidas: \(QA.lostSpeech(tr, an, plan).map(\.text))")
    }

    /// backup: restaura projeto de uma pasta, sem sobrescrever o que já existe; atualização: lê as compilações do GitHub
    func testBackupAndUpdates() async throws {
        let fm = FileManager.default
        let bk = fm.temporaryDirectory.appendingPathComponent("bk_\(UUID().uuidString.prefix(6))", isDirectory: true)
        let pid = "teste_\(UUID().uuidString.prefix(6))"
        let pdir = bk.appendingPathComponent("projetos").appendingPathComponent(pid, isDirectory: true)
        try fm.createDirectory(at: pdir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: pdir.appendingPathComponent("projeto.json"))
        try Data("video".utf8).write(to: pdir.appendingPathComponent("original.mov"))
        let plist = try PropertyListSerialization.data(fromPropertyList: ["irix_teste_backup": "ok"], format: .binary, options: 0)
        try plist.write(to: bk.appendingPathComponent(Backup.settingsFile))
        let r = try Backup.restore(from: bk)
        XCTAssertEqual(r.projects, 1); XCTAssertTrue(r.settings)
        XCTAssertTrue(fm.fileExists(atPath: ProjectStore.root.appendingPathComponent(pid).appendingPathComponent("original.mov").path))
        XCTAssertEqual(UserDefaults.standard.string(forKey: "irix_teste_backup"), "ok")
        let r2 = try Backup.restore(from: bk)
        XCTAssertEqual(r2.projects, 0); XCTAssertEqual(r2.skipped, 1)
        ProjectStore.delete(pid)
        XCTAssertThrowsError(try Backup.restore(from: fm.temporaryDirectory.appendingPathComponent("nao_existe_\(UUID().uuidString)")))
        _ = try Backup.prepare()
        XCTAssertTrue(fm.fileExists(atPath: IrixSettings.dataDir.appendingPathComponent(Backup.settingsFile).path))
        if let l = await Updates.latest() {
            print("ATUALIZACAO run=\(l.run) versao=\(l.version) url=\(l.url)")
            XCTAssertGreaterThanOrEqual(l.run, 39)
            XCTAssertTrue(l.url.absoluteString.hasSuffix(".ipa"))
            XCTAssertFalse(l.version.isEmpty)
        } else { print("ATUALIZACAO sem rede no simulador") }
    }

    /// dicionário aprende com a correção e aplica nos próximos vídeos; perfil vira o ponto de partida; tarefa de segundo plano
    func testVocabularyProfilesBackground() {
        let saved = Vocabulary.all()
        defer { Vocabulary.save(saved) }
        Vocabulary.save([])
        XCTAssertEqual(Vocabulary.learn(old: "o convênio Cassie cobre", new: "o convênio Cassi cobre").first?.to, "Cassi")
        XCTAssertEqual(Vocabulary.learn(old: "injeção de anti vegf hoje", new: "injeção de anti-VEGF hoje").first?.from, "anti vegf")
        XCTAssertTrue(Vocabulary.learn(old: "então vamos", new: "Então vamos").isEmpty, "maiúscula de começo de frase não é vocabulário")
        XCTAssertTrue(Vocabulary.learn(old: "uma frase inteira que eu escrevi", new: "outra coisa completamente diferente aqui agora").isEmpty)
        XCTAssertEqual(Vocabulary.learn(old: "no cbv", new: "no CBV").first?.to, "CBV")
        let w = [Word(text: "A", start: 0, end: 0.2), Word(text: "Cassie", start: 0.2, end: 0.6), Word(text: "e", start: 0.6, end: 0.7),
                 Word(text: "anti", start: 0.7, end: 0.9), Word(text: "vegf.", start: 0.9, end: 1.3), Word(text: "cbv", start: 1.3, end: 1.6)]
        let (out, n) = Vocabulary.apply(w)
        XCTAssertEqual(n, 3)
        XCTAssertEqual(out.map(\.text), ["A", "Cassi", "e", "anti-VEGF.", "CBV"])
        XCTAssertEqual(out[3].start, 0.7, accuracy: 0.001); XCTAssertEqual(out[3].end, 1.3, accuracy: 0.001)
        // perfil
        let oldActive = Presets.activeProfile
        defer { Presets.activeProfile = oldActive; Presets.delete("Teste perfil") }
        var p = EditParams(); p.style = "B"
        Presets.save("Teste perfil", p)
        Presets.activeProfile = "Teste perfil"
        XCTAssertEqual(Presets.startParams()?.style, "B")
        Presets.delete("Teste perfil")
        XCTAssertEqual(Presets.activeProfile, "")
        // identificador da tarefa de segundo plano casa com o app
        let id = BackgroundWork.taskIdentifier()
        print("BGTASK id=\(id ?? "nil") bundle=\(Bundle.main.bundleIdentifier ?? "-")")
        XCTAssertNotNil(id)
    }

    /// batida, fundo trocado, tela final e velocidade
    func testBeatsBackgroundEndCardSpeed() async throws {
        // cliques a 120 BPM: período 0,5 s
        let sr = AudioEngine.sr
        var click = [Float](repeating: 0, count: Int(sr * 8))
        var t = 0.25
        while t < 8 { let i = Int(t * sr); for k in 0..<600 where i + k < click.count { click[i + k] = Float(sin(Double(k) * 0.3)) * Float(exp(-Double(k) / 120)) }; t += 0.5 }
        let (period, phase) = Beats.detect(click, sr: sr)
        print("BEATS periodo=\(period) fase=\(phase)")
        XCTAssertEqual(period, 0.5, accuracy: 0.03)
        XCTAssertEqual(phase.truncatingRemainder(dividingBy: 0.5), 0.25, accuracy: 0.05)
        XCTAssertEqual(Beats.times(spec: "auto:B", music: nil, duration: 3).count, Int(ceil(3 / (60.0 / 104))))

        let tr = transcript()
        let src = try await makeVideo(duration: tr.duration)
        let an = analysis(tr)
        let plan = Director.buildPlan(tr, an, EditParams(), vision: nil)
        var tl = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1")
        tl.broll = [BrollItem(file: "x", kind: "image", outStart: 1.12, outEnd: 2.9, query: "a", provider: "t", credit: "", page: "", manual: true)]
        XCTAssertEqual(Beats.snap(&tl, beats: stride(from: 0.0, to: 10, by: 0.5).map { $0 }), 1)
        XCTAssertEqual(tl.broll[0].outStart, 1.0, accuracy: 0.001)
        tl.broll = []
        tl.bg = "color:#FF0000"
        let d = tl.duration
        tl.cta = TitleOverlay(text: "Comenta aqui", start: d - 2.6, end: d, y: 0.14, h: 0.09, style: "amarelo")
        let item = try await VideoRenderer.previewItem(tl, source: src, audio: nil)
        let gen = AVAssetImageGenerator(asset: item.asset)
        gen.videoComposition = item.videoComposition
        gen.maximumSize = CGSize(width: 270, height: 480)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        let (img, _) = try await gen.image(at: CMTime(seconds: d - 1, preferredTimescale: 600))
        let data = UIImage(cgImage: img).jpegData(compressionQuality: 0.6)!
        print("FRAME_ctafundo_BEGIN" + data.base64EncodedString() + "FRAME_END")
        // velocidade: 1,25× encurta o vídeo e mantém o som
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("rapido_\(UUID().uuidString.prefix(5)).mp4")
        try await VideoRenderer.changeSpeed(src, to: out, speed: 1.25) { _ in }
        let d0 = try await AVURLAsset(url: src).load(.duration).seconds
        let d1 = try await AVURLAsset(url: out).load(.duration).seconds
        print("VELOCIDADE \(d0) -> \(d1)")
        XCTAssertEqual(d1, d0 / 1.25, accuracy: 0.15)
        let audioTracks = try await AVURLAsset(url: out).loadTracks(withMediaType: .audio)
        XCTAssertFalse(audioTracks.isEmpty)
    }

    /// cortes de vídeo longo, figurinhas, transições, reagir, barra, narração, ideias e agenda
    func testReelsReactStickersNarration() async throws {
        // transcrição longa sintética: 30 frases de ~5 s
        var words: [Word] = []
        var t = 0.3
        let frases = ["Você sabia que a maioria dos gestores erra nisso?", "O primeiro passo é medir o tempo da equipe.", "Isso é importante para o seu resultado.",
                      "Uma dica simples ajuda muito no dia a dia.", "Salva esse vídeo para lembrar depois.", "O segundo ponto é ouvir o paciente."]
        for k in 0..<30 {
            for w in frases[k % frases.count].split(separator: " ") { words.append(Word(text: String(w), start: t, end: t + 0.32)); t += 0.4 }
            t += 0.7
        }
        let tr = Transcript(words: words, duration: t + 0.5)
        var an = analysis(tr)
        an.hooks = an.sentences.filter { $0.text.hasSuffix("?") }.map { HookCandidate(sid: $0.id, text: $0.text, start: $0.start, end: $0.end, score: 0.9, reasons: []) }
        let picks = ClipFinder.find(tr, an, count: 3)
        print("CORTES", picks.map { String(format: "%.1f-%.1f nota %.1f %@", $0.start, $0.end, $0.score, $0.title) })
        XCTAssertEqual(picks.count, 3)
        for p in picks { XCTAssertGreaterThanOrEqual(p.end - p.start, 19.5); XCTAssertLessThanOrEqual(p.end - p.start, 60.5); XCTAssertTrue((0...10).contains(p.score)) }
        for i in 0..<picks.count { for j in (i + 1)..<picks.count { XCTAssertTrue(picks[i].end <= picks[j].start + 1 || picks[j].end <= picks[i].start + 1) } }
        let plan = Director.buildPlan(tr, an, EditParams(), vision: nil)
        var tl = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1")
        let st = StickerPlanner.plan(tr, an, tl)
        print("FIGURINHAS", st.map(\.text))
        XCTAssertFalse(st.isEmpty)
        for k in 1..<max(1, st.count) { XCTAssertGreaterThan(st[k].start - st[k - 1].start, 3.4) }
        let nT = TransitionPlanner.apply(&tl, mode: "auto")
        print("TRANSICOES", nT)
        // render com reagir (tela dividida), barra, figurinha e transição
        let short = transcript()
        let src = try await makeVideo(duration: short.duration)
        let an2 = analysis(short)
        let plan2 = Director.buildPlan(short, an2, EditParams(), vision: nil)
        var tl2 = TimelineBuilder.build(short, an2, plan2, vision: nil, version: "v1")
        let content = try await makeVideo(duration: 3)
        tl2.broll = [BrollItem(file: content.path, kind: "video", outStart: 0, outEnd: tl2.duration, query: "reagir", provider: "teste", credit: "", page: "", react: "split", manual: true)]
        tl2.progressBar = "#FFD500"
        tl2.stickers = [StickerEvent(text: "✅ Certo", start: 0.5, end: 4, x: 0.74, y: 0.2)]
        if tl2.clips.count > 1 { tl2.clips[1].transitionIn = "flash"; tl2.clips[1].transitionDur = 0.2 }
        for mode in ["split", "pip"] {
            tl2.broll[0].react = mode
            let item = try await VideoRenderer.previewItem(tl2, source: src, audio: nil)
            let gen = AVAssetImageGenerator(asset: item.asset)
            gen.videoComposition = item.videoComposition
            gen.maximumSize = CGSize(width: 270, height: 480)
            gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
            let (img, _) = try await gen.image(at: CMTime(seconds: 2, preferredTimescale: 600))
            print("FRAME_reagir\(mode)_BEGIN" + UIImage(cgImage: img).jpegData(compressionQuality: 0.6)!.base64EncodedString() + "FRAME_END")
        }
        // narração (o simulador pode não ter voz em português)
        print("VOZES pt:", Narration.voices.map(\.name))
        if !Narration.voices.isEmpty {
            do {
                let a = try await Narration.speak("Olá, este é um teste da narração do IRIX.", voice: Narration.voices.first?.identifier)
                let v = try await Narration.makeVideo(audio: a)
                let d = try await AVURLAsset(url: v).load(.duration).seconds
                print("NARRACAO dur=\(d)")
                XCTAssertGreaterThan(d, 1)
            } catch { print("NARRACAO falhou no simulador:", error.localizedDescription) }
        }
        // ideias e agenda
        let i = Idea(text: "teste ideia \(UUID().uuidString.prefix(4))")
        Ideas.upsert(i); XCTAssertTrue(Ideas.all().contains { $0.id == i.id }); Ideas.delete(i.id)
        let p = PlannedPost(date: Date().addingTimeInterval(3600), profile: "Gestão", title: "teste")
        Agenda.upsert(p); XCTAssertTrue(Agenda.all().contains { $0.id == p.id }); Agenda.delete(p.id)
        XCTAssertFalse(Agenda.all().contains { $0.id == p.id })
    }

    /// relatório, carrossel, ganchos, retoque e luz no rosto
    @MainActor func testReportCarouselRetouch() async throws {
        IrixLog.add("teste do registro")
        XCTAssertTrue(IrixLog.tail(50).contains("teste do registro"))
        let rep = IrixLog.report(studio: nil, note: "teste")
        XCTAssertNotNil(rep)
        let txt = try String(contentsOf: rep!, encoding: .utf8)
        XCTAssertTrue(txt.contains("RELATÓRIO EDITTO")); XCTAssertFalse(txt.contains("gemini_key"))
        XCTAssertGreaterThan(HookLibrary.themes.flatMap(\.1).count, 25)
        let tr = transcript()
        let src = try await makeVideo(duration: tr.duration)
        let an = analysis(tr)
        let plan = Director.buildPlan(tr, an, EditParams(), vision: nil)
        var tl = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1")
        let slides = CarouselMaker.plan(tr, an, tl, count: 5, title: "Três hábitos", cta: "Salva 📌")
        XCTAssertGreaterThanOrEqual(slides.count, 3)
        XCTAssertEqual(slides.first?.kind, "capa"); XCTAssertEqual(slides.last?.kind, "final")
        let imgs = await CarouselMaker.render(slides, video: src, accent: .yellow)
        XCTAssertEqual(imgs.count, slides.count)
        XCTAssertEqual(imgs.first?.size, CGSize(width: 1080, height: 1350))
        print("FRAME_carrossel_BEGIN" + imgs[0].jpegData(compressionQuality: 0.5)!.base64EncodedString() + "FRAME_END")
        tl.retouch = 0.8; tl.faceLight = true
        let item = try await VideoRenderer.previewItem(tl, source: src, audio: nil)
        let gen = AVAssetImageGenerator(asset: item.asset)
        gen.videoComposition = item.videoComposition
        gen.maximumSize = CGSize(width: 270, height: 480)
        let (img, _) = try await gen.image(at: CMTime(seconds: 1, preferredTimescale: 600))
        XCTAssertEqual(img.width, 270)
    }

    func testTopoViral() async throws {
        // palavras que viram imagem
        let tr0 = transcript()
        let an0 = analysis(tr0)
        var pw = EditParams(); pw.brollRhythm = "palavra"; pw.brollLayout = "topo"
        let plan0 = Director.buildPlan(tr0, an0, pw, vision: nil)
        let tl0 = TimelineBuilder.build(tr0, an0, plan0, vision: nil, version: "v1")
        let slots = Broll.wordSlots(tr0, an0, plan0, tl0)
        print("PALAVRAS", slots.map { "\($0.word)@\(String(format: "%.1f", $0.t))-\(String(format: "%.1f", $0.end))" })
        XCTAssertGreaterThanOrEqual(slots.count, 3)
        XCTAssertNotNil(FrameRenderer.card("Café", size: CGSize(width: 1080, height: 800)))
        // vídeo curto renderizado com faixa no topo, cartões e legenda mínima
        var ws: [Word] = []; var t = 0.3
        for w in ["Hoje", "eu", "vou", "falar", "de", "café", "e", "do", "planeta", "terra", "agora."] { ws.append(Word(text: w, start: t, end: t + 0.35)); t += 0.45 }
        let tr = Transcript(words: ws, duration: t + 0.4)
        let src = try await makeVideo(duration: tr.duration)
        var an = analysis(tr)
        let (vd, vi) = try await VisionAnalyzer.analyze(url: src) { _ in }
        an.visual = vi
        var vision = vd
        for i in vision.frames.indices { vision.frames[i].face = [0.5, 0.45, 0.3, 0.2, 0.9] }
        var p = EditParams(); p.style = "B"; p.brollLayout = "topo"; p.brollRhythm = "palavra"; p.brollCards = true; p.captionStyle = "minima"; p.hookMode = "off"
        let plan = Director.buildPlan(tr, an, p, vision: vision)
        var tl = TimelineBuilder.build(tr, an, plan, vision: vision, version: "v1")
        let dir = FileManager.default.temporaryDirectory
        let photo = dir.appendingPathComponent("cafe.png")
        try UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).image { c in UIColor.brown.setFill(); c.fill(CGRect(x: 0, y: 0, width: 900, height: 600)); UIColor.white.setFill(); c.fill(CGRect(x: 300, y: 200, width: 300, height: 220)) }.pngData()!.write(to: photo)
        tl.broll = [BrollItem(file: "", kind: "word", text: "café", outStart: 2.4, outEnd: 2.8, query: "CAFÉ", provider: "IRIX", credit: "", page: ""),
                    BrollItem(file: Broll.prepareImage(photo.path), kind: "image", outStart: 2.8, outEnd: 3.6, query: "café", provider: "teste", credit: "", page: ""),
                    BrollItem(file: "", kind: "word", text: "planeta", outStart: 3.6, outEnd: 4.0, query: "PLANETA", provider: "IRIX", credit: "", page: ""),
                    BrollItem(file: src.path, srcIn: 0.5, kind: "video", outStart: 4.0, outEnd: 4.8, query: "terra", provider: "teste", credit: "", page: "")]
        let pv = plan
        TimelineBuilder.bandPush(&tl, vision: vision)
        print("PUSH", tl.broll.map { $0.push ?? 0 })
        XCTAssertTrue(tl.broll.allSatisfy { ($0.push ?? 0) > 0 })
        tl.sfx = SFXPlanner.plan(tr, an, pv, tl)
        print("TOPO band=\(tl.brollBand) capStyle=\(tl.captionStyle) capY=\(tl.captionPos.y ?? -1) caps=\(tl.captions.map(\.text)) sfx=\(tl.sfx.map(\.kind))")
        XCTAssertEqual(tl.captionStyle, "minima")
        let source = try await AudioEngine.readSource(src)
        let audioURL = dir.appendingPathComponent("a_\(UUID().uuidString).caf")
        _ = try AudioEngine.render(tl, source: source, to: audioURL)
        let out = dir.appendingPathComponent("topo_\(UUID().uuidString).mp4")
        let finalTl = try await VideoRenderer.export(tl, source: src, audio: audioURL, to: out) { _ in }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        gen.maximumSize = CGSize(width: 270, height: 480)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        for (name, tt) in [("cartao", 2.65), ("foto", 3.3), ("video", 4.5), ("legenda", 1.2)] where tt < finalTl.duration {
            let (img, _) = try await gen.image(at: CMTime(seconds: tt, preferredTimescale: 600))
            print("FRAME_topo_\(name)_BEGIN" + UIImage(cgImage: img).jpegData(compressionQuality: 0.6)!.base64EncodedString() + "FRAME_END")
        }
    }

    func testProjectsPresetsPostVersus() {
        // opções antigas sem os campos novos continuam abrindo
        let old = #"{"style":"B","captions":true}"#.data(using: .utf8)!
        let p = EditParams.lenient(old)
        XCTAssertEqual(p?.style, "B"); XCTAssertEqual(p?.brollLayout, "full")
        var q = EditParams(); q.style = "A"; q.hookSid = 3; q.brollLayout = "topo"
        Presets.save("teste", q)
        XCTAssertEqual(Presets.params("teste")?.brollLayout, "topo")
        XCTAssertNil(Presets.params("teste")?.hookSid)
        Presets.delete("teste")
        // projeto salvo e lido de volta
        let tr = transcript(), an = analysis(tr)
        let plan = Director.buildPlan(tr, an, EditParams(), vision: nil)
        let tl = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1")
        let sp = SavedProject(id: "teste_proj", created: Date(), updated: Date(), title: "t", sourceFile: "original.mov", sourceDuration: tr.duration, transcript: tr, analysis: an,
                              vision: nil, burnedText: false, analysisNote: "", params: try! JSONEncoder().encode(EditParams()),
                              versions: [SavedVersion(id: "v1", label: "v1", file: "x.mp4", summary: "", decisions: plan.decisions, timeline: tl, params: try! JSONEncoder().encode(EditParams()),
                                                      duration: tl.duration, notes: [], autoFixes: [], qa: [QACheck(name: "a", criterion: "b", measured: "c", passed: true)])])
        ProjectStore.save(sp)
        XCTAssertEqual(ProjectStore.load("teste_proj")?.versions.first?.timeline.clips.count, tl.clips.count)
        XCTAssertTrue(ProjectStore.list().contains { $0.id == "teste_proj" })
        ProjectStore.delete("teste_proj")
        // texto do post
        let v = VersionInfo(id: "v1", label: "", url: URL(fileURLWithPath: "/tmp/x.mp4"), summary: "", decisions: [], timeline: tl, plan: plan, params: EditParams(), duration: tl.duration, notes: [])
        let post = PostText.heuristic(tr, an, v)
        print("POST", post)
        XCTAssertTrue(post.contains("#"))
        // cartão A ou B
        XCTAssertNotNil(FrameRenderer.versusCard("ChatGPT", "Claude", "", "", size: CGSize(width: 1080, height: 800)))
    }

    func testCreationTools() {
        let r = ScriptBuilder.make(format: "lista", topic: "treino em jejum", points: ["beba água", "comece leve", "coma depois"], audience: "", cta: 0, seed: 1)
        print("ROTEIRO", r)
        XCTAssertTrue(r.contains("beba água") && r.contains("Salva"))
        XCTAssertEqual(CaptionExtras.emoji(for: "o treino de hoje"), "💪")
        let tr = transcript(), an = analysis(tr)
        var p = EditParams(); p.captionEmojis = true; p.captionKeywords = true
        let tl = TimelineBuilder.build(tr, an, Director.buildPlan(tr, an, p, vision: nil), vision: nil, version: "v1")
        print("LEGENDAS", tl.captions.map { "\($0.text) \($0.emoji ?? "") \($0.words.filter(\.key).map(\.text))" })
        XCTAssertTrue(tl.captions.contains { $0.words.contains(where: \.key) })
        XCTAssertNotNil(CaptionRenderer(tl).overlay(at: tl.captions[1].outStart + 0.2))
        // vento: ronco grave forte é detectado; voz limpa não
        let n = 48000 * 4
        var windy = [Float](repeating: 0, count: n), clean = windy
        var lp: Float = 0
        for i in 0..<n {
            lp = 0.995 * lp + 0.05 * Float.random(in: -1...1)
            windy[i] = 0.6 * lp + 0.05 * sinf(Float(i) * 2 * .pi * 440 / 48000)
            clean[i] = 0.1 * sinf(Float(i) * 2 * .pi * 440 / 48000) + 0.05 * sinf(Float(i) * 2 * .pi * 1200 / 48000)
        }
        XCTAssertTrue(AudioEngine.detectWind([windy, windy]))
        XCTAssertFalse(AudioEngine.detectWind([clean, clean]))
        var w2 = [windy, windy]
        AudioEngine.reduceWind(&w2)
        let before = windy.map { $0 * $0 }.reduce(0, +), after = w2[0].map { $0 * $0 }.reduce(0, +)
        print("VENTO energia", before, after)
        XCTAssertLessThan(after, before * 0.5)
        XCTAssertEqual(CoverMaker.bestTimes(nil, duration: 20).count, 4)
    }

    func testLLMClientSetup() async {
        let s = IrixSettings()
        s.appleAI = false
        s.llmProvider = "auto"; s.geminiKey = "x"; s.groqKey = "y"
        XCTAssertEqual(s.llm?.providers.map(\.name), ["Gemini", "Groq"])
        s.geminiKey = ""
        XCTAssertEqual(s.llm?.providers.map(\.name), ["Groq"])
        s.groqKey = ""; s.llmProvider = "auto"
        XCTAssertNil(s.llm)
        s.appleAI = true
        print("IA do iPhone:", LLMClient.appleStatus)
        if LLMClient.appleAvailable {
            XCTAssertEqual(s.llm?.providers.map(\.name), ["IA do iPhone"])
            do {
                let j = try await LLMClient(providers: [.apple]).completeJSON(system: "Você cria títulos curtos para vídeos.", user: "Tema: beber água. Responda {\"titulo\": \"...\"}")
                print("IA do iPhone respondeu:", j)
            } catch { print("IA do iPhone falhou:", error.localizedDescription) }
        }
    }

    func testTeleprompterFilters() {
        let img = CIImage(color: CIColor(red: 0.5, green: 0.3, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1920))
        let ctx = CIContext()
        for (f, _) in Prompter.filters {
            let out = CameraEngine.applyFilter(img, f, img.extent)
            XCTAssertEqual(out.extent, img.extent, f)
            XCTAssertNotNil(ctx.createCGImage(out, from: CGRect(x: 0, y: 0, width: 108, height: 192)), f)
        }
    }

    func testStoriesSemIA() {
        for st in StoryKit.styles.map(\.id) {
            let l = StoryKit.make(activity: "Treino", detail: "perna", style: st, count: 3, seed: 1)
            XCTAssertEqual(l.count, 3, st)
            XCTAssertTrue(l[0].text.lowercased().contains("treino"), st)
            XCTAssertTrue(l.allSatisfy { $0.text.split(separator: " ").count <= 30 }, st)
        }
        XCTAssertEqual(StoryKit.make(activity: "", detail: "", style: "x", count: 9, seed: 0).count, 4)
    }

    func testAudioImagesVideo() async throws {
        // áudio de 6 s: fala (tom) com pausas em 1,8 s e 4,1 s
        let tmp = FileManager.default.temporaryDirectory
        let aURL = tmp.appendingPathComponent("teste_audio.caf")
        try? FileManager.default.removeItem(at: aURL)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let file = try AVAudioFile(forWriting: aURL, settings: fmt.settings)
        let n = 44100 * 6
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
        buf.frameLength = AVAudioFrameCount(n)
        for i in 0..<n {
            let t = Double(i) / 44100
            let silent = (t > 1.7 && t < 2.0) || (t > 4.0 && t < 4.3)
            buf.floatChannelData![0][i] = silent ? 0 : Float(0.3 * sin(2 * .pi * 220 * t))
        }
        try file.write(from: buf)
        // 3 imagens: em pé, deitada e quadrada
        var imgs: [String] = []
        for (k, sz) in [CGSize(width: 900, height: 1600), CGSize(width: 1600, height: 900), CGSize(width: 1000, height: 1000)].enumerated() {
            let ui = UIGraphicsImageRenderer(size: sz).image { c in
                UIColor(hue: CGFloat(k) / 3, saturation: 0.8, brightness: 0.9, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: sz))
                UIColor.white.setFill(); c.fill(CGRect(x: sz.width * 0.4, y: sz.height * 0.4, width: sz.width * 0.2, height: sz.height * 0.2))
            }
            let u = tmp.appendingPathComponent("teste_img\(k).jpg")
            try ui.jpegData(compressionQuality: 0.9)!.write(to: u)
            imgs.append(u.path)
        }
        let an = try await AudioAnalysis.load(from: aURL)
        let st = Slideshow.starts(count: 3, duration: 6, audio: an)
        XCTAssertEqual(st.count, 3)
        XCTAssertEqual(st[1], 1.85, accuracy: 0.25, "troca na pausa")
        XCTAssertEqual(st[2], 4.15, accuracy: 0.25, "troca na pausa")
        let out = try await Slideshow.make(audio: aURL, images: imgs, fit: true)
        let asset = AVURLAsset(url: out)
        let d = try await asset.load(.duration).seconds
        XCTAssertEqual(d, 6, accuracy: 0.3)
        let vt = try await asset.loadTracks(withMediaType: .video).first!
        let size = try await vt.load(.naturalSize)
        XCTAssertEqual(size.width, 1080); XCTAssertEqual(size.height, 1920)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertFalse(audioTracks.isEmpty)
        // quadro da foto deitada (inteira sobre fundo desfocado)
        let gen = AVAssetImageGenerator(asset: asset); gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        let (cg, _) = try await gen.image(at: CMTime(seconds: 3, preferredTimescale: 600))
        let small = UIGraphicsImageRenderer(size: CGSize(width: 270, height: 480)).image { _ in UIImage(cgImage: cg).draw(in: CGRect(x: 0, y: 0, width: 270, height: 480)) }
        print("FRAME_slides_BEGIN" + small.jpegData(compressionQuality: 0.6)!.base64EncodedString() + "\nFRAME_END")
    }

    func testMotionCards() throws {
        var tl = Timeline(sourceWidth: 1080, sourceHeight: 1920, width: 1080, height: 1920, fps: 30, clips: [])
        tl.cards = [
            MotionCard(kind: "titulo", start: 0, end: 4, title: "Nível de edição das IAs", highlight: "IAs", sub: "feito no iPhone", tag: "HOJE", icon: MotionCards.symbol("ia")),
            MotionCard(kind: "numero", start: 5, end: 9, title: "milhares", sub: "de reais", top: "gastava", tag: "ANTES", icon: MotionCards.symbol("dinheiro")),
            MotionCard(kind: "lista", start: 10, end: 15, title: "o que muda", items: ["Animações", "Nível de edição", "Efeito sonoro"], icon: MotionCards.symbol("animacao")),
            MotionCard(kind: "comando", start: 16, end: 20, title: "troca minha roupa por um smoking", icon: "sparkles"),
            MotionCard(kind: "icone", start: 21, end: 25, title: "Custo mínimo", highlight: "mínimo", icon: MotionCards.symbol("dinheiro")),
        ]
        let r = CardRenderer(tl)
        XCTAssertFalse(r.isEmpty)
        XCTAssertNil(r.overlay(at: 4.5))
        let ctx = CIContext()
        var tiles: [UIImage] = []
        for t in [0.15, 3.5, 7.9, 14.5, 16.6, 19.5, 24] {
            let ov = try XCTUnwrap(r.overlay(at: t))
            let bg = CIImage(color: CIColor(red: 0.35, green: 0.4, blue: 0.45)).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1920))
            let img = ov.composited(over: bg).cropped(to: CGRect(x: 0, y: 1920 * 0.6, width: 1080, height: 1920 * 0.4))
            let cg = try XCTUnwrap(ctx.createCGImage(img, from: img.extent))
            tiles.append(UIImage(cgImage: cg))
        }
        let tw: CGFloat = 360, th: CGFloat = 256
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: tw * 2, height: th * 4)).image { _ in
            for (k, im) in tiles.enumerated() { im.draw(in: CGRect(x: CGFloat(k % 2) * tw, y: CGFloat(k / 2) * th, width: tw, height: th)) }
        }
        print("FRAME_cards_BEGIN" + sheet.jpegData(compressionQuality: 0.7)!.base64EncodedString() + "\nFRAME_END")
        let rr = MotionCards.rules([Sentence(id: 0, text: "Eu gastava 5 mil reais por mês", start: 0, end: 2, wordIdx: []), Sentence(id: 1, text: "Hoje faço tudo com inteligência artificial", start: 2, end: 4, wordIdx: [], score: 2)])
        XCTAssertTrue(rr.contains { $0.1.kind == "numero" && $0.1.title.contains("5") })
    }

    func testFxAndNewCards() throws {
        var tl = Timeline(sourceWidth: 1080, sourceHeight: 1920, width: 1080, height: 1920, fps: 30, clips: [])
        tl.cards = [
            MotionCard(kind: "grafico", start: 0, end: 5, title: "Meus Reels mais vistos", items: ["Papai: 2,3 mi", "Duelo: 512 mil", "7 vezes: 369 mil", "Ao vivo: 302 mil", "3D: 141 mil"]),
            MotionCard(kind: "checklist", start: 6, end: 11, title: "O IRIX está editando", items: ["Achou o seu rosto", "Recortou você do fundo", "Corrigiu a cor", "Renderizou em Full HD"]),
            MotionCard(kind: "editor", start: 12, end: 17, title: "IRIX renderiza"),
            MotionCard(kind: "holofote", start: 18, end: 22, title: "Edit IA"),
            MotionCard(kind: "documentario", start: 23, end: 27, highlight: "zero apps.", sub: "Uma série de IA sem código", items: ["Um vídeo.", "7 efeitos.", "Zero apps."]),
            MotionCard(kind: "vidro", start: 28, end: 32, title: "7", sub: "Reels mais vistos", items: ["Visualizações: 2,3 mi", "Agora: editando", "HD"]),
            MotionCard(kind: "orbita", start: 33, end: 37, items: ["Editor", "Vídeo", "Legenda", "Áudio", "Capa"]),
        ]
        let cr = CardRenderer(tl), fr = FxRenderer(tl)
        XCTAssertFalse(fr.isEmpty)
        let ctx = CIContext()
        let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let bg = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0, y: 1920),
                                                                  "inputColor0": CIColor(red: 0.3, green: 0.25, blue: 0.2), "inputColor1": CIColor(red: 0.55, green: 0.6, blue: 0.65)])!.outputImage!.cropped(to: frame)
        var tiles: [UIImage] = []
        for t in [4.0, 10.5, 15.0, 20.0, 26.5, 31.0, 35.0, 18.25] {
            var img = bg
            if fr.active(t) { img = fr.apply(img, t: t) }
            if let ov = cr.overlay(at: t) { img = ov.composited(over: img) }
            let cg = try XCTUnwrap(ctx.createCGImage(img, from: frame))
            tiles.append(UIImage(cgImage: cg))
        }
        let tw: CGFloat = 180, th: CGFloat = 320
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: tw * 4, height: th * 2)).image { _ in
            for (k, im) in tiles.enumerated() { im.draw(in: CGRect(x: CGFloat(k % 4) * tw, y: CGFloat(k / 4) * th, width: tw, height: th)) }
        }
        print("FRAME_fx_BEGIN" + sheet.jpegData(compressionQuality: 0.7)!.base64EncodedString() + "\nFRAME_END")
        let d = MotionCards.chartData(["A: 2,3 mi", "B: 512 mil", "C: 80"])
        XCTAssertEqual(d[0].1, 2_300_000, accuracy: 1); XCTAssertEqual(d[1].1, 512_000, accuracy: 1)
    }

    func testLiveUI() throws {
        var tl = Timeline(sourceWidth: 1080, sourceHeight: 1920, width: 1080, height: 1920, fps: 30, clips: [])
        tl.liveHud = true
        tl.cards = [
            MotionCard(kind: "ui_prompt", start: 0, end: 5, title: "edita esse vídeo", items: ["APENAS", "1", "PROMPT"]),
            MotionCard(kind: "ui_analise", start: 6, end: 11, top: "102.4|57.0|29|7|22"),
            MotionCard(kind: "ui_chat", start: 12, end: 17, title: "edita esse vídeo pra mim"),
            MotionCard(kind: "ui_audio", start: 18, end: 22),
            MotionCard(kind: "ui_conteudo", start: 23, end: 27),
            MotionCard(kind: "ui_camadas", start: 28, end: 32),
            MotionCard(kind: "frase", start: 33, end: 36, title: "Ela trocou o editor por um arquivo no Claude."),
            MotionCard(kind: "notificacao", start: 37, end: 40, title: "Dr Dorval", sub: "Não estou conseguindo fazer conteúdo"),
        ]
        let r = LiveUIRenderer(tl)
        XCTAssertFalse(r.isEmpty)
        let ctx = CIContext()
        let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let bg = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 1080, y: 1920),
                                                                  "inputColor0": CIColor(red: 0.5, green: 0.42, blue: 0.35), "inputColor1": CIColor(red: 0.2, green: 0.45, blue: 0.3)])!.outputImage!.cropped(to: frame)
        var tiles: [UIImage] = []
        for t in [3.4, 4.7, 10.5, 15.5, 20.5, 26.0, 31.0, 35.0, 38.5, 0.25] {
            let img = r.apply(bg, t: t)
            tiles.append(UIImage(cgImage: try XCTUnwrap(ctx.createCGImage(img, from: frame))))
        }
        let tw: CGFloat = 180, th: CGFloat = 320
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: tw * 5, height: th * 2)).image { _ in
            for (k, im) in tiles.enumerated() { im.draw(in: CGRect(x: CGFloat(k % 5) * tw, y: CGFloat(k / 5) * th, width: tw, height: th)) }
        }
        print("FRAME_live_BEGIN" + sheet.jpegData(compressionQuality: 0.75)!.base64EncodedString() + "\nFRAME_END")
    }

    func testOverlays() throws {
        var tl = Timeline(sourceWidth: 1080, sourceHeight: 1920, width: 1080, height: 1920, fps: 30, clips: [])
        tl.cards = [
            MotionCard(kind: "antes_depois", start: 0, end: 4, title: "editado"),
            MotionCard(kind: "riscado", start: 5, end: 8, title: "já vou editar esse vídeo"),
            MotionCard(kind: "apps", start: 9, end: 12, items: ["ChatGPT", "Claude", "CapCut", "Premiere"]),
            MotionCard(kind: "proibido", start: 13, end: 16, items: ["Claude", "ChatGPT"]),
            MotionCard(kind: "cta", start: 17, end: 21, title: "Saiba mais", sub: "aqui"),
            MotionCard(kind: "preco", start: 22, end: 25, title: "R$ 37", sub: "R$ 97"),
            MotionCard(kind: "selo", start: 26, end: 29, title: "30", sub: "dias"),
            MotionCard(kind: "objeto", start: 30, end: 33, sub: "R$ 0,00", icon: "wallet.bifold.fill"),
            MotionCard(kind: "circulo", start: 34, end: 37),
        ]
        let r = OverlayRenderer(tl)
        XCTAssertFalse(r.isEmpty)
        let ctx = CIContext()
        let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let edited = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 1080, y: 1920),
                                                                      "inputColor0": CIColor(red: 0.6, green: 0.35, blue: 0.2), "inputColor1": CIColor(red: 0.15, green: 0.4, blue: 0.55)])!.outputImage!.cropped(to: frame)
        let raw = edited.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.2])
        var tiles: [UIImage] = []
        for t in [3.0, 7.5, 11.5, 15.5, 18.0, 20.0, 24.0, 28.0, 32.0, 36.0] {
            let img = r.apply(edited, raw: raw, t: t)
            tiles.append(UIImage(cgImage: try XCTUnwrap(ctx.createCGImage(img, from: frame))))
        }
        let tw: CGFloat = 180, th: CGFloat = 320
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: tw * 5, height: th * 2)).image { _ in
            for (k, im) in tiles.enumerated() { im.draw(in: CGRect(x: CGFloat(k % 5) * tw, y: CGFloat(k / 5) * th, width: tw, height: th)) }
        }
        print("FRAME_ov_BEGIN" + sheet.jpegData(compressionQuality: 0.75)!.base64EncodedString() + "\nFRAME_END")
        // galeria de legendas desenha todos os estilos
        for (id, _) in CaptionGallerySheet.styles { XCTAssertGreaterThan(CaptionGallerySheet.preview(id, "amarelo").size.width, 10, id) }
    }

    /// os 12 modelos do banco de legendas desenhados na galeria (conferência visual)
    @MainActor func testCaptionTemplates() {
        var imgs: [UIImage] = []
        for id in CaptionRenderer.templateOrder { imgs.append(CaptionGallerySheet.preview(id, "amarelo")) }
        XCTAssertEqual(imgs.count, CaptionRenderer.templateOrder.count)
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 1800)).image { _ in
            for (i, im) in imgs.enumerated() { im.draw(in: CGRect(x: CGFloat(i % 2) * 360, y: CGFloat(i / 2) * 300, width: 360, height: 300)) }
        }
        print("FRAME_modelos_BEGIN" + sheet.jpegData(compressionQuality: 0.7)!.base64EncodedString() + "FRAME_END")
    }

    /// montagem do dia: 3 takes viram 1 vídeo com dissolve e as camadas de documentário
    func testMontage() async throws {
        var urls: [URL] = []
        for d in [4.0, 5.0, 6.0] { urls.append(try await makeVideo(duration: d)) }
        let takes = await Montage.analyze(urls, listen: false) { _, _ in }
        XCTAssertEqual(takes.count, 3)
        XCTAssertTrue(takes.allSatisfy { !$0.samples.isEmpty })
        var o = Montage.Options(); o.target = 9; o.title = "A cirurgia"; o.subtitle = "Parte 2"; o.ending = "Continua na Parte 3: depois da cirurgia"
        let (chosen, notes) = await Montage.choose(takes, o)
        print("MONTAGEM notas:", notes, chosen.map { String(format: "%.1f-%.1f", $0.a, $0.b) })
        XCTAssertGreaterThanOrEqual(chosen.count, 2)
        var plan = await Montage.organize(chosen, o, llm: nil, notes: notes)
        plan.chapters = [Montage.Chapter(index: 0, title: "A CHEGADA"), Montage.Chapter(index: 1, title: "A SALA")]
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("montagem_teste.mov")
        let cards = try await Montage.render(plan, o, to: out) { _ in }
        let dur = try await AVURLAsset(url: out).load(.duration).seconds
        let expected = chosen.reduce(0) { $0 + $1.b - $1.a } - 0.45 * Double(chosen.count - 1)
        print("MONTAGEM duração:", dur, "esperado ~", expected, "camadas:", cards.map(\.kind))
        XCTAssertEqual(dur, expected, accuracy: 0.6)
        XCTAssertTrue(cards.contains { $0.kind == "st_look" })
        XCTAssertTrue(cards.contains { $0.kind == "st_capitulo" && $0.title == "A SALA" })
        XCTAssertTrue(cards.contains { $0.kind == "st_fim" && $0.highlight == "Parte 3" })
        // quadro com as camadas (relógio, capítulo, abertura e fim) sobre o vídeo montado
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out)); gen.appliesPreferredTrackTransform = true
        let cg = try await gen.image(at: CMTime(seconds: 1.5, preferredTimescale: 600)).image
        var tl = Timeline(sourceWidth: 1080, sourceHeight: 1920, width: 1080, height: 1920, fps: 30, clips: [])
        var hora = MotionCard(kind: "st_hora", start: 0, end: 10, push: 0); hora.title = "08:00"
        var cap = MotionCard(kind: "st_capitulo", start: 0, end: 10, push: 0); cap.title = "A SALA"; cap.tag = "04"
        var fim = MotionCard(kind: "st_fim", start: 0, end: 10, push: 0); fim.title = "Continua na Parte 3: depois da cirurgia"; fim.highlight = "Parte 3"
        tl.cards = [MotionCard(kind: "st_look", start: 0, end: 10, push: 0), hora, cap, fim]
        let r = StyleFxRenderer(tl)
        let base = CIImage(cgImage: cg)
        let img = r.apply(base.transformed(by: CGAffineTransform(scaleX: 1080 / base.extent.width, y: 1920 / base.extent.height)), t: 2)
        let ctx = CIContext()
        let shot = ctx.createCGImage(img, from: CGRect(x: 0, y: 0, width: 1080, height: 1920))!
        let ui = UIGraphicsImageRenderer(size: CGSize(width: 405, height: 720)).image { _ in UIImage(cgImage: shot).draw(in: CGRect(x: 0, y: 0, width: 405, height: 720)) }
        print("FRAME_montagem_BEGIN" + ui.jpegData(compressionQuality: 0.7)!.base64EncodedString() + "FRAME_END")
    }

    /// excluir um trecho na timeline e salvar: o trecho não pode voltar no vídeo novo
    func testTimelineDeleteSticks() {
        let tr = transcript()
        let an = analysis(tr)
        let sr = 16000.0
        var samples = [Float](repeating: 0.0005, count: Int((tr.duration + 1) * sr))
        for w in tr.words { for k in Int(w.start * sr)..<min(samples.count, Int(w.end * sr)) { samples[k] = Float(0.3 * sin(Double(k) * 0.09)) } }
        for (label, cfg) in [("padrao", { (p: inout EditParams) in }), ("melhor_parte", { (p: inout EditParams) in p.retakesStrict = true }),
                             ("sem_gancho", { (p: inout EditParams) in p.hookMode = "off" }), ("inteiro", { (p: inout EditParams) in p.cutMode = "inteiro" })] as [(String, (inout EditParams) -> Void)] {
            var p = EditParams(); cfg(&p)
            func make(_ p: EditParams) -> Timeline {
                let plan = Director.buildPlan(tr, an, p, vision: nil)
                var t = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1")
                _ = QA.prefix(tr, an, plan, &t, samples: samples, sr: sr, vision: nil)
                return t
            }
            let tl1 = make(p)
            let starts = tl1.clipOutStarts()
            // apaga o trecho do meio (como a timeline: entre dois cortes) e depois um pedaço de dentro de outro trecho
            let k = min(tl1.clips.count - 1, max(tl1.clips.firstIndex { $0.label != "teaser" } ?? 0, tl1.clips.count / 2))
            var a = starts[k], b = starts[k] + tl1.clips[k].duration
            if tl1.clips.count == 1 { a = tl1.duration * 0.4; b = tl1.duration * 0.6 }
            let gone = tr.words.indices.filter { i in
                let mid = (tr.words[i].start + tr.words[i].end) / 2
                return zip(tl1.clips, starts).contains { c, o in c.srcIn <= mid && mid <= c.srcOut && o + (mid - c.srcIn) > a + 0.02 && o + (mid - c.srcIn) < b - 0.02 }
            }
            let (drops, gaps) = Studio.manualCut(tl1, tr.words, a, b)
            var p2 = p; p2.dropRanges += drops; p2.cutGaps += gaps
            let tl2 = make(p2)
            let back = gone.filter { i in let mid = (tr.words[i].start + tr.words[i].end) / 2; return tl2.clips.contains { $0.label != "teaser" && $0.srcIn <= mid && mid <= $0.srcOut } }
            print("TIMELINE_DEL", label, String(format: "%.2f→%.2f apagado %.2f-%.2f", tl1.duration, tl2.duration, a, b), "palavras:", gone.map { tr.words[$0].text }, "voltaram:", back.map { tr.words[$0].text }, "drops", drops, "gaps", gaps)
            XCTAssertTrue(back.isEmpty, "\(label): palavras apagadas voltaram: \(back.map { tr.words[$0].text })")
            XCTAssertLessThan(tl2.duration, tl1.duration - 0.6 * (b - a), "\(label): o vídeo não encurtou")
        }
    }

    /// estilo Diário: selo tirado da fala, ilustrações nas palavras certas e os quadros de cada cena
    func testDiary() async {
        let lbl = DiaryPlanner.seriesFromSpeech("Hoje é o terceiro dia depois da minha cirurgia e eu preciso te contar")
        print("DIARIO selo", lbl as Any)
        XCTAssertEqual(lbl?.0, "3º DIA"); XCTAssertEqual(lbl?.1, "PÓS-CIRURGIA")
        let text = "Hoje é o terceiro dia depois da minha cirurgia. Ontem foi uma montanha russa, de manhã eu consegui treinar tranquilo. Mas a tarde a luz ficou super sensível e eu precisei me esconder no quarto trancado. Fiquei dormindo. Hoje a queimação passou de vez, a visão está meio borrada, mas a luz não incomoda mais. Então eu estou procurando bastante sombra. Na hora do almoço estou numa confraternização. A recuperação não segue uma linha reta, tem dias bons e dias difíceis. Colírio no horário, nada de esforço e cuidado com o sol. Salva esse vídeo e me segue."
        var ws: [Word] = []; var t = 0.3
        for w in text.split(separator: " ") { let d = 0.18 + 0.03 * Double(w.count); ws.append(Word(text: String(w), start: t, end: t + d)); t += d + (w.hasSuffix(".") ? 0.5 : 0.06) }
        let tr = Transcript(words: ws, duration: t + 0.5)
        let an = analysis(tr)
        var p = EditParams(); DiaryPlanner.applyPreset(&p)
        let plan = Director.buildPlan(tr, an, p, vision: nil)
        let tl = TimelineBuilder.build(tr, an, plan, vision: nil, version: "v1")
        var log: [String] = []
        let cards = await DiaryPlanner.plan(tr, an, tl, p, llm: nil, log: &log)
        print("DIARIO cartões", cards.map { "\($0.kind):\($0.icon) \(String(format: "%.1f-%.1f", $0.start, $0.end))" }, log)
        XCTAssertTrue(cards.contains { $0.kind == "st_serie" })
        XCTAssertTrue(cards.contains { $0.kind == "st_il" })
        XCTAssertTrue(cards.contains { $0.kind == "st_borrado" })
        XCTAssertTrue(cards.contains { $0.kind == "st_cta" })
        // quadros: cada ilustração + selo, legenda e pílula sobre uma "pessoa"
        let W = 540, H = 960
        let base = CIImage(color: CIColor(red: 0.45, green: 0.5, blue: 0.4)).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
            .applyingFilter("CIVignetteEffect", parameters: [kCIInputCenterKey: CIVector(x: 270, y: 600), kCIInputRadiusKey: 400, kCIInputIntensityKey: 1])
        var shots: [UIImage] = []
        let ctx = CIContext()
        for sc in DiaryPlanner.scenes.map(\.id) + ["_serie", "_borrado"] {
            var tl2 = Timeline(sourceWidth: W, sourceHeight: H, width: W, height: H, fps: 30, clips: [])
            var c = MotionCard(kind: "st_il", start: 0, end: 3, push: 0); c.icon = sc
            if sc == "_serie" {
                c = MotionCard(kind: "st_serie", start: 0, end: 4, push: 0); c.highlight = "3º DIA"; c.title = "PÓS-CIRURGIA"; c.icon = "👁"
                var cta = MotionCard(kind: "st_cta", start: 0, end: 4, push: 0); cta.title = "Comenta sua dúvida"; cta.sub = "Salva"
                tl2.cards = [c, cta]
            } else if sc == "_borrado" { tl2.cards = [MotionCard(kind: "st_borrado", start: 0, end: 3, push: 0)] }
            else { tl2.cards = [c] }
            let img = StyleFxRenderer(tl2).apply(base, t: 1.6)
            let cg = ctx.createCGImage(img, from: CGRect(x: 0, y: 0, width: W, height: H))!
            shots.append(UIImage(cgImage: cg))
        }
        let cols = 6, tw: CGFloat = 180, th: CGFloat = 320
        let rows = (shots.count + cols - 1) / cols
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: tw * CGFloat(cols), height: th * CGFloat(rows))).image { _ in
            for (i, s) in shots.enumerated() { s.draw(in: CGRect(x: CGFloat(i % cols) * tw, y: CGFloat(i / cols) * th, width: tw, height: th)) }
        }
        print("FRAME_diario_BEGIN" + sheet.jpegData(compressionQuality: 0.7)!.base64EncodedString() + "FRAME_END")
    }

    /// câmera nas mãos 180°: sem mãos, o quadro fica igual; com o giro em andamento, o quadro aparece inclinado
    func testHandCam() {
        let W: CGFloat = 540, H: CGFloat = 960
        let ui = UIGraphicsImageRenderer(size: CGSize(width: W, height: H)).image { _ in
            UIColor(red: 0.2, green: 0.45, blue: 0.7, alpha: 1).setFill(); UIRectFill(CGRect(x: 0, y: 0, width: W, height: H))
            UIColor.white.setFill(); UIBezierPath(ovalIn: CGRect(x: 170, y: 200, width: 200, height: 260)).fill()
            NSAttributedString(string: "EDITTO", attributes: [.font: UIFont.boldSystemFont(ofSize: 90), .foregroundColor: UIColor.yellow]).draw(at: CGPoint(x: 110, y: 600))
        }
        let base = CIImage(cgImage: ui.cgImage!)
        let hc = HandCam()
        let same = hc.apply(base, t: 0)
        XCTAssertEqual(same.extent, base.extent)
        let ctx = CIContext()
        var shots: [UIImage] = []
        // simula o gesto: força uma volta (sem mãos reais no teste)
        hc.debugTarget(0.9, -0.5)
        for k in 0..<6 {
            let o = hc.apply(base, t: 0.1 + Double(k) * 0.12)
            shots.append(UIImage(cgImage: ctx.createCGImage(o, from: base.extent)!))
        }
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: 180 * 6, height: 320)).image { _ in
            for (i, s) in shots.enumerated() { s.draw(in: CGRect(x: CGFloat(i) * 180, y: 0, width: 180, height: 320)) }
        }
        print("FRAME_maos_BEGIN" + sheet.jpegData(compressionQuality: 0.7)!.base64EncodedString() + "FRAME_END")
    }
}

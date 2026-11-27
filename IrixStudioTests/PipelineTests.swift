import XCTest
import AVFoundation
import UIKit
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
        let plan = Director.buildPlan(tr, an, EditParams(), vision: nil)
        let dropped = plan.decisions.filter { $0.action == "drop" }
        XCTAssertGreaterThanOrEqual(dropped.count, 2)
        XCTAssertFalse(plan.order.contains(0))
        var p = EditParams(); p.style = "B"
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

    /// vídeo sintético 720x1280 em retrato (rotação 90°) com tom de áudio
    func makeVideo(duration: Double) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("teste_\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1280, AVVideoHeightKey: 720])
        vIn.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 720, ty: 0)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 1280, kCVPixelBufferHeightKey as String: 720])
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000])
        writer.add(vIn); writer.add(aIn)
        writer.startWriting(); writer.startSession(atSourceTime: .zero)
        // áudio: tom de 220 Hz com pausas a cada segundo; vídeo e áudio intercalados a cada segundo (o gravador exige)
        let sr = 48000.0
        var fmtDesc: CMAudioFormatDescription?
        var asbd = AudioStreamBasicDescription(mSampleRate: sr, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmtDesc)
        let frames = Int(duration * 30)
        let total = Int(duration * sr)
        var frame = 0, pos = 0
        var spins = 0
        while frame < frames || pos < total {
            let tNow = Double(frame) / 30
            if frame < frames && (Double(pos) / sr >= tNow || pos >= total) {
                if !vIn.isReadyForMoreMediaData { spins += 1; if spins > 20000 { break }; Thread.sleep(forTimeInterval: 0.002); continue }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
                CVPixelBufferLockBaseAddress(pb!, [])
                let base = CVPixelBufferGetBaseAddress(pb!)!.assumingMemoryBound(to: UInt8.self)
                let bpr = CVPixelBufferGetBytesPerRow(pb!)
                for y in 0..<720 { for x in 0..<1280 {
                    let o = y * bpr + x * 4
                    let stripe = ((x + frame * 8) / 80) % 2 == 0
                    base[o] = stripe ? 200 : 60; base[o + 1] = UInt8((y * 255) / 720); base[o + 2] = UInt8((x * 255) / 1280); base[o + 3] = 255
                } }
                CVPixelBufferUnlockBaseAddress(pb!, [])
                adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
                frame += 1
            } else if pos < total {
                if !aIn.isReadyForMoreMediaData { spins += 1; if spins > 20000 { break }; Thread.sleep(forTimeInterval: 0.002); continue }
                let n = min(4800, total - pos)
                var samples = [Float](repeating: 0, count: n)
                for k in 0..<n { let t = Double(pos + k) / sr; samples[k] = t.truncatingRemainder(dividingBy: 1) < 0.7 ? Float(0.3 * sin(2 * .pi * 220 * t)) : 0 }
                var block: CMBlockBuffer?
                CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 4, flags: 0, blockBufferOut: &block)
                samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: n * 4) }
                var sb: CMSampleBuffer?
                CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: fmtDesc!, sampleCount: n, presentationTimeStamp: CMTime(value: CMTimeValue(pos), timescale: CMTimeScale(sr)), packetDescriptions: nil, sampleBufferOut: &sb)
                aIn.append(sb!)
                pos += n
            } else { break }
        }
        XCTAssertLessThan(spins, 20000, "gravador travou")
        vIn.markAsFinished()
        aIn.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "")
        return url
    }

    func testFullRender() async throws {
        let tr = transcript()
        let src = try await makeVideo(duration: tr.duration)
        var an = analysis(tr)
        let (vd, vi) = try await VisionAnalyzer.analyze(url: src) { _ in }
        XCTAssertEqual(vi.width, 720); XCTAssertEqual(vi.height, 1280)
        an.visual = vi
        // rosto falso no centro para testar recorte, zoom e posição da legenda
        var vision = vd
        for i in vision.frames.indices { vision.frames[i].face = [0.5, 0.35, 0.3, 0.2, 0.9] }
        var p = EditParams(); p.style = "A"; p.hookTitle = true; p.sfx = "on"
        let plan = Director.buildPlan(tr, an, p, vision: vision)
        var tl = TimelineBuilder.build(tr, an, plan, vision: vision, version: "v1")
        tl.sfx = SFXPlanner.plan(tr, an, plan, tl)
        tl.title = HookTitle.place(tl, plan, an, vision: vision)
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
        let ev = finalTl.captions.count > 2 ? finalTl.captions[2] : finalTl.captions[0]
        for (name, t) in [("inicio", 0.5), ("legenda", (ev.outStart + ev.outEnd) / 2)] {
            let (img, _) = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
            let data = UIImage(cgImage: img).jpegData(compressionQuality: 0.6)!
            print("FRAME_\(name)_BEGIN" + data.base64EncodedString() + "FRAME_END")
        }
    }
}

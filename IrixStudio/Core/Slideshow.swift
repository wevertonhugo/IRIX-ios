import Foundation
import AVFoundation
import UIKit
import CoreImage

/// Áudio + imagens → vídeo narrado. O tempo de cada imagem sai do tempo do áudio,
/// e cada troca cai na pausa mais próxima da fala (nunca no meio de uma palavra).
enum Slideshow {
    static let W = 1080, H = 1920
    static let fade = 0.3

    /// início de cada imagem (segundos); a primeira começa em 0
    static func starts(count n: Int, duration d: Double, audio: AudioAnalysis?) -> [Double] {
        guard n > 1, d > 0 else { return [0] }
        let step = d / Double(n)
        var out: [Double] = [0]
        for i in 1..<n {
            let target = step * Double(i)
            let win = min(1.0, step * 0.35)
            let lo = max(out.last! + max(1.0, step * 0.4), target - win)
            let hi = min(d - 0.8, target + win)
            var t = target
            if let a = audio, hi > lo { t = a.quietestPoint(lo, hi) }
            out.append(min(max(t, out.last! + 0.5), d))
        }
        return out
    }

    /// imagem pronta para o quadro (10% maior que a tela, para o zoom lento):
    /// fotos em pé preenchem a tela; fotos deitadas/quadradas aparecem inteiras sobre o próprio fundo desfocado
    static func plate(_ path: String, fit: Bool) -> CGImage? {
        guard let ui = UIImage(contentsOfFile: path) else { return nil }
        let P = CGSize(width: Double(W) * 1.1, height: Double(H) * 1.1)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let src = ui.size
        guard src.width > 1, src.height > 1 else { return nil }
        let aspect = src.width / src.height
        let wholeImage = fit && aspect > 0.7
        let fill = max(P.width / src.width, P.height / src.height)
        let fillRect = CGRect(x: (P.width - src.width * fill) / 2, y: (P.height - src.height * fill) / 2, width: src.width * fill, height: src.height * fill)
        var blurred: UIImage? = nil
        if wholeImage {
            let small = UIGraphicsImageRenderer(size: CGSize(width: P.width / 6, height: P.height / 6), format: fmt).image { _ in
                ui.draw(in: CGRect(x: fillRect.minX / 6, y: fillRect.minY / 6, width: fillRect.width / 6, height: fillRect.height / 6))
            }
            if let ci = CIImage(image: small) {
                let b = ci.clampedToExtent().applyingGaussianBlur(sigma: 12).cropped(to: ci.extent)
                    .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.12, kCIInputSaturationKey: 1.1])
                if let cg = CIContext().createCGImage(b, from: ci.extent) { blurred = UIImage(cgImage: cg) }
            }
        }
        return UIGraphicsImageRenderer(size: P, format: fmt).image { _ in
            if wholeImage {
                (blurred ?? ui).draw(in: blurred == nil ? fillRect : CGRect(origin: .zero, size: P))
                let fitS = min(P.width * 0.94 / src.width, P.height * 0.94 / src.height)
                let w = src.width * fitS, h = src.height * fitS
                ui.draw(in: CGRect(x: (P.width - w) / 2, y: (P.height - h) / 2, width: w, height: h))
            } else {
                ui.draw(in: fillRect)
            }
        }.cgImage
    }

    /// junta o áudio (ou a faixa de áudio de um vídeo) com as imagens
    static func make(audio: URL, images: [String], fit: Bool, progress: @escaping (Double) -> Void = { _ in }) async throws -> URL {
        guard !images.isEmpty else { throw IrixError.export("escolha pelo menos uma imagem") }
        let aAsset = AVURLAsset(url: audio)
        guard let aTrack = try await aAsset.loadTracks(withMediaType: .audio).first else { throw IrixError.export("esse arquivo não tem áudio") }
        let dur = try await aAsset.load(.duration).seconds
        guard dur > 0.5 else { throw IrixError.export("áudio vazio") }
        let analysis = try? await AudioAnalysis.load(from: audio)
        let st = starts(count: images.count, duration: dur, audio: analysis)
        IrixLog.add("áudio + imagens: \(images.count) imagens, \(String(format: "%.1f", dur)) s, trocas em \(st.map { String(format: "%.1f", $0) }.joined(separator: ", "))")

        let vURL = FileManager.default.temporaryDirectory.appendingPathComponent("slides_\(UUID().uuidString.prefix(6)).mov")
        let writer = try AVAssetWriter(outputURL: vURL, fileType: .mov)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
                                                                         AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000]])
        vIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
        writer.add(vIn)
        guard writer.startWriting() else { throw writer.error ?? IrixError.export("não consegui começar o vídeo") }
        writer.startSession(atSourceTime: .zero)

        // só a imagem atual e a próxima ficam na memória
        var cache: [Int: CGImage] = [:]
        func get(_ i: Int) -> CGImage? {
            if let c = cache[i] { return c }
            let p = plate(images[i], fit: fit)
            cache = cache.filter { $0.key >= i - 1 }
            cache[i] = p
            return p
        }
        func end(_ i: Int) -> Double { i + 1 < st.count ? st[i + 1] : dur + 0.2 }
        func draw(_ ctx: CGContext, _ i: Int, at t: Double, alpha: CGFloat) {
            guard let img = get(i) else { return }
            let u = max(0, min(1, (t - st[i]) / max(0.5, end(i) - st[i])))
            let k = i % 2 == 0 ? 1.0 + 0.08 * u : 1.08 - 0.08 * u        // zoom lento, alternando entrar e sair
            let w = Double(W) * k, h = Double(H) * k
            let dx = (i % 4 == 1 ? -1.0 : i % 4 == 3 ? 1.0 : 0) * (w - Double(W)) / 2 * (u - 0.5)
            ctx.setAlpha(alpha)
            ctx.draw(img, in: CGRect(x: (Double(W) - w) / 2 + dx, y: (Double(H) - h) / 2, width: w, height: h))
        }

        let frames = Int((dur + 0.2) * 30)
        var f = 0, spins = 0
        while f < frames {
            if !vIn.isReadyForMoreMediaData { spins += 1; if spins > 200_000 { break }; try await Task.sleep(nanoseconds: 2_000_000); continue }
            guard let pool = adaptor.pixelBufferPool else { break }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buf = pb else { break }
            let t = Double(f) / 30
            CVPixelBufferLockBaseAddress(buf, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                ctx.interpolationQuality = .high
                ctx.setFillColor(UIColor.black.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
                let i = max(0, (st.lastIndex { $0 <= t }) ?? 0)
                draw(ctx, i, at: t, alpha: 1)
                if i + 1 < st.count, t > st[i + 1] - fade {
                    draw(ctx, i + 1, at: t, alpha: CGFloat((t - (st[i + 1] - fade)) / fade))
                }
            }
            CVPixelBufferUnlockBaseAddress(buf, [])
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
            f += 1
            if f % 30 == 0 { progress(Double(f) / Double(frames)) }
        }
        vIn.markAsFinished()
        await writer.finishWriting()
        cache.removeAll()
        guard writer.status == .completed else { throw IrixError.export(writer.error?.localizedDescription ?? "falha ao gravar as imagens") }

        // imagens + áudio
        let comp = AVMutableComposition()
        let va = AVURLAsset(url: vURL)
        guard let vt = try await va.loadTracks(withMediaType: .video).first else { throw IrixError.export("faixa de imagem") }
        let total = CMTimeMinimum(try await va.load(.duration), try await aAsset.load(.duration))
        try comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(CMTimeRange(start: .zero, duration: total), of: vt, at: .zero)
        try comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(CMTimeRange(start: .zero, duration: total), of: aTrack, at: .zero)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("audio_imagens_\(UUID().uuidString.prefix(6)).mov")
        guard let exp = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw IrixError.export("exportador indisponível") }
        exp.outputURL = out; exp.outputFileType = .mov
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in exp.exportAsynchronously { c.resume() } }
        guard exp.status == .completed else { throw IrixError.export(exp.error?.localizedDescription ?? "falha ao juntar áudio e imagens") }
        try? FileManager.default.removeItem(at: vURL)
        return out
    }
}

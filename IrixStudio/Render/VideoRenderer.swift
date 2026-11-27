import AVFoundation
import CoreImage
import UIKit

/// Execução do vídeo (porte de render.build_video_graph): cortes alinhados aos quadros, recorte que segue o rosto,
/// zoom (push-in, alternado, sutil), dissolves, cor (correção + visual + ajustes) e legendas/texto do gancho.
final class FrameRenderer {
    let tl: Timeline
    let outStarts: [Double]
    let orientation: CGImagePropertyOrientation
    let captions: CaptionRenderer
    let context = CIContext(options: [.cacheIntermediates: false])
    let W: CGFloat, H: CGFloat

    init(_ tl: Timeline, orientation: CGImagePropertyOrientation) {
        self.tl = tl
        self.outStarts = tl.clipOutStarts()
        self.orientation = orientation
        self.captions = CaptionRenderer(tl)
        W = CGFloat(tl.width); H = CGFloat(tl.height)
    }

    /// quadro de um clipe no instante t (saída), já recortado/ampliado para o tamanho final
    func clipImage(_ raw: CVPixelBuffer, clip k: Int, t: Double) -> CIImage {
        let c = tl.clips[k]
        var img = CIImage(cvPixelBuffer: raw).oriented(orientation)
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        let W0 = img.extent.width, H0 = img.extent.height
        var cr = TimelineBuilder.cropRect(tl, c)
        if cr.w <= 0 || cr.h <= 0 || abs(Double(W0) - Double(tl.sourceWidth)) > 2 {
            cr = CropRect(w: Double(W0), h: Double(H0), x: 0, y: 0)
        }
        let p = max(0, min(1, (t - outStarts[k]) / max(c.duration, 1e-3)))
        let z = c.zoomStart + (c.zoomEnd - c.zoomStart) * p
        let iw = Double(W) * z, ih = Double(H) * z
        let fx = c.focusX.map { ($0 * Double(W0) - cr.x) / cr.w } ?? 0.5
        let fy = c.focusY.map { ($0 * Double(H0) - cr.y) / cr.h }
        let x0 = max(0, min(iw - Double(W), iw * fx - Double(W) / 2))
        let y0 = fy.map { max(0, min(ih - Double(H), ih * $0 - Double(H) * TimelineBuilder.faceYOut)) } ?? (ih - Double(H)) * 0.4
        let sx = iw / cr.w, sy = ih / cr.h
        // origem do Core Image é embaixo: converte o recorte (feito com origem em cima)
        let tx = -cr.x * sx - x0
        let ty = Double(H) + y0 - (Double(H0) - cr.y) * sy
        let m = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: tx, ty: ty)
        return img.transformed(by: m).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    func grade(_ input: CIImage) -> CIImage {
        var img = input
        let g = tl.grade
        if abs(g.gamma - 1) > 1e-3 { img = img.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 / g.gamma]) }
        if abs(g.saturation - 1) > 1e-3 || abs(g.contrast - 1) > 1e-3 {
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": g.saturation, "inputContrast": g.contrast, "inputBrightness": 0])
        }
        switch g.look {
        case "cinematic":
            // sombras levemente frias, altas luzes quentes, menos saturação, mais contraste e vinheta suave
            img = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.02, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.97, w: 0),
                                                                    "inputBiasVector": CIVector(x: -0.01, y: -0.003, z: 0.012, w: 0)])
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.94, "inputContrast": 1.04, "inputBrightness": 0])
            img = img.applyingFilter("CIVignette", parameters: ["inputIntensity": 0.45, "inputRadius": Double(max(W, H)) / 1.4])
        case "vivid":
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.15, "inputContrast": 1.07, "inputBrightness": 0])
            img = img.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": 0.35])
        case "bw":
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1.08, "inputBrightness": 0])
        default: break
        }
        if abs(g.userBrightness) > 1e-3 || abs(g.userContrast - 1) > 1e-3 || abs(g.userSaturation - 1) > 1e-3 {
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": g.userSaturation, "inputContrast": g.userContrast, "inputBrightness": g.userBrightness])
        }
        let tk = g.userTemperature
        if abs(tk) > 1e-3 {
            img = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1 + 0.10 * tk, y: 0, z: 0, w: 0),
                                                                    "inputGVector": CIVector(x: 0, y: 1 + 0.02 * tk, z: 0, w: 0),
                                                                    "inputBVector": CIVector(x: 0, y: 0, z: 1 - 0.10 * tk, w: 0)])
        }
        return img.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    func compose(_ layers: [(Int, CVPixelBuffer)], t: Double, dissolve: (Int, Int, Double)?) -> CIImage {
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        var img: CIImage
        if let d = dissolve, let a = layers.first(where: { $0.0 == d.0 }), let b = layers.first(where: { $0.0 == d.1 }) {
            let ia = clipImage(a.1, clip: a.0, t: t), ib = clipImage(b.1, clip: b.0, t: t)
            let f = CIFilter(name: "CIDissolveTransition")!
            f.setValue(ia, forKey: kCIInputImageKey)
            f.setValue(ib, forKey: kCIInputTargetImageKey)
            f.setValue(d.2, forKey: kCIInputTimeKey)
            img = f.outputImage ?? ib
        } else if let l = layers.first {
            img = clipImage(l.1, clip: l.0, t: t)
        } else {
            img = black
        }
        img = grade(img.composited(over: black))
        if let ov = captions.overlay(at: t) { img = ov.composited(over: img) }
        return img.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }
}

final class IrixInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let layers: [(clip: Int, track: CMPersistentTrackID)]
    let dissolveFrom: Int?
    let dissolveStart: Double
    let dissolveDur: Double
    let renderer: FrameRenderer

    init(range: CMTimeRange, layers: [(clip: Int, track: CMPersistentTrackID)], dissolveFrom: Int?, dissolveStart: Double, dissolveDur: Double, renderer: FrameRenderer) {
        self.timeRange = range
        self.layers = layers
        self.requiredSourceTrackIDs = layers.map { NSNumber(value: $0.track) }
        self.dissolveFrom = dissolveFrom
        self.dissolveStart = dissolveStart
        self.dissolveDur = dissolveDur
        self.renderer = renderer
    }
}

final class IrixCompositor: NSObject, AVVideoCompositing {
    let sourcePixelBufferAttributes: [String: Any]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    private let queue = DispatchQueue(label: "irix.compositor", qos: .userInitiated)
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            autoreleasepool {
                guard let ins = request.videoCompositionInstruction as? IrixInstruction,
                      let out = request.renderContext.newPixelBuffer() else {
                    request.finish(with: NSError(domain: "IRIX", code: 1)); return
                }
                let t = request.compositionTime.seconds
                var layers: [(Int, CVPixelBuffer)] = []
                for l in ins.layers { if let b = request.sourceFrame(byTrackID: l.track) { layers.append((l.clip, b)) } }
                var dis: (Int, Int, Double)? = nil
                if let from = ins.dissolveFrom, let to = ins.layers.last?.clip {
                    dis = (from, to, max(0, min(1, (t - ins.dissolveStart) / max(ins.dissolveDur, 1e-3))))
                }
                let img = ins.renderer.compose(layers, t: t, dissolve: dis)
                ins.renderer.context.render(img, to: out, bounds: CGRect(x: 0, y: 0, width: ins.renderer.W, height: ins.renderer.H),
                                            colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                request.finish(withComposedVideoFrame: out)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}

final class CompositionChecker: NSObject, AVVideoCompositionValidationHandling {
    var problems: [String] = []
    func videoComposition(_ videoComposition: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidValueForKey key: String) -> Bool { problems.append("valor inválido \(key)"); return true }
    func videoComposition(_ videoComposition: AVVideoComposition, shouldContinueValidatingAfterFindingEmptyTimeRange timeRange: CMTimeRange) -> Bool { problems.append(String(format: "trecho vazio %.3f-%.3f", timeRange.start.seconds, timeRange.end.seconds)); return true }
    func videoComposition(_ videoComposition: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidTimeRangeIn videoCompositionInstruction: any AVVideoCompositionInstructionProtocol) -> Bool { problems.append(String(format: "instrução com tempo inválido %.3f-%.3f", videoCompositionInstruction.timeRange.start.seconds, videoCompositionInstruction.timeRange.end.seconds)); return true }
    func videoComposition(_ videoComposition: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidTrackIDIn videoCompositionInstruction: any AVVideoCompositionInstructionProtocol, layerInstruction: AVVideoCompositionLayerInstruction, asset: AVAsset) -> Bool { problems.append("faixa inválida"); return true }
}

enum VideoRenderer {
    static func orientation(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        if t.a == 0 && t.b == 1 && t.c == -1 && t.d == 0 { return .right }
        if t.a == 0 && t.b == -1 && t.c == 1 && t.d == 0 { return .left }
        if t.a == -1 && t.b == 0 && t.c == 0 && t.d == -1 { return .down }
        return .up
    }

    /// alinha cortes à grade de quadros (áudio e vídeo com a mesma duração) e garante dissolves possíveis
    static func snap(_ tl: inout Timeline) {
        let f = tl.fps > 1 ? tl.fps : 30
        for i in tl.clips.indices {
            tl.clips[i].srcIn = max(0, (tl.clips[i].srcIn * f).rounded() / f)
            tl.clips[i].srcOut = max(tl.clips[i].srcIn + 1 / f, (tl.clips[i].srcOut * f).rounded() / f)
            if tl.clips[i].transitionIn == "dissolve" {
                tl.clips[i].transitionDur = max(1, (tl.clips[i].transitionDur * f).rounded()) / f
                let prev = i > 0 ? tl.clips[i - 1].duration : 0
                if i == 0 || tl.clips[i].transitionDur >= min(prev, tl.clips[i].duration) * 0.5 { tl.clips[i].transitionIn = "cut"; tl.clips[i].transitionDur = 0 }
            }
        }
    }

    static func export(_ tlIn: Timeline, source: URL, audio: URL, to out: URL, progress: @escaping (Double) -> Void) async throws -> Timeline {
        var tl = tlIn
        snap(&tl)
        let asset = AVURLAsset(url: source)
        guard let vSrc = try await asset.loadTracks(withMediaType: .video).first else { throw IrixError.noVideo }
        let transform = try await vSrc.load(.preferredTransform)
        let assetDur = try await asset.load(.duration)
        let comp = AVMutableComposition()
        guard let t0 = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let t1 = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let aT = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw IrixError.export("faixas") }
        let tracks = [t0, t1]
        let ts: CMTimeScale = 6000
        let starts = tl.clipOutStarts()
        var trackOf: [Int] = []
        var lastEnd = [-1.0, -1.0]
        for (k, c) in tl.clips.enumerated() {
            // alterna as faixas só quando há dissolve; cortes secos ficam na mesma faixa
            var tr = k == 0 ? 0 : trackOf[k - 1]
            if c.transitionIn == "dissolve" { tr = 1 - tr }
            if lastEnd[tr] > starts[k] + 1e-4 { tr = 1 - tr }
            trackOf.append(tr)
            let srcEnd = min(c.srcOut, assetDur.seconds)
            let range = CMTimeRange(start: CMTime(seconds: c.srcIn, preferredTimescale: ts), end: CMTime(seconds: srcEnd, preferredTimescale: ts))
            try tracks[tr].insertTimeRange(range, of: vSrc, at: CMTime(seconds: starts[k], preferredTimescale: ts))
            lastEnd[tr] = starts[k] + (srcEnd - c.srcIn)
        }
        let total = CMTime(seconds: tl.duration, preferredTimescale: ts)
        let audioAsset = AVURLAsset(url: audio)
        if let aSrc = try await audioAsset.loadTracks(withMediaType: .audio).first {
            let ad = try await audioAsset.load(.duration)
            try aT.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(ad, total)), of: aSrc, at: .zero)
        }

        for t in tracks where t.segments.isEmpty { comp.removeTrack(t) }
        let compEnd = comp.tracks(withMediaType: .video).map { $0.timeRange.end }.max() ?? total
        let renderer = FrameRenderer(tl, orientation: orientation(transform))
        var instructions: [IrixInstruction] = []
        func cm(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: ts) }
        var cursor = 0.0
        for (k, c) in tl.clips.enumerated() {
            let id = tracks[trackOf[k]].trackID
            let start = starts[k]
            let end = start + c.duration
            let nextDis = k + 1 < tl.clips.count && tl.clips[k + 1].transitionIn == "dissolve"
            let soloEnd = nextDis ? starts[k + 1] : end
            if c.transitionIn == "dissolve" && k > 0 {
                let dEnd = start + c.transitionDur
                let prevId = tracks[trackOf[k - 1]].trackID
                instructions.append(IrixInstruction(range: CMTimeRange(start: CMTime(seconds: cursor, preferredTimescale: ts), end: CMTime(seconds: dEnd, preferredTimescale: ts)),
                                                    layers: [(k - 1, prevId), (k, id)], dissolveFrom: k - 1, dissolveStart: start, dissolveDur: c.transitionDur, renderer: renderer))
                cursor = dEnd
            }
            let isLast = k == tl.clips.count - 1
            let segEnd = isLast ? compEnd.seconds : soloEnd
            if segEnd > cursor + 1e-4 {
                instructions.append(IrixInstruction(range: CMTimeRange(start: cm(cursor), end: isLast ? compEnd : cm(segEnd)),
                                                    layers: [(k, id)], dissolveFrom: nil, dissolveStart: 0, dissolveDur: 0, renderer: renderer))
                cursor = segEnd
            }
        }
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = IrixCompositor.self
        vc.renderSize = CGSize(width: tl.width, height: tl.height)
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(min(60, max(24, tl.fps.rounded()))))
        vc.instructions = instructions
        let checker = CompositionChecker()
        let ok = try await vc.isValid(for: comp, timeRange: CMTimeRange(start: .zero, duration: compEnd), validationDelegate: checker)
        if !ok {
            let desc = instructions.map { String(format: "[%.3f-%.3f %@]", $0.timeRange.start.seconds, $0.timeRange.end.seconds, $0.layers.map { "\($0.clip)@\($0.track)" }.joined(separator: ",")) }.joined()
            throw IrixError.export("composição inválida: \(checker.problems.joined(separator: "; ")) \(desc)")
        }

        try? FileManager.default.removeItem(at: out)
        guard let exp = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw IrixError.export("exportador indisponível") }
        exp.videoComposition = vc
        exp.outputURL = out
        exp.outputFileType = .mp4
        exp.shouldOptimizeForNetworkUse = true
        exp.timeRange = CMTimeRange(start: .zero, duration: compEnd)
        let poll = Task {
            while !Task.isCancelled {
                progress(Double(exp.progress))
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        defer { poll.cancel() }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in exp.exportAsynchronously { c.resume() } }
        guard exp.status == .completed else { throw IrixError.export(exp.error?.localizedDescription ?? "status \(exp.status.rawValue)") }
        return tl
    }
}

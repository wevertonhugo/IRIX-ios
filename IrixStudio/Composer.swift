import AVFoundation
import UIKit

enum Composer {
    static func render(source: URL, segments: [Segment], words: [Word], options: EditOptions,
                       progress: @escaping (Double) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let vSrc = try await asset.loadTracks(withMediaType: .video).first else { throw IrixError.noVideo }
        let aSrc = try await asset.loadTracks(withMediaType: .audio).first
        let assetDuration = try await asset.load(.duration).seconds

        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw IrixError.export("faixa de vídeo")
        }
        let aTrack = aSrc == nil ? nil : comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)

        let ts: CMTimeScale = 6000
        var cursor = CMTime.zero
        var usedSegments: [Segment] = []
        for s in segments {
            let a = max(0, s.start), b = min(s.end, assetDuration)
            guard b - a > 0.03 else { continue }
            let range = CMTimeRange(start: CMTime(seconds: a, preferredTimescale: ts), end: CMTime(seconds: b, preferredTimescale: ts))
            try vTrack.insertTimeRange(range, of: vSrc, at: cursor)
            if let aSrc, let aTrack { try aTrack.insertTimeRange(range, of: aSrc, at: cursor) }
            cursor = CMTimeAdd(cursor, range.duration)
            usedSegments.append(Segment(start: a, end: b))
        }

        // enquadramento: preenche 1080×1920 (recorte central) ou mantém o formato original
        let natural = try await vSrc.load(.naturalSize)
        let transform = try await vSrc.load(.preferredTransform)
        let fps = try await vSrc.load(.nominalFrameRate)
        let oriented = CGRect(origin: .zero, size: natural).applying(transform)
        let srcSize = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        let renderSize: CGSize
        if options.vertical {
            renderSize = CGSize(width: 1080, height: 1920)
        } else {
            let s = min(1.0, 1920 / max(srcSize.width, srcSize.height))
            renderSize = CGSize(width: (srcSize.width * s / 2).rounded() * 2, height: (srcSize.height * s / 2).rounded() * 2)
        }
        let scale = max(renderSize.width / srcSize.width, renderSize.height / srcSize.height)
        let fix = CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY)
        let t = transform.concatenating(fix)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (renderSize.width - srcSize.width * scale) / 2,
                                             y: (renderSize.height - srcSize.height * scale) / 2))

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
        layerInstruction.setTransform(t, at: .zero)
        instruction.layerInstructions = [layerInstruction]

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        let rate = fps > 1 ? min(Int32(fps.rounded()), 60) : 30
        videoComposition.frameDuration = CMTime(value: 1, timescale: rate)
        videoComposition.instructions = [instruction]

        if options.captions && !words.isEmpty {
            let mapped: [Word] = words.compactMap { w in
                guard let s = Editor.map(w.start, through: usedSegments) else { return nil }
                let e = Editor.map(w.end, through: usedSegments) ?? s + (w.end - w.start)
                return Word(text: w.text, start: s, end: max(e, s + 0.05))
            }
            let parent = CALayer()
            parent.frame = CGRect(origin: .zero, size: renderSize)
            let videoLayer = CALayer()
            videoLayer.frame = parent.frame
            parent.addSublayer(videoLayer)
            Captions.addLayers(to: parent, words: mapped, size: renderSize, highlight: options.highlight.uiColor)
            videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)
        }

        let out = FileManager.default.temporaryDirectory.appendingPathComponent("IRIX_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: out)
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw IrixError.export("exportador indisponível")
        }
        export.videoComposition = videoComposition
        export.outputURL = out
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true

        let poll = Task {
            while !Task.isCancelled {
                progress(Double(export.progress))
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        defer { poll.cancel() }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { cont.resume() }
        }
        guard export.status == .completed else {
            throw IrixError.export(export.error?.localizedDescription ?? "status \(export.status.rawValue)")
        }
        return out
    }
}

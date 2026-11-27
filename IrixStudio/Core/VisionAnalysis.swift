import Foundation
import AVFoundation
import Vision
import CoreGraphics

/// Porte de nexora/vision.py (rosto, nitidez, exposição por quadro) + medidas de cor/cenas de analysis/__init__.py.
/// No iPhone o rosto vem do Vision da Apple (no lugar do YuNet).
struct FrameInfo: Codable {
    var t: Double
    var face: [Double]? = nil   // [cx, cy, w, h, score] normalizados (0..1), origem em cima à esquerda
    var sharp: Double = 0
    var luma: Double = 0
}

struct VisionData: Codable {
    var width: Int
    var height: Int
    var step: Double
    var frames: [FrameInfo]

    func window(_ a: Double, _ b: Double) -> [FrameInfo] { frames.filter { a - 1e-6 <= $0.t && $0.t <= b + 1e-6 } }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    func faceFocus(_ a: Double, _ b: Double) -> (Double, Double)? {
        let fs = window(a, b).compactMap(\.face)
        guard !fs.isEmpty else { return nil }
        return (Self.median(fs.map { $0[0] }), Self.median(fs.map { $0[1] }))
    }

    struct Quality { var score: Double; var rosto: Double; var nitidez: Double; var centro: Double; var exposicao: Double }

    func takeQuality(_ a: Double, _ b: Double) -> Quality {
        let w = window(a, b)
        guard !w.isEmpty else { return Quality(score: 0.5, rosto: 0, nitidez: 0, centro: 0, exposicao: 0) }
        let faces = w.compactMap(\.face)
        let presence = Double(faces.count) / Double(w.count)
        let sharp = Self.median(w.map(\.sharp))
        var ref = Self.median(frames.map(\.sharp)); if ref == 0 { ref = 1 }
        let sharpN = sharp / (sharp + ref)
        let centered = faces.isEmpty ? 0 : faces.map { 1 - min(1, abs($0[0] - 0.5) * 2) }.reduce(0, +) / Double(faces.count)
        let luma = w.map(\.luma).reduce(0, +) / Double(w.count)
        let expo = 1 - min(1, abs(luma - 118) / 90)
        let score = 0.4 * presence + 0.3 * sharpN + 0.15 * centered + 0.15 * expo
        return Quality(score: score, rosto: presence, nitidez: sharp, centro: centered, exposicao: luma)
    }
}

enum VisionAnalyzer {
    /// Lê quadros (4 por segundo) e mede rosto, nitidez, luz, cor e trocas de cena.
    static func analyze(url: URL, step: Double = 0.25, progress: @escaping (Double) -> Void) async throws -> (VisionData, VisualInfo) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw IrixError.noVideo }
        let duration = try await asset.load(.duration).seconds
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let fps = Double(try await track.load(.nominalFrameRate))
        let oriented = CGRect(origin: .zero, size: natural).applying(transform)
        let W0 = Int(abs(oriented.width).rounded()), H0 = Int(abs(oriented.height).rounded())

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let tw: CGFloat = W0 <= H0 ? 360 : 640
        gen.maximumSize = CGSize(width: tw, height: tw * CGFloat(H0) / CGFloat(max(W0, 1)))
        let tol = CMTime(seconds: 0.06, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol

        var times: [CMTime] = []
        var t = 0.0
        while t < duration - 0.01 { times.append(CMTime(seconds: t, preferredTimescale: 600)); t += step }
        var frames: [FrameInfo] = []
        var lumas: [Double] = [], sats: [Double] = [], lows: [Double] = [], highs: [Double] = []
        var scenes: [Double] = []
        var prevGray: [UInt8]? = nil
        var k = 0
        for await result in gen.images(for: times) {
            let tt = (Double(k) * step * 1000).rounded() / 1000
            k += 1
            guard let img = try? result.image else { continue }
            let m = measure(img)
            var fi = FrameInfo(t: tt, luma: (m.luma * 10).rounded() / 10)
            let faceReq = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cgImage: img, options: [:]).perform([faceReq])
            var roi: CGRect? = nil
            if let best = (faceReq.results ?? []).max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) {
                let bb = best.boundingBox            // origem embaixo à esquerda
                let cx = bb.midX, cy = 1 - bb.midY
                let vals: [Double] = [Double(cx), Double(cy), Double(bb.width), Double(bb.height), Double(best.confidence)]
                fi.face = vals.map { ($0 * 10000).rounded() / 10000 }
                roi = CGRect(x: bb.minX, y: 1 - bb.maxY, width: bb.width, height: bb.height)
            }
            fi.sharp = (laplacianVariance(gray: m.gray, w: m.w, h: m.h, roi: roi) * 10).rounded() / 10
            frames.append(fi)
            lumas.append(m.luma); sats.append(m.sat); lows.append(m.low); highs.append(m.high)
            if let pg = prevGray, pg.count == m.gray.count {
                var diff = 0.0
                for i in stride(from: 0, to: pg.count, by: 2) { diff += abs(Double(pg[i]) - Double(m.gray[i])) }
                let pctDiff = diff / Double(pg.count / 2) / 255 * 100
                if pctDiff > 10 { scenes.append(tt) }
            }
            prevGray = m.gray
            if k % 8 == 0 { progress(min(1, Double(k) / Double(max(times.count, 1)))) }
        }
        let avg: ([Double]) -> Double = { $0.isEmpty ? 0 : $0.reduce(0, +) / Double($0.count) }
        let vi = VisualInfo(width: W0, height: H0, fps: fps > 1 ? fps : 30, lumaAvg: avg(lumas), satAvg: avg(sats),
                            contrast: avg(highs) - avg(lows), sceneChanges: scenes)
        return (VisionData(width: W0, height: H0, step: step, frames: frames), vi)
    }

    struct Measure { var gray: [UInt8]; var w: Int; var h: Int; var luma: Double; var sat: Double; var low: Double; var high: Double }

    static func measure(_ img: CGImage) -> Measure {
        let w = img.width, h = img.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        rgba.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        var gray = [UInt8](repeating: 0, count: w * h)
        var hist = [Int](repeating: 0, count: 256)
        var sumY = 0.0, sumS = 0.0
        for i in 0..<(w * h) {
            let r = Double(rgba[i * 4]), g = Double(rgba[i * 4 + 1]), b = Double(rgba[i * 4 + 2])
            let y = 16 + 0.257 * r + 0.504 * g + 0.098 * b
            let u = -0.148 * r - 0.291 * g + 0.439 * b
            let v = 0.439 * r - 0.368 * g - 0.071 * b
            let yi = UInt8(max(0, min(255, y)))
            gray[i] = yi
            hist[Int(yi)] += 1
            sumY += y
            sumS += sqrt(u * u + v * v)
        }
        let n = Double(max(1, w * h))
        func pctl(_ q: Double) -> Double {
            let target = Int(q * n)
            var acc = 0
            for (k, c) in hist.enumerated() { acc += c; if acc >= target { return Double(k) } }
            return 255
        }
        return Measure(gray: gray, w: w, h: h, luma: sumY / n, sat: sumS / n, low: pctl(0.10), high: pctl(0.90))
    }

    /// variância do Laplaciano (nitidez) na região do rosto, ou no quadro todo
    static func laplacianVariance(gray: [UInt8], w: Int, h: Int, roi: CGRect?) -> Double {
        var x0 = 1, y0 = 1, x1 = w - 1, y1 = h - 1
        if let r = roi {
            let rx0 = Int(r.minX * CGFloat(w)), ry0 = Int(r.minY * CGFloat(h))
            let rx1 = Int(r.maxX * CGFloat(w)), ry1 = Int(r.maxY * CGFloat(h))
            if rx1 - rx0 > 8 && ry1 - ry0 > 8 {
                x0 = max(1, rx0); y0 = max(1, ry0); x1 = min(w - 1, rx1); y1 = min(h - 1, ry1)
            }
        }
        guard x1 > x0, y1 > y0 else { return 0 }
        var sum = 0.0, sum2 = 0.0, n = 0.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let c = Double(gray[y * w + x])
                let l = Double(gray[y * w + x - 1]) + Double(gray[y * w + x + 1]) + Double(gray[(y - 1) * w + x]) + Double(gray[(y + 1) * w + x]) - 4 * c
                sum += l; sum2 += l * l; n += 1
            }
        }
        guard n > 0 else { return 0 }
        let mean = sum / n
        return sum2 / n - mean * mean
    }
}

import AVFoundation

/// Áudio do vídeo em 16 kHz mono, com energia por quadro de 20 ms.
final class AudioAnalysis {
    let sampleRate: Double = 16_000
    let frameSize = 320 // 20 ms
    private(set) var samples: [Float] = []
    private(set) var levels: [Float] = [] // dB por quadro
    private(set) var voiceThreshold: Float = -40

    var duration: Double { Double(samples.count) / sampleRate }

    static func load(from url: URL, maxSeconds: Double? = nil) async throws -> AudioAnalysis {
        let a = AudioAnalysis()
        try await a.read(url, maxSeconds: maxSeconds)
        a.computeLevels()
        return a
    }

    private func read(_ url: URL, maxSeconds: Double? = nil) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw IrixError.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        if let m = maxSeconds { reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: m, preferredTimescale: 600)) }
        guard reader.startReading() else { throw reader.error ?? IrixError.audioRead }
        var all: [Float] = []
        all.reserveCapacity(Int(sampleRate) * 120)
        while let sb = output.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            let length = CMBlockBufferGetDataLength(bb)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            all.append(contentsOf: chunk)
        }
        if reader.status == .failed { throw reader.error ?? IrixError.audioRead }
        samples = all
    }

    private func computeLevels() {
        let n = samples.count / frameSize
        var lv = [Float](repeating: -100, count: n)
        samples.withUnsafeBufferPointer { p in
            for i in 0..<n {
                var sum: Float = 0
                let base = i * frameSize
                for j in 0..<frameSize { let v = p[base + j]; sum += v * v }
                let rms = sqrt(sum / Float(frameSize))
                lv[i] = 20 * log10(rms + 1e-9)
            }
        }
        levels = lv
        // ruído de fundo = percentil 15; voz = 12 dB acima (mínimo -48 dB)
        let sorted = lv.sorted()
        let floor = sorted.isEmpty ? -60 : sorted[Int(Double(sorted.count) * 0.15)]
        voiceThreshold = max(floor + 12, -48)
    }

    /// ponto mais silencioso (média de 60 ms) entre lo e hi: fronteira real entre duas palavras
    func quietestPoint(_ lo: Double, _ hi: Double) -> Double {
        let a = frameIndex(lo), b = min(levels.count, frameIndex(hi) + 1)
        guard b - a >= 3 else { return (lo + hi) / 2 }
        var best = a, bv = Float.greatestFiniteMagnitude
        for i in a..<b {
            let x = max(0, i - 1), y = min(levels.count, i + 2)
            let m = levels[x..<y].reduce(0, +) / Float(y - x)
            if m < bv { bv = m; best = i }
        }
        return (Double(best) + 0.5) * Double(frameSize) / sampleRate
    }

    func frameIndex(_ t: Double) -> Int { max(0, min(levels.count, Int(t * sampleRate) / frameSize)) }

    /// Existe voz (pelo menos 80 ms seguidos acima do limiar) entre a e b?
    func hasVoice(from a: Double, to b: Double) -> Bool {
        let i0 = frameIndex(a), i1 = frameIndex(b)
        guard i1 > i0 else { return false }
        var run = 0
        for i in i0..<i1 {
            if levels[i] > voiceThreshold { run += 1; if run >= 4 { return true } } else { run = 0 }
        }
        return false
    }

    /// Ajusta o início e o fim de cada palavra pela energia da voz: o reconhecimento costuma esticar a palavra
    /// por cima da pausa seguinte, e aí a pausa não aparece para ser encurtada.
    func refine(_ words: [Word]) -> [Word] {
        guard !levels.isEmpty else { return words }
        let fr = Double(frameSize) / sampleRate
        var out = words
        for k in out.indices {
            let i0 = frameIndex(out[k].start), i1 = min(levels.count, frameIndex(out[k].end) + 1)
            guard i1 - i0 >= 6 else { continue }
            // fim: primeiro silêncio de 160 ms depois de haver voz
            var heard = false, quiet = 0, cut: Int? = nil
            for i in i0..<i1 {
                if levels[i] > voiceThreshold { heard = true; quiet = 0 } else if heard {
                    quiet += 1
                    if quiet >= 8 { cut = i - quiet + 1; break }
                }
            }
            if let c = cut { out[k].end = max(out[k].start + 0.08, Double(c) * fr + 0.04) }
            // início: pula silêncio de 160 ms no começo
            var lead = 0
            for i in i0..<min(i1, frameIndex(out[k].end)) { if levels[i] > voiceThreshold { break }; lead += 1 }
            if lead >= 8 { out[k].start = min(out[k].end - 0.08, Double(i0 + lead) * fr - 0.03) }
        }
        for k in out.indices.dropFirst() where out[k].start < out[k - 1].end { out[k].start = out[k - 1].end }
        for k in out.indices where out[k].end < out[k].start + 0.05 { out[k].end = out[k].start + 0.05 }
        return out
    }

    /// Divide o áudio em blocos de até ~50 s, cortando no ponto mais silencioso.
    func chunks(maxLength: Double = 50, minLength: Double = 30) -> [Segment] {
        var out: [Segment] = []
        var start = 0.0
        while duration - start > maxLength {
            let a = frameIndex(start + minLength), b = frameIndex(start + maxLength)
            var best = b, bestLevel: Float = .greatestFiniteMagnitude
            for i in a..<b {
                // média de 300 ms para achar uma pausa real
                let lo = max(0, i - 7), hi = min(levels.count, i + 8)
                let m = levels[lo..<hi].reduce(0, +) / Float(hi - lo)
                if m < bestLevel { bestLevel = m; best = i }
            }
            let cut = Double(best * frameSize) / sampleRate
            out.append(Segment(start: start, end: cut))
            start = cut
        }
        out.append(Segment(start: start, end: duration))
        return out
    }

    /// Grava o trecho como arquivo de áudio temporário (para o reconhecimento de fala).
    func writeChunk(_ seg: Segment) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chunk_\(UUID().uuidString).caf")
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false) else {
            throw IrixError.audioRead
        }
        let i0 = max(0, Int(seg.start * sampleRate)), i1 = min(samples.count, Int(seg.end * sampleRate))
        let count = max(0, i1 - i0)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(count, 1))) else { throw IrixError.audioRead }
        buffer.frameLength = AVAudioFrameCount(count)
        if count > 0, let dst = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { src in
                dst.update(from: src.baseAddress! + i0, count: count)
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        return url
    }
}

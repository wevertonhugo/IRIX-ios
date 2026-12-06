import Foundation
import AVFoundation

/// Áudio do vídeo editado (porte de render.render_voice/render_audio + eq.py + sfx.synth):
/// trechos da voz com microfades, cruzamento nos dissolves, filtro de graves, redução de ruído, presença,
/// equalizador de 5 faixas, compressor, efeitos sonoros e loudness EBU R128 (-14 LUFS, pico -1,5 dB).
enum AudioEngine {
    static let sr = 48_000.0
    struct Stats { var voiceLufs: Double; var musicLufs: Double? }
    static var lastStats = Stats(voiceLufs: -70, musicLufs: nil)

    // MARK: leitura da fonte
    static func readSource(_ url: URL) async throws -> [[Float]] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw IrixError.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
                                       AVLinearPCMIsNonInterleaved: false]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? IrixError.audioRead }
        var L: [Float] = [], R: [Float] = []
        while let sb = out.copyNextSampleBuffer() {
            guard let bb = CMSampleBufferGetDataBuffer(sb) else { continue }
            let len = CMBlockBufferGetDataLength(bb)
            var chunk = [Float](repeating: 0, count: len / 4)
            chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: $0.baseAddress!) }
            var i = 0
            while i + 1 < chunk.count { L.append(chunk[i]); R.append(chunk[i + 1]); i += 2 }
        }
        if reader.status == .failed { throw reader.error ?? IrixError.audioRead }
        return [L, R]
    }

    // MARK: filtros (RBJ cookbook)
    struct Biquad {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        static func make(_ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) -> Biquad {
            Biquad(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
        }
        static func highpass(_ f: Double, q: Double = 0.7071) -> Biquad {
            let w = 2 * Double.pi * f / sr, al = sin(w) / (2 * q), c = cos(w)
            return make((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al)
        }
        static func lowpass(_ f: Double, q: Double = 0.7071) -> Biquad {
            let w = 2 * Double.pi * f / sr, al = sin(w) / (2 * q), c = cos(w)
            return make((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al)
        }
        static func peak(_ f: Double, q: Double, gainDb: Double) -> Biquad {
            let A = pow(10, gainDb / 40), w = 2 * Double.pi * f / sr, al = sin(w) / (2 * q), c = cos(w)
            return make(1 + al * A, -2 * c, 1 - al * A, 1 + al / A, -2 * c, 1 - al / A)
        }
        static func lowShelf(_ f: Double, q: Double, gainDb: Double) -> Biquad {
            let A = pow(10, gainDb / 40), w = 2 * Double.pi * f / sr, al = sin(w) / (2 * q), c = cos(w), s = 2 * sqrt(A) * al
            return make(A * ((A + 1) - (A - 1) * c + s), 2 * A * ((A - 1) - (A + 1) * c), A * ((A + 1) - (A - 1) * c - s),
                        (A + 1) + (A - 1) * c + s, -2 * ((A - 1) + (A + 1) * c), (A + 1) + (A - 1) * c - s)
        }
        static func highShelf(_ f: Double, q: Double, gainDb: Double) -> Biquad {
            let A = pow(10, gainDb / 40), w = 2 * Double.pi * f / sr, al = sin(w) / (2 * q), c = cos(w), s = 2 * sqrt(A) * al
            return make(A * ((A + 1) + (A - 1) * c + s), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - s),
                        (A + 1) - (A - 1) * c + s, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - s)
        }
        static func kShelf() -> Biquad { highShelf(1681.97, q: 0.7071, gainDb: 3.9998) }
        static func kHighpass() -> Biquad { highpass(38.13, q: 0.5003) }

        func run(_ x: inout [Float]) {
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            for i in x.indices {
                let v = Double(x[i])
                let y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = v; y2 = y1; y1 = y
                x[i] = Float(y)
            }
        }
    }

    /// equalizador de 5 faixas do Editto: Graves 100 Hz, Corpo 300, Médios 1 k, Presença 3 k, Brilho 8 k
    static let eqBands: [(String, Double, String)] = [("Graves", 100, "low"), ("Corpo", 300, "peak"), ("Médios", 1000, "peak"), ("Presença", 3000, "peak"), ("Brilho", 8000, "high")]
    static let eqPresets: [(String, String, [Double])] = [
        ("natural", "Natural (sem mudança)", [0, 0, 0, 0, 0]), ("clara", "Voz clara (podcast)", [-2, -2, 0, 3, 2]),
        ("encorpada", "Voz encorpada (rádio)", [4, 2, -1, 1, 0]), ("suave", "Suave (menos chiado)", [1, 0, 0, -3, -4]),
        ("celular", "Microfone de celular", [3, 1, -2, 1, -1]), ("lapela", "Microfone de lapela", [-1, -2, 1, 2, 3])]

    static func eqFilters(_ bands: [Double]) -> [Biquad] {
        var out: [Biquad] = []
        for ((_, f, kind), g0) in zip(eqBands, bands) {
            let g = max(-12, min(12, g0))
            if abs(g) < 0.05 { continue }
            switch kind {
            case "low": out.append(.lowShelf(f, q: 0.6, gainDb: g))
            case "high": out.append(.highShelf(f, q: 0.6, gainDb: g))
            default: out.append(.peak(f, q: 1.0, gainDb: g))
            }
        }
        return out
    }

    // MARK: dinâmica
    /// redução de ruído por expansor: abaixa o que fica perto do ruído de fundo (leve: até 8 dB, forte: até 18 dB)
    static func denoise(_ ch: inout [[Float]], mode: String) {
        guard mode != "off", let n = ch.first?.count, n > 0 else { return }
        let maxCut = mode == "forte" ? 18.0 : 8.0
        let win = Int(sr * 0.02)
        var levels: [Double] = []
        var i = 0
        while i < n {
            let e = min(n, i + win)
            var s = 0.0
            for k in i..<e { let v = Double(ch[0][k]); s += v * v }
            levels.append(10 * log10(s / Double(max(1, e - i)) + 1e-12))
            i = e
        }
        let floor = levels.sorted()[Int(Double(levels.count) * 0.15)]
        var gainPrev = 1.0
        for (b, lv) in levels.enumerated() {
            let over = lv - floor
            let cut = over >= 12 ? 0 : maxCut * (1 - over / 12)
            let target = pow(10, -max(0, cut) / 20)
            let a = b * win, e = min(n, a + win)
            for k in a..<e {
                let t = Double(k - a) / Double(max(1, e - a))
                let g = Float(gainPrev + (target - gainPrev) * t)
                for c in ch.indices { ch[c][k] *= g }
            }
            gainPrev = target
        }
    }

    /// compressor (threshold 0.09, razão 3, ataque 8 ms, soltura 140 ms, ganho 1.6) como no Windows
    static func compress(_ ch: inout [[Float]], threshold: Double = 0.09, ratio: Double = 3, attackMs: Double = 8, releaseMs: Double = 140, makeup: Double = 1.6) {
        guard let n = ch.first?.count else { return }
        let att = exp(-1 / (sr * attackMs / 1000)), rel = exp(-1 / (sr * releaseMs / 1000))
        let thrDb = 20 * log10(threshold)
        var env = 0.0
        for i in 0..<n {
            var peak = 0.0
            for c in ch.indices { peak = max(peak, abs(Double(ch[c][i]))) }
            env = peak > env ? att * env + (1 - att) * peak : rel * env + (1 - rel) * peak
            let lv = 20 * log10(env + 1e-9)
            let gr = lv > thrDb ? (thrDb + (lv - thrDb) / ratio) - lv : 0
            let g = Float(pow(10, gr / 20) * makeup)
            for c in ch.indices { ch[c][i] *= g }
        }
    }

    // MARK: loudness (ITU-R BS.1770 / EBU R128)
    static func integratedLoudness(_ ch: [[Float]]) -> Double {
        guard let n = ch.first?.count, n > Int(sr * 0.4) else { return -70 }
        var weighted = ch
        for c in weighted.indices { Biquad.kShelf().run(&weighted[c]); Biquad.kHighpass().run(&weighted[c]) }
        let block = Int(sr * 0.4), hop = Int(sr * 0.1)
        var blocks: [Double] = []
        var s = 0
        while s + block <= n {
            var z = 0.0
            for c in weighted.indices { var acc = 0.0; for k in s..<(s + block) { let v = Double(weighted[c][k]); acc += v * v }; z += acc / Double(block) }
            blocks.append(z)
            s += hop
        }
        let lk: (Double) -> Double = { -0.691 + 10 * log10($0 + 1e-12) }
        let absGated = blocks.filter { lk($0) > -70 }
        guard !absGated.isEmpty else { return -70 }
        let rel = lk(absGated.reduce(0, +) / Double(absGated.count)) - 10
        let gated = absGated.filter { lk($0) > rel }
        guard !gated.isEmpty else { return -70 }
        return lk(gated.reduce(0, +) / Double(gated.count))
    }

    /// limitador com antecipação de 5 ms (pico máximo em dBFS)
    static func limit(_ ch: inout [[Float]], ceilingDb: Double) {
        guard let n = ch.first?.count, n > 0 else { return }
        let ceil = Float(pow(10, ceilingDb / 20))
        let look = Int(sr * 0.005)
        var need = [Float](repeating: 1, count: n)
        for i in 0..<n {
            var p: Float = 0
            for c in ch.indices { p = max(p, abs(ch[c][i])) }
            if p > ceil { need[i] = ceil / p }
        }
        // mínimo da janela à frente (fila monotônica) + soltura suave
        var ahead = [Float](repeating: 1, count: n)
        var dq: [Int] = []
        var head = 0
        var j = n - 1
        while j >= 0 {
            while dq.count > head && need[dq.last!] >= need[j] { dq.removeLast() }
            dq.append(j)
            while dq.count > head && dq[head] > j + look { head += 1 }
            ahead[j] = need[dq[head]]
            j -= 1
        }
        var g: Float = 1
        let rel = Float(exp(-1 / (sr * 0.08)))
        for k in 0..<n {
            let target = ahead[k]
            g = target < g ? target : rel * g + (1 - rel) * target
            for c in ch.indices { ch[c][k] *= g }
        }
    }

    // MARK: efeitos sonoros (porte de sfx.synth)
    struct RNG {
        var state: UInt64
        mutating func next() -> Double { state = state &* 6364136223846793005 &+ 1442695040888963407; return Double(state >> 11) / Double(1 << 53) }
        mutating func normal() -> Double { let u = max(next(), 1e-12), v = next(); return sqrt(-2 * log(u)) * cos(2 * .pi * v) }
    }

    static func lowpassNoise(_ n: Int, _ cut: (Int) -> Double, seed: UInt64) -> [Double] {
        var rng = RNG(state: seed &* 2654435761 &+ 1)
        var y = [Double](repeating: 0, count: n)
        var acc = 0.0
        for i in 0..<n { acc += cut(i) * (rng.normal() - acc); y[i] = acc }
        return y
    }

    static func env(_ n: Int, attack: Double, release: Double) -> [Double] {
        (0..<n).map { i in let t = Double(i) / sr; return min(1, t / max(attack, 1e-3)) * exp(-max(0, t - attack) / max(release, 1e-3)) }
    }

    /// sons do pacote Editto (WAV no app), convertidos para 48 kHz estéreo
    static func packSound(_ kind: String) -> [[Float]]? {
        guard let url = Bundle.main.url(forResource: kind, withExtension: "wav"), let f = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: buf)) != nil,
              let ch = buf.floatChannelData else { return nil }
        let n = Int(buf.frameLength), srcSr = f.processingFormat.sampleRate
        guard n > 1 else { return nil }
        let chs = Int(f.processingFormat.channelCount)
        let m = Int(Double(n) * sr / srcSr)
        var L = [Float](repeating: 0, count: m), R = [Float](repeating: 0, count: m)
        for i in 0..<m {
            let x = Double(i) * srcSr / sr
            let j = min(n - 2, Int(x)), fr = Float(x - Double(j))
            let l = ch[0][j] * (1 - fr) + ch[0][j + 1] * fr
            let r = chs > 1 ? ch[1][j] * (1 - fr) + ch[1][j + 1] * fr : l
            L[i] = l; R[i] = r
        }
        let peak = max(1e-6, max(L.map(abs).max() ?? 0, R.map(abs).max() ?? 0))
        let k = 0.6 / peak
        return [L.map { $0 * k }, R.map { $0 * k }]
    }

    static func synth(_ kind: String) -> [[Float]] {
        if let s = packSound(kind) { return s }
        var L: [Double] = [], R: [Double] = []
        switch kind {
        case "whoosh", "swoosh":
            let d = kind == "whoosh" ? 0.55 : 0.32
            let n = Int(sr * d)
            let y0 = lowpassNoise(n, { i in let t = Double(i) / Double(n - 1); return 0.02 + 0.3 * pow(sin(.pi * t), 2) }, seed: kind == "whoosh" ? 7 : 11)
            for i in 0..<n {
                let t = Double(i) / Double(n - 1)
                let y = y0[i] * pow(sin(.pi * t), 1.5)
                L.append(y * (1 - 0.5 * t)); R.append(y * (0.5 + 0.5 * t))
            }
        case "pop":
            let n = Int(sr * 0.12); let e = env(n, attack: 0.002, release: 0.03); var ph = 0.0
            for i in 0..<n { let t = Double(i) / sr; ph += 2 * .pi * (900 * exp(-t * 30) + 300) / sr; let y = sin(ph) * e[i]; L.append(y); R.append(y) }
        case "tick":
            let n = Int(sr * 0.06); let e = env(n, attack: 0.0008, release: 0.012)
            for i in 0..<n { let t = Double(i) / sr; let y = (sin(2 * .pi * 2400 * t) + 0.4 * sin(2 * .pi * 4800 * t)) * e[i]; L.append(y); R.append(y) }
        case "boom":
            let n = Int(sr * 0.7); let e = env(n, attack: 0.004, release: 0.22); let e2 = env(n, attack: 0.002, release: 0.05)
            let nz = lowpassNoise(n, { _ in 0.05 }, seed: 3); var ph = 0.0
            for i in 0..<n { let t = Double(i) / sr; ph += 2 * .pi * (40 + 90 * exp(-t * 14)) / sr; let y = sin(ph) * e[i] + 0.15 * nz[i] * e2[i]; L.append(y); R.append(y) }
        case "riser":
            let n = Int(sr * 1.3)
            let nz = lowpassNoise(n, { i in let t = Double(i) / Double(n - 1); return 0.01 + 0.25 * t * t }, seed: 5); var ph = 0.0
            for i in 0..<n {
                let t = Double(i) / Double(n - 1)
                ph += 2 * .pi * (180 + 520 * t * t) / sr
                let y = (nz[i] + sin(ph) * 0.35) * pow(t, 2.2) * (1 - min(1, max(0, (t - 0.97) / 0.03)))
                L.append(y); R.append(y)
            }
        case "vineboom":   // "boom" de meme: grave fundo com queda de tom e corpo distorcido
            let n = Int(sr * 1.1); let e = env(n, attack: 0.003, release: 0.38); var ph = 0.0
            for i in 0..<n {
                let t = Double(i) / sr; ph += 2 * .pi * (48 + 140 * exp(-t * 9)) / sr
                let y = tanh(2.6 * (sin(ph) + 0.35 * sin(2 * ph))) * e[i]; L.append(y); R.append(y)
            }
        case "impact":     // pancada seca (abertura, virada)
            let n = Int(sr * 0.5); let e = env(n, attack: 0.001, release: 0.09); let e2 = env(n, attack: 0.001, release: 0.02)
            let nz = lowpassNoise(n, { _ in 0.35 }, seed: 21); var ph = 0.0
            for i in 0..<n { let t = Double(i) / sr; ph += 2 * .pi * (60 + 160 * exp(-t * 25)) / sr; let y = sin(ph) * e[i] + 0.5 * nz[i] * e2[i]; L.append(y); R.append(y) }
        case "camera":     // obturador: dois cliques com ruído
            let n = Int(sr * 0.22); let nz = lowpassNoise(n, { _ in 0.7 }, seed: 31)
            for i in 0..<n {
                let t = Double(i) / sr
                let a = exp(-t / 0.008) + 0.8 * (t > 0.09 ? exp(-(t - 0.09) / 0.012) : 0)
                let y = nz[i] * a; L.append(y); R.append(y)
            }
        case "glitch":     // picotado digital
            let n = Int(sr * 0.35); var rng = RNG(state: 41); var ph = 0.0
            var f = 600.0, on = true
            for i in 0..<n {
                if i % Int(sr * 0.028) == 0 { f = 200 + rng.next() * 2200; on = rng.next() > 0.3 }
                ph += 2 * .pi * f / sr
                let sq: Double = sin(ph) > 0 ? 1 : -1
                let y = on ? 0.6 * sq * (1 - Double(i) / Double(n)) : 0
                L.append(y * (i % 2 == 0 ? 1 : 0.7)); R.append(y)
            }
        case "typing":     // teclado: vários toques
            let n = Int(sr * 0.75); var rng = RNG(state: 51)
            var y = [Double](repeating: 0, count: n)
            var t0 = 0.0
            while t0 < 0.68 {
                let at = Int(t0 * sr); let len = Int(sr * 0.03); let nz = lowpassNoise(len, { _ in 0.6 }, seed: UInt64(at + 3))
                for k in 0..<len where at + k < n { y[at + k] += nz[k] * exp(-Double(k) / sr / 0.006) * (0.6 + 0.4 * rng.next()) }
                t0 += 0.06 + 0.05 * rng.next()
            }
            L = y; R = y
        case "notify":     // notificação de celular (duas notas)
            let n = Int(sr * 0.5)
            for i in 0..<n {
                let t = Double(i) / sr
                let f = t < 0.12 ? 1568.0 : 2093.0
                let a = t < 0.12 ? exp(-t / 0.05) : exp(-(t - 0.12) / 0.12)
                let y = (sin(2 * .pi * f * t) + 0.2 * sin(4 * .pi * f * t)) * a * min(1, t / 0.002); L.append(y); R.append(y)
            }
        case "cash":       // caixa registradora: tilintar + sino
            let n = Int(sr * 0.9); let nz = lowpassNoise(n, { _ in 0.9 }, seed: 61)
            for i in 0..<n {
                let t = Double(i) / sr
                let clink = nz[i] * exp(-t / 0.03) * 0.6
                let bell = t > 0.08 ? (sin(2 * .pi * 2637 * (t - 0.08)) + 0.5 * sin(2 * .pi * 3520 * (t - 0.08))) * exp(-(t - 0.08) / 0.25) : 0
                let y = clink + bell; L.append(y); R.append(y)
            }
        case "scratch":    // arranhão de disco (virada / "mas...")
            let n = Int(sr * 0.45); let nz = lowpassNoise(n, { i in 0.08 + 0.5 * abs(sin(Double(i) / sr * 2 * .pi * 7)) }, seed: 71); var ph = 0.0
            for i in 0..<n {
                let t = Double(i) / sr
                let f = 300 + 900 * abs(sin(2 * .pi * 3.3 * t))
                ph += 2 * .pi * f / sr
                let y = (0.5 * sin(ph) + 0.6 * nz[i]) * min(1, t / 0.01) * (1 - t / 0.45); L.append(y); R.append(y)
            }
        case "bubble":     // bolha (aparição leve)
            let n = Int(sr * 0.16); let e = env(n, attack: 0.002, release: 0.05); var ph = 0.0
            for i in 0..<n { let t = Double(i) / sr; ph += 2 * .pi * (400 + 1400 * t / 0.16) / sr; let y = sin(ph) * e[i]; L.append(y); R.append(y) }
        case "braam":      // impacto cinematográfico grave e longo
            let n = Int(sr * 2.0); let e = env(n, attack: 0.02, release: 0.8); var ph = 0.0, ph2 = 0.0
            for i in 0..<n {
                let t = Double(i) / sr; ph += 2 * .pi * 55 / sr; ph2 += 2 * .pi * 82.5 / sr
                let y = tanh(1.8 * (sin(ph) + 0.6 * sin(ph2) + 0.3 * sin(3 * ph))) * e[i]; L.append(y); R.append(y * 0.95)
            }
        default: // ding
            let n = Int(sr * 1.2); let e = env(n, attack: 0.003, release: 0.35)
            for i in 0..<n {
                let t = Double(i) / sr
                let y = (sin(2 * .pi * 1318.5 * t) + 0.35 * sin(2 * .pi * 2637 * t) + 0.15 * sin(2 * .pi * 3951 * t)) * e[i]
                L.append(y); R.append(y)
            }
        }
        let peak = max(L.map(abs).max() ?? 1, R.map(abs).max() ?? 1) + 1e-9
        return [L.map { Float($0 / peak * 0.8) }, R.map { Float($0 / peak * 0.8) }]
    }

    // MARK: trilha (porte de music.py: base ambiente sintetizada, livre de direitos)
    static func generateMusic(duration: Double, mood: String) -> [[Float]] {
        let notes = ["C": 0, "C#": 1, "D": 2, "D#": 3, "E": 4, "F": 5, "F#": 6, "G": 7, "G#": 8, "A": 9, "A#": 10, "B": 11]
        let moods: [String: ([(String, String)], Double, Bool)] = [
            "A": ([("A", "m"), ("F", "M"), ("C", "M"), ("G", "M")], 70, false),
            "B": ([("D", "m"), ("A#", "M"), ("F", "M"), ("C", "M")], 104, true),
            "C": ([("C", "M"), ("G", "M"), ("A", "m"), ("F", "M")], 84, false)]
        let (prog, bpm, pulse) = moods[mood] ?? moods["C"]!
        var rng = RNG(state: 3)
        let bar = 4 * 60 / bpm
        let n = Int(sr * (duration + 1))
        var L = [Double](repeating: 0, count: n), R = [Double](repeating: 0, count: n)
        func freq(_ semi: Int, _ oct: Int) -> Double { 440 * pow(2, Double(semi - 9) / 12 + Double(oct - 4)) }
        var k = 0
        while Double(k) * bar < duration + 1 {
            let (root, kind) = prog[k % prog.count]
            let r = notes[root]!
            let chord = [r, r + (kind == "m" ? 3 : 4), r + 7, r + 12]
            let a = Int(Double(k) * bar * sr), b = min(n, Int((Double(k + 1) * bar + 0.6) * sr))
            for (j, semi) in chord.enumerated() {
                let f = freq(semi % 12, 3 + (semi >= 12 ? 1 : 0))
                let det = 1 + (rng.next() - 0.5) * 0.004
                let pan = 0.35 + 0.3 * Double(j % 2)
                for i in a..<b {
                    let t = Double(i - a) / sr
                    let env = min(1, t / 0.9) * exp(-max(0, t - bar) * 3)
                    let tone = (sin(2 * .pi * f * det * t) + 0.3 * sin(2 * .pi * 2 * f * t)) * 0.12 * env
                    L[i] += tone * (1 - pan); R[i] += tone * pan
                }
            }
            let fb = freq(r, 2)
            for i in a..<b { let t = Double(i - a) / sr; let env = min(1, t / 0.9) * exp(-max(0, t - bar) * 3); let v = sin(2 * .pi * fb * t) * 0.18 * env; L[i] += v; R[i] += v }
            if pulse {
                let beat = 60 / bpm
                for q in 0..<4 {
                    let s0 = a + Int(Double(q) * beat * sr), len = Int(0.18 * sr)
                    if s0 + len < n { for i in 0..<len { let kt = Double(i) / sr; let v = sin(2 * .pi * (55 + 90 * exp(-kt * 30)) * kt) * exp(-kt * 18) * 0.35; L[s0 + i] += v; R[s0 + i] += v } }
                }
            }
            k += 1
        }
        for (d, g) in [(0.031, 0.35), (0.047, 0.3), (0.089, 0.22), (0.131, 0.15)] {
            let sh = Int(d * sr)
            let l0 = L, r0 = R
            for i in sh..<n { L[i] += r0[i - sh] * g; R[i] += l0[i - sh] * g }
        }
        var peak = 1e-9
        for i in 0..<n {
            let t = Double(i) / sr
            let fade = max(0, min(1, min(t / 2, (duration + 1 - t) / 3)))
            L[i] *= fade; R[i] *= fade
            peak = max(peak, abs(L[i]), abs(R[i]))
        }
        return [L.map { Float($0 / peak * 0.6) }, R.map { Float($0 / peak * 0.6) }]
    }

    /// trilha em loop, nível, fades (1,2 s / 2,5 s) e ducking pela voz (como o sidechaincompress do Windows)
    static func duckedMusic(_ music: [[Float]], voice: [[Float]], levelDb: Double) -> [[Float]] {
        let n = voice[0].count
        guard n > 0, !music[0].isEmpty else { return [[Float](repeating: 0, count: n), [Float](repeating: 0, count: n)] }
        let g0 = pow(10, levelDb / 20)
        var out: [[Float]] = [[Float](repeating: 0, count: n), [Float](repeating: 0, count: n)]
        let m = music[0].count
        let dur = Double(n) / sr
        for i in 0..<n {
            let t = Double(i) / sr
            let fade = min(1, t / 1.2) * min(1, max(0, (dur - t) / 2.5))
            for c in 0..<2 { out[c][i] = music[min(c, music.count - 1)][i % m] * Float(g0 * fade) }
        }
        let thr = 0.02, ratio = 10.0
        let att = exp(-1 / (sr * 0.015)), rel = exp(-1 / (sr * 0.38))
        var env = 0.0
        for i in 0..<n {
            let v = Double(max(abs(voice[0][i]), abs(voice[1][i])))
            env = v > env ? att * env + (1 - att) * v : rel * env + (1 - rel) * v
            if env > thr {
                let over = 20 * log10(env / thr)
                let g = Float(pow(10, -(over - over / ratio) / 20))
                out[0][i] *= g; out[1][i] *= g
            }
        }
        return out
    }

    // MARK: vento

    /// razão entre graves (< 300 Hz) e o resto, em janelas de 20 ms
    static func windProfile(_ x: [Float]) -> (low: [Float], ratio: [Double], lowRms: [Double]) {
        var low = x, high = x
        for f in [Biquad.lowpass(300), Biquad.lowpass(300)] { f.run(&low) }
        for f in [Biquad.highpass(300), Biquad.highpass(300)] { f.run(&high) }
        let win = Int(sr * 0.02)
        var ratio: [Double] = [], lr: [Double] = []
        var i = 0
        while i < x.count {
            let j = min(x.count, i + win)
            var el = 0.0, eh = 0.0
            for k in i..<j { let l = Double(low[k]), h = Double(high[k]); el += l * l; eh += h * h }
            let n = Double(max(1, j - i))
            let rl = sqrt(el / n), rh = sqrt(eh / n)
            ratio.append(rl / (rh + 1e-5)); lr.append(rl)
            i = j
        }
        return (low, ratio, lr)
    }

    /// vento: muito grave e irregular por boa parte do tempo
    static func detectWind(_ source: [[Float]]) -> Bool {
        guard let ch = source.first, ch.count > Int(sr) else { return false }
        let (_, ratio, lr) = windProfile(ch)
        let windy = zip(ratio, lr).filter { $0.0 > 2.4 && $0.1 > 0.006 }.count
        return Double(windy) / Double(max(1, ratio.count)) > 0.25
    }

    /// tira o ronco de vento: corta graves profundos e abaixa os graves só nos momentos de rajada
    static func reduceWind(_ out: inout [[Float]]) {
        let win = Int(sr * 0.02)
        for c in out.indices {
            for f in [Biquad.highpass(110), Biquad.highpass(110)] { f.run(&out[c]) }
            let (low, ratio, _) = windProfile(out[c])
            var g = 1.0
            for (w, r) in ratio.enumerated() {
                let target = r > 2.0 ? max(0.12, 2.0 / r) : 1.0
                let a = w * win, b = min(out[c].count, a + win)
                guard a < b else { break }
                for k in a..<b {
                    g += (target - g) * (target < g ? 0.02 : 0.002)      // abaixa rápido, volta devagar
                    out[c][k] -= Float(1 - g) * low[k]
                }
            }
        }
    }

    /// tratamento da voz: graves de ruído, redução de ruído, presença, equalizador, compressor e volume
    static func treatVoice(_ out: inout [[Float]], eq: [Double], denoise mode: String, gain: Double) {
        for c in out.indices { Biquad.highpass(75).run(&out[c]) }
        denoise(&out, mode: mode)
        let chain: [Biquad] = [.peak(3200, q: 1.2, gainDb: 2)] + eqFilters(eq)
        for f in chain { for c in out.indices { f.run(&out[c]) } }
        compress(&out)
        if abs(gain) > 0.05 {
            let g = Float(pow(10, gain / 20))
            for c in out.indices { for k in out[c].indices { out[c][k] *= g } }
        }
    }

    /// ▶ Ouvir: 6 s a partir de um ponto, com o tratamento e a equalização, sem renderizar o vídeo
    static func preview(_ source: [[Float]], from t: Double, eq: [Double], denoise: String, gain: Double, wind: Bool = false, to url: URL) throws {
        let i0 = max(0, Int(t * sr)), n = min(Int(6 * sr), max(0, source[0].count - i0))
        var seg = source.map { Array($0[i0..<(i0 + n)]) }
        if wind { reduceWind(&seg) }
        treatVoice(&seg, eq: eq, denoise: denoise, gain: gain)
        let lufs = integratedLoudness(seg)
        if lufs > -69 { let g = Float(pow(10, (-16 - lufs) / 20)); for c in seg.indices { for k in seg[c].indices { seg[c][k] *= g } } }
        limit(&seg, ceilingDb: -1.5)
        try? FileManager.default.removeItem(at: url)
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(max(1, n))) else { return }
        buf.frameLength = AVAudioFrameCount(n)
        for c in 0..<2 { seg[min(c, seg.count - 1)].withUnsafeBufferPointer { buf.floatChannelData![c].update(from: $0.baseAddress!, count: n) } }
        let f = try AVAudioFile(forWriting: url, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try f.write(from: buf)
    }

    // MARK: montagem
    /// Gera o áudio final do vídeo editado e grava em arquivo .caf; devolve a duração.
    static func render(_ tl: Timeline, source: [[Float]], music: [[Float]]? = nil, to url: URL) throws -> Double {
        // trechos contíguos na fonte viram um só (divisões visuais não criam "buracos")
        struct Seg { var a: Double; var b: Double; var xfade: Double }
        var segs: [Seg] = []
        for (i, c) in tl.clips.enumerated() {
            if let last = segs.last, abs(last.b - c.srcIn) < 1e-3, c.transitionIn != "dissolve" { segs[segs.count - 1].b = c.srcOut }
            else { segs.append(Seg(a: c.srcIn, b: c.srcOut, xfade: (i > 0 && c.transitionIn == "dissolve") ? c.transitionDur : 0)) }
        }
        let n0 = source[0].count
        var out: [[Float]] = [[], []]
        for s in segs {
            let i0 = max(0, Int((s.a * sr).rounded())), len = max(0, Int(((s.b - s.a) * sr).rounded()))
            var piece: [[Float]] = [[Float](repeating: 0, count: len), [Float](repeating: 0, count: len)]
            for c in 0..<2 { for k in 0..<len where i0 + k < n0 { piece[c][k] = source[c][i0 + k] } }
            let fi = min(len, Int(sr * 0.012)), fo = min(len, Int(sr * 0.018))
            for c in 0..<2 {
                for k in 0..<fi { piece[c][k] *= Float(k) / Float(max(1, fi)) }
                for k in 0..<fo { piece[c][len - 1 - k] *= Float(k) / Float(max(1, fo)) }
            }
            let x = min(Int((s.xfade * sr).rounded()), out[0].count, len)
            if x > 0 {
                let base = out[0].count - x
                for c in 0..<2 {
                    for k in 0..<x {
                        let t = Float(k) / Float(x)
                        out[c][base + k] = out[c][base + k] * (1 - t) + piece[c][k] * t
                    }
                    out[c].append(contentsOf: piece[c][x...])
                }
            } else {
                for c in 0..<2 { out[c].append(contentsOf: piece[c]) }
            }
        }
        if tl.audio.wind { reduceWind(&out) }
        treatVoice(&out, eq: tl.audio.eq, denoise: tl.audio.denoise, gain: tl.audio.voiceGain)
        // trilha com ducking (arquivo seu ou base ambiente gerada)
        var bed: [[Float]]? = music
        if bed == nil, let spec = tl.audio.music, spec.hasPrefix("auto:") { bed = generateMusic(duration: Double(out[0].count) / sr, mood: String(spec.dropFirst(5))) }
        var stats = Stats(voiceLufs: integratedLoudness(out), musicLufs: nil)
        if let bed {
            let mus = duckedMusic(bed, voice: out, levelDb: tl.audio.musicDb)
            stats.musicLufs = integratedLoudness(mus)
            for c in 0..<2 { for k in out[c].indices { out[c][k] += mus[c][k] } }
        }
        lastStats = stats
        // efeitos sonoros
        var cache: [String: [[Float]]] = [:]
        for e in tl.sfx {
            let snd = cache[e.kind] ?? synth(e.kind)
            cache[e.kind] = snd
            let g = Float(pow(10, e.gainDb / 20))
            let at = Int(max(0, e.t) * sr)
            for c in 0..<2 { for k in snd[c].indices where at + k < out[c].count { out[c][at + k] += snd[c][k] * g } }
        }
        // loudness em 2 passagens: mede, ajusta o ganho e limita o pico
        let measured = integratedLoudness(out)
        if measured > -69 {
            let g = Float(pow(10, (tl.audio.lufs - measured) / 20))
            for c in 0..<2 { for k in out[c].indices { out[c][k] *= g } }
        }
        limit(&out, ceilingDb: tl.audio.truePeak - 0.3)
        // grava
        try? FileManager.default.removeItem(at: url)
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(max(1, out[0].count))) else { throw IrixError.audioRead }
        buf.frameLength = AVAudioFrameCount(out[0].count)
        for c in 0..<2 { out[c].withUnsafeBufferPointer { src in buf.floatChannelData![c].update(from: src.baseAddress!, count: out[c].count) } }
        let file = try AVAudioFile(forWriting: url, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buf)
        return Double(out[0].count) / sr
    }
}

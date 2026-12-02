import Foundation

/// Batidas da trilha (para as imagens, zooms e efeitos caírem no ritmo)
enum Beats {
    static let moodBPM: [String: Double] = ["A": 70, "B": 104, "C": 84]

    /// tempos das batidas no vídeo editado (a trilha começa no 0 e repete se for curta)
    static func times(spec: String?, music: [[Float]]?, duration: Double) -> [Double] {
        guard duration > 1 else { return [] }
        if let m = music, let mono = m.first, mono.count > Int(AudioEngine.sr * 2) {
            let (period, phase) = detect(mono, sr: AudioEngine.sr)
            guard period > 0 else { return [] }
            let loop = Double(mono.count) / AudioEngine.sr
            var out: [Double] = []
            var base = 0.0
            while base < duration {
                var t = phase
                while t < loop && base + t < duration { out.append(base + t); t += period }
                base += loop
            }
            return out
        }
        if let spec, spec.hasPrefix("auto:") {
            let bpm = moodBPM[String(spec.dropFirst(5))] ?? 84
            let p = 60 / bpm
            return stride(from: 0.0, to: duration, by: p).map { $0 }
        }
        return []
    }

    /// período (s) e fase da batida: envelope de ataques + autocorrelação entre 70 e 160 BPM
    static func detect(_ x: [Float], sr: Double) -> (Double, Double) {
        let hop = Int(sr * 0.01)
        let n = min(x.count, Int(sr * 60)) / hop
        guard n > 200 else { return (0, 0) }
        var env = [Double](repeating: 0, count: n)
        for i in 0..<n {
            var s = 0.0
            let a = i * hop
            for k in a..<min(a + hop, x.count) { s += Double(x[k] * x[k]) }
            env[i] = log(1e-9 + s / Double(hop))
        }
        var onset = [Double](repeating: 0, count: n)
        for i in 1..<n { onset[i] = max(0, env[i] - env[i - 1]) }
        let mean = onset.reduce(0, +) / Double(n)
        for i in 0..<n { onset[i] = max(0, onset[i] - mean) }
        // período em quadros de 10 ms (70..160 BPM → 86..37 quadros)
        var bestLag = 0, bestV = 0.0
        for lag in 37...86 {
            var v = 0.0
            for i in lag..<n { v += onset[i] * onset[i - lag] }
            // leve preferência por tempos perto de 100 BPM
            let bpm = 6000.0 / Double(lag)
            v *= 1 - 0.15 * abs(bpm - 100) / 60
            if v > bestV { bestV = v; bestLag = lag }
        }
        guard bestLag > 0 else { return (0, 0) }
        var bestPh = 0, bestS = -1.0
        for ph in 0..<bestLag {
            var s = 0.0
            var i = ph
            while i < n { s += onset[i]; i += bestLag }
            if s > bestS { bestS = s; bestPh = ph }
        }
        return (Double(bestLag) * 0.01, Double(bestPh) * 0.01)
    }

    /// leva o início (e o fim) de cada imagem para a batida mais próxima (até 0,3 s), sem encolher demais
    static func snap(_ tl: inout Timeline, beats: [Double]) -> Int {
        guard !beats.isEmpty else { return 0 }
        func near(_ t: Double) -> Double? {
            var lo = 0, hi = beats.count - 1
            while lo < hi { let m = (lo + hi) / 2; if beats[m] < t { lo = m + 1 } else { hi = m } }
            let c = [beats[max(0, lo - 1)], beats[lo]].min { abs($0 - t) < abs($1 - t) }!
            return abs(c - t) <= 0.3 ? c : nil
        }
        var moved = 0
        var prevEnd = 0.0
        for i in tl.broll.indices {
            var b = tl.broll[i]
            if let s = near(b.outStart), s >= prevEnd - 0.01, s < b.outEnd - 0.6 { b.outStart = s; moved += 1 }
            if let e = near(b.outEnd), e > b.outStart + 0.6, e <= tl.duration { b.outEnd = e }
            let next = i + 1 < tl.broll.count ? tl.broll[i + 1].outStart : tl.duration
            b.outEnd = min(b.outEnd, next)
            tl.broll[i] = b
            prevEnd = b.outEnd
        }
        return moved
    }
}

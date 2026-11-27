import Foundation

/// Porte de nexora/voice_activity.py: trechos com voz pela energia (protege fala não transcrita).
enum VoiceActivity {
    static let frame = 0.02

    static func voicedIntervals(samples: [Float], sr: Double, words: [Word]) -> [[Double]] {
        let hop = Int(sr * frame)
        let n = samples.count / max(hop, 1)
        guard n >= 5 else { return [] }
        var db = [Double](repeating: -180, count: n)
        samples.withUnsafeBufferPointer { p in
            for i in 0..<n {
                let base = i * hop
                var sum = 0.0
                for j in 1..<hop {
                    let d = Double(p[base + j] - p[base + j - 1])
                    sum += d * d
                }
                db[i] = 20 * log10(sqrt(sum / Double(hop - 1)) + 1e-9)
            }
        }
        let sorted = db.sorted()
        func pct(_ arr: [Double], _ q: Double) -> Double {
            guard !arr.isEmpty else { return 0 }
            let pos = q / 100 * Double(arr.count - 1)
            let lo = Int(pos.rounded(.down)), hi = min(arr.count - 1, lo + 1)
            return arr[lo] + (arr[hi] - arr[lo]) * (pos - Double(lo))
        }
        let floor = pct(sorted, 12)
        let speech: Double
        if !words.isEmpty {
            let vals = words.map { db[min(n - 1, Int(((($0.start + $0.end) / 2)) / frame))] }.sorted()
            speech = vals.count % 2 == 1 ? vals[vals.count / 2] : (vals[vals.count / 2 - 1] + vals[vals.count / 2]) / 2
        } else {
            speech = pct(sorted, 80)
        }
        let thr = max(floor + 12, speech - 12)
        var raw: [[Double]] = []
        var i = 0
        while i < n {
            if db[i] > thr {
                var j = i
                while j < n && db[j] > thr { j += 1 }
                raw.append([Double(i) * frame, Double(j) * frame])
                i = j
            } else { i += 1 }
        }
        var merged: [[Double]] = []
        for r in raw {
            if let last = merged.last, r[0] - last[1] < 0.12 { merged[merged.count - 1][1] = r[1] } else { merged.append(r) }
        }
        var out: [[Double]] = []
        for m in merged where m[1] - m[0] >= 0.2 {
            let i0 = Int(m[0] / frame), i1 = max(i0 + 1, Int(m[1] / frame))
            let seg = Array(db[i0..<min(i1, n)]).sorted()
            let rel = pct(seg, 80) - speech
            out.append([(m[0] * 1000).rounded() / 1000, (m[1] * 1000).rounded() / 1000, (rel * 10).rounded() / 10])
        }
        return out
    }

    static func islands(_ voiced: [[Double]], _ a: Double, _ b: Double, minLen: Double = 0.2) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for v in voiced {
            var x = v[0], y = v[1]
            let rel = v.count > 2 ? v[2] : 0
            if y <= a || x >= b { continue }
            x = max(a, x); y = min(b, y)
            if y - x >= minLen && (rel >= -6 || y - x >= 0.45) { out.append((x, y)) }
        }
        return out
    }

    static func intervalAt(_ voiced: [[Double]], _ t: Double) -> (Double, Double)? {
        for v in voiced {
            if v.count > 2 && v[2] < -6 { continue }
            if v[0] - 0.03 <= t && t <= v[1] + 0.03 { return (v[0], v[1]) }
            if v[0] > t + 0.03 { break }
        }
        return nil
    }

    /// energia média (dB) de um trecho, usada no ranking de ganchos
    static func energy(_ samples: [Float], sr: Double, _ a: Double, _ b: Double) -> Double {
        let i0 = max(0, Int(a * sr)), i1 = min(samples.count, Int(b * sr))
        guard i1 - i0 >= Int(sr * 0.1) else { return -99 }
        var sum = 0.0
        for k in i0..<i1 { let v = Double(samples[k]); sum += v * v }
        return 20 * log10(sqrt(sum / Double(i1 - i0)) + 1e-9)
    }
}

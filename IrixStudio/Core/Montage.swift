import AVFoundation
import UIKit
import Vision

/// Montagem do dia: vários vídeos (muitos sem fala) viram um mini documentário.
/// Cada take é analisado (nitidez, luz, tremor, fala, horário em que foi gravado), o melhor trecho de cada um é escolhido,
/// tudo entra em ordem de horário com transições suaves, e a IA organiza capítulos e o título.
/// Capítulos, relógio, visual de documentário, abertura e fim viram camadas editáveis (cartões de estilo).
final class MontageOnce: @unchecked Sendable {
    private var done = false; private let lock = NSLock()
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

enum Montage {
    struct Options {
        var title = ""            // abertura (vazio = a IA sugere)
        var subtitle = ""
        var ending = ""           // texto final, ex.: "Continua na Parte 3"
        var target: Double = 75   // duração alvo em segundos
        var clock = true
        var chapters = true
        var listen = true         // transcrever a fala de cada take
    }

    /// espera no máximo `seconds`; se travar, segue com `fallback` (não depende do trabalho aceitar cancelamento)
    static func race<T: Sendable>(_ seconds: Double, fallback: T, _ op: @escaping @Sendable () async -> T) async -> T {
        let once = MontageOnce()
        return await withCheckedContinuation { (c: CheckedContinuation<T, Never>) in
            let work = Task { let v = await op(); if once.claim() { c.resume(returning: v) } }
            Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); if once.claim() { work.cancel(); c.resume(returning: fallback) } }
        }
    }

    struct Sample { var t: Double; var sharp: Double; var luma: Double; var motion: Double; var thumb: [Float] }
    struct Take {
        var url: URL
        var created: Date?
        var duration: Double
        var words: [Word] = []
        var samples: [Sample] = []
        var labels: [String] = []
        var a: Double = 0, b: Double = 0
        var score: Double = 0
        var speech: Bool { !words.isEmpty }
        var text: String { words.map(\.text).joined(separator: " ") }
    }
    struct Chapter { var index: Int; var title: String }
    struct Plan { var takes: [Take]; var chapters: [Chapter]; var title: String; var subtitle: String; var ending: String; var notes: [String] }

    // MARK: análise

    static func analyze(_ urls: [URL], listen: Bool = true, progress: @escaping (String, Double) -> Void) async -> [Take] {
        var out: [Take] = []
        for (k, u) in urls.enumerated() {
            progress("Analisando o take \(k + 1) de \(urls.count)", Double(k) / Double(max(1, urls.count)))
            let asset = AVURLAsset(url: u)
            let dur = (try? await asset.load(.duration).seconds) ?? 0
            guard dur > 0.8 else { continue }
            var take = Take(url: u, created: await creationDate(asset, u), duration: dur)
            take.samples = await sampleFrames(asset, duration: dur)
            if listen, let audio = try? await AudioAnalysis.load(from: u), audio.duration > 0.5 {
                let words: [Word] = await race(max(20, audio.duration * 1.5), fallback: []) { (try? await Transcriber.transcribe(audio, progress: { _ in })) ?? [] }
                // fala de verdade: pelo menos 2 palavras (evita ruído virando "palavra")
                take.words = words.count >= 2 ? words : []
            }
            out.append(take)
        }
        return out
    }

    static func creationDate(_ asset: AVURLAsset, _ u: URL) async -> Date? {
        if let item = try? await asset.load(.creationDate), let d = try? await item.load(.dateValue) { return d }
        for m in (try? await asset.load(.commonMetadata)) ?? [] where m.commonKey == .commonKeyCreationDate {
            if let d = try? await m.load(.dateValue) { return d }
            if let s = try? await m.load(.stringValue), let d = ISO8601DateFormatter().date(from: s) { return d }
        }
        return nil
    }

    /// quadros pequenos a cada ~0,5 s: nitidez, luz, movimento e miniatura para achar takes repetidos
    static func sampleFrames(_ asset: AVURLAsset, duration: Double) async -> [Sample] {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 120, height: 120)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        let step = max(0.5, duration / 40)
        var out: [Sample] = []
        var prev: [Float]? = nil
        var t = min(0.2, duration / 2)
        while t < duration - 0.05 {
            if let (cg, _) = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) {
                let g = gray(cg, 48)
                var lap: Float = 0, sum: Float = 0
                for y in 1..<47 { for x in 1..<47 {
                    let i = y * 48 + x
                    lap += abs(4 * g[i] - g[i - 1] - g[i + 1] - g[i - 48] - g[i + 48])
                } }
                for v in g { sum += v }
                var mot: Float = 0
                if let p = prev { for i in 0..<g.count { mot += abs(g[i] - p[i]) }; mot /= Float(g.count) }
                var th = [Float](repeating: 0, count: 64)
                for y in 0..<48 { for x in 0..<48 { th[(y / 6) * 8 + x / 6] += g[y * 48 + x] / 36 } }
                out.append(Sample(t: t, sharp: Double(lap / (46 * 46)), luma: Double(sum / Float(g.count)), motion: Double(mot), thumb: th))
                prev = g
            }
            t += step
        }
        return out
    }

    private static func gray(_ cg: CGImage, _ n: Int) -> [Float] {
        var px = [UInt8](repeating: 0, count: n * n)
        let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        ctx?.interpolationQuality = .medium
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        return px.map { Float($0) / 255 }
    }

    // MARK: escolha dos melhores takes

    static func choose(_ takes0: [Take], _ o: Options) async -> ([Take], [String]) {
        var notes: [String] = []
        var takes = takes0
        // ordem do dia: pelo horário de gravação (quando todos têm), senão a ordem em que você escolheu
        if takes.allSatisfy({ $0.created != nil }) { takes.sort { $0.created! < $1.created! } }
        else { notes.append("Alguns vídeos não têm o horário de gravação: mantive a ordem em que você escolheu.") }
        let allSharp = takes.flatMap { $0.samples.map(\.sharp) }.sorted()
        let ref = max(1e-4, allSharp.isEmpty ? 1 : allSharp[allSharp.count / 2])
        func q(_ s: Sample) -> Double {
            let sharp = min(1.3, s.sharp / ref)
            let expo = max(0, 1 - abs(s.luma - 0.48) * 2.2)
            let stab = s.motion < 0.03 ? 1 : max(0, 1 - (s.motion - 0.03) * 10)
            return 0.45 * sharp + 0.25 * expo + 0.3 * stab
        }
        for k in takes.indices { takes[k].score = takes[k].samples.isEmpty ? 0.3 : takes[k].samples.map(q).reduce(0, +) / Double(takes[k].samples.count) }

        // takes repetidos (mesma cena gravada de novo em poucos minutos): fica o melhor
        var drop = Set<Int>()
        for k in takes.indices.dropFirst() where !takes[k].speech && !takes[k - 1].speech && !drop.contains(k - 1) {
            guard let a = takes[k - 1].samples.dropFirst(takes[k - 1].samples.count / 2).first?.thumb, let b = takes[k].samples.dropFirst(takes[k].samples.count / 2).first?.thumb else { continue }
            let d = zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Float(a.count)
            let close = (takes[k].created.flatMap { c in takes[k - 1].created.map { abs(c.timeIntervalSince($0)) } } ?? 0) < 180
            if d < 0.045 && close { drop.insert(takes[k].score >= takes[k - 1].score ? k - 1 : k) }
        }
        if !drop.isEmpty { notes.append("\(drop.count) take(s) repetido(s) ficaram de fora (usei o mais nítido).") }
        takes = takes.enumerated().filter { !drop.contains($0.offset) }.map(\.element)

        // trechos com fala ficam inteiros (com uma folga); os outros dividem o tempo que sobra
        for k in takes.indices where takes[k].speech {
            let w = takes[k].words
            takes[k].a = max(0, w.first!.start - 0.4)
            takes[k].b = min(takes[k].duration, w.last!.end + 0.6)
            if takes[k].b - takes[k].a > 16 { takes[k].b = takes[k].a + 16 }
        }
        let speechT = takes.filter(\.speech).reduce(0) { $0 + $1.b - $1.a }
        var silent = takes.indices.filter { !takes[$0].speech }
        var budget = max(Double(silent.count) * 2.2, o.target - speechT)
        // tempo curto demais para todos: saem os takes mais fracos
        while !silent.isEmpty && Double(silent.count) * 2.2 > max(8, o.target - speechT) && silent.count > 4 {
            let worst = silent.min { takes[$0].score < takes[$1].score }!
            silent.removeAll { $0 == worst }
            takes[worst].b = -1
            budget = max(8, o.target - speechT)
        }
        let removedWeak = takes.filter { $0.b < 0 }.count
        if removedWeak > 0 { notes.append("\(removedWeak) take(s) mais fracos ficaram de fora para o vídeo ter cerca de \(Int(o.target)) s.") }
        let base = min(6, max(2.2, budget / Double(max(1, silent.count))))
        let meanScore = silent.map { takes[$0].score }.reduce(0, +) / Double(max(1, silent.count))
        for k in silent {
            let tk = takes[k]
            let rel = meanScore > 0 ? tk.score / meanScore : 1
            var L = min(tk.duration - 0.4, base * min(1.4, max(0.75, rel)))
            if L < 1.2 { L = min(tk.duration, max(1.0, tk.duration - 0.1)) }
            // janela com a melhor média de qualidade, longe do começo tremido
            var best = (0.0, -1.0)
            var s = min(0.3, max(0, tk.duration - L))
            while s + L <= tk.duration + 0.001 {
                let inside = tk.samples.filter { $0.t >= s && $0.t <= s + L }
                let v = inside.isEmpty ? 0.3 : inside.map(q).reduce(0, +) / Double(inside.count)
                if v > best.1 { best = (s, v) }
                s += 0.25
            }
            takes[k].a = best.0; takes[k].b = min(tk.duration, best.0 + L)
        }
        takes.removeAll { $0.b <= $0.a + 0.5 }
        // etiquetas da cena (o que aparece) para a IA dar nome aos capítulos
        for k in takes.indices { takes[k].labels = await labels(takes[k].url, at: (takes[k].a + takes[k].b) / 2) }
        return (takes, notes)
    }

    static func labels(_ u: URL, at t: Double) async -> [String] {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: u))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 360, height: 360)
        guard let (cg, _) = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { return [] }
        let req = VNClassifyImageRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).filter { $0.confidence > 0.25 }.prefix(4).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
    }

    // MARK: capítulos e título

    static func organize(_ takes: [Take], _ o: Options, llm: LLMClient?, notes: [String]) async -> Plan {
        var plan = Plan(takes: takes, chapters: [], title: o.title, subtitle: o.subtitle, ending: o.ending, notes: notes)
        let fmt = DateFormatter(); fmt.dateFormat = "HH:mm"
        if let llm, o.chapters || o.title.isEmpty {
            let list = takes.enumerated().map { i, t in
                "\(i) | \(t.created.map { fmt.string(from: $0) } ?? "--:--") | cena: \(t.labels.joined(separator: ", "))" + (t.speech ? " | fala: \"\(t.text.prefix(120))\"" : "")
            }.joined(separator: "\n")
            let sys = """
            Você monta mini documentários do dia a dia para Reels, em português do Brasil. Recebe os takes em ordem (índice | horário | o que aparece na cena, em inglês | fala, quando há).
            Divida em capítulos que contam a história do dia (de 3 a 6 quando houver 8 takes ou mais; menos se houver poucos), na ordem, cada um começando num take. Títulos de capítulo com 1 a 3 palavras em caixa alta, concretos (ex.: "A CHEGADA", "A SALA", "O LASER", "SAINDO DA SALA"). Use só o que as cenas e falas mostram.
            Sugira também um título curto de abertura (2 a 4 palavras) e um subtítulo opcional curto.
            Responda {"titulo":"","subtitulo":"","capitulos":[{"inicio":0,"titulo":""}]}
            """
            if let js = try? await LLMClient.withDeadline(30, { try await llm.completeJSON(system: sys, user: "Takes:\n\(list)") }) {
                if plan.title.isEmpty { plan.title = (js["titulo"] as? String) ?? "" }
                if plan.subtitle.isEmpty && o.title.isEmpty { plan.subtitle = (js["subtitulo"] as? String) ?? "" }
                if o.chapters {
                    var seen = Set<Int>()
                    for c in (js["capitulos"] as? [[String: Any]]) ?? [] {
                        guard let i = (c["inicio"] as? Int) ?? (c["inicio"] as? String).flatMap(Int.init), takes.indices.contains(i), !seen.contains(i),
                              let t = (c["titulo"] as? String)?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { continue }
                        seen.insert(i); plan.chapters.append(Chapter(index: i, title: t.uppercased()))
                    }
                    plan.chapters.sort { $0.index < $1.index }
                }
            } else { plan.notes.append("A IA não respondeu: montei sem nomes de capítulo.") }
        }
        // sem IA: capítulo novo quando passa muito tempo entre um take e outro
        if o.chapters && plan.chapters.isEmpty && takes.count >= 6 {
            var idx = [0]
            for k in takes.indices.dropFirst() {
                if let a = takes[k - 1].created, let b = takes[k].created, b.timeIntervalSince(a) > 20 * 60 { idx.append(k) }
            }
            if idx.count >= 2 { plan.chapters = idx.enumerated().map { Chapter(index: $0.element, title: "PARTE \($0.offset + 1)") } }
        }
        return plan
    }

    // MARK: montagem

    /// junta os trechos com dissolve; devolve o vídeo e as camadas (capítulos, relógio, visual, abertura, fim) nos tempos do vídeo montado
    static func render(_ plan: Plan, _ o: Options, to out: URL, progress: @escaping (Double) -> Void) async throws -> [MotionCard] {
        let comp = AVMutableComposition()
        let render = CGSize(width: 1080, height: 1920)
        let vTracks = (0..<2).compactMap { _ in comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) }
        let aTracks = (0..<2).compactMap { _ in comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
        guard vTracks.count == 2, aTracks.count == 2 else { throw IrixError.export("não consegui montar") }
        let fade = 0.45
        struct Placed { var start: Double; var end: Double; var track: Int; var transform: CGAffineTransform; var speech: Bool }
        var placed: [Placed] = []
        var cursor = 0.0
        for (i, tk) in plan.takes.enumerated() {
            let asset = AVURLAsset(url: tk.url)
            guard let v = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let len = tk.b - tk.a
            let overlap = (placed.last.map { $0.end - $0.start >= 1.2 } ?? false) && len >= 1.2 ? fade : 0
            let start = max(0, cursor - overlap)
            let tr = i % 2
            let range = CMTimeRange(start: CMTime(seconds: tk.a, preferredTimescale: 600), duration: CMTime(seconds: len, preferredTimescale: 600))
            let at = CMTime(seconds: start, preferredTimescale: 600)
            try vTracks[tr].insertTimeRange(range, of: v, at: at)
            if let au = try await asset.loadTracks(withMediaType: .audio).first { try? aTracks[tr].insertTimeRange(range, of: au, at: at) }
            // preenche a tela em pé (corta as laterais de vídeos deitados)
            let t = try await v.load(.preferredTransform)
            let nat = try await v.load(.naturalSize)
            let r = CGRect(origin: .zero, size: nat).applying(t)
            let sz = CGSize(width: abs(r.width), height: abs(r.height))
            let s = max(render.width / sz.width, render.height / sz.height)
            var m = t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
            m = m.concatenating(CGAffineTransform(scaleX: s, y: s))
            m = m.concatenating(CGAffineTransform(translationX: (render.width - sz.width * s) / 2, y: (render.height - sz.height * s) / 2))
            placed.append(Placed(start: start, end: start + len, track: tr, transform: m, speech: tk.speech))
            cursor = start + len
            progress(0.3 * Double(i + 1) / Double(plan.takes.count))
        }
        guard let total = placed.last?.end, total > 0 else { throw IrixError.export("nenhum trecho válido") }
        func ct(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
        // instruções: trecho sozinho e, entre dois, o dissolve
        var ins: [AVMutableVideoCompositionInstruction] = []
        for (i, p) in placed.enumerated() {
            let soloStart = i > 0 ? max(p.start, placed[i - 1].end) : p.start
            let soloEnd = i + 1 < placed.count ? min(p.end, placed[i + 1].start) : p.end
            if soloEnd > soloStart + 0.001 {
                let x = AVMutableVideoCompositionInstruction()
                x.timeRange = CMTimeRange(start: ct(soloStart), end: ct(soloEnd))
                let l = AVMutableVideoCompositionLayerInstruction(assetTrack: vTracks[p.track])
                l.setTransform(p.transform, at: ct(soloStart))
                x.layerInstructions = [l]
                ins.append(x)
            }
            if i + 1 < placed.count, placed[i + 1].start < p.end - 0.001 {
                let n = placed[i + 1]
                let x = AVMutableVideoCompositionInstruction()
                x.timeRange = CMTimeRange(start: ct(n.start), end: ct(p.end))
                let top = AVMutableVideoCompositionLayerInstruction(assetTrack: vTracks[p.track])
                top.setTransform(p.transform, at: ct(n.start))
                top.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: x.timeRange)
                let bottom = AVMutableVideoCompositionLayerInstruction(assetTrack: vTracks[n.track])
                bottom.setTransform(n.transform, at: ct(n.start))
                x.layerInstructions = [top, bottom]
                ins.append(x)
            }
        }
        let vc = AVMutableVideoComposition()
        vc.renderSize = render
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        vc.instructions = ins
        // som de cada take: fala inteira, o resto baixinho (a trilha entra depois), com rampa nos dissolves
        let mix = AVMutableAudioMix()
        mix.inputParameters = aTracks.enumerated().map { k, track in
            let prm = AVMutableAudioMixInputParameters(track: track)
            prm.setVolume(0, at: .zero)
            for p in placed where p.track == k {
                let vol: Float = p.speech ? 1 : 0.3
                prm.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: ct(p.start), duration: ct(min(fade, p.end - p.start))))
                prm.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: ct(max(p.start, p.end - fade)), end: ct(p.end)))
            }
            return prm
        }
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw IrixError.export("não consegui exportar") }
        ex.videoComposition = vc
        ex.audioMix = mix
        ex.outputURL = out
        ex.outputFileType = .mov
        try? FileManager.default.removeItem(at: out)
        let timer = Task { while !Task.isCancelled { progress(0.3 + 0.7 * Double(ex.progress)); try? await Task.sleep(nanoseconds: 300_000_000) } }
        await ex.export()
        timer.cancel()
        guard ex.status == .completed else { throw IrixError.export("falha ao montar: \(ex.error?.localizedDescription ?? "erro")") }

        // camadas
        var cards: [MotionCard] = []
        cards.append(MotionCard(kind: "st_look", start: 0, end: total, push: 0))
        if o.clock {
            let fmt = DateFormatter(); fmt.dateFormat = "HH:mm"
            var cur: MotionCard? = nil
            for (i, p) in placed.enumerated() {
                guard let d = plan.takes[i].created else { continue }
                let s = fmt.string(from: d)
                if var c = cur, c.title == s { c.end = p.end; cur = c; continue }
                if let c = cur { cards.append(c) }
                var c = MotionCard(kind: "st_hora", start: p.start, end: p.end, push: 0); c.title = s
                cur = c
            }
            if let c = cur { cards.append(c) }
        }
        if !plan.title.isEmpty {
            var c = MotionCard(kind: "st_abertura", start: 0.3, end: min(total, 3.6), push: 0)
            c.title = plan.title; c.sub = plan.subtitle
            cards.append(c)
        }
        for (n, ch) in plan.chapters.enumerated() where placed.indices.contains(ch.index) {
            let s = placed[ch.index].start + (ch.index == 0 && !plan.title.isEmpty ? 3.4 : 0.2)
            guard s < total - 1.5 else { continue }
            var c = MotionCard(kind: "st_capitulo", start: s, end: min(total, s + 3.4), push: 0)
            c.title = ch.title; c.tag = String(format: "%02d", n + 1)
            cards.append(c)
        }
        if !plan.ending.isEmpty {
            var c = MotionCard(kind: "st_fim", start: max(0, total - 3.2), end: total, push: 0)
            c.title = plan.ending
            // destaque: "Parte 3" quando houver, senão a última palavra
            if let r = plan.ending.range(of: #"[Pp]arte \d+"#, options: .regularExpression) { c.highlight = String(plan.ending[r]) }
            else { c.highlight = plan.ending.split(separator: " ").last.map(String.init) ?? "" }
            cards.append(c)
        }
        return cards
    }
}

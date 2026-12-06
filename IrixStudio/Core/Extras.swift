import Foundation
import AVFoundation
import Vision

/// Porte de nexora/burned_text.py: o vídeo já tem legenda gravada na imagem? (OCR do Vision em 8 quadros,
/// comparado com a fala). Se tiver, as legendas do Editto ficam desligadas para não duplicar o texto.
enum BurnedText {
    static func detect(_ url: URL, _ tr: Transcript, samples: Int = 8) async -> (detected: Bool, ratio: Double, examples: [String]) {
        let asset = AVURLAsset(url: url)
        let d = (try? await asset.load(.duration).seconds) ?? 0
        guard d > 0 else { return (false, 0, []) }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 960, height: 960)
        let words = tr.words.map { (TextUtil.stripAccents(TextUtil.norm($0.text)), $0.start, $0.end) }
        let spoken = Set(words.map(\.0).filter { $0.count >= 3 })
        var hits = 0, frames = 0
        var found: [String] = []
        for k in 0..<samples {
            let t = d * (Double(k) + 0.5) / Double(samples)
            guard let (img, _) = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { continue }
            frames += 1
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .fast
            req.recognitionLanguages = ["pt-BR"]
            try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
            let toks = (req.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.6 }
                .flatMap { TextUtil.norm($0.string).split(separator: " ").map { TextUtil.stripAccents(String($0)) } }.filter { $0.count >= 3 }
            let near = Set(words.filter { $0.1 - 2.5 <= t && t <= $0.2 + 2.5 && $0.0.count >= 3 }.map(\.0))
            let match = toks.filter { near.contains($0) && !TextUtil.stopwords.contains($0) }
            if Set(match).count >= 3 { hits += 1; found.append(match.prefix(6).joined(separator: " ")) }
        }
        let ratio = frames > 0 ? Double(hits) / Double(frames) : 0
        _ = spoken
        return (ratio >= 0.5, ratio, Array(found.prefix(3)))
    }
}

/// Porte de nexora/analysis/llm_refine.py: a IA só reclassifica frases existentes (por id); nunca cria tempos.
enum LLMRefine {
    static let allowed: Set<String> = ["hook", "emphasis", "false_start", "retake", "final", "humor", "emotion", "key_message", "off_topic"]
    static let system = """
    Você é um diretor criativo de vídeo experiente. Recebe a transcrição de um vídeo bruto dividida em frases com id. Analise tema, mensagem principal, momentos de impacto, humor e emoção, falsos começos, repetições e trechos fora do assunto. Nunca invente frases nem tempos. Responda em JSON:
    {"topic": str, "main_message": str, "sentences": [{"id": int, "score": 0..1, "add_tags": [..], "remove_tags": [..], "reason": str}]}
    Tags permitidas: hook, emphasis, false_start, retake, final, humor, emotion, key_message, off_topic.
    """

    static func refine(_ an: Analysis, llm: LLMClient) async -> (Analysis, String) {
        var an = an
        let payload: [[String: Any]] = an.sentences.map { ["id": $0.id, "t": [($0.start * 100).rounded() / 100, ($0.end * 100).rounded() / 100], "text": $0.text, "tags": $0.tags, "score": $0.score] }
        guard let data = try? JSONSerialization.data(withJSONObject: ["frases": payload]), let user = String(data: data, encoding: .utf8) else { return (an, "heurística") }
        let out: [String: Any]
        do { out = try await llm.completeJSON(system: system, user: user) } catch { return (an, "heurística (IA indisponível: \(error.localizedDescription))") }
        for item in (out["sentences"] as? [[String: Any]]) ?? [] {
            guard let id = (item["id"] as? NSNumber)?.intValue, let k = an.sentences.firstIndex(where: { $0.id == id }) else { continue }
            if let sc = item["score"] as? NSNumber { an.sentences[k].score = (max(0, min(1, sc.doubleValue)) * 1000).rounded() / 1000 }
            for t in (item["add_tags"] as? [String]) ?? [] where allowed.contains(t) && !an.sentences[k].tags.contains(t) { an.sentences[k].tags.append(t) }
            for t in (item["remove_tags"] as? [String]) ?? [] where allowed.contains(t) { an.sentences[k].tags.removeAll { $0 == t } }
            if let r = item["reason"] as? String, !r.isEmpty { an.sentences[k].tags.append("llm:" + String(r.prefix(120))) }
        }
        if let t = out["topic"] as? String, !t.isEmpty { an.topic = String(t.prefix(200)) }
        if let m = out["main_message"] as? String, !m.isEmpty { an.mainMessage = String(m.prefix(400)) }
        let hooks = an.sentences.indices.filter { an.sentences[$0].has("hook") }.sorted { an.sentences[$0].score > an.sentences[$1].score }
        for k in hooks.dropFirst() { an.sentences[k].tags.removeAll { $0 == "hook" } }
        return (an, "heurística + IA (\(LLMClient.lastUsed.components(separatedBy: " às").first ?? "IA"))")
    }
}

/// Sua biblioteca de clipes (porte de broll.LocalLibrary): uma pasta escolhida em Arquivos; o nome do arquivo descreve o conteúdo.
struct LocalLibrarySource: BrollSource {
    var name: String { "biblioteca local" }
    var photos: Bool { false }
    let folder: URL

    static let bookmarkKey = "broll_dir_bookmark"
    static func saved() -> LocalLibrarySource? {
        guard let d = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let u = try? URL(resolvingBookmarkData: d, bookmarkDataIsStale: &stale) else { return nil }
        return LocalLibrarySource(folder: u)
    }
    static func save(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        if let d = try? url.bookmarkData() { UserDefaults.standard.set(d, forKey: bookmarkKey) }
    }

    func items() -> [(URL, Set<String>)] {
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        guard let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var out: [(URL, Set<String>)] = []
        for case let u as URL in en where ["mp4", "mov", "m4v"].contains(u.pathExtension.lowercased()) {
            let stem = u.deletingPathExtension().lastPathComponent.replacingOccurrences(of: #"[_\-.]+"#, with: " ", options: .regularExpression)
            out.append((u, Set(TextUtil.stripAccents(TextUtil.norm(stem)).split(separator: " ").map(String.init))))
        }
        return out
    }

    func search(_ query: String, lang: String) async throws -> [BrollCandidate] {
        let q = Set(TextUtil.stripAccents(TextUtil.norm(query)).split(separator: " ").map(String.init).filter { $0.count >= 3 })
        func score(_ toks: Set<String>) -> Int { toks.filter { t in t.count >= 3 && q.contains { t.hasPrefix($0.prefix(5)) || $0.hasPrefix(t.prefix(5)) } }.count }
        let scored = items().map { (score($0.1), $0.0) }.filter { $0.0 > 0 }.sorted { $0.0 > $1.0 }.prefix(6)
        var out: [BrollCandidate] = []
        for (_, u) in scored {
            let ok = folder.startAccessingSecurityScopedResource()
            let a = AVURLAsset(url: u)
            let d = (try? await a.load(.duration).seconds) ?? 0
            let sz = (try? await a.loadTracks(withMediaType: .video).first?.load(.naturalSize)) ?? .zero
            if ok { folder.stopAccessingSecurityScopedResource() }
            let tags = u.deletingPathExtension().lastPathComponent.lowercased().split(whereSeparator: { "_-. ".contains($0) }).map { TextUtil.stripAccents(String($0)) }.joined(separator: ", ")
            out.append(BrollCandidate(provider: "local", id: u.lastPathComponent, url: nil, path: nil, width: Int(sz.width), height: Int(sz.height), duration: d,
                                      credit: "Biblioteca pessoal", page: u.path, tags: tags, extra: u.path))
        }
        return out
    }

    /// copia o clipe para o app (o acesso à pasta é temporário)
    func fetch(_ c: BrollCandidate) async throws -> String {
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        let dst = IrixSettings.cacheDir.appendingPathComponent("local_\(BrollNet.sha(c.extra))_\(c.id)")
        if !FileManager.default.fileExists(atPath: dst.path) { try FileManager.default.copyItem(at: URL(fileURLWithPath: c.extra), to: dst) }
        return dst.path
    }

    static func relevance(_ fileTags: String, _ concept: BrollConcept, _ sentenceWords: Set<String>) -> Double {
        let toks = BrollConcepts.tagTokens(fileTags).filter { $0.count >= 3 }
        let stems = concept.stems.union(sentenceWords.filter { $0.count >= 4 })
        var hits = toks.filter { t in stems.contains { t.hasPrefix($0) || $0.hasPrefix(t) } }.count
        hits += toks.intersection(concept.tags).count
        return min(1, 0.5 * Double(hits))
    }
}

import Foundation
import AVFoundation
import UIKit
import CryptoKit

/// Porte de nexora/broll.py: onde uma imagem de apoio ajuda, busca nos bancos (Pixabay, Pexels, Unsplash, Openverse)
/// e insere sobre a fala. Regras: nunca nos 3 primeiros segundos, nem na conclusão ou destaques, 1,8 a 3,2 s,
/// intervalo mínimo e teto de cobertura por estilo. A voz continua; só a imagem muda.
struct BrollCandidate {
    var provider: String
    var id: String
    var url: String?
    var path: String?
    var width: Int
    var height: Int
    var duration: Double
    var credit: String
    var page: String
    var tags = ""
    var kind = "video"
    var popularity = 0.0
    var extra = ""
}

protocol BrollSource {
    var name: String { get }
    var photos: Bool { get }
    func search(_ query: String, lang: String) async throws -> [BrollCandidate]
    func fetch(_ c: BrollCandidate) async throws -> String
}

enum BrollNet {
    static func sha(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).description }

    static func cachedJSON(_ key: String, _ call: () async throws -> Data) async throws -> [String: Any] {
        let f = IrixSettings.cacheDir.appendingPathComponent("q_\(sha(key)).json")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: f.path), let m = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(m) < 24 * 3600, let d = try? Data(contentsOf: f) {
            return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        }
        let d = try await call()
        try? d.write(to: f)
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }

    static func get(_ url: String, params: [String: String], headers: [String: String] = [:]) async throws -> (Int, Data) {
        var c = URLComponents(string: url)!
        c.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 25
        req.setValue("IrixStudio/iOS", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (d, r) = try await URLSession.shared.data(for: req)
        return ((r as? HTTPURLResponse)?.statusCode ?? 0, d)
    }

    static func download(_ url: String, to dst: URL, headers: [String: String] = [:]) async throws -> String {
        if FileManager.default.fileExists(atPath: dst.path) { return dst.path }
        var req = URLRequest(url: URL(string: url)!)
        req.timeoutInterval = 120
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (tmp, r) = try await URLSession.shared.download(for: req)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw IrixError.export("download falhou") }
        try? FileManager.default.removeItem(at: dst)
        try FileManager.default.moveItem(at: tmp, to: dst)
        return dst.path
    }
}

struct PixabaySource: BrollSource {
    let key: String
    var name: String { "Pixabay" }
    var photos: Bool { false }
    func search(_ query: String, lang: String = "en") async throws -> [BrollCandidate] {
        let data = try await BrollNet.cachedJSON("pixabay3|\(lang)|\(query)") {
            let (code, d) = try await BrollNet.get("https://pixabay.com/api/videos/", params: ["key": key, "q": String(query.prefix(100)), "lang": lang,
                                                                                               "safesearch": "true", "per_page": "80", "video_type": "film"])
            guard code == 200 else { throw IrixError.export("Pixabay respondeu \(code)") }
            return d
        }
        var out: [BrollCandidate] = []
        for h in (data["hits"] as? [[String: Any]]) ?? [] {
            let vids = (h["videos"] as? [String: [String: Any]]) ?? [:]
            var order = ["large", "medium", "small"]
            if let lg = vids["large"], (lg["width"] as? Int ?? 0) > 2600 { order = ["medium", "large", "small"] }
            guard let v = order.compactMap({ vids[$0] }).first(where: { ($0["url"] as? String)?.isEmpty == false }) else { continue }
            let likes = Double(h["likes"] as? Int ?? 0), dls = Double(h["downloads"] as? Int ?? 0)
            out.append(BrollCandidate(provider: "Pixabay", id: "\(h["id"] ?? "")", url: v["url"] as? String, path: nil, width: v["width"] as? Int ?? 0,
                                      height: v["height"] as? Int ?? 0, duration: (h["duration"] as? NSNumber)?.doubleValue ?? 0,
                                      credit: "\(h["user"] ?? "autor") / Pixabay", page: h["pageURL"] as? String ?? "https://pixabay.com",
                                      tags: h["tags"] as? String ?? "", popularity: min(1, log10(1 + likes + dls / 20) / 3.5)))
        }
        return out
    }
    func fetch(_ c: BrollCandidate) async throws -> String {
        try await BrollNet.download(c.url!, to: IrixSettings.cacheDir.appendingPathComponent("pixabay_\(c.id).mp4"))
    }
}

struct PexelsSource: BrollSource {
    let key: String
    var name: String { "Pexels" }
    var photos: Bool { false }
    func search(_ query: String, lang: String = "en") async throws -> [BrollCandidate] {
        let data = try await BrollNet.cachedJSON("pexels3|\(lang)|\(query)") {
            let (code, d) = try await BrollNet.get("https://api.pexels.com/v1/videos/search", params: ["query": query, "per_page": "80",
                                                   "locale": lang == "pt" ? "pt-BR" : "en-US", "orientation": "portrait"], headers: ["Authorization": key])
            guard code == 200 else { throw IrixError.export("Pexels respondeu \(code)") }
            return d
        }
        var out: [BrollCandidate] = []
        for v in (data["videos"] as? [[String: Any]]) ?? [] {
            let files = ((v["video_files"] as? [[String: Any]]) ?? []).filter { ($0["file_type"] as? String) == "video/mp4" && ($0["height"] as? Int) != nil }
                .sorted { abs(($0["height"] as! Int) - 1920) < abs(($1["height"] as! Int) - 1920) }
            guard let f = files.first else { continue }
            let url = v["url"] as? String ?? ""
            let slug = url.replacingOccurrences(of: #"^https?://[^/]+/video/|-\d+/?$"#, with: "", options: .regularExpression).replacingOccurrences(of: "-", with: " ")
            out.append(BrollCandidate(provider: "Pexels", id: "\(v["id"] ?? "")", url: f["link"] as? String, path: nil, width: f["width"] as? Int ?? 0, height: f["height"] as? Int ?? 0,
                                      duration: (v["duration"] as? NSNumber)?.doubleValue ?? 0, credit: "\(((v["user"] as? [String: Any])?["name"] as? String) ?? "autor") / Pexels",
                                      page: url.isEmpty ? "https://www.pexels.com" : url, tags: slug))
        }
        return out
    }
    func fetch(_ c: BrollCandidate) async throws -> String {
        try await BrollNet.download(c.url!, to: IrixSettings.cacheDir.appendingPathComponent("pexels_\(c.id).mp4"))
    }
}

struct UnsplashSource: BrollSource {
    let key: String
    var name: String { "Unsplash" }
    var photos: Bool { true }
    func search(_ query: String, lang: String = "en") async throws -> [BrollCandidate] {
        let data = try await BrollNet.cachedJSON("unsplash|\(lang)|\(query)") {
            var params = ["query": String(query.prefix(100)), "per_page": "12", "content_filter": "high"]
            if lang == "pt" { params["lang"] = "pt" }
            let (code, d) = try await BrollNet.get("https://api.unsplash.com/search/photos", params: params, headers: ["Authorization": "Client-ID \(key)", "Accept-Version": "v1"])
            let txt = String(data: d, encoding: .utf8) ?? ""
            if (code == 401 || code == 403) && txt.contains("Rate Limit") { throw IrixError.export("limite de 50 buscas por hora atingido; tente mais tarde") }
            if code == 401 { throw IrixError.export("chave do Unsplash recusada (confira em Ajustes)") }
            guard code == 200 else { throw IrixError.export("Unsplash respondeu \(code)") }
            return d
        }
        var out: [BrollCandidate] = []
        for p in (data["results"] as? [[String: Any]]) ?? [] {
            guard let url = (p["urls"] as? [String: Any])?["regular"] as? String else { continue }
            let user = (p["user"] as? [String: Any])?["name"] as? String ?? "autor"
            let tags = [p["alt_description"] as? String ?? "", p["description"] as? String ?? "", ((p["tags"] as? [[String: Any]]) ?? []).compactMap { $0["title"] as? String }.joined(separator: " ")].joined(separator: " ")
            let page = ((p["links"] as? [String: Any])?["html"] as? String ?? "https://unsplash.com") + "?utm_source=irix_studio&utm_medium=referral"
            let w = p["width"] as? Int ?? 1080, h = p["height"] as? Int ?? 1350
            out.append(BrollCandidate(provider: "Unsplash", id: "\(p["id"] ?? "")", url: url, path: nil, width: 1080, height: 1080 * h / max(1, w), duration: 0,
                                      credit: "Foto de \(user) no Unsplash", page: page, tags: tags.lowercased(), kind: "image",
                                      extra: (p["links"] as? [String: Any])?["download_location"] as? String ?? ""))
        }
        return out
    }
    func fetch(_ c: BrollCandidate) async throws -> String {
        if !c.extra.isEmpty { _ = try? await BrollNet.get(c.extra, params: [:], headers: ["Authorization": "Client-ID \(key)"]) }  // regra da API: avisar o download
        return try await BrollNet.download(c.url!, to: IrixSettings.cacheDir.appendingPathComponent("unsplash_\(c.id.filter { $0.isLetter || $0.isNumber }).jpg"))
    }
}

struct OpenverseSource: BrollSource {
    var name: String { "Openverse" }
    var photos: Bool { true }
    func search(_ query: String, lang: String = "en") async throws -> [BrollCandidate] {
        let data = try await BrollNet.cachedJSON("openverse|\(query)") {
            let (code, d) = try await BrollNet.get("https://api.openverse.org/v1/images/", params: ["q": String(query.prefix(100)), "license": "cc0,pdm,by", "page_size": "20", "mature": "false"])
            if code == 429 { throw IrixError.export("limite de buscas sem cadastro atingido; tente mais tarde") }
            guard code == 200 else { throw IrixError.export("Openverse respondeu \(code)") }
            return d
        }
        var out: [BrollCandidate] = []
        for p in (data["results"] as? [[String: Any]]) ?? [] {
            let w = p["width"] as? Int ?? 0, h = p["height"] as? Int ?? 0
            let lic = (p["license"] as? String ?? "").lowercased()
            guard let url = p["url"] as? String, ["cc0", "pdm", "by"].contains(lic), !(w > 0 && h > 0 && min(w, h) < 720) else { continue }
            let tags = ([p["title"] as? String ?? ""] + ((p["tags"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }).joined(separator: " ")
            let licTxt = ["cc0": "CC0", "pdm": "domínio público", "by": "CC BY \(p["license_version"] as? String ?? "")".trimmingCharacters(in: .whitespaces)][lic]!
            let credit = "\"\(String((p["title"] as? String ?? "sem título").prefix(60)))\" de \(p["creator"] as? String ?? "autor desconhecido") (\(licTxt), via Openverse)"
            out.append(BrollCandidate(provider: "Openverse", id: "\(p["id"] ?? "")", url: url, path: nil, width: w > 0 ? w : 1080, height: h > 0 ? h : 1350, duration: 0,
                                      credit: credit, page: p["foreign_landing_url"] as? String ?? "https://openverse.org", tags: tags.lowercased(), kind: "image"))
        }
        return out
    }
    func fetch(_ c: BrollCandidate) async throws -> String {
        let ext = c.url!.lowercased().components(separatedBy: "?")[0].hasSuffix(".png") ? "png" : "jpg"
        return try await BrollNet.download(c.url!, to: IrixSettings.cacheDir.appendingPathComponent("openverse_\(String(c.id.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(60))).\(ext)"),
                                           headers: ["User-Agent": "IrixStudio/iOS"])
    }
}

enum Broll {
    static let coverage: [String: Double] = ["A": 0.20, "B": 0.30, "C": 0.20]
    static let imageExt: Set<String> = ["jpg", "jpeg", "png", "webp", "bmp", "heic", "heif"]

    static func sources(_ s: IrixSettings) -> [BrollSource] {
        var src: [BrollSource] = []
        if let lib = LocalLibrarySource.saved() { src.append(lib) }
        if PhotoLibrarySource.enabled && PhotoLibrarySource.authorized { src.append(PhotoLibrarySource()) }
        if !s.pixabayKey.isEmpty { src.append(PixabaySource(key: s.pixabayKey)) }
        if !s.pexelsKey.isEmpty { src.append(PexelsSource(key: s.pexelsKey)) }
        if !s.unsplashKey.isEmpty { src.append(UnsplashSource(key: s.unsplashKey)) }
        if s.openverseOn { src.append(OpenverseSource()) }
        return src
    }

    static func mediaKind(_ path: String) -> String { imageExt.contains((path as NSString).pathExtension.lowercased()) ? "image" : "video" }

    // MARK: histórico entre vídeos (variedade)
    static var historyURL: URL { IrixSettings.dataDir.appendingPathComponent("broll_historico.json") }
    static func loadHistory() -> [String: [String: Double]] {
        guard let d = try? Data(contentsOf: historyURL), let o = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Double]] else { return [:] }
        return o
    }
    static func recordUsage(_ items: [BrollItem], projectKey: String) {
        var h = loadHistory()
        let now = Date().timeIntervalSince1970
        for b in items where !b.manual { if let k = b.candKey { h[k, default: [:]][projectKey] = now } }
        let cutoff = now - 180 * 86400
        h = h.mapValues { $0.filter { $0.value > cutoff } }.filter { !$0.value.isEmpty }
        if let d = try? JSONSerialization.data(withJSONObject: h) { try? d.write(to: historyURL) }
    }
    static func noveltyPenalty(_ key: String, _ history: [String: [String: Double]], _ projectKey: String) -> Double {
        let uses = (history[key] ?? [:]).filter { $0.key != projectKey }.map(\.value)
        guard let last = uses.max() else { return 0 }
        let age = (Date().timeIntervalSince1970 - last) / 86400
        let base = age < 30 ? 0.45 : age < 90 ? 0.25 : 0.1
        return base + 0.08 * Double(uses.count - 1)
    }
    static func candidateScore(_ c: BrollCandidate, rel: Double, vertical: Bool, durNeeded: Double, history: [String: [String: Double]], projectKey: String, jitter: Double) -> Double {
        var sc = rel + 0.12 * c.popularity
        let short = c.width > 0 && c.height > 0 ? min(c.width, c.height) : 0
        if short >= 1080 { sc += 0.06 } else if short > 0 && short < 720 { sc -= 0.12 }
        if c.width > 0 && c.height > 0 {
            let portrait = c.height > c.width
            sc += vertical ? (portrait ? 0.15 : -0.08) : (portrait ? -0.1 : 0.05)
        }
        if c.duration > 0 && c.duration < durNeeded + 1 { sc -= 0.05 }
        return sc - noveltyPenalty("\(c.provider):\(c.id)", history, projectKey) + jitter
    }
    static func hashFrac(_ s: String) -> Double { Double(Int(BrollNet.sha(s).prefix(6), radix: 16)! % 1000) / 1000 }

    /// tempo de saída (início, fim) de cada frase
    static func spans(_ tr: Transcript, _ an: Analysis, _ tl: Timeline, skipTeaser: Bool = false) -> [Int: (Double, Double)] {
        let sidOf = TimelineBuilder.wordSentenceMap(an)
        var spans: [Int: (Double, Double)] = [:]
        for (c, o) in zip(tl.clips, tl.clipOutStarts()) {
            if skipTeaser && c.label == "teaser" { continue }
            for (i, w) in tr.words.enumerated() where c.srcIn <= w.start && w.end <= c.srcOut + 1e-3 {
                guard let sid = sidOf[i] else { continue }
                let a = o + w.start - c.srcIn, b = o + w.end - c.srcIn
                if let s = spans[sid] { spans[sid] = (min(s.0, a), max(s.1, b)) } else { spans[sid] = (a, b) }
            }
        }
        return spans
    }

    static func llmQueries(_ sentences: [(Int, String)], llm: LLMClient) async throws -> [Int: BrollConcept] {
        let sys = "Você escolhe imagens de apoio (B-roll) para um vídeo falado. Para cada frase, pense na CENA concreta que ilustra a ideia (não a palavra solta). Dê de 1 a 3 buscas curtas EM INGLÊS para banco de vídeos (da mais específica à mais geral) e de 3 a 6 etiquetas em inglês que um vídeo certo teria. Se a frase for abstrata demais ou uma chamada para ação, use null. Responda {\"broll\": {\"<id>\": {\"queries\": [..], \"tags\": [..]} ou null}}."
        let user = String(data: try JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: sentences.map { (String($0.0), $0.1) })), encoding: .utf8) ?? ""
        let out = try await llm.completeJSON(system: sys, user: user)
        var res: [Int: BrollConcept] = [:]
        for (k, v) in (out["broll"] as? [String: Any]) ?? [:] {
            guard let id = Int(k), let d = v as? [String: Any], let qs = d["queries"] as? [String], !qs.isEmpty else { continue }
            res[id] = BrollConcept(name: "llm", queries: qs.prefix(3).map { String($0.prefix(60)) }, tags: Set(((d["tags"] as? [String]) ?? []).prefix(8).map { $0.lowercased() }), stems: [])
        }
        return res
    }

    static func plan(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: Timeline, sources: [BrollSource], llm: LLMClient?, projectKey: String, log: inout [String]) async -> [BrollItem] {
        let p = plan.params
        if p.broll == "off" || sources.isEmpty { return [] }
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        var protected = Set(plan.highlightIds)
        if let h = plan.hookId { protected.insert(h) }
        protected.formUnion(plan.structure["conclusao"] ?? [])
        if let f = plan.order.first { protected.insert(f) }
        let sp = spans(tr, an, tl)
        let finalStart = (plan.structure["conclusao"] ?? []).compactMap { sp[$0]?.0 }.min() ?? tl.duration
        let cands = plan.order.filter { !protected.contains($0) && sp[$0] != nil && !p.brollSkip.contains($0) }
        var concepts: [Int: BrollConcept] = [:]
        if let llm {
            do { concepts = try await llmQueries(cands.map { ($0, S[$0]!.text) }, llm: llm) }
            catch { log.append("B-roll: IA indisponível para sugerir buscas (\(error.localizedDescription)); usando o dicionário de conceitos.") }
        }
        for sid in cands where concepts[sid] == nil { if let c = BrollConcepts.conceptFor(S[sid]!.text) { concepts[sid] = c } }
        let skipped = cands.filter { concepts[$0] == nil }.count
        if skipped > 0 { log.append("B-roll: \(skipped) frase(s) sem cena concreta para ilustrar ficaram sem B-roll (melhor nada que algo sem sentido).") }

        let limit = (coverage[p.style] ?? 0.2) * (1 + 0.5 * Double(max(-1, min(1, p.brollAmount)))) * tl.duration
        var usedIds = Set<String>(), out: [BrollItem] = [], covered = 0.0, lastEnd = -10.0
        let history = loadHistory()
        let vertical = tl.height > tl.width
        var dead = Set<String>()
        // variedade dentro do vídeo: o mesmo clipe (mesmo em outro banco), o mesmo autor e o mesmo conceito não se repetem
        var usedSigs = Set<String>(), authorUses: [String: Int] = [:], conceptUses: [String: Int] = [:]
        func sig(_ c: BrollCandidate) -> String? { c.duration > 0 && c.width > 0 ? "\(c.width)x\(c.height)|\(Int(c.duration.rounded()))" : nil }
        for sid in concepts.keys.sorted(by: { sp[$0]!.0 < sp[$1]!.0 }) {
            let (a, b) = sp[sid]!
            let start = a + 0.25
            let dur = min(3.2, b - start + 0.15)
            if dur < 1.8 || start < 3.0 || start + dur > finalStart - 0.2 || start - lastEnd < 2.0 { continue }
            if covered + dur > limit { break }
            let con = concepts[sid]!
            let reuse = conceptUses[con.name, default: 0]
            if reuse >= 2 && con.name != "llm" { log.append("B-roll: conceito \"\(con.name)\" já usado 2 vezes; frase sem B-roll para não repetir"); continue }
            var pool: [(Double, Double, BrollCandidate, BrollSource, String)] = []
            var photoStage = false
            for src in sources where !dead.contains(src.name) {
                if src.photos && !photoStage {
                    if pool.contains(where: { $0.1 >= 0.5 }) { break }
                    photoStage = true
                }
                let isLocal = src is LocalLibrarySource, isPhotos = src is PhotoLibrarySource
                let sentWords = Set(TextUtil.contentTokens(S[sid]!.text).map { TextUtil.stripAccents($0) })
                // na segunda vez do mesmo conceito, começa pelas outras buscas
                // cada vídeo começa por uma busca diferente do conceito (e, na segunda vez no mesmo vídeo, pela seguinte)
                let shift = con.queries.isEmpty ? 0 : (Int(hashFrac("\(projectKey)|\(con.name)") * 1000) + reuse) % con.queries.count
                let rotated = Array(con.queries.dropFirst(shift)) + Array(con.queries.prefix(shift))
                let qs = isLocal ? [([con.name] + con.stems.sorted() + con.queries + TextUtil.contentTokens(S[sid]!.text)).joined(separator: " ")]
                       : isPhotos ? [(con.queries + con.tags.sorted()).joined(separator: " ")] : Array(rotated.prefix(3))
                for q in qs {
                    let found: [BrollCandidate]
                    do { found = try await src.search(q, lang: "en").filter { !usedIds.contains($0.id) && !(sig($0).map(usedSigs.contains) ?? false) && ($0.duration == 0 || $0.duration >= dur + 0.5) } }
                    catch { log.append("B-roll: \(src.name) indisponível (\(String(error.localizedDescription.prefix(90))))"); dead.insert(src.name); break }
                    for c in found {
                        let rel = isLocal ? LocalLibrarySource.relevance(c.tags, con, sentWords) : BrollConcepts.relevance(c.tags, con.tags, q)
                        if rel < 0.5 { continue }
                        let jit = hashFrac("\(projectKey)|\(sid)|\(c.provider)\(c.id)|\(p.brollSeed)") * 0.08
                        var fs = candidateScore(c, rel: rel, vertical: vertical, durNeeded: dur, history: history, projectKey: projectKey, jitter: jit)
                        if isLocal { fs += 0.3 }                          // sua biblioteca tem prioridade
                        if isPhotos { fs += 0.2 }                         // depois, a sua galeria
                        fs -= 0.18 * Double(authorUses[c.credit, default: 0]) + 0.1 * Double(reuse)
                        pool.append((fs, rel, c, src, q))
                    }
                }
                if isLocal, let mx = pool.map({ $0.1 }).max(), mx >= 0.75 { break }
            }
            if pool.isEmpty { log.append("B-roll: nada relevante para \"\(S[sid]!.text.prefix(50))\" (conceito: \(con.name)); não inserido"); continue }
            // como no Windows, o histórico pesa na nota; além disso, o que já saiu em outro vídeo nos últimos 90 dias
            // só volta se não existir nenhum clipe novo e relevante para a frase
            let fresh = pool.filter { noveltyPenalty("\($0.2.provider):\($0.2.id)", history, projectKey) < 0.2 }
            if !fresh.isEmpty && fresh.count < pool.count { log.append("B-roll: \(pool.count - fresh.count) clipe(s) já usados em outros vídeos foram evitados para \"\(S[sid]!.text.prefix(40))\"") }
            if !fresh.isEmpty { pool = fresh }
            var seen = Set<String>(), uniq: [(Double, Double, BrollCandidate, BrollSource, String)] = []
            for x in pool.sorted(by: { $0.0 > $1.0 }) where !seen.contains("\(x.2.provider):\(x.2.id)") { seen.insert("\(x.2.provider):\(x.2.id)"); uniq.append(x) }
            let pick = uniq[p.brollSeed % min(uniq.count, 6)]
            let (sc, rel, chosen, srcUsed, q) = pick
            var path: String
            do {
                if let lp = chosen.path { path = lp } else { path = try await srcUsed.fetch(chosen) }
                if chosen.kind == "image" { path = prepareImage(path) }
            } catch { log.append("B-roll: falha ao baixar de \(chosen.provider) (\(String(error.localizedDescription.prefix(90))))"); continue }
            usedIds.insert(chosen.id)
            if let sg = sig(chosen) { usedSigs.insert(sg) }
            authorUses[chosen.credit, default: 0] += 1
            conceptUses[con.name, default: 0] += 1
            var srcIn = 0.0
            if chosen.duration > dur + 1.2 { srcIn = ((0.3 + hashFrac("\(projectKey)|\(sid)") * max(0, chosen.duration - dur - 1.2)) * 100).rounded() / 100 }
            out.append(BrollItem(file: path, srcIn: srcIn, kind: chosen.kind, candKey: "\(chosen.provider):\(chosen.id)", outStart: (start * 1000).rounded() / 1000,
                                 outEnd: ((start + dur) * 1000).rounded() / 1000, query: q, concept: con.name, sentenceId: sid, provider: chosen.provider,
                                 credit: chosen.credit, page: chosen.page, relevance: (rel * 100).rounded() / 100, score: (sc * 100).rounded() / 100, tags: String(chosen.tags.prefix(120))))
            covered += dur
            lastEnd = start + dur
        }
        return out
    }

    /// foto do celular (inclusive HEIC) → JPEG girado conforme o EXIF, no máximo 2600 px
    static func prepareImage(_ path: String) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let dst = IrixSettings.mediaDir.appendingPathComponent("foto_\(BrollNet.sha("\(path)|\(mtime)").prefix(12)).jpg")
        if FileManager.default.fileExists(atPath: dst.path) { return dst.path }
        guard let img = UIImage(contentsOfFile: path) else { return path }
        let sc = min(1, 2600 / max(img.size.width, img.size.height))
        let size = CGSize(width: (img.size.width * sc).rounded(), height: (img.size.height * sc).rounded())
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        if let d = out.jpegData(compressionQuality: 0.92) { try? d.write(to: dst); return dst.path }
        return path
    }

    static func searchCustom(_ query: String, sources: [BrollSource], minDur: Double, log: inout [String]) async -> (String, BrollCandidate)? {
        let con = BrollConcepts.conceptFor(query)
        let words = Set(TextUtil.stripAccents(TextUtil.norm(query)).split(separator: " ").map(String.init).filter { $0.count > 2 })
        let tries: [(String, String, Set<String>)] = (con.map { c in c.queries.map { ($0, "en", c.tags) } } ?? []) + [(query, "pt", words)]
        var best: (Double, BrollCandidate, BrollSource)? = nil
        outer: for src in sources {
            for (q, lang, exp) in tries {
                let found: [BrollCandidate]
                do { found = try await src.search(q, lang: lang).filter { $0.duration == 0 || $0.duration >= minDur } }
                catch { log.append("B-roll: \(src.name) indisponível (\(String(error.localizedDescription.prefix(80))))"); break }
                for c in found {
                    let sc = BrollConcepts.relevance(c.tags, exp.union(words), q)
                    if best == nil || sc > best!.0 { best = (sc, c, src) }
                }
                if let b = best, b.0 >= 0.5 { break outer }
            }
        }
        guard let (_, c, src) = best else { return nil }
        do {
            var path: String
            if let lp = c.path { path = lp } else { path = try await src.fetch(c) }
            if c.kind == "image" { path = prepareImage(path) }
            return (path, c)
        } catch { log.append("B-roll: falha ao baixar (\(String(error.localizedDescription.prefix(80))))"); return nil }
    }

    /// B-rolls escolhidos por você (têm prioridade sobre os automáticos)
    static func applyManual(_ tl: inout Timeline, _ params: EditParams, sources: [BrollSource], log: inout [String]) async {
        var manual: [BrollItem] = []
        for m0 in params.manualBroll {
            var m = m0
            var credit = "arquivo próprio", page = m.file ?? "", provider = "seu arquivo"
            if let q = m.query, m.file == nil {
                guard let (path, cand) = await searchCustom(q, sources: sources, minDur: m.dur + 0.5, log: &log) else { log.append("B-roll: nada encontrado para a sua busca \"\(q)\""); continue }
                m.file = path; m.kind = cand.kind; credit = cand.credit; page = cand.page; provider = cand.provider
            }
            guard let f = m.file, FileManager.default.fileExists(atPath: f) else { log.append("B-roll manual: arquivo não encontrado"); continue }
            var t = tl.mapTime(m.srcT)
            if t == nil {
                let nxt = zip(tl.clips, tl.clipOutStarts()).filter { $0.0.srcIn >= m.srcT }.min { $0.0.srcIn < $1.0.srcIn }
                guard let n = nxt else { log.append(String(format: "B-roll manual em %.1fs ficou fora do vídeo (trecho cortado)", m.srcT)); continue }
                t = n.1
            }
            let start = t!, end = min(start + m.dur, tl.duration - 0.05)
            if end - start < 0.5 { continue }
            let kind = m.kind ?? mediaKind(f)
            manual.append(BrollItem(file: kind == "image" ? prepareImage(f) : f, srcIn: m.srcIn, kind: kind, outStart: (start * 1000).rounded() / 1000,
                                    outEnd: (end * 1000).rounded() / 1000, query: m.query ?? ((f as NSString).lastPathComponent as NSString).deletingPathExtension,
                                    provider: provider, credit: credit, page: page, manual: true, srcT: m.srcT))
        }
        if !manual.isEmpty {
            tl.broll = tl.broll.filter { b in !manual.contains { b.outStart < $0.outEnd + 0.3 && $0.outStart < b.outEnd + 0.3 } }
            tl.broll = (tl.broll + manual).sorted { $0.outStart < $1.outStart }
        }
    }

    static func creditsText(_ tl: Timeline) -> String {
        guard !tl.broll.isEmpty else { return "" }
        return (["Imagens de apoio (B-roll) utilizadas:"] + tl.broll.map { String(format: "- %.1fs a %.1fs: \"%@\" | %@ | %@", $0.outStart, $0.outEnd, $0.query, $0.credit, $0.page) }).joined(separator: "\n") + "\n"
    }
}

import Foundation

/// Coverr: vídeos de banco (chave grátis, 50 buscas por hora). Pede crédito com o nome Coverr.
struct CoverrSource: BrollSource {
    let key: String
    var name: String { "Coverr" }
    var photos: Bool { false }
    func search(_ query: String, lang: String = "en") async throws -> [BrollCandidate] {
        let data = try await BrollNet.cachedJSON("coverr1|\(query)") {
            let (code, d) = try await BrollNet.get("https://api.coverr.co/videos", params: ["query": String(query.prefix(100)), "page_size": "40", "urls": "true"],
                                                   headers: ["x-api-key": key])
            if code == 401 || code == 403 { throw IrixError.export("chave do Coverr recusada (confira em Ajustes)") }
            if code == 429 { throw IrixError.export("limite de 50 buscas por hora do Coverr atingido; tente mais tarde") }
            guard code == 200 else { throw IrixError.export("Coverr respondeu \(code)") }
            return d
        }
        var out: [BrollCandidate] = []
        for h in (data["hits"] as? [[String: Any]]) ?? [] {
            let urls = (h["urls"] as? [String: Any]) ?? [:]
            guard let url = (urls["mp4_download"] as? String) ?? (urls["mp4"] as? String), !url.isEmpty else { continue }
            let tags = (((h["tags"] as? [String]) ?? []) + [h["title"] as? String ?? "", h["description"] as? String ?? ""]).joined(separator: ", ")
            let w = h["max_width"] as? Int ?? 1920, hh = h["max_height"] as? Int ?? 1080
            let pop = Double(h["downloads"] as? Int ?? 0)
            out.append(BrollCandidate(provider: "Coverr", id: "\(h["id"] ?? "")", url: url, path: nil, width: w, height: hh,
                                      duration: (h["duration"] as? NSNumber)?.doubleValue ?? 0, credit: "Vídeo do Coverr (coverr.co)",
                                      page: "https://coverr.co", tags: tags.lowercased(), popularity: min(1, log10(1 + pop) / 4), thumb: h["thumbnail"] as? String ?? ""))
        }
        return out
    }
    func fetch(_ c: BrollCandidate) async throws -> String {
        try await BrollNet.download(c.url!, to: IrixSettings.cacheDir.appendingPathComponent("coverr_\(String(c.id.filter { $0.isLetter || $0.isNumber }.prefix(40))).mp4"))
    }
}

/// GIPHY: GIFs e reações em vídeo (MP4), bom para o estilo viral. Chave grátis (beta: 100 buscas por hora).
struct GiphySource: BrollSource {
    let key: String
    var name: String { "GIPHY" }
    var photos: Bool { false }
    func search(_ query: String, lang: String = "en") async throws -> [BrollCandidate] {
        let data = try await BrollNet.cachedJSON("giphy1|\(lang)|\(query)") {
            let (code, d) = try await BrollNet.get("https://api.giphy.com/v1/gifs/search", params: ["api_key": key, "q": String(query.prefix(50)), "limit": "25",
                                                                                                  "rating": "pg", "lang": lang == "pt" ? "pt" : "en"])
            if code == 401 || code == 403 { throw IrixError.export("chave do GIPHY recusada (confira em Ajustes)") }
            if code == 429 { throw IrixError.export("limite de buscas do GIPHY atingido; tente mais tarde") }
            guard code == 200 else { throw IrixError.export("GIPHY respondeu \(code)") }
            return d
        }
        var out: [BrollCandidate] = []
        for g in (data["data"] as? [[String: Any]]) ?? [] {
            let imgs = (g["images"] as? [String: [String: Any]]) ?? [:]
            guard let o = imgs["original"], let mp4 = o["mp4"] as? String, !mp4.isEmpty else { continue }
            let w = Int(o["width"] as? String ?? "") ?? 480, h = Int(o["height"] as? String ?? "") ?? 270
            guard min(w, h) >= 240 else { continue }
            let slug = (g["slug"] as? String ?? "").replacingOccurrences(of: "-", with: " ")
            let tags = [g["title"] as? String ?? "", slug, g["alt_text"] as? String ?? ""].joined(separator: " ").lowercased()
            let user = (g["user"] as? [String: Any])?["display_name"] as? String ?? (g["username"] as? String ?? "")
            out.append(BrollCandidate(provider: "GIPHY", id: "\(g["id"] ?? "")", url: mp4, path: nil, width: w, height: h, duration: 2.8,
                                      credit: "GIF via GIPHY\(user.isEmpty ? "" : " (\(user))")", page: g["url"] as? String ?? "https://giphy.com", tags: tags, popularity: 0.3,
                                      thumb: (imgs["fixed_width_still"]?["url"] as? String) ?? (imgs["original_still"]?["url"] as? String) ?? ""))
        }
        return out
    }
    func fetch(_ c: BrollCandidate) async throws -> String {
        try await BrollNet.download(c.url!, to: IrixSettings.cacheDir.appendingPathComponent("giphy_\(String(c.id.filter { $0.isLetter || $0.isNumber }.prefix(40))).mp4"))
    }
}

/// NASA: imagens e vídeos do acervo da NASA, sem chave (espaço, planetas, Terra vista de cima, foguetes).
struct NasaSource: BrollSource {
    var name: String { "NASA" }
    var photos: Bool { false }
    func search(_ query: String, lang: String = "en") async throws -> [BrollCandidate] {
        let data = try await BrollNet.cachedJSON("nasa1|\(query)") {
            let (code, d) = try await BrollNet.get("https://images-api.nasa.gov/search", params: ["q": String(query.prefix(100)), "media_type": "video,image", "page_size": "30"])
            guard code == 200 else { throw IrixError.export("NASA respondeu \(code)") }
            return d
        }
        var out: [BrollCandidate] = []
        let items = ((data["collection"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
        for it in items {
            guard let dd = (it["data"] as? [[String: Any]])?.first, let id = dd["nasa_id"] as? String, let mt = dd["media_type"] as? String, mt == "video" || mt == "image" else { continue }
            let tags = (((dd["keywords"] as? [String]) ?? []) + [dd["title"] as? String ?? ""]).joined(separator: ", ").lowercased()
            let center = dd["center"] as? String ?? ""
            let prev = ((it["links"] as? [[String: Any]])?.first?["href"] as? String ?? "").replacingOccurrences(of: " ", with: "%20")
            out.append(BrollCandidate(provider: "NASA", id: id, url: nil, path: nil, width: 1920, height: 1080, duration: mt == "video" ? 20 : 0,
                                      credit: "NASA\(center.isEmpty ? "" : " / \(center)") (domínio público)", page: "https://images.nasa.gov/details/\(id)",
                                      tags: tags, kind: mt == "video" ? "video" : "image", popularity: 0.4, thumb: prev))
        }
        return out
    }
    func fetch(_ c: BrollCandidate) async throws -> String {
        let safe = String(c.id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.prefix(60))
        let enc = c.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? c.id
        let (code, d) = try await BrollNet.get("https://images-api.nasa.gov/asset/\(enc)", params: [:])
        guard code == 200, let js = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw IrixError.export("NASA não devolveu os arquivos") }
        let hrefs = (((js["collection"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []).compactMap { $0["href"] as? String }
            .map { $0.replacingOccurrences(of: "http://", with: "https://").replacingOccurrences(of: " ", with: "%20") }
        let prefs = c.kind == "video" ? ["~mobile.mp4", "~medium.mp4", "~small.mp4", "~orig.mp4"] : ["~large.jpg", "~medium.jpg", "~orig.jpg"]
        guard let url = prefs.compactMap({ p in hrefs.first { $0.lowercased().hasSuffix(p) } }).first else { throw IrixError.export("NASA sem arquivo compatível") }
        return try await BrollNet.download(url, to: IrixSettings.cacheDir.appendingPathComponent("nasa_\(safe).\(c.kind == "video" ? "mp4" : "jpg")"))
    }
}

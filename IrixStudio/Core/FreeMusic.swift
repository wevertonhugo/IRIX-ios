import Foundation

/// Trilhas grátis pela API pública do Openverse (sem chave): músicas com licença Creative Commons ou domínio público
/// vindas do Jamendo, Freesound, ccMixter e outros. Só licenças que permitem uso comercial (pode postar).
struct FreeTrack: Identifiable, Hashable {
    var id: String
    var title: String
    var creator: String
    var license: String
    var url: String
    var page: String
    var duration: Double
    var source: String
    var filetype: String

    var credit: String { "Trilha: \"\(title)\" de \(creator) (\(license), \(source) via Openverse) \(page)" }
    var needsCredit: Bool { !license.lowercased().contains("cc0") && !license.lowercased().contains("domínio") }
}

enum FreeMusic {
    /// buscas prontas (em inglês, a língua das etiquetas)
    static let moods: [(String, String)] = [("lofi chill", "Lo-fi"), ("upbeat energetic", "Animada"), ("inspiring motivational", "Motivacional"),
                                            ("corporate background", "Corporativa"), ("cinematic ambient", "Cinematográfica"), ("piano calm", "Piano"),
                                            ("acoustic guitar", "Violão"), ("electronic dance", "Eletrônica"), ("hip hop beat", "Hip hop"), ("funk groove", "Groove")]
    static func moodFor(style: String) -> String { ["A": "cinematic ambient", "B": "upbeat energetic", "C": "lofi chill"][style] ?? "lofi chill" }

    static let playable: Set<String> = ["mp3", "m4a", "aac", "wav", "aiff", "flac"]

    static func search(_ query: String) async throws -> [FreeTrack] {
        let q = String(query.trimmingCharacters(in: .whitespaces).prefix(80))
        guard !q.isEmpty else { return [] }
        let data = try await BrollNet.cachedJSON("openverse_audio2|\(q)") {
            let (code, d) = try await BrollNet.get("https://api.openverse.org/v1/audio/", params: ["q": q, "category": "music", "license_type": "commercial",
                                                                                                 "page_size": "30", "mature": "false", "length": "short,medium"])
            if code == 429 { throw IrixError.export("limite de buscas do Openverse atingido; tente de novo em alguns minutos") }
            guard code == 200 else { throw IrixError.export("Openverse respondeu \(code)") }
            return d
        }
        var out: [FreeTrack] = []
        for r in (data["results"] as? [[String: Any]]) ?? [] {
            guard let url = r["url"] as? String, !url.isEmpty else { continue }
            let ft = (r["filetype"] as? String ?? (url.components(separatedBy: "?")[0] as NSString).pathExtension).lowercased()
            if !ft.isEmpty && !playable.contains(ft) { continue }                // ogg/opus o iPhone não lê
            let dur = ((r["duration"] as? NSNumber)?.doubleValue ?? 0) / 1000
            if dur > 0 && dur < 20 { continue }
            let lic = (r["license"] as? String ?? "").lowercased()
            let licTxt = lic == "cc0" ? "CC0" : lic == "pdm" ? "domínio público" : "CC \(lic.uppercased()) \(r["license_version"] as? String ?? "")".trimmingCharacters(in: .whitespaces)
            out.append(FreeTrack(id: "\(r["id"] ?? UUID().uuidString)", title: String((r["title"] as? String ?? "sem título").prefix(70)),
                                 creator: r["creator"] as? String ?? "autor desconhecido", license: licTxt, url: url,
                                 page: r["foreign_landing_url"] as? String ?? "https://openverse.org", duration: dur,
                                 source: (r["source"] as? String ?? r["provider"] as? String ?? "").capitalized, filetype: ft.isEmpty ? "mp3" : ft))
        }
        return out
    }

    /// baixa para a pasta do app e devolve o caminho
    static func download(_ t: FreeTrack) async throws -> String {
        let safe = String(t.id.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(40))
        let dst = IrixSettings.mediaDir.appendingPathComponent("trilha_ov_\(safe).\(t.filetype)")
        return try await BrollNet.download(t.url, to: dst, headers: ["User-Agent": "IrixStudio/iOS"])
    }
}

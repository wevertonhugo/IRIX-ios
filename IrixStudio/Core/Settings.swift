import Foundation

/// Configurações (porte de config.py): chaves dos bancos de imagens e IA externa. Ficam só neste iPhone.
final class IrixSettings: ObservableObject {
    static let shared = IrixSettings()
    private let d = UserDefaults.standard

    @Published var pixabayKey: String { didSet { d.set(pixabayKey, forKey: "pixabay_key") } }
    @Published var pexelsKey: String { didSet { d.set(pexelsKey, forKey: "pexels_key") } }
    @Published var unsplashKey: String { didSet { d.set(unsplashKey, forKey: "unsplash_key") } }
    @Published var coverrKey: String { didSet { d.set(coverrKey, forKey: "coverr_key") } }
    @Published var giphyKey: String { didSet { d.set(giphyKey, forKey: "giphy_key") } }
    @Published var nasaOn: Bool { didSet { d.set(nasaOn, forKey: "nasa_on") } }
    @Published var openverseOn: Bool { didSet { d.set(openverseOn, forKey: "openverse_on") } }
    @Published var llmProvider: String { didSet { d.set(llmProvider, forKey: "llm_provider") } }   // none | anthropic
    @Published var llmKey: String { didSet { d.set(llmKey, forKey: "llm_api_key") } }
    @Published var llmModel: String { didSet { d.set(llmModel, forKey: "llm_model") } }
    @Published var qaAuto: Bool { didSet { d.set(qaAuto, forKey: "qa_auto") } }

    init() {
        pixabayKey = d.string(forKey: "pixabay_key") ?? ""
        pexelsKey = d.string(forKey: "pexels_key") ?? ""
        unsplashKey = d.string(forKey: "unsplash_key") ?? ""
        coverrKey = d.string(forKey: "coverr_key") ?? ""
        giphyKey = d.string(forKey: "giphy_key") ?? ""
        nasaOn = d.object(forKey: "nasa_on") as? Bool ?? true
        openverseOn = d.object(forKey: "openverse_on") as? Bool ?? true
        llmProvider = d.string(forKey: "llm_provider") ?? "none"
        llmKey = d.string(forKey: "llm_api_key") ?? ""
        llmModel = d.string(forKey: "llm_model") ?? "claude-sonnet-5-5"
        qaAuto = d.object(forKey: "qa_auto") as? Bool ?? true
    }

    var llm: LLMClient? { llmProvider == "anthropic" && !llmKey.isEmpty ? LLMClient(key: llmKey, model: llmModel) : nil }

    static var dataDir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("IrixStudio")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var cacheDir: URL {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("broll_cache")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var mediaDir: URL {
        let u = dataDir.appendingPathComponent("midia")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

/// IA externa (Anthropic). Mensagens de erro claras, como no Windows v0.4.3.
struct LLMClient {
    let key: String
    let model: String

    enum LLMError: LocalizedError {
        case http(Int, String)
        var errorDescription: String? {
            switch self {
            case .http(401, _): return "chave da Anthropic recusada (confira em Ajustes; ela começa com sk-ant-)"
            case .http(404, _): return "modelo inexistente (confira o nome do modelo em Ajustes)"
            case .http(429, _): return "limite de uso da IA atingido; tente daqui a pouco"
            case .http(let c, let m) where m.lowercased().contains("credit"): return "sem créditos na conta da Anthropic (\(c))"
            case .http(let c, let m): return "a IA respondeu \(c): \(m.prefix(120))"
            }
        }
    }

    func complete(system: String, user: String, maxTokens: Int = 1500) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = ["model": model, "max_tokens": maxTokens, "system": system, "messages": [["role": "user", "content": user]]]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let txt = String(data: data, encoding: .utf8) ?? ""
        guard code == 200 else { throw LLMError.http(code, txt) }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let content = (obj?["content"] as? [[String: Any]]) ?? []
        return content.compactMap { $0["text"] as? String }.joined()
    }

    func completeJSON(system: String, user: String) async throws -> [String: Any] {
        let txt = try await complete(system: system + "\nResponda somente com JSON válido.", user: user)
        guard let a = txt.firstIndex(of: "{"), let b = txt.lastIndex(of: "}") else { return [:] }
        let data = Data(txt[a...b].utf8)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    func test() async -> String {
        do { _ = try await complete(system: "Responda apenas: ok", user: "teste", maxTokens: 5); return "Conexão funcionando." }
        catch { return "Falhou: \(error.localizedDescription)" }
    }
}

extension Chat {
    static let llmSystem = """
    Você converte pedidos de edição de vídeo em parâmetros JSON. Campos permitidos e valores:
    style: "A"|"B"|"C" (A cinematográfica elegante, B dinâmica impactante, C natural profissional);
    aspect: "9:16"|"16:9"|"4:5"|"1:1"; target_duration: número em segundos ou null; intensity: -2..2; cut_density: -2..2;
    captions: bool; caption_style: "auto"|"moderna"|"classica"|"elegante"|"karaoke"; color_correct: bool;
    grade: "auto"|"cinematic"|"vivid"|"neutral"; music_level_db: -36..-12; remove_fillers: bool; preserve_speech: bool;
    keep_pause_before_final: bool; highlight_final: bool; preserve_phrases: lista de strings; sfx: "auto"|"on"|"off";
    cold_open: "auto"|"on"|"off"; crop_x: 0..1.
    Responda {"changes": {campo: valor}, "branch": bool, "summary": "frase curta em português"}. Inclua só o que mudar.
    """

    static func interpretLLM(_ text: String, base: EditParams, llm: LLMClient) async throws -> ChatResult {
        let cur: [String: Any] = ["style": base.style, "aspect": base.aspect.rawValue, "target_duration": base.targetDuration as Any, "intensity": base.intensity,
                                  "cut_density": base.cutDensity, "captions": base.captions, "caption_style": base.captionStyle, "grade": base.grade]
        let user = String(data: try JSONSerialization.data(withJSONObject: ["atual": cur, "pedido": text]), encoding: .utf8) ?? text
        let out = try await llm.completeJSON(system: llmSystem, user: user)
        var p = base
        var applied: [String] = []
        let clampInt: (Any) -> Int? = { v in (v as? NSNumber).map { max(-2, min(2, $0.intValue)) } }
        for (k, v) in (out["changes"] as? [String: Any]) ?? [:] {
            switch k {
            case "style": if let s = v as? String, Styles.all[s] != nil { p.style = s; applied.append("estilo \(s)") }
            case "aspect": if let s = v as? String, let a = Aspect(rawValue: s) { p.aspect = a; applied.append("formato \(s)") }
            case "target_duration": p.targetDuration = (v as? NSNumber)?.doubleValue; applied.append("duração alvo")
            case "intensity": if let i = clampInt(v) { p.intensity = i; applied.append("intensidade \(i)") }
            case "cut_density": if let i = clampInt(v) { p.cutDensity = i; applied.append("ritmo de cortes \(i)") }
            case "captions": if let b = v as? Bool { p.captions = b; applied.append(b ? "com legendas" : "sem legendas") }
            case "caption_style": if let s = v as? String { p.captionStyle = s; applied.append("legendas \(s)") }
            case "color_correct": if let b = v as? Bool { p.colorCorrect = b; applied.append("correção de cor") }
            case "grade": if let s = v as? String { p.grade = s; applied.append("visual \(s)") }
            case "music_level_db": if let n = v as? NSNumber { p.musicLevelDb = n.doubleValue; p.music = true; applied.append("trilha") }
            case "remove_fillers": if let b = v as? Bool { p.removeFillers = b; applied.append("muletas") }
            case "preserve_speech": if let b = v as? Bool { p.preserveSpeech = b; applied.append("preservar fala") }
            case "keep_pause_before_final": if let b = v as? Bool { p.keepPauseBeforeFinal = b; applied.append("pausa antes do final") }
            case "highlight_final": if let b = v as? Bool { p.highlightFinal = b; applied.append("destacar final") }
            case "preserve_phrases": if let a = v as? [Any] { p.preservePhrases = a.map { "\($0)" }; applied.append("frases preservadas") }
            case "sfx": if let s = v as? String { p.sfx = s; applied.append("efeitos \(s)") }
            case "cold_open": if let s = v as? String { p.coldOpen = s; applied.append("gancho \(s)") }
            case "crop_x": if let n = v as? NSNumber { p.cropX = max(0, min(1, n.doubleValue)); applied.append("enquadramento") }
            default: break
            }
        }
        let summary = (out["summary"] as? String) ?? ""
        return ChatResult(params: p, changes: applied, branch: (out["branch"] as? Bool) ?? false, label: String(summary.prefix(60)),
                          understood: !applied.isEmpty, reply: applied.isEmpty ? "A IA não propôs nenhuma alteração aplicável." : (summary.isEmpty ? applied.joined(separator: ", ") : summary))
    }
}

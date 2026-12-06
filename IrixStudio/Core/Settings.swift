import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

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
    @Published var llmProvider: String { didSet { d.set(llmProvider, forKey: "llm_provider") } }   // none | auto (Gemini → Groq) | anthropic
    @Published var geminiKey: String { didSet { d.set(geminiKey, forKey: "gemini_key") } }
    @Published var groqKey: String { didSet { d.set(groqKey, forKey: "groq_key") } }
    @Published var llmKey: String { didSet { d.set(llmKey, forKey: "llm_api_key") } }
    @Published var llmModel: String { didSet { d.set(llmModel, forKey: "llm_model") } }
    @Published var qaAuto: Bool { didSet { d.set(qaAuto, forKey: "qa_auto") } }
    /// IA da Apple que roda no próprio iPhone (iOS 26, Apple Intelligence): sem chave, sem internet, sem limite
    @Published var appleAI: Bool { didSet { d.set(appleAI, forKey: "apple_ai") } }

    init() {
        pixabayKey = d.string(forKey: "pixabay_key") ?? ""
        pexelsKey = d.string(forKey: "pexels_key") ?? ""
        unsplashKey = d.string(forKey: "unsplash_key") ?? ""
        coverrKey = d.string(forKey: "coverr_key") ?? ""
        giphyKey = d.string(forKey: "giphy_key") ?? ""
        nasaOn = d.object(forKey: "nasa_on") as? Bool ?? true
        openverseOn = d.object(forKey: "openverse_on") as? Bool ?? true
        geminiKey = d.string(forKey: "gemini_key") ?? ""
        groqKey = d.string(forKey: "groq_key") ?? ""
        llmProvider = d.string(forKey: "llm_provider") ?? "auto"
        llmKey = d.string(forKey: "llm_api_key") ?? ""
        llmModel = d.string(forKey: "llm_model") ?? "claude-sonnet-5-5"
        qaAuto = d.object(forKey: "qa_auto") as? Bool ?? true
        appleAI = d.object(forKey: "apple_ai") as? Bool ?? true
    }

    /// IA integrada: na automática tenta o Gemini e, se falhar (limite, fora do ar, chave), troca sozinho para o Groq
    var llm: LLMClient? {
        var ps: [LLMClient.Provider] = []
        switch llmProvider {
        case "anthropic": if !llmKey.isEmpty { ps.append(.anthropic(llmKey, llmModel)) }
        case "auto":
            if !geminiKey.isEmpty { ps.append(.gemini(geminiKey)) }
            if !groqKey.isEmpty { ps.append(.groq(groqKey)) }
        default: break
        }
        // por último (ou sozinha, sem chaves): a IA do próprio iPhone
        if llmProvider != "none" && appleAI && LLMClient.appleAvailable { ps.append(.apple) }
        return ps.isEmpty ? nil : LLMClient(providers: ps)
    }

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

/// IA integrada: Gemini (Google) com troca automática para Groq; Anthropic opcional. Mensagens de erro claras.
struct LLMClient {
    enum Provider {
        case gemini(String), groq(String), anthropic(String, String), apple
        var name: String { switch self { case .gemini: return "Gemini"; case .groq: return "Groq"; case .anthropic: return "Anthropic"; case .apple: return "IA do iPhone" } }
    }
    let providers: [Provider]

    enum LLMError: LocalizedError {
        case http(String, Int, String), empty(String), all([String])
        var errorDescription: String? {
            switch self {
            case .http(let p, 400, let m) where m.lowercased().contains("api key"): return "\(p): chave inválida (confira em Ajustes)"
            case .http(let p, 401, _), .http(let p, 403, _): return "\(p): chave recusada (confira em Ajustes)"
            case .http(let p, 404, _): return "\(p): modelo indisponível"
            case .http(let p, 429, _): return "\(p): limite grátis atingido por agora"
            case .http(let p, let c, let m) where m.lowercased().contains("credit"): return "\(p): sem créditos (\(c))"
            case .http(let p, let c, let m): return "\(p) respondeu \(c): \(m.prefix(100))"
            case .empty(let p): return "\(p) não devolveu texto"
            case .all(let e): return "Nenhuma IA respondeu. " + e.joined(separator: " · ")
            }
        }
    }

    /// qual IA respondeu por último (para mostrar em Ajustes)
    static var lastUsed: String { UserDefaults.standard.string(forKey: "llm_last_used") ?? "" }

    /// IA que acabou de falhar (limite grátis, lentidão) fica de fora por alguns minutos, para não esperar por ela em cada etapa
    private static var pausedUntil: [String: Date] = [:]
    private static let pauseLock = NSLock()
    private static func paused(_ n: String) -> Bool { pauseLock.lock(); defer { pauseLock.unlock() }; return (pausedUntil[n] ?? .distantPast) > Date() }
    private static func pause(_ n: String, _ s: TimeInterval) { pauseLock.lock(); pausedUntil[n] = Date().addingTimeInterval(s); pauseLock.unlock() }

    func complete(system: String, user: String, maxTokens: Int = 1500, json: Bool = false) async throws -> String {
        var errs: [String] = []
        let live = providers.filter { !Self.paused($0.name) }
        for p in (live.isEmpty ? providers : live) {
            let started = Date()
            do {
                let t: String
                switch p {
                case .gemini(let k): t = try await Self.gemini(k, system, user, maxTokens, json)
                case .groq(let k): t = try await Self.groq(k, system, user, maxTokens, json)
                case .anthropic(let k, let m): t = try await Self.anthropic(k, m, system, user, maxTokens)
                case .apple: t = try await Self.apple(system, user, maxTokens, json)
                }
                UserDefaults.standard.set("\(p.name) às \(Date().formatted(date: .omitted, time: .shortened))", forKey: "llm_last_used")
                return t
            } catch {
                errs.append(error.localizedDescription)
                // limite atingido: 3 min de folga; demorou e falhou: 5 min; erro rápido: 1 min
                if case LLMError.http(_, 429, _) = error { Self.pause(p.name, 180) }
                else if Date().timeIntervalSince(started) > 15 { Self.pause(p.name, 300) }
                else if case .apple = p {} else { Self.pause(p.name, 60) }
            }
        }
        throw LLMError.all(errs)
    }

    /// para etapas opcionais (cartões, estilos): se a IA não responder no prazo, a etapa segue pelas regras
    static func withDeadline<T: Sendable>(_ seconds: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask { try await op() }
            g.addTask { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); throw LLMError.empty("a IA demorou mais de \(Int(seconds)) s") }
            let r = try await g.next()!
            g.cancelAll()
            return r
        }
    }

    func completeJSON(system: String, user: String) async throws -> [String: Any] {
        let txt = try await complete(system: system + "\nResponda somente com JSON válido.", user: user, json: true)
        guard let a = txt.firstIndex(of: "{"), let b = txt.lastIndex(of: "}") else { return [:] }
        return (try? JSONSerialization.jsonObject(with: Data(txt[a...b].utf8)) as? [String: Any]) ?? [:]
    }

    /// testa cada IA separadamente
    func test() async -> String {
        var lines: [String] = []
        for p in providers {
            do { _ = try await LLMClient(providers: [p]).complete(system: "Responda apenas: ok", user: "teste", maxTokens: 20); lines.append("\(p.name): funcionando ✓") }
            catch { lines.append("\(p.name): \(error.localizedDescription.replacingOccurrences(of: "Nenhuma IA respondeu. ", with: ""))") }
        }
        return lines.joined(separator: "\n")
    }

    /// a IA da Apple está pronta neste iPhone? (iOS 26, aparelho compatível, Apple Intelligence ligada e modelo baixado)
    static var appleAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { if case .available = SystemLanguageModel.default.availability { return true } }
        #endif
        return false
    }

    /// explica por que a IA do iPhone não está disponível
    static var appleStatus: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "pronta neste iPhone ✓"
            case .unavailable(.deviceNotEligible): return "este iPhone não tem Apple Intelligence (precisa de iPhone 15 Pro ou mais novo)"
            case .unavailable(.appleIntelligenceNotEnabled): return "ligue a Apple Intelligence em Ajustes do iPhone → Apple Intelligence e Siri"
            case .unavailable(.modelNotReady): return "o iPhone ainda está baixando o modelo; tente mais tarde (com Wi-Fi e carregando)"
            default: return "indisponível agora"
            }
        }
        #endif
        return "precisa do iOS 26"
    }

    private static func apple(_ system: String, _ user: String, _ maxTokens: Int, _ json: Bool) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { throw LLMError.empty("IA do iPhone (\(appleStatus))") }
            let sys = system + (json ? "\nResponda somente com um objeto JSON válido, sem texto antes ou depois e sem markdown." : "") + "\nEscreva em português do Brasil."
            let session = LanguageModelSession(instructions: sys)
            // o modelo do aparelho tem janela curta: textos enormes são encurtados
            let u = user.count > 9000 ? String(user.prefix(9000)) : user
            let r = try await session.respond(to: u, options: GenerationOptions(temperature: 0.4, maximumResponseTokens: min(maxTokens, 2000)))
            let t = r.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { throw LLMError.empty("IA do iPhone") }
            return t
        }
        #endif
        throw LLMError.empty("IA do iPhone (precisa do iOS 26)")
    }

    private static func post(_ url: String, _ headers: [String: String], _ body: [String: Any], _ name: String) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"; req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw LLMError.http(name, code, String(data: data, encoding: .utf8) ?? "") }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    // MARK: Gemini: descobre os modelos "flash" disponíveis para a chave (os nomes mudam com frequência)
    private static var geminiModels: [String] = []
    static func geminiModelList(_ key: String) async -> [String] {
        if !geminiModels.isEmpty { return geminiModels }
        var found: [(String, Double, Bool)] = []
        if let u = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200"),
           let (d, r) = try? await URLSession.shared.data(for: { var q = URLRequest(url: u); q.setValue(key, forHTTPHeaderField: "x-goog-api-key"); return q }()),
           (r as? HTTPURLResponse)?.statusCode == 200,
           let js = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            for m in (js["models"] as? [[String: Any]]) ?? [] {
                guard let name = (m["name"] as? String)?.replacingOccurrences(of: "models/", with: ""),
                      ((m["supportedGenerationMethods"] as? [String]) ?? []).contains("generateContent"), name.contains("flash") else { continue }
                if ["tts", "live", "image", "audio", "embedding", "thinking", "exp", "omni"].contains(where: { name.contains($0) }) { continue }
                let ver = Double(name.replacingOccurrences(of: "gemini-", with: "").split(separator: "-").first ?? "0") ?? 0
                found.append((name, ver, name.contains("lite")))
            }
        }
        // primeiro o flash mais novo, depois o flash-lite mais novo (limite grátis maior), depois os demais
        let full = found.filter { !$0.2 && !$0.0.contains("preview") }.sorted { $0.1 > $1.1 }.map(\.0)
        let lite = found.filter { $0.2 && !$0.0.contains("preview") }.sorted { $0.1 > $1.1 }.map(\.0)
        let rest = found.filter { $0.0.contains("preview") }.sorted { $0.1 > $1.1 }.map(\.0)
        var list = Array(full.prefix(2)) + Array(lite.prefix(2)) + Array(rest.prefix(1))
        if list.isEmpty { list = ["gemini-3.8-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-2.5-flash"] }
        geminiModels = list
        return list
    }

    static func gemini(_ key: String, _ system: String, _ user: String, _ maxTokens: Int, _ json: Bool) async throws -> String {
        var last: Error = LLMError.empty("Gemini")
        for model in await geminiModelList(key) {
            var body: [String: Any] = ["systemInstruction": ["parts": [["text": system]]], "contents": [["role": "user", "parts": [["text": user]]]]]
            var cfg: [String: Any] = ["maxOutputTokens": max(256, maxTokens * 2)]
            if json { cfg["responseMimeType"] = "application/json" }
            body["generationConfig"] = cfg
            do {
                let js = try await post("https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent", ["x-goog-api-key": key], body, "Gemini")
                let parts = (((js["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
                let t = parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
                if t.isEmpty { throw LLMError.empty("Gemini") }
                return t
            } catch LLMError.http(_, let c, let m) where c == 404 || c == 429 || c >= 500 || (c == 400 && !m.lowercased().contains("api key")) {
                last = LLMError.http("Gemini", c, m)          // tenta o próximo modelo
            }
        }
        throw last
    }

    // MARK: Groq (compatível com OpenAI)
    static func groq(_ key: String, _ system: String, _ user: String, _ maxTokens: Int, _ json: Bool) async throws -> String {
        var last: Error = LLMError.empty("Groq")
        for model in ["openai/gpt-oss-120b", "openai/gpt-oss-20b", "llama-3.3-70b-versatile"] {
            var body: [String: Any] = ["model": model, "max_tokens": max(512, maxTokens * 2),
                                       "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            if model.hasPrefix("openai/") { body["reasoning_effort"] = "low"; body["reasoning_format"] = "hidden" }
            if json { body["response_format"] = ["type": "json_object"] }
            do {
                let js = try await post("https://api.groq.com/openai/v1/chat/completions", ["Authorization": "Bearer \(key)"], body, "Groq")
                let t = (((js["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String) ?? ""
                if t.isEmpty { throw LLMError.empty("Groq") }
                return t
            } catch LLMError.http(_, let c, let m) where c == 404 || c == 429 || c >= 500 || c == 400 {
                last = LLMError.http("Groq", c, m)
            }
        }
        throw last
    }

    static func anthropic(_ key: String, _ model: String, _ system: String, _ user: String, _ maxTokens: Int) async throws -> String {
        let js = try await post("https://api.anthropic.com/v1/messages", ["x-api-key": key, "anthropic-version": "2023-06-01"],
                                ["model": model, "max_tokens": maxTokens, "system": system, "messages": [["role": "user", "content": user]]], "Anthropic")
        let t = ((js["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined()
        if t.isEmpty { throw LLMError.empty("Anthropic") }
        return t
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

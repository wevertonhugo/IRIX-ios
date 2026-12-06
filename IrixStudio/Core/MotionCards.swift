import Foundation
import UIKit
import CoreImage

// MARK: cartões animados no topo (estilo "motion"), criados a partir da fala

struct MotionCard: Codable, Equatable {
    var kind: String            // titulo | numero | lista | comando | icone
    var start: Double           // tempo no vídeo final
    var end: Double
    var title: String = ""      // texto principal (no "numero", é o valor grande)
    var highlight: String = ""  // palavra(s) do título na cor de destaque
    var sub: String = ""        // linha de baixo
    var top: String = ""        // linha pequena de cima (numero)
    var tag: String = ""        // etiqueta (HOJE, ANTES, DICA…)
    var items: [String] = []    // lista
    var icon: String = ""       // símbolo do iPhone (SF Symbol)
    var push: Double = 0.16     // quanto o vídeo desce (fração da altura)
    var media: [String]? = nil  // órbita: B-rolls (imagens ou vídeos) que rodam nas telas
    var color: String? = nil    // cor própria deste efeito (#hex); sem ela usa a cor geral
}

enum MotionCards {
    static let band = 0.33          // altura do cartão (fração da altura do vídeo)
    static let topMargin = 0.032
    static let defaultColor = "#FF7A1A"

    /// ícones que a IA pode escolher (nome em português → SF Symbol)
    static let icons: [String: String] = [
        "dinheiro": "dollarsign.circle.fill", "tempo": "clock.fill", "saude": "heart.fill", "coracao": "heart.fill", "olho": "eye.fill",
        "alerta": "exclamationmark.triangle.fill", "ideia": "lightbulb.fill", "ia": "cpu.fill", "certo": "checkmark.seal.fill", "errado": "xmark.octagon.fill",
        "grafico": "chart.line.uptrend.xyaxis", "pessoas": "person.2.fill", "pessoa": "person.fill", "treino": "dumbbell.fill", "comida": "fork.knife",
        "celular": "iphone", "video": "video.fill", "camera": "camera.fill", "som": "waveform", "estrela": "star.fill", "calendario": "calendar",
        "seguranca": "shield.fill", "hospital": "cross.case.fill", "seringa": "syringe.fill", "remedio": "pills.fill", "livro": "book.fill",
        "alvo": "target", "fogo": "flame.fill", "foguete": "paperplane.fill", "edicao": "scissors", "animacao": "sparkles", "musica": "music.note",
        "pergunta": "questionmark.circle.fill", "casa": "house.fill", "trabalho": "briefcase.fill", "estudo": "graduationcap.fill", "beleza": "wand.and.stars",
        "agua": "drop.fill", "sono": "moon.fill", "ranking": "trophy.fill", "lista": "list.bullet", "mensagem": "bubble.left.fill", "lupa": "magnifyingglass",
        "carteira": "wallet.bifold.fill", "presente": "gift.fill", "cadeado": "lock.fill", "chave": "key.fill", "carro": "car.fill", "aviao": "airplane", "cafe": "cup.and.saucer.fill",
        "cartao": "creditcard.fill", "sacola": "bag.fill", "carrinho": "cart.fill", "coroa": "crown.fill", "raio": "bolt.fill", "medalha": "medal.fill", "dente": "mouth.fill",
    ]
    static func symbol(_ key: String) -> String {
        let k = TextUtil.stripAccents(key.lowercased().trimmingCharacters(in: .whitespaces))
        if let s = icons[k] { return s }
        if UIImage(systemName: key) != nil { return key }
        return "sparkles"
    }
    static func iconFor(_ text: String) -> String {
        let t = TextUtil.stripAccents(text.lowercased())
        let rules: [(String, String)] = [(#"r\$|reais|dinheiro|lucro|custo|grana|pagar|preco"#, "dinheiro"), (#"minuto|hora|tempo|rapido|dias?\b"#, "tempo"),
                                         (#"\bia\b|inteligencia|chatgpt|claude|gemini|sistema"#, "ia"), (#"treino|academia|musculo"#, "treino"),
                                         (#"olho|visao|enxerg"#, "olho"), (#"saude|paciente|hospital|cirurgia"#, "hospital"), (#"erro|cuidado|atencao|perigo"#, "alerta"),
                                         (#"dica|ideia|segredo|truque"#, "ideia"), (#"video|edicao|editar|reels"#, "edicao"), (#"pessoas|clientes|equipe|time\b"#, "pessoas")]
        for (re, k) in rules where t.range(of: re, options: .regularExpression) != nil { return icons[k]! }
        return "sparkles"
    }

    /// B-rolls das telas da órbita: um por item da fala (vídeo de preferência; senão imagem)
    static func orbitMedia(_ items: [String], settings: IrixSettings) async -> [String] {
        var out: [String] = []
        let srcs = Broll.sources(settings)
        for it in items.prefix(5) {
            var got: String? = nil
            for src in srcs {
                guard let list = try? await src.safeSearch(it, lang: "pt"), !list.isEmpty else { continue }
                let pick = list.first { $0.kind == "video" && $0.duration < 40 } ?? list.first!
                if var path = try? await src.fetch(pick) {
                    if pick.kind == "image" { path = Broll.prepareImage(path) }
                    got = path; break
                }
            }
            if let g = got { out.append(g) }
        }
        return out
    }

    /// "Rótulo: valor" → (rótulo, número para a barra, valor como foi escrito)
    static func chartData(_ items: [String]) -> [(String, Double, String)] {
        var out: [(String, Double, String)] = []
        for it in items.prefix(7) {
            let parts = it.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let label = parts.first ?? it, val = parts.count > 1 ? parts[1] : ""
            var num = -1.0
            if let r = val.range(of: #"\d+([.,]\d+)?"#, options: .regularExpression) {
                let raw = String(val[r])
                if raw.contains(","), !raw.contains(".") { num = Double(raw.replacingOccurrences(of: ",", with: ".")) ?? -1 }
                else if raw.contains("."), raw.split(separator: ".").last?.count == 3 { num = Double(raw.replacingOccurrences(of: ".", with: "")) ?? -1 }
                else { num = Double(raw) ?? -1 }
                let low = val.lowercased()
                if low.contains("bi") { num *= 1_000_000_000 } else if low.contains("mil") || low.hasSuffix("k") { num *= 1_000 } else if low.contains("mi") { num *= 1_000_000 }
            }
            out.append((label, num, val))
        }
        if out.allSatisfy({ $0.1 < 0 }) { let n = out.count; out = out.enumerated().map { ($0.element.0, Double(n - $0.offset), $0.element.2) } }
        else { out = out.map { ($0.0, max(0, $0.1), $0.2) } }
        return out
    }

    // MARK: planejamento

    /// escolhe os momentos e o conteúdo dos cartões (IA grátis; sem IA, regras simples)
    static func plan(_ tr: Transcript, _ an: Analysis, _ tl: Timeline, llm: LLMClient?, fx: Bool = false, onlyFx: Bool = false, live: Bool = false, log: inout [String]) async -> [MotionCard] {
        let sents = an.sentences.sorted { $0.start < $1.start }.filter { tl.mapTime($0.start + 0.05) != nil }
        guard sents.count >= 2 else { return [] }
        var raw: [(Int, MotionCard)] = []
        if let llm {
            do { raw = try await LLMClient.withDeadline(30) { try await askAI(llm, sents, duration: tl.duration, fx: fx, onlyFx: onlyFx, live: live) } }
            catch { log.append("Cartões: a IA não respondeu (\(error.localizedDescription)); usei as regras.") }
        }
        if onlyFx { raw = raw.filter { FxRenderer.kinds.contains($0.1.kind) || LiveUIRenderer.kinds.contains($0.1.kind) } }
        if live && raw.filter({ LiveUIRenderer.kinds.contains($0.1.kind) }).count < 2 { raw += liveRules(sents, avoid: Set(raw.map(\.0))) }
        if fx && !raw.contains(where: { FxRenderer.kinds.contains($0.1.kind) }) { raw += fxRules(sents, avoid: Set(raw.map(\.0))) }
        if !onlyFx { raw += overlayRules(sents, avoid: Set(raw.map(\.0)), have: Set(raw.map(\.1.kind))) }
        if raw.isEmpty && !onlyFx { raw = rules(sents) }
        if !raw.isEmpty { log.append("Cartões/efeitos pedidos: " + raw.map { $0.1.kind }.joined(separator: ", ")) }
        return place(raw, sents, tl)
    }

    static func askAI(_ llm: LLMClient, _ sents: [Sentence], duration: Double, fx: Bool = false, onlyFx: Bool = false, live: Bool = false) async throws -> [(Int, MotionCard)] {
        let livePart = live ? """
        Estilo "editor ao vivo" (painéis em tela cheia com o vídeo numa janela; use 2 a 4 no vídeo, em momentos diferentes):
        - "ui_prompt": quando a pessoa fala de pedir, mandar um comando ou "um prompt". "titulo" = o comando digitado (até 6 palavras); "itens" = 3 palavras da caixa ao lado, a do meio é o número grande (ex.: ["APENAS", "1", "PROMPT"]).
        - "ui_analise": quando fala de cortar, revisar, tirar erros, tempo ou resultado; mostra a análise com os números reais da edição. Sem campos.
        - "ui_chat": quando fala de mandar mensagem, pedir para a IA ou explicar como funciona. "titulo" = a mensagem digitada (até 7 palavras).
        - "ui_audio": quando fala de som, música, voz ou efeito sonoro. "titulo" = rótulo curto (ex.: "EFEITO SONORO").
        - "ui_conteudo": quando fala de conteúdo, publicar, YouTube, Reels ou resultado final. "titulo" = 1 ou 2 palavras.
        - "ui_camadas": quando fala de etapas ou do que foi feito no vídeo. "itens" = 3 camadas curtas (ex.: CORTE, MOTION, SOM).
        - "frase": frase de virada dita pela pessoa, mostrada grande com o fundo desfocado. "titulo" = a frase (até 10 palavras).
        - "notificacao": quando cita um comentário, mensagem ou alguém. "titulo" = nome curto; "texto" = a mensagem (até 12 palavras).
        """ : ""

        let fxPart = fx ? """
        Efeitos especiais de tela cheia (no máximo 2 no vídeo, em frases fortes, nunca no primeiro segundo):
        - "holofote": frase de impacto vira título neon gigante ATRÁS da cabeça da pessoa. "titulo" = 1 a 3 palavras.
        - "documentario": tom de revelação; a pessoa fica em preto e branco e frases grandes aparecem atrás dela. "itens" = 2 a 4 frases curtíssimas (até 3 palavras cada, ex.: "UM VÍDEO.", "7 EFEITOS."); "destaque" = uma palavra para colorir; "texto" = rótulo pequeno do topo (opcional).
        - "vidro": widgets de vidro em volta da pessoa. "titulo" = número ou palavra grande; "texto" = legenda dele; "itens" = 3 "Rótulo: valor" (ex.: "Visualizações: 2,3 mi", "Agora: editando", "HD").
        - "orbita": quando a pessoa cita várias coisas, exemplos, ferramentas ou etapas; telas com B-rolls giram em volta dela. "itens" = 3 a 5 coisas concretas e visuais tiradas da fala (1 ou 2 palavras cada), que viram a busca das imagens.
        """ : ""

        let want = onlyFx ? (live ? (fx ? 6 : 4) : 2) : max(3, min(8, Int((duration / 10).rounded()))) + (live ? 3 : 0)
        let only = onlyFx ? (live && fx ? " e use SOMENTE os efeitos especiais e os tipos do editor ao vivo" : live ? " e use SOMENTE os tipos do editor ao vivo (ui_..., frase, notificacao)" : " e use SOMENTE os efeitos especiais (holofote, documentario, vidro, orbita)") : (fx ? ", incluindo 1 ou 2 efeitos especiais" : "") + (live && !onlyFx ? ", incluindo 2 a 4 tipos do editor ao vivo" : "")
        let list = sents.enumerated().map { "\($0.offset): \($0.element.text)" }.joined(separator: "\n")
        let sys = """
        Você é editor de vídeos curtos (Reels) e cria cartões animados que aparecem no topo da tela enquanto a pessoa fala, como num vídeo de motion design.
        Escolha \(want) frases (pelos números)\(only) que ganham mais com um cartão visual e, para cada uma, crie o cartão. Tipos:
        - "titulo": título curto de impacto (até 4 palavras) com uma palavra de destaque; "texto" opcional (até 5 palavras).
        - "numero": quando a frase tem número, valor ou quantidade. "titulo" = o valor grande como foi dito (ex.: "MILHARES", "R$ 500", "80%"), "acima" = 1 a 3 palavras antes do valor, "texto" = 1 a 3 palavras depois.
        - "lista": quando a frase enumera coisas. "itens" = 2 a 4 itens de 1 a 3 palavras; "titulo" opcional curto.
        - "comando": quando a pessoa pede algo a uma IA ou a um sistema. "titulo" = o pedido como frase curta (até 7 palavras), escrito como se fosse digitado.
        - "icone": ideia simples que um ícone representa bem. "titulo" até 3 palavras.
        - "grafico": quando a pessoa compara quantidades ou fala de resultados. "itens" = 3 a 6 barras "Rótulo: valor" (valor só se foi dito; senão só o rótulo, do maior para o menor); "titulo" curto.
        - "checklist": passos ou etapas que a pessoa cumpre ou ensina. "itens" = 3 a 5 passos curtos; "titulo" opcional.
        - "editor": quando a pessoa fala de editar, montar ou produzir algo. "titulo" curto (nome do painel); "itens" opcional = 3 a 5 nomes de trilhas (ex.: corte, legenda, zoom, som).
        - "antes_depois": quando a pessoa fala de antes e depois, transformação ou resultado. Mostra duas miniaturas reais do vídeo (ANTES sem tratamento e DEPOIS editado). "titulo" opcional = até 3 palavras sobre o DEPOIS.
        - "riscado": quando a pessoa se corrige ("ou melhor", "na verdade", "quer dizer") ou nega uma ideia ("não é X"). "titulo" = as palavras que ela disse e que serão riscadas (até 6, exatamente como falou).
        - "apps": quando cita apps, ferramentas ou plataformas. "itens" = 2 a 5 nomes. Ícones entram em fila com notificação.
        - "proibido": quando diz que não precisa de algo ou que é para evitar. "itens" = 1 a 4 nomes; cada ícone ganha um sinal de proibido.
        - "cta": chamada final (link, saiba mais, comenta, segue). "titulo" = texto do botão (até 3 palavras, ex.: "Saiba mais"); "texto" = rabisco curto apontando (até 3 palavras, ex.: "aqui").
        - "preco": quando fala um preço ou valor em dinheiro. "titulo" = o preço como dito (ex.: "R$ 37"); "texto" opcional = preço antigo riscado.
        - "selo": número de destaque (dias, vezes, por cento). "titulo" = o número; "texto" = 1 ou 2 palavras.
        - "objeto": quando cita um objeto concreto (carteira vazia, dinheiro, relógio, presente, celular). "icone" = uma das chaves; "texto" opcional = etiqueta curta (ex.: "R$ 0,00").
        \(fxPart)
        \(livePart)
        Use só o que a pessoa disse: não invente números, nomes nem promessas. Varie os tipos. "etiqueta" opcional de 1 palavra em maiúsculas (HOJE, ANTES, DEPOIS, DICA, ERRO, PASSO 1…).
        "icone" = uma destas chaves: \(icons.keys.sorted().joined(separator: ", ")).
        Responda {"cartoes":[{"frase":0,"tipo":"titulo","etiqueta":"","titulo":"","destaque":"","texto":"","acima":"","itens":[],"icone":""}]}
        """
        let out = try await llm.completeJSON(system: sys, user: "Frases do vídeo:\n" + list)
        let arr = (out["cartoes"] as? [[String: Any]]) ?? []
        var res: [(Int, MotionCard)] = []
        for d in arr {
            let idx = (d["frase"] as? Int) ?? Int("\(d["frase"] ?? "")") ?? -1
            guard idx >= 0, idx < sents.count else { continue }
            func s(_ k: String) -> String { ((d[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            var kind = s("tipo").lowercased()
            if !["titulo", "numero", "lista", "comando", "icone", "grafico", "checklist", "editor"].contains(kind) && !OverlayRenderer.kinds.contains(kind) && !(fx && FxRenderer.kinds.contains(kind)) && !(live && LiveUIRenderer.kinds.contains(kind)) { kind = "titulo" }
            var c = MotionCard(kind: kind, start: 0, end: 0)
            c.title = s("titulo"); c.highlight = s("destaque"); c.sub = s("texto"); c.top = s("acima"); c.tag = s("etiqueta").uppercased()
            c.items = ((d["itens"] as? [String]) ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4).map { $0 }
            c.icon = s("icone").isEmpty ? iconFor(sents[idx].text + " " + c.title) : symbol(s("icone"))
            c.items = ((d["itens"] as? [String]) ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(kind == "grafico" ? 6 : kind == "orbita" ? 5 : 4).map { $0 }
            if ["lista", "grafico", "checklist", "documentario", "orbita", "apps"].contains(kind) && c.items.count < 2 { c.kind = c.title.isEmpty ? "titulo" : (fx && kind == "documentario" ? "holofote" : "titulo") }
            if c.title.isEmpty && !["lista", "grafico", "checklist", "documentario", "orbita", "editor", "vidro", "antes_depois", "apps", "proibido", "cta", "objeto", "selo", "preco", "ui_analise", "ui_prompt", "ui_chat", "ui_audio", "ui_conteudo", "ui_camadas"].contains(c.kind) { continue }
            res.append((idx, c))
        }
        return res
    }

    static let stop: Set<String> = ["a", "o", "as", "os", "um", "uma", "de", "da", "do", "das", "dos", "e", "é", "que", "com", "em", "no", "na", "nos", "nas", "pra", "para",
                                    "por", "se", "eu", "você", "voce", "ele", "ela", "isso", "esse", "essa", "isto", "aqui", "lá", "mais", "muito", "tem", "ter", "vai", "vou",
                                    "então", "entao", "mas", "também", "tambem", "só", "so", "já", "ja", "me", "te", "seu", "sua", "meu", "minha", "como", "quando", "porque", "ao", "à"]

    /// números reais da edição guardados no cartão de análise: "bruto|final|cortes|erros|pausas"
    static func stats(_ s: String) -> (raw: Double, final: Double, cuts: Int, errors: Int, pauses: Int) {
        let p = s.split(separator: "|").map(String.init)
        func d(_ i: Int, _ def: Double) -> Double { i < p.count ? Double(p[i]) ?? def : def }
        return (d(0, 100), d(1, 57), Int(d(2, 29)), Int(d(3, 3)), Int(d(4, 20)))
    }

    /// sem IA (ou se ela escolher pouco): painéis do editor ao vivo por palavras da fala
    static func liveRules(_ sents: [Sentence], avoid: Set<Int>) -> [(Int, MotionCard)] {
        var out: [(Int, MotionCard)] = []
        let rules: [(String, String)] = [(#"prompt|comando|pedi|pede|pedir|manda"#, "ui_prompt"), (#"cort|erro|revis|tempo|minuto|segundo|result"#, "ui_analise"),
                                         (#"mensagem|conversa|chat|funciona|explica"#, "ui_chat"), (#"som|musica|áudio|audio|voz|efeito"#, "ui_audio"),
                                         (#"conteudo|conteúdo|youtube|reels|post|publica"#, "ui_conteudo"), (#"etapa|passo|camada|motion"#, "ui_camadas")]
        var used = Set<String>()
        for (i, s) in sents.enumerated() where i > 0 && !avoid.contains(i) {
            let t = TextUtil.stripAccents(s.text.lowercased())
            if let (_, k) = rules.first(where: { t.range(of: $0.0, options: .regularExpression) != nil && !used.contains($0.1) }) {
                used.insert(k); out.append((i, MotionCard(kind: k, start: 0, end: 0)))
            }
            if out.count >= 3 { break }
        }
        if !used.contains("ui_analise"), sents.count > 3 { out.append((sents.count * 2 / 3, MotionCard(kind: "ui_analise", start: 0, end: 0))) }
        return out
    }

    /// sem IA (ou se a IA não escolher nenhum efeito): a frase mais forte vira holofote; com número, widgets de vidro
    static func fxRules(_ sents: [Sentence], avoid: Set<Int>) -> [(Int, MotionCard)] {
        var out: [(Int, MotionCard)] = []
        let ranked = sents.enumerated().filter { $0.offset > 0 && !avoid.contains($0.offset) }.sorted { $0.element.score > $1.element.score }
        if let (i, s) = ranked.first {
            let words = s.text.split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }.filter { $0.count > 2 && !stop.contains($0.lowercased()) }
            if !words.isEmpty { out.append((i, MotionCard(kind: "holofote", start: 0, end: 0, title: words.max { $0.count < $1.count }!))) }
        }
        if let (i, s) = ranked.dropFirst().first(where: { $0.element.text.range(of: #"\d"#, options: .regularExpression) != nil }),
           let r = s.text.range(of: #"\d+([.,]\d+)?\s?(%|mil|milhões|reais|anos|dias|horas)?"#, options: .regularExpression) {
            var c = MotionCard(kind: "vidro", start: 0, end: 0, title: String(s.text[r]))
            c.sub = s.text.split(separator: " ").prefix(4).joined(separator: " ")
            out.append((i, c))
        } else if ranked.count > 3 {
            let (i, s) = ranked[ranked.count / 2]
            let words = s.text.split(separator: " ").map(String.init).filter { $0.count > 2 && !stop.contains($0.lowercased()) }
            if words.count >= 2 { out.append((i, MotionCard(kind: "documentario", start: 0, end: 0, items: words.prefix(3).map { $0 + "." }))) }
        }
        return out
    }

    /// frase riscada quando você se corrige, preço quando fala em reais, botão no fim quando chama para a ação
    static func overlayRules(_ sents: [Sentence], avoid: Set<Int>, have: Set<String>) -> [(Int, MotionCard)] {
        var out: [(Int, MotionCard)] = []
        for (i, s) in sents.enumerated() where !avoid.contains(i) {
            let t = TextUtil.stripAccents(s.text.lowercased())
            if !have.contains("riscado"), out.first(where: { $0.1.kind == "riscado" }) == nil,
               let r = s.text.range(of: #"(?i)(.{3,40}?)[,;]?\s+(ou melhor|quer dizer|na verdade)"#, options: .regularExpression) {
                let said = String(s.text[r]).replacingOccurrences(of: #"(?i)[,;]?\s+(ou melhor|quer dizer|na verdade).*$"#, with: "", options: .regularExpression)
                let words = said.split(separator: " ").suffix(6).joined(separator: " ")
                if words.split(separator: " ").count >= 2 { out.append((i, MotionCard(kind: "riscado", start: 0, end: 0, title: words))) }
            } else if !have.contains("preco"), out.first(where: { $0.1.kind == "preco" }) == nil, let r = s.text.range(of: #"R\$\s?\d+([.,]\d+)?|\d+([.,]\d+)?\s?reais"#, options: .regularExpression) {
                out.append((i, MotionCard(kind: "preco", start: 0, end: 0, title: String(s.text[r]).replacingOccurrences(of: " reais", with: "").hasPrefix("R$") ? String(s.text[r]) : "R$ " + String(s.text[r]).replacingOccurrences(of: " reais", with: ""))))
            } else if !have.contains("antes_depois"), out.first(where: { $0.1.kind == "antes_depois" }) == nil, t.range(of: #"\bantes\b.*\bdepois\b|transforma"#, options: .regularExpression) != nil {
                out.append((i, MotionCard(kind: "antes_depois", start: 0, end: 0)))
            }
        }
        if !have.contains("cta"), let (i, s) = sents.enumerated().reversed().prefix(3).first(where: { TextUtil.stripAccents($0.element.text.lowercased()).range(of: #"link|saiba mais|comenta|segue|clica|bio|manda"#, options: .regularExpression) != nil }), !avoid.contains(i) {
            _ = s; out.append((i, MotionCard(kind: "cta", start: 0, end: 0, title: "Saiba mais", sub: "aqui")))
        }
        return out
    }

    /// sem IA: números viram cartão de número; a frase mais forte vira título
    static func rules(_ sents: [Sentence]) -> [(Int, MotionCard)] {
        var out: [(Int, MotionCard)] = []
        for (i, s) in sents.enumerated() {
            if let r = s.text.range(of: #"(R\$\s?)?\d+([.,]\d+)?\s?(%|mil|milhões|milhoes|reais|minutos|horas|dias|vezes|kg)?"#, options: .regularExpression) {
                let value = String(s.text[r]).trimmingCharacters(in: .whitespaces).uppercased()
                guard value.count >= 1 else { continue }
                let before = s.text[..<r.lowerBound].split(separator: " ").suffix(2).joined(separator: " ")
                var c = MotionCard(kind: "numero", start: 0, end: 0, title: value)
                c.top = before.lowercased(); c.icon = iconFor(s.text)
                out.append((i, c))
            }
        }
        let byScore = sents.enumerated().sorted { $0.element.score > $1.element.score }
        for (i, s) in byScore.prefix(4) where !out.contains(where: { $0.0 == i }) {
            let words = s.text.split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty && !stop.contains($0.lowercased()) }
            guard words.count >= 1 else { continue }
            let title = words.prefix(3).joined(separator: " ")
            var c = MotionCard(kind: s.text.contains("?") ? "icone" : "titulo", start: 0, end: 0, title: title)
            c.highlight = words.prefix(3).max { $0.count < $1.count } ?? ""
            c.icon = s.text.contains("?") ? icons["pergunta"]! : iconFor(s.text)
            out.append((i, c))
        }
        return out
    }

    /// tempos no vídeo final, sem encostar no título do gancho nem na tela final, um cartão por vez
    static func place(_ raw: [(Int, MotionCard)], _ sents: [Sentence], _ tl: Timeline) -> [MotionCard] {
        var out: [MotionCard] = []
        let busy: [(Double, Double)] = [tl.title.map { ($0.start, $0.end) }, tl.cta.map { ($0.start, $0.end) }].compactMap { $0 }
        for (i, c0) in raw.sorted(by: { sents[$0.0].start < sents[$1.0].start }) {
            let s = sents[i]
            guard let a0 = tl.mapTime(s.start + 0.02) else { continue }
            let a = max(0.15, a0)
            var e = (tl.mapTime(s.end - 0.02) ?? a + 3) + 0.5
            let want: Double = c0.kind == "antes_depois" ? 4 : c0.kind == "cta" ? 3.8 : c0.kind == "riscado" ? 2.4 : ["apps", "proibido"].contains(c0.kind) ? 1.2 + 0.4 * Double(max(1, c0.items.count)) : ["preco", "selo", "objeto"].contains(c0.kind) ? 2.8 : ["ui_analise", "ui_prompt", "ui_chat"].contains(c0.kind) ? 5 : ["ui_audio", "ui_conteudo", "ui_camadas"].contains(c0.kind) ? 4 : c0.kind == "frase" ? 2.6 : c0.kind == "notificacao" ? 3 : ["lista", "checklist"].contains(c0.kind) ? 3.2 + 0.8 * Double(c0.items.count) : c0.kind == "grafico" ? 4 : c0.kind == "editor" ? 4.5 : c0.kind == "comando" ? 3.6 : FxRenderer.kinds.contains(c0.kind) ? 4 : 3.0
            e = min(max(e, a + want), a + 6, tl.duration - 0.2)
            guard e - a >= 1.8 else { continue }
            if busy.contains(where: { a < $0.1 + 0.3 && $0.0 < e + 0.3 }) { continue }
            if FxRenderer.kinds.contains(c0.kind) && out.filter({ FxRenderer.kinds.contains($0.kind) }).count >= 2 { continue }
            if LiveUIRenderer.kinds.contains(c0.kind) && out.filter({ LiveUIRenderer.kinds.contains($0.kind) }).count >= 5 { continue }
            if let last = out.last {
                if a < last.end + 0.8 { continue }
                if a - last.start < 4 { continue }
            }
            var c = c0; c.start = (a * 1000).rounded() / 1000; c.end = (e * 1000).rounded() / 1000
            out.append(c)
        }
        return out
    }

    /// quanto o vídeo desce para o rosto ficar abaixo do cartão
    static func applyPush(_ tl: inout Timeline, vision: VisionData?) {
        guard var cards = tl.cards else { return }
        let starts = tl.clipOutStarts()
        for k in cards.indices {
            var tops: [Double] = []
            if let vision {
                for (c, o) in zip(tl.clips, starts) {
                    let a = max(cards[k].start, o), e = min(cards[k].end, o + c.duration)
                    guard a < e else { continue }
                    let z = max(c.zoomStart, c.zoomEnd)
                    for f in vision.window(c.srcIn + (a - o), c.srcIn + (e - o)) {
                        if let face = f.face { let (t0, t1) = TimelineBuilder.faceOutBox(tl, c, face, z: z); tops.append(t0 - 0.3 * (t1 - t0)) }
                    }
                }
            }
            let head = tops.isEmpty ? 0.2 : tops.min()!
            let need = topMargin + band + 0.015 - head
            cards[k].push = StyleFxRenderer.isStyle(cards[k].kind) || PackFxRenderer.isPack(cards[k].kind) || FxRenderer.kinds.contains(cards[k].kind) || LiveUIRenderer.kinds.contains(cards[k].kind) || (OverlayRenderer.kinds.contains(cards[k].kind) && !["antes_depois", "apps", "proibido"].contains(cards[k].kind)) ? 0 : max(0, min(0.4, need))
        }
        tl.cards = cards
    }
}

// MARK: desenho (pré-montado uma vez; a cada quadro só move, aumenta e esmaece)

final class CardRenderer {
    struct Layer { var img: CIImage; var appear: Double; var anim: String; var reveal: CGFloat = 0; var dur: Double = 0.3; var vanish: Double = .infinity }
    struct Built { var card: MotionCard; var panel: CIImage; var layers: [Layer]; var origin: CGPoint }
    private var built: [Built] = []
    let W: CGFloat, H: CGFloat
    let baseAccent: UIColor
    private(set) var accent: UIColor

    init(_ tl: Timeline) {
        W = CGFloat(tl.width); H = CGFloat(tl.height)
        baseAccent = CaptionRenderer.color(hex: tl.cardColor ?? MotionCards.defaultColor) ?? .orange
        accent = baseAccent
        for c in tl.cards ?? [] where !StyleFxRenderer.isStyle(c.kind) && !PackFxRenderer.isPack(c.kind) && !FxRenderer.kinds.contains(c.kind) && !LiveUIRenderer.kinds.contains(c.kind) && !OverlayRenderer.kinds.contains(c.kind) { if let b = build(c) { built.append(b) } }
    }

    var isEmpty: Bool { built.isEmpty }

    static func ease(_ x: Double) -> Double { let v = max(0, min(1, x)); return 1 - pow(1 - v, 3) }
    static func alpha(_ img: CIImage, _ a: Double) -> CIImage {
        a >= 0.999 ? img : img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, a)))])
    }

    func overlay(at t: Double) -> CIImage? {
        guard let b = built.first(where: { t >= $0.card.start && t < $0.card.end }) else { return nil }
        let u = t - b.card.start, left = b.card.end - t
        let inE = Self.ease(u / 0.32), outE = min(1, left / 0.25)
        let total = inE * outE
        var img = Self.alpha(b.panel, total)
        for l in b.layers {
            if u >= l.vanish { continue }
            let e = Self.ease((u - l.appear) / l.dur)
            guard e > 0.001 else { continue }
            var li = l.img
            let ex = li.extent
            switch l.anim {
            case "pop":
                let s = 0.82 + 0.18 * e + 0.05 * sin(.pi * e)
                li = li.transformed(by: CGAffineTransform(translationX: -ex.midX, y: -ex.midY).concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: ex.midX, y: ex.midY)))
            case "grow":
                li = li.cropped(to: CGRect(x: ex.minX, y: ex.minY, width: ex.width * e, height: ex.height))
            case "type":
                let r = max(0, min(1, (u - l.appear) / max(0.2, l.dur)))
                li = li.cropped(to: CGRect(x: ex.minX, y: ex.minY, width: r >= 1 ? ex.width : max(1, l.reveal * r), height: ex.height))
            case "rise":
                li = li.cropped(to: CGRect(x: ex.minX, y: ex.minY, width: ex.width, height: ex.height * e))
            case "sweep":
                li = li.transformed(by: CGAffineTransform(translationX: l.reveal * CGFloat(max(0, min(1, (u - l.appear) / max(0.2, l.dur)))), y: 0))
            case "show":
                break
            case "slide":
                li = li.transformed(by: CGAffineTransform(translationX: -CGFloat(1 - e) * 40, y: 0))
            default:   // sobe e aparece
                li = li.transformed(by: CGAffineTransform(translationX: 0, y: -CGFloat(1 - e) * 26))
            }
            img = Self.alpha(li, (["type", "sweep", "rise", "show"].contains(l.anim) ? 1 : e) * total).composited(over: img)
        }
        let dy = CGFloat(1 - inE) * H * 0.025
        return img.transformed(by: CGAffineTransform(translationX: b.origin.x, y: b.origin.y + dy))
    }

    // MARK: montagem

    private func font(_ size: CGFloat, _ w: UIFont.Weight = .heavy) -> UIFont { UIFont.systemFont(ofSize: size, weight: w) }
    private func anton(_ size: CGFloat) -> UIFont { CaptionRenderer.uiFont("Anton", size: size) }

    /// desenha num retângulo do cartão (coordenadas de cima para baixo) e devolve a camada já no lugar (coordenadas do Core Image)
    private func layer(_ r: CGRect, ph: CGFloat, _ draw: (CGContext, CGSize) -> Void) -> CIImage? {
        guard r.width >= 1, r.height >= 1 else { return nil }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let ui = UIGraphicsImageRenderer(size: r.size, format: fmt).image { ctx in draw(ctx.cgContext, r.size) }
        guard let cg = ui.cgImage else { return nil }
        return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: r.minX, y: ph - r.maxY))
    }

    private func attributed(_ text: String, highlight: String, font f: UIFont, color: UIColor = .white, align: NSTextAlignment = .left) -> NSAttributedString {
        let para = NSMutableParagraphStyle(); para.alignment = align; para.lineHeightMultiple = 0.92
        let s = NSMutableAttributedString(string: text, attributes: [.font: f, .foregroundColor: color, .paragraphStyle: para, .kern: f.pointSize * 0.01])
        let h = highlight.trimmingCharacters(in: .whitespaces)
        if !h.isEmpty, let r = text.range(of: h, options: [.caseInsensitive, .diacriticInsensitive]) {
            s.addAttribute(.foregroundColor, value: accent, range: NSRange(r, in: text))
        }
        return s
    }

    /// maior fonte em que o texto cabe na largura e no número de linhas
    private func fit(_ text: String, highlight: String = "", width: CGFloat, maxSize: CGFloat, lines: Int, make: (CGFloat) -> UIFont, align: NSTextAlignment = .left) -> (NSAttributedString, CGSize) {
        var size = maxSize
        while true {
            let a = attributed(text, highlight: highlight, font: make(size), align: align)
            let r = a.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            let words = text.split(separator: " ")
            let longest = words.map { (String($0) as NSString).size(withAttributes: [.font: make(size)]).width }.max() ?? 0
            if (r.height <= make(size).lineHeight * CGFloat(lines) * 1.02 && longest <= width) || size < 14 { return (a, CGSize(width: min(width, ceil(r.width)), height: ceil(r.height))) }
            size *= 0.92
        }
    }

    private func symbolImage(_ name: String, size: CGFloat, color: UIColor) -> UIImage? {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: .bold)
        return (UIImage(systemName: name, withConfiguration: cfg) ?? UIImage(systemName: "sparkles", withConfiguration: cfg))?.withTintColor(color, renderingMode: .alwaysOriginal)
    }

    private func build(_ c: MotionCard) -> Built? {
        let pw = (W * 0.92).rounded(), ph = (H * CGFloat(MotionCards.band)).rounded()
        let pad = pw * 0.06
        let origin = CGPoint(x: (W - pw) / 2, y: H - H * CGFloat(MotionCards.topMargin) - ph)
        accent = c.color.flatMap { CaptionRenderer.color(hex: $0) } ?? baseAccent   // cada cartão pode ter a sua cor
        let acc = accent
        // fundo do cartão: escuro com brilho na cor de destaque
        guard let panel = layer(CGRect(x: 0, y: 0, width: pw, height: ph), ph: ph, { g, s in
            let rect = CGRect(origin: .zero, size: s).insetBy(dx: 2, dy: 2)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: s.height * 0.09)
            g.saveGState(); path.addClip()
            let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(red: 0.13, green: 0.09, blue: 0.07, alpha: 0.97).cgColor, UIColor(red: 0.04, green: 0.035, blue: 0.035, alpha: 0.97).cgColor] as CFArray, locations: [0, 1])!
            g.drawLinearGradient(bg, start: .zero, end: CGPoint(x: 0, y: s.height), options: [])
            let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [acc.withAlphaComponent(0.28).cgColor, acc.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
            g.drawRadialGradient(glow, startCenter: CGPoint(x: s.width * 0.88, y: s.height * 0.1), startRadius: 0, endCenter: CGPoint(x: s.width * 0.88, y: s.height * 0.1), endRadius: s.width * 0.55, options: [])
            // grade sutil (fundo "tecnológico")
            g.setStrokeColor(UIColor.white.withAlphaComponent(0.035).cgColor); g.setLineWidth(1)
            var x: CGFloat = 0; while x < s.width { g.move(to: CGPoint(x: x, y: 0)); g.addLine(to: CGPoint(x: x, y: s.height)); x += s.width / 14 }
            var y: CGFloat = 0; while y < s.height { g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: s.width, y: y)); y += s.width / 14 }
            g.strokePath()
            g.restoreGState()
            g.setStrokeColor(acc.withAlphaComponent(0.45).cgColor); g.setLineWidth(2.5)
            g.addPath(path.cgPath); g.strokePath()
        }) else { return nil }

        var layers: [CardRenderer.Layer] = []
        func add(_ img: CIImage?, _ appear: Double, _ anim: String, reveal: CGFloat = 0, dur: Double = 0.3, vanish: Double = .infinity) {
            if let img { layers.append(.init(img: img, appear: appear, anim: anim, reveal: reveal, dur: dur, vanish: vanish)) }
        }
        var y = pad * 0.8
        // etiqueta
        if !c.tag.isEmpty {
            let f = font(ph * 0.06, .bold)
            let tw = (c.tag as NSString).size(withAttributes: [.font: f, .kern: f.pointSize * 0.15]).width
            let r = CGRect(x: pad, y: y, width: tw + ph * 0.13, height: ph * 0.1)
            add(layer(r, ph: ph) { g, s in
                let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 1.5, dy: 1.5), cornerRadius: s.height / 2)
                g.setFillColor(acc.withAlphaComponent(0.14).cgColor); g.addPath(p.cgPath); g.fillPath()
                g.setStrokeColor(acc.withAlphaComponent(0.8).cgColor); g.setLineWidth(2); g.addPath(p.cgPath); g.strokePath()
                g.setFillColor(acc.cgColor); g.fillEllipse(in: CGRect(x: s.height * 0.36, y: s.height * 0.4, width: s.height * 0.2, height: s.height * 0.2))
                (c.tag as NSString).draw(at: CGPoint(x: s.height * 0.75, y: (s.height - f.lineHeight) / 2), withAttributes: [.font: f, .foregroundColor: UIColor.white, .kern: f.pointSize * 0.15])
            }, 0.05, "slide")
            y = r.maxY + ph * 0.04
        }
        let inner = pw - 2 * pad

        switch c.kind {
        case "numero":
            let iconW = ph * 0.3
            let textW = inner - iconW - pad * 0.5
            if !c.top.isEmpty {
                let f = font(ph * 0.075, .semibold)
                let r = CGRect(x: pad, y: y, width: textW, height: f.lineHeight * 1.1)
                add(layer(r, ph: ph) { _, s in (c.top as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: f, .foregroundColor: UIColor.white.withAlphaComponent(0.7)]) }, 0.12, "up")
                y = r.maxY
            }
            let (a, sz) = fit(c.title.uppercased(), width: textW, maxSize: ph * 0.34, lines: 1, make: anton)
            let rv = CGRect(x: pad, y: y, width: textW, height: sz.height)
            add(layer(rv, ph: ph) { _, s in a.draw(in: CGRect(origin: .zero, size: s)) }, 0.2, "pop", dur: 0.35)
            y = rv.maxY + ph * 0.01
            if !c.sub.isEmpty {
                let f = font(ph * 0.07, .heavy)
                let r = CGRect(x: pad, y: y, width: textW, height: f.lineHeight * 1.1)
                add(layer(r, ph: ph) { _, s in (c.sub.uppercased() as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: f, .foregroundColor: acc, .kern: f.pointSize * 0.12]) }, 0.42, "up")
            }
            let ri = CGRect(x: pw - pad - iconW, y: (ph - iconW) / 2 + (c.tag.isEmpty ? 0 : ph * 0.05), width: iconW, height: iconW)
            add(layer(ri, ph: ph) { g, s in
                g.setShadow(offset: .zero, blur: s.width * 0.25, color: acc.withAlphaComponent(0.8).cgColor)
                self.symbolImage(c.icon, size: s.width * 0.62, color: acc)?.draw(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.12, dy: s.width * 0.12))
            }, 0.3, "pop", dur: 0.4)

        case "lista":
            if !c.title.isEmpty {
                let f = font(ph * 0.07, .heavy)
                let r = CGRect(x: pad, y: y, width: inner, height: f.lineHeight * 1.15)
                add(layer(r, ph: ph) { _, s in (c.title.uppercased() as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: f, .foregroundColor: acc, .kern: f.pointSize * 0.1]) }, 0.08, "up")
                y = r.maxY + ph * 0.02
            }
            let n = max(1, c.items.count)
            let gap = ph * 0.03
            let rh = min(ph * 0.2, (ph - y - pad * 0.7 - gap * CGFloat(n - 1)) / CGFloat(n))
            let dur = c.end - c.start
            let step = min(0.7, max(0.3, (dur * 0.55) / Double(n)))
            for (k, it) in c.items.enumerated() {
                let r = CGRect(x: pad, y: y + CGFloat(k) * (rh + gap), width: inner, height: rh)
                let ic = MotionCards.iconFor(it) == "sparkles" ? c.icon : MotionCards.iconFor(it)
                add(layer(r, ph: ph) { g, s in
                    let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: s.height * 0.28)
                    g.setFillColor(UIColor.white.withAlphaComponent(0.07).cgColor); g.addPath(p.cgPath); g.fillPath()
                    g.setStrokeColor(UIColor.white.withAlphaComponent(0.08).cgColor); g.setLineWidth(1.5); g.addPath(p.cgPath); g.strokePath()
                    let isz = s.height * 0.5
                    self.symbolImage(ic, size: isz * 0.8, color: acc)?.draw(in: CGRect(x: s.height * 0.3, y: (s.height - isz) / 2, width: isz, height: isz))
                    let f = self.font(s.height * 0.4, .bold)
                    (it as NSString).draw(in: CGRect(x: s.height * 0.3 + isz + s.height * 0.3, y: (s.height - f.lineHeight) / 2, width: s.width * 0.62, height: f.lineHeight), withAttributes: [.font: f, .foregroundColor: UIColor.white])
                    // barrinhas de nível
                    let bw = s.height * 0.09
                    for j in 0..<5 {
                        let bh = s.height * (0.18 + 0.1 * CGFloat(j))
                        g.setFillColor(acc.withAlphaComponent(j <= (k + 2) % 5 ? 1 : 0.25).cgColor)
                        g.fill(CGRect(x: s.width - s.height * 0.3 - CGFloat(5 - j) * bw * 1.6, y: s.height * 0.7 - bh, width: bw, height: bh))
                    }
                }, 0.18 + Double(k) * step, "slide", dur: 0.3)
            }

        case "comando":
            let bh = ph * 0.22
            let by = c.tag.isEmpty ? (ph - bh) / 2 - ph * 0.04 : max(y + ph * 0.04, (ph - bh) / 2)
            let bar = CGRect(x: pad * 0.7, y: by, width: pw - pad * 1.4, height: bh)
            add(layer(bar, ph: ph) { g, s in
                let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 1.5, dy: 1.5), cornerRadius: s.height / 2)
                g.setFillColor(UIColor.white.withAlphaComponent(0.08).cgColor); g.addPath(p.cgPath); g.fillPath()
                g.setStrokeColor(acc.withAlphaComponent(0.7).cgColor); g.setLineWidth(2.5); g.addPath(p.cgPath); g.strokePath()
                let isz = s.height * 0.46
                g.setFillColor(acc.cgColor); g.fillEllipse(in: CGRect(x: s.height * 0.22, y: (s.height - s.height * 0.62) / 2, width: s.height * 0.62, height: s.height * 0.62))
                self.symbolImage("sparkles", size: isz * 0.7, color: .white)?.draw(in: CGRect(x: s.height * 0.22 + (s.height * 0.62 - isz) / 2, y: (s.height - isz) / 2, width: isz, height: isz))
                g.setFillColor(acc.cgColor); g.fillEllipse(in: CGRect(x: s.width - s.height * 0.84, y: (s.height - s.height * 0.62) / 2, width: s.height * 0.62, height: s.height * 0.62))
                self.symbolImage("arrow.up", size: isz * 0.7, color: .black)?.draw(in: CGRect(x: s.width - s.height * 0.84 + (s.height * 0.62 - isz) / 2, y: (s.height - isz) / 2, width: isz, height: isz))
            }, 0.0, "up", dur: 0.28)
            let tx = bar.minX + bh * 1.0, tw = bar.width - bh * 2.0
            let (a, sz) = fit(c.title, width: tw, maxSize: bh * 0.38, lines: 1, make: { self.font($0, .semibold) })
            let tr = CGRect(x: tx, y: bar.midY - sz.height / 2, width: tw, height: sz.height)
            let typeDur = min(1.4, max(0.5, Double(c.title.count) * 0.045))
            add(layer(tr, ph: ph) { _, s in a.draw(in: CGRect(origin: .zero, size: s)) }, 0.3, "type", reveal: sz.width, dur: typeDur)
            // "feito" depois de digitar
            let f = font(ph * 0.06, .bold)
            let done = "feito"
            let dw = (done as NSString).size(withAttributes: [.font: f]).width + ph * 0.17
            let dr = CGRect(x: bar.maxX - dw, y: bar.maxY + ph * 0.05, width: dw, height: ph * 0.1)
            add(layer(dr, ph: ph) { g, s in
                let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: s.height / 2)
                g.setFillColor(UIColor(red: 0.1, green: 0.55, blue: 0.3, alpha: 0.9).cgColor); g.addPath(p.cgPath); g.fillPath()
                self.symbolImage("checkmark", size: s.height * 0.4, color: .white)?.draw(in: CGRect(x: s.height * 0.25, y: s.height * 0.25, width: s.height * 0.5, height: s.height * 0.5))
                (done as NSString).draw(at: CGPoint(x: s.height * 0.85, y: (s.height - f.lineHeight) / 2), withAttributes: [.font: f, .foregroundColor: UIColor.white])
            }, 0.45 + typeDur, "pop", dur: 0.3)

        case "grafico":
            // barras crescendo, com o valor em cima
            if !c.title.isEmpty {
                let f = anton(ph * 0.12)
                let r = CGRect(x: pad, y: y, width: inner, height: f.lineHeight)
                add(layer(r, ph: ph) { _, s in self.attributed(c.title, highlight: c.highlight, font: f).draw(in: CGRect(origin: .zero, size: s)) }, 0.08, "up")
                y = r.maxY + ph * 0.02
            }
            let data = MotionCards.chartData(c.items)
            let n = max(1, data.count)
            let base = ph - pad * 0.55 - ph * 0.08
            let top = y + ph * 0.09
            let slot = inner / CGFloat(n), bw = slot * 0.62
            let mx = max(0.0001, data.map(\.1).max() ?? 1)
            for (k, d) in data.enumerated() {
                let h = max(ph * 0.03, (base - top) * CGFloat(d.1 / mx))
                let x = pad + CGFloat(k) * slot + (slot - bw) / 2
                let br = CGRect(x: x, y: base - h, width: bw, height: h)
                add(layer(br, ph: ph) { g, s in
                    g.setFillColor((k == 0 ? acc : acc.withAlphaComponent(0.55)).cgColor)
                    g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: bw * 0.18, height: bw * 0.18)).cgPath); g.fillPath()
                }, 0.25 + Double(k) * 0.12, "rise", dur: 0.5)
                let vf = font(min(ph * 0.06, slot * 0.22), .heavy)
                let vr = CGRect(x: pad + CGFloat(k) * slot, y: br.minY - vf.lineHeight * 1.05, width: slot, height: vf.lineHeight)
                let para = NSMutableParagraphStyle(); para.alignment = .center
                add(layer(vr, ph: ph) { _, s in (d.2 as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: vf, .foregroundColor: UIColor.white, .paragraphStyle: para]) }, 0.6 + Double(k) * 0.12, "pop")
                let lf = font(min(ph * 0.05, slot * 0.2), .semibold)
                let lr = CGRect(x: pad + CGFloat(k) * slot, y: base + ph * 0.012, width: slot, height: lf.lineHeight)
                add(layer(lr, ph: ph) { _, s in (d.0 as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: lf, .foregroundColor: UIColor.white.withAlphaComponent(0.75), .paragraphStyle: para]) }, 0.15, "up")
            }
            add(layer(CGRect(x: pad, y: base, width: inner, height: 2), ph: ph) { g, s in g.setFillColor(UIColor.white.withAlphaComponent(0.35).cgColor); g.fill(CGRect(origin: .zero, size: s)) }, 0.1, "grow", dur: 0.4)

        case "checklist":
            // passos que vão ganhando ✓
            if !c.title.isEmpty {
                let f = font(ph * 0.068, .heavy)
                let r = CGRect(x: pad, y: y, width: inner, height: f.lineHeight * 1.1)
                add(layer(r, ph: ph) { _, s in
                                        (c.title as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: f, .foregroundColor: UIColor.white])
                }, 0.05, "up")
                y = r.maxY + ph * 0.015
            }
            let items = c.items.isEmpty ? ["Passo 1", "Passo 2", "Passo 3"] : c.items
            let n = items.count
            let rh = min(ph * 0.15, (ph - y - pad * 0.5) / CGFloat(n))
            let dur = c.end - c.start
            let step = min(0.9, max(0.35, (dur * 0.7) / Double(n)))
            for (k, it) in items.enumerated() {
                let ry = y + CGFloat(k) * rh
                let cs = rh * 0.56
                let cr = CGRect(x: pad, y: ry + (rh - cs) / 2, width: cs, height: cs)
                let doneAt = 0.4 + Double(k) * step
                add(layer(cr, ph: ph) { g, s in g.setStrokeColor(UIColor.white.withAlphaComponent(0.4).cgColor); g.setLineWidth(2.5); g.strokeEllipse(in: CGRect(origin: .zero, size: s).insetBy(dx: 2, dy: 2)) }, 0.1 + Double(k) * 0.08, "up")
                add(layer(cr, ph: ph) { g, s in
                    g.setFillColor(UIColor(red: 0.16, green: 0.78, blue: 0.42, alpha: 1).cgColor); g.fillEllipse(in: CGRect(origin: .zero, size: s).insetBy(dx: 1, dy: 1))
                    self.symbolImage("checkmark", size: s.width * 0.45, color: .white)?.draw(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.24, dy: s.width * 0.24))
                }, doneAt, "pop", dur: 0.25)
                let f = font(rh * 0.4, .bold)
                let tr = CGRect(x: cr.maxX + pad * 0.5, y: ry + (rh - f.lineHeight) / 2, width: inner - cs - pad * 0.5, height: f.lineHeight)
                add(layer(tr, ph: ph) { _, s in (it as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: f, .foregroundColor: UIColor.white.withAlphaComponent(0.45)]) }, 0.1 + Double(k) * 0.08, "up", vanish: doneAt + 0.1)
                add(layer(tr, ph: ph) { _, s in (it as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: f, .foregroundColor: UIColor.white]) }, doneAt, "show")
            }

        case "editor":
            // painel imitando um editor: trilhas enchendo, agulha andando e porcentagem subindo
            let hf = UIFont.monospacedSystemFont(ofSize: ph * 0.05, weight: .semibold)
            let head = (c.title.isEmpty ? "Editto · EDITOR" : c.title.uppercased())
            add(layer(CGRect(x: pad, y: y, width: inner, height: hf.lineHeight * 1.2), ph: ph) { g, s in
                for (j, col) in [UIColor.systemRed, UIColor.systemYellow, UIColor.systemGreen].enumerated() { g.setFillColor(col.cgColor); g.fillEllipse(in: CGRect(x: CGFloat(j) * hf.lineHeight * 0.9, y: hf.lineHeight * 0.25, width: hf.lineHeight * 0.6, height: hf.lineHeight * 0.6)) }
                (head as NSString).draw(at: CGPoint(x: hf.lineHeight * 3, y: 0), withAttributes: [.font: hf, .foregroundColor: UIColor.white.withAlphaComponent(0.8)])
            }, 0.05, "up")
            y += hf.lineHeight * 1.5
            let tracks = c.items.isEmpty ? ["corte", "legenda", "zoom", "efeitos", "som"] : Array(c.items.prefix(5))
            let pctH = ph * 0.12
            let th = min(ph * 0.1, (ph - y - pad * 0.5 - pctH) / CGFloat(tracks.count))
            let lw = inner * 0.22
            let tw = inner - lw
            let cols: [UIColor] = [acc, UIColor(red: 0.45, green: 0.35, blue: 0.95, alpha: 1), UIColor(red: 0.2, green: 0.75, blue: 0.6, alpha: 1), UIColor(red: 0.95, green: 0.4, blue: 0.55, alpha: 1), UIColor(white: 0.85, alpha: 1)]
            let total = max(1.5, (c.end - c.start) * 0.75)
            for (k, nm) in tracks.enumerated() {
                let ry = y + CGFloat(k) * th
                let lf = UIFont.monospacedSystemFont(ofSize: th * 0.42, weight: .medium)
                add(layer(CGRect(x: pad, y: ry, width: lw, height: th), ph: ph) { _, s in (nm.lowercased() as NSString).draw(at: CGPoint(x: 0, y: (s.height - lf.lineHeight) / 2), withAttributes: [.font: lf, .foregroundColor: UIColor.white.withAlphaComponent(0.6)]) }, 0.1, "up")
                add(layer(CGRect(x: pad + lw, y: ry + th * 0.15, width: tw, height: th * 0.7), ph: ph) { g, s in
                    var x: CGFloat = 0, j = 0
                    while x < s.width {
                        let w = s.width * CGFloat([0.16, 0.22, 0.12, 0.28, 0.18][(j + k) % 5])
                        g.setFillColor(cols[k % cols.count].withAlphaComponent(k == 4 ? 0.5 : 0.9).cgColor)
                        if k == 4 {
                            var xx = x; while xx < min(s.width, x + w - 3) { let hh = s.height * CGFloat(0.2 + 0.8 * abs(sin(Double(xx) * 0.13))); g.fill(CGRect(x: xx, y: (s.height - hh) / 2, width: 2, height: hh)); xx += 4 }
                        } else {
                            g.addPath(UIBezierPath(roundedRect: CGRect(x: x, y: 0, width: max(4, w - 4), height: s.height), cornerRadius: s.height * 0.25).cgPath); g.fillPath()
                        }
                        x += w; j += 1
                    }
                }, 0.15 + Double(k) * 0.1, "grow", dur: total)
            }
            let tracksBottom = y + CGFloat(tracks.count) * th
            add(layer(CGRect(x: pad + lw - 1, y: y - th * 0.2, width: 3, height: tracksBottom - y + th * 0.2), ph: ph) { g, s in g.setFillColor(UIColor.white.cgColor); g.fill(CGRect(origin: .zero, size: s)) }, 0.15, "sweep", reveal: tw, dur: total)
            // porcentagem (imagens prontas de 0 a 100)
            let pf = UIFont.monospacedDigitSystemFont(ofSize: pctH * 0.7, weight: .heavy)
            let pr = CGRect(x: pad + inner * 0.6, y: tracksBottom + ph * 0.01, width: inner * 0.4, height: pctH)
            let steps = 20
            for k in 0...steps {
                let at = 0.15 + total * Double(k) / Double(steps)
                let para = NSMutableParagraphStyle(); para.alignment = .right
                add(layer(pr, ph: ph) { _, s in ("\(k * 100 / steps)%" as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: pf, .foregroundColor: k == steps ? acc : UIColor.white, .paragraphStyle: para]) },
                    at, "show", vanish: k == steps ? .infinity : 0.15 + total * Double(k + 1) / Double(steps))
            }
            add(layer(CGRect(x: pad, y: tracksBottom + ph * 0.045, width: inner * 0.55, height: ph * 0.035), ph: ph) { g, s in
                g.setFillColor(acc.cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: s.height / 2).cgPath); g.fillPath()
            }, 0.15, "grow", dur: total)

        case "icone":
            let isz = ph * 0.38
            let total = isz + ph * 0.05 + ph * 0.22
            let iy = max(y, (ph - total) / 2)
            let ri = CGRect(x: (pw - isz) / 2, y: iy, width: isz, height: isz)
            add(layer(ri, ph: ph) { g, s in
                let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.06, dy: s.width * 0.06), cornerRadius: s.width * 0.24)
                g.saveGState(); g.setShadow(offset: .zero, blur: s.width * 0.12, color: acc.withAlphaComponent(0.9).cgColor)
                g.setFillColor(UIColor(red: 0.18, green: 0.12, blue: 0.09, alpha: 1).cgColor); g.addPath(p.cgPath); g.fillPath(); g.restoreGState()
                g.setStrokeColor(acc.cgColor); g.setLineWidth(3); g.addPath(p.cgPath); g.strokePath()
                self.symbolImage(c.icon, size: s.width * 0.42, color: acc)?.draw(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.25, dy: s.width * 0.25))
            }, 0.08, "pop", dur: 0.4)
            let (a, sz) = fit(c.title, highlight: c.highlight, width: inner, maxSize: ph * 0.17, lines: 1, make: { self.font($0, .heavy) }, align: .center)
            let rt = CGRect(x: pad, y: ri.maxY + ph * 0.05, width: inner, height: sz.height)
            add(layer(rt, ph: ph) { _, s in a.draw(in: CGRect(origin: .zero, size: s)) }, 0.3, "up")

        default:    // titulo
            let iconW = ph * 0.24
            let textW = inner - iconW - pad * 0.4
            let (a, sz) = fit(c.title.uppercased(), highlight: c.highlight.uppercased(), width: textW, maxSize: ph * 0.3, lines: 2, make: anton)
            let subH: CGFloat = c.sub.isEmpty ? 0 : ph * 0.11
            let block = sz.height + ph * 0.05 + subH
            let ty = max(y, (ph - block) / 2 + (c.tag.isEmpty ? 0 : ph * 0.04))
            let rt = CGRect(x: pad, y: ty, width: textW, height: sz.height)
            add(layer(rt, ph: ph) { _, s in a.draw(in: CGRect(origin: .zero, size: s)) }, 0.12, "pop", dur: 0.35)
            let br = CGRect(x: pad, y: rt.maxY + ph * 0.015, width: min(sz.width, textW * 0.6), height: ph * 0.022)
            add(layer(br, ph: ph) { g, s in
                let gr = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [acc.cgColor, acc.withAlphaComponent(0.1).cgColor] as CFArray, locations: [0, 1])!
                g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: s.height / 2).cgPath); g.clip()
                g.drawLinearGradient(gr, start: .zero, end: CGPoint(x: s.width, y: 0), options: [])
            }, 0.35, "grow", dur: 0.45)
            if !c.sub.isEmpty {
                let f = font(ph * 0.075, .semibold)
                let r = CGRect(x: pad, y: br.maxY + ph * 0.03, width: textW, height: f.lineHeight * 1.15)
                add(layer(r, ph: ph) { _, s in (c.sub as NSString).draw(in: CGRect(origin: .zero, size: s), withAttributes: [.font: f, .foregroundColor: UIColor.white.withAlphaComponent(0.75)]) }, 0.45, "up")
            }
            let ri = CGRect(x: pw - pad - iconW, y: (ph - iconW) / 2, width: iconW, height: iconW)
            add(layer(ri, ph: ph) { g, s in
                g.setShadow(offset: .zero, blur: s.width * 0.3, color: acc.withAlphaComponent(0.7).cgColor)
                self.symbolImage(c.icon, size: s.width * 0.6, color: acc)?.draw(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.14, dy: s.width * 0.14))
            }, 0.25, "pop", dur: 0.4)
        }
        return Built(card: c, panel: panel, layers: layers, origin: origin)
    }
}

import Foundation
import UserNotifications

// MARK: stories do momento (o que você está fazendo agora) e rotina de stories

struct StoryIdea: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var text: String
    var sticker: String = ""      // sugestão de figurinha do Instagram (enquete, caixinha, quiz…)
}

struct StoryMoment: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var title: String
    var hour: Int
    var minute: Int
    var on: Bool = true
    var lastDone: Date? = nil
    var doneToday: Bool { lastDone.map { Calendar.current.isDateInToday($0) } ?? false }
    var timeText: String { String(format: "%02d:%02d", hour, minute) }
}

enum StoryKit {
    static let chips = ["Treino", "Café da manhã", "Refeição", "Trabalho", "Atendimento", "Bastidores", "Estudando", "Fim do dia"]
    static let styles: [(id: String, name: String, hint: String)] = [
        ("bastidor", "Mostrando o momento", "Conta o que está fazendo, como se fosse um amigo"),
        ("dica", "Dica do momento", "Aproveita o que está fazendo para ensinar algo"),
        ("pergunta", "Pergunta pra galera", "Puxa conversa com enquete ou caixinha"),
        ("reflexao", "Reflexão rápida", "Um pensamento sincero sobre o momento"),
    ]

    static func pick<T>(_ l: [T], _ s: Int) -> T { l[((s % l.count) + l.count) % l.count] }

    /// stories curtos sem IA, a partir do que você está fazendo
    static func make(activity: String, detail: String, style: String, count: Int, seed: Int) -> [StoryIdea] {
        let a = activity.trimmingCharacters(in: .whitespaces).isEmpty ? "minha rotina" : activity.trimmingCharacters(in: .whitespaces)
        let al = a.lowercased()
        let d = detail.trimmingCharacters(in: .whitespaces)
        let extra = d.isEmpty ? "" : " Hoje é \(d)."
        let opening = [
            "Bom, agora é hora de \(al).\(extra)",
            "Olha onde eu tô agora: \(al).\(extra)",
            "Passando aqui rapidinho pra mostrar: \(al).\(extra)",
        ]
        var out: [StoryIdea] = []
        switch style {
        case "dica":
            out.append(.init(text: pick(opening, seed)))
            out.append(.init(text: "E uma coisa que faz toda a diferença em \(al): [sua dica]."))
            out.append(.init(text: "Parece simples, mas quase ninguém faz. Testa e me conta.", sticker: "Caixinha: \"Você já fazia isso?\""))
            out.append(.init(text: "Se quiser mais dicas assim, me responde aqui que eu trago."))
        case "pergunta":
            out.append(.init(text: pick(opening, seed)))
            out.append(.init(text: "E aí, você também tá em \(al) agora ou já fez hoje?", sticker: "Enquete: \"Já fiz / Ainda vou\""))
            out.append(.init(text: "Me conta como é a sua rotina que eu respondo.", sticker: "Caixinha: \"Como é a sua rotina?\""))
            out.append(.init(text: "Amanhã eu mostro o resultado das respostas."))
        case "reflexao":
            out.append(.init(text: pick(opening, seed)))
            out.append(.init(text: "Tem dia que dá preguiça, mas é justamente nesses dias que conta mais."))
            out.append(.init(text: "Constância vale mais que intensidade. Um dia de cada vez."))
            out.append(.init(text: "Se você precisava ouvir isso hoje, manda um coração aqui.", sticker: "Reação: \"❤️\""))
        default:
            out.append(.init(text: pick(opening, seed)))
            out.append(.init(text: d.isEmpty ? "Deixa eu te mostrar como tá sendo." : "Deixa eu te mostrar como tá sendo: \(d)."))
            out.append(.init(text: "Isso aqui faz parte da rotina, todo dia um pouquinho."))
            out.append(.init(text: "Depois eu volto pra mostrar como terminou.", sticker: "Enquete: \"Quer ver o final?\""))
        }
        return Array(out.prefix(max(1, min(5, count))))
    }

    /// stories com a IA grátis (Gemini, Groq ou a do iPhone)
    static func ai(_ llm: LLMClient, activity: String, detail: String, style: String, count: Int, profile: String) async throws -> [StoryIdea] {
        let st = styles.first { $0.id == style }
        let sys = """
        Você escreve falas curtas de stories do Instagram em português do Brasil, para a pessoa ler num teleprompter enquanto mostra o que está fazendo agora.
        Regras: tom de conversa com amigo, espontâneo, nada de linguagem de anúncio; cada story tem de 1 a 3 frases curtas (no máximo 30 palavras, uns 10 segundos de fala);
        o primeiro story situa o momento; os seguintes mostram, contam um detalhe e fecham puxando interação;
        sem emojis, sem hashtags, sem marcações como [cena]; não invente números, nomes ou fatos que a pessoa não deu.
        Para cada story, sugira opcionalmente uma figurinha do Instagram (enquete com as 2 opções, caixinha de perguntas, quiz, controle deslizante) ou deixe vazio.
        Responda {"stories": [{"fala": "texto", "figurinha": "texto ou vazio"}]} com exatamente \(count) itens.
        """
        var user = "O que estou fazendo agora: \(activity.isEmpty ? "minha rotina" : activity)."
        if !detail.isEmpty { user += "\nDetalhe: \(detail)." }
        user += "\nEstilo: \(st?.name ?? style) (\(st?.hint ?? ""))."
        if !profile.isEmpty { user += "\nPerfil do Instagram: \(profile)." }
        let out = try await llm.completeJSON(system: sys, user: user)
        let list = (out["stories"] as? [[String: Any]]) ?? []
        let ideas = list.compactMap { d -> StoryIdea? in
            guard let f = (d["fala"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty else { return nil }
            return StoryIdea(text: f, sticker: (d["figurinha"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        }
        return Array(ideas.prefix(max(1, count)))
    }

    /// texto do teleprompter para gravar vários stories de uma vez (uma pausa entre eles)
    static func joined(_ ideas: [StoryIdea]) -> String { ideas.map(\.text).joined(separator: "\n\n") }

    // MARK: rotina (horários do dia com lembrete)

    static var url: URL { IrixSettings.dataDir.appendingPathComponent("stories_rotina.json") }
    static func routine() -> [StoryMoment] {
        ((try? JSONDecoder().decode([StoryMoment].self, from: Data(contentsOf: url))) ?? []).sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }
    static func saveRoutine(_ l: [StoryMoment]) {
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: url, options: .atomic) }
        scheduleAll(l)
    }
    static func upsert(_ m: StoryMoment) { var l = routine().filter { $0.id != m.id }; l.append(m); saveRoutine(l) }
    static func delete(_ id: String) { saveRoutine(routine().filter { $0.id != id }) }
    static func markDone(_ id: String) {
        var l = routine()
        if let i = l.firstIndex(where: { $0.id == id }) { l[i].lastDone = Date() }
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: url, options: .atomic) }
    }
    static let suggested: [StoryMoment] = [
        .init(title: "Começando o dia", hour: 7, minute: 0),
        .init(title: "Trabalho", hour: 10, minute: 0),
        .init(title: "Refeição", hour: 12, minute: 30),
        .init(title: "Treino", hour: 18, minute: 30),
        .init(title: "Fim do dia", hour: 21, minute: 30),
    ]

    /// um lembrete por dia em cada horário ligado; tocar no aviso abre os stories com o momento preenchido
    static func scheduleAll(_ l: [StoryMoment]) {
        let c = UNUserNotificationCenter.current()
        c.getPendingNotificationRequests { reqs in
            c.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix("story_") })
            guard l.contains(where: \.on) else { return }
            c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
            for m in l where m.on {
                let n = UNMutableNotificationContent()
                n.title = "Hora do story"
                n.body = "\(m.title): mostra pra galera o que você está fazendo."
                n.sound = .default
                n.userInfo = ["story": m.title, "story_id": m.id]
                var dc = DateComponents(); dc.hour = m.hour; dc.minute = m.minute
                c.add(UNNotificationRequest(identifier: "story_" + m.id, content: n, trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)))
            }
        }
    }
}

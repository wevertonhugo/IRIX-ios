import Foundation

/// Porte de nexora/broll_concepts.py: a IDEIA da frase vira buscas em inglês e etiquetas esperadas.
struct BrollConcept {
    var name: String
    var queries: [String]
    var tags: Set<String>
    var stems: Set<String>
}

enum BrollConcepts {
    static let concepts: [(String, [String], [String], Set<String>)] = [
        ("parar de fumar", [#"\b(fum\w*|cigarr\w*|tabag\w*|vape)\b"#], ["breaking cigarette", "quit smoking", "cigarette smoke"], ["cigarette", "smoking", "smoke", "tobacco", "quit", "nicotine"]),
        ("álcool", [#"\b(bebida|beber|bebia|alcool|cerveja|vinho|balada)\b"#], ["pouring beer", "alcohol drink glass", "wine glass"], ["beer", "alcohol", "wine", "drink", "glass", "bar"]),
        ("celular e redes sociais", [#"\b(redes? sociais|instagram|tiktok|celular|scroll\w*|curtidas?|seguidores|comparar|compara\w*)\b"#], ["scrolling social media phone", "smartphone social media", "phone scrolling"], ["phone", "smartphone", "social", "media", "mobile", "scrolling", "instagram", "screen"]),
        ("procrastinação", [#"\b(procrastin\w*|deixar pra depois|deixa pra amanha|adiar|adiava|segunda.feira)\b"#], ["calendar monday", "procrastination desk", "clock time passing"], ["calendar", "procrastination", "clock", "time", "monday", "schedule"]),
        ("esperar motivação", [#"\b(esperar motiva\w*|motivac\w*|motivad\w*)\b"#], ["man running sunrise", "motivation workout", "determination training"], ["running", "motivation", "sunrise", "workout", "training", "determination", "fitness"]),
        ("disciplina e rotina", [#"\b(disciplin\w*|rotina|habito\w*|constancia|consistencia)\b"#], ["morning routine", "alarm clock morning", "planner writing"], ["routine", "morning", "alarm", "clock", "planner", "habit", "schedule"]),
        ("acordar cedo", [#"\b(acord\w*|desperta\w*|cedo|manha)\b"#], ["alarm clock morning", "waking up bed", "sunrise window"], ["alarm", "clock", "morning", "wake", "bed", "sunrise"]),
        ("sono", [#"\b(dorm\w*|sono|cama|insonia|descans\w*)\b"#], ["sleeping bed night", "bedroom sleep"], ["sleep", "sleeping", "bed", "night", "bedroom", "rest"]),
        ("planejamento", [#"\b(planej\w*|organiz\w*|agenda|lista de tarefas|metas?|objetivos?)\b"#], ["planner writing goals", "to do list notebook", "writing notebook"], ["planner", "writing", "notebook", "goals", "list", "plan", "pen"]),
        ("tempo", [#"\b(perder tempo|falta de tempo|relogio|meu tempo|seu tempo)\b"#], ["clock time lapse", "hourglass time", "wall clock"], ["clock", "time", "hourglass", "watch"]),
        ("dinheiro", [#"\b(dinheiro|grana|salario|investi\w*|gastar|gastos|divida\w*|financ\w*)\b"#], ["counting money", "money cash", "savings coins"], ["money", "cash", "coins", "finance", "dollar", "savings", "bank"]),
        ("trabalho", [#"\b(trabalh\w*|emprego|escritorio|chefe|carreira|empresa)\b"#], ["working laptop office", "office work desk", "business team"], ["office", "work", "laptop", "business", "desk", "working"]),
        ("estudo", [#"\b(estud\w*|faculdade|prova|livros?|ler|leitura|curso)\b"#], ["studying books desk", "reading book", "student studying"], ["study", "studying", "book", "books", "reading", "student"]),
        ("treino", [#"\b(trein\w*|academia|muscula\w*|malh\w*|exercic\w*|agachamento|supino)\b"#], ["gym workout weights", "man training gym", "fitness workout"], ["gym", "workout", "fitness", "weights", "training", "exercise", "dumbbell"]),
        ("corrida", [#"\b(correr|corrida|corro|corri|correndo|cardio|maratona|caminhad\w*)\b"#], ["man running park", "running outdoor", "jogging"], ["running", "run", "jogging", "runner", "jog"]),
        ("dieta", [#"\b(dieta|aliment\w*|comer|comida|refeic\w*|proteina|calorias?|nutric\w*|emagrec\w*|cutting|secar)\b"#], ["healthy meal prep", "healthy food plate", "salad bowl"], ["food", "healthy", "meal", "salad", "diet", "vegetables", "nutrition"]),
        ("doce e açúcar", [#"\b(doce\w*|acucar|chocolate|besteira|fast food|lanche)\b"#], ["sugar sweets", "junk food", "chocolate dessert"], ["sugar", "sweets", "candy", "junk", "chocolate", "dessert", "burger"]),
        ("água", [#"\b(agua|hidrat\w*)\b"#], ["drinking water glass", "water bottle"], ["water", "drink", "drinking", "glass", "bottle"]),
        ("corpo e espelho", [#"\b(espelho|shape|abdomen|corpo|fisico)\b"#], ["fitness body mirror", "athletic body"], ["mirror", "body", "fitness", "athletic", "muscle"]),
        ("pele e skincare", [#"\b(pele|skin\w*|cravos?|acne|manchas?|rugas?|hidratante|protetor solar)\b"#], ["skincare routine face", "applying face cream", "facial skin care"], ["skincare", "skin", "face", "cream", "beauty", "facial", "cosmetic"]),
        ("estética", [#"\b(estetic\w*|harmoniza\w*|botox|preenchimento|procedimento\w*|clinica)\b"#], ["aesthetic clinic facial treatment", "beauty treatment face", "dermatology clinic"], ["clinic", "beauty", "treatment", "facial", "aesthetic", "cosmetology", "dermatology"]),
        ("saúde", [#"\b(saude|doen\w*|medic\w*|consulta|exames?|hospital|enferm\w*|paciente\w*|cirurgia\w*)\b"#], ["doctor hospital", "nurse hospital", "medical care patient"], ["doctor", "hospital", "nurse", "medical", "health", "patient", "healthcare"]),
        ("olhos e visão", [#"\b(olhos?|visao|oftalmo\w*|enxergar|oculos)\b"#], ["eye close up", "eye exam", "eyeglasses"], ["eye", "eyes", "vision", "glasses", "optometry", "eyeglasses"]),
        ("estresse e ansiedade", [#"\b(ansied\w*|estress\w*|cansa\w*|esgot\w*|preocup\w*|burnout)\b"#], ["stressed man", "anxiety stress", "tired at desk"], ["stress", "stressed", "anxiety", "tired", "headache", "worried"]),
        ("meditação e calma", [#"\b(medit\w*|respir\w*|calma|paz|silencio|gratid\w*)\b"#], ["meditation calm", "breathing nature", "peaceful sunrise"], ["meditation", "calm", "peace", "breathing", "relax", "yoga"]),
        ("relações tóxicas", [#"\b(toxic\w*|nao soma|quem nao soma|amo de longe|afast\w*)\b"#], ["walking away alone", "person walking away road", "goodbye"], ["walking", "away", "alone", "road", "goodbye", "leaving"]),
        ("família e amigos", [#"\b(familia|filhos?|mae|maes|pai|amigos?|amizade)\b"#], ["family together", "friends laughing"], ["family", "friends", "together", "people", "laughing", "happy"]),
        ("aprovação dos outros", [#"\b(aprovac\w*|opiniao dos outros|o que os outros|julgamento|criticas?)\b"#], ["crowd people judging", "people watching"], ["crowd", "people", "judging", "audience"]),
        ("confiança", [#"\b(confian\w*|autoestima|seguran\w*)\b"#], ["confident man walking", "confidence success"], ["confident", "confidence", "success", "walking", "proud"]),
        ("felicidade e conquista", [#"\b(feliz|felicidade|vida melhorou|melhorou|conquist\w*|vitoria|sucesso)\b"#], ["happy success celebration", "man arms raised sunset", "celebration"], ["happy", "success", "celebration", "joy", "winner", "freedom"]),
        ("comparação", [#"\b(ponto de partida|comparac\w*|cada um no seu tempo|propria jornada)\b"#], ["starting line track", "running track start", "path road journey"], ["start", "starting", "line", "track", "race", "road", "path"]),
        ("mudança", [#"\b(mud\w*|transforma\w*|recome\w*|nova fase|virada)\b"#], ["transformation butterfly", "new beginning road", "change"], ["change", "transformation", "new", "beginning", "butterfly"]),
        ("sair de onde te puxa para trás", [#"\b(puxava pra tras|me puxa\w*|puxa pra tras|ambientes? toxic\w*|prende|prendia)\b"#], ["breaking chains freedom", "man walking out door", "leaving room"], ["chains", "freedom", "breaking", "door", "leaving", "free", "walking"]),
        ("começar", [#"\b(comec\w*|primeiro passo|dei o primeiro)\b"#], ["first step stairs", "starting line runner", "new beginning sunrise"], ["step", "stairs", "start", "starting", "beginning", "sunrise", "line"]),
        ("viagem", [#"\b(viag\w*|ferias|praia|avi\w*)\b"#], ["travel beach", "airplane travel"], ["travel", "beach", "vacation", "airplane", "trip"]),
        ("café", [#"\b(cafe)\b"#], ["coffee cup morning", "pouring coffee"], ["coffee", "cup", "espresso", "mug"]),
        ("comentários", [#"\b(comenta\w*|segue|compartilh\w*|salva)\b"#], [], []),
    ]

    static func conceptFor(_ text: String) -> BrollConcept? {
        let t = TextUtil.stripAccents(TextUtil.norm(text))
        var best: (Int, BrollConcept)? = nil
        for (name, pats, queries, tags) in concepts {
            for pat in pats {
                guard let r = t.range(of: pat, options: .regularExpression) else { continue }
                let strength = t.distance(from: r.lowerBound, to: r.upperBound)
                if queries.isEmpty { return nil }
                if best == nil || strength > best!.0 {
                    var stems = Set<String>()
                    for pt in pats { for m in Chat.groups("[a-z]{3,}", pt) { if let w = m[0], !["pra", "que", "nao"].contains(w) { stems.insert(w) } } }
                    best = (strength, BrollConcept(name: name, queries: queries, tags: tags, stems: stems))
                }
            }
        }
        return best?.1
    }

    static func tagTokens(_ tags: String) -> Set<String> {
        var toks = Set<String>()
        for part in tags.lowercased().replacingOccurrences(of: ";", with: ",").split(separator: ",") {
            for w in part.trimmingCharacters(in: .whitespaces).split(whereSeparator: { " -_/\t".contains($0) }).map(String.init) where !w.isEmpty {
                toks.insert(w.count > 4 && w.hasSuffix("s") ? String(w.dropLast()) : w)
                toks.insert(w)
            }
        }
        return toks
    }

    static func relevance(_ candidateTags: String, _ expected: Set<String>, _ query: String) -> Double {
        guard !expected.isEmpty else { return 0 }
        let got = tagTokens(candidateTags)
        let exp = expected.union(expected.map { $0.hasSuffix("s") ? String($0.dropLast()) : $0 })
        let hits = got.intersection(exp).count
        let qwords = Set(query.lowercased().split(separator: " ").map(String.init).filter { $0.count > 3 })
        return min(1, 0.5 * Double(hits) + 0.25 * Double(got.intersection(qwords).count))
    }
}

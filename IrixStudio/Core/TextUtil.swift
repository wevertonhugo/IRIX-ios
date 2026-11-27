import Foundation

/// Porte de nexora/textutil.py
enum TextUtil {
    static let stopwords: Set<String> = Set("""
    a o as os um uma uns umas de do da dos das no na nos nas em por para pra pro com sem e ou mas que se
    eu tu ele ela nós vós eles elas você vocês me te se nos lhe lhes meu minha seu sua seus suas nosso nossa
    isso isto aquilo esse essa este esta aquele aquela é são foi era ser estar está estão tá ter tem têm tinha
    já não sim muito mais menos bem mal também só até quando como onde porque porquê então aí lá aqui
    vai vou vamos fazer faz feito ao aos à às pelo pela pelos pelas num numa dum duma qual quais quem cada todo toda todos todas
    mesmo mesma logo ainda depois antes sobre entre
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    static let fillersAlways: Set<String> = ["ahn", "ãh", "ã", "hã", "hum", "humm", "hmm", "uhm", "uh", "eh", "éé", "ééé", "ehh", "aham"]
    static let fillersConditional: Set<String> = ["tipo", "né", "assim", "então", "enfim", "sabe", "olha", "basicamente"]

    static let metaPatterns: [String] = [
        #"\b(deixa eu|vou|vamos) (come[cç]ar|recome[cç]ar|falar|gravar|fazer) de novo\b"#,
        #"\bcome[cç]ar de novo\b"#, #"\b(corta|cortar) (isso|a[ií]|essa parte)\b"#, #"^(ai,? )?errei\b"#,
        #"^pera[ií]\b"#, #"^espera a[ií]\b"#, #"\bt[aá] gravando\b"#, #"\bgravando j[aá]\b"#, #"\bde novo,? de novo\b"#,
        #"^(ok|t[aá]|beleza),? (vamos l[aá]|come[cç]ando)\b"#,
    ]

    static let anaphoricStart: Set<String> = ["isso", "isto", "esse", "essa", "este", "esta", "ele", "ela", "aí", "então", "e", "mas",
                                              "porque", "também", "daí", "dessa", "desse", "nisso"]

    static let strongWords: Set<String> = ["segredo", "erro", "erros", "nunca", "ninguém", "maioria", "pare", "verdade", "importante", "mudou",
                                           "mudaram", "mudar", "simples", "valioso", "problema", "resultado", "resultados", "melhor", "pior",
                                           "sempre", "grande", "enorme", "rápido", "fácil", "difícil", "dinheiro", "tempo", "saúde", "vida",
                                           "atenção", "cuidado", "incrível", "absurdo", "real", "prova", "dica", "dicas", "passo", "hábito", "hábitos"]

    static let dramaticCues = ["o mais importante", "sabe o que", "a verdade é", "o segredo", "adivinha", "o resultado",
                               "e o terceiro", "e o último", "por fim", "no final", "presta atenção", "e sabe"]

    static let numberWords: Set<String> = ["dois", "duas", "três", "quatro", "cinco", "seis", "sete", "oito", "nove", "dez", "cem", "mil",
                                           "primeiro", "segundo", "terceiro", "último"]

    /// minúsculas; tudo que não é letra, número ou "_" vira espaço; espaços colapsados
    static func norm(_ s: String) -> String {
        let low = s.lowercased()
        var out = ""
        out.reserveCapacity(low.count)
        for ch in low {
            if ch.isLetter || ch.isNumber || ch == "_" { out.append(ch) } else { out.append(" ") }
        }
        return out.split(separator: " ").joined(separator: " ")
    }

    static func stripAccents(_ s: String) -> String {
        s.folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
    }

    static func tokens(_ s: String) -> [String] { norm(s).split(separator: " ").map(String.init) }

    static func contentTokens(_ s: String) -> [String] {
        tokens(s).filter { !stopwords.contains($0) && !fillersAlways.contains($0) && $0.count > 2 }
    }

    static func sameContent(_ a: String, _ b: String) -> Bool {
        let ca = Set(norm(a).split(separator: " ").map(String.init).filter { !stopwords.contains($0) && $0.count > 2 })
        let cb = Set(norm(b).split(separator: " ").map(String.init).filter { !stopwords.contains($0) && $0.count > 2 })
        if ca.isEmpty { return norm(b).contains(norm(a)) }
        return Double(ca.intersection(cb).count) / Double(ca.count) >= 0.75
    }

    static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    static func isDigits(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy { $0.isNumber } }

    static func endsWithAny(_ s: String, _ suffixes: [String]) -> Bool { suffixes.contains { s.hasSuffix($0) } }
}

/// Porte de difflib.SequenceMatcher (Ratcliff/Obershelp) sobre caracteres.
enum SeqMatch {
    static func ratio(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        let total = x.count + y.count
        guard total > 0 else { return 1.0 }
        return 2.0 * Double(matches(x, 0, x.count, y, 0, y.count)) / Double(total)
    }

    static func longestMatch(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        return longest(x, 0, x.count, y, 0, y.count).size
    }

    private static func longest(_ a: [Character], _ alo: Int, _ ahi: Int, _ b: [Character], _ blo: Int, _ bhi: Int) -> (i: Int, j: Int, size: Int) {
        var besti = alo, bestj = blo, bestsize = 0
        var j2len: [Int: Int] = [:]
        if alo < ahi {
            for i in alo..<ahi {
                var newj2len: [Int: Int] = [:]
                if blo < bhi {
                    for j in blo..<bhi where b[j] == a[i] {
                        let k = (j2len[j - 1] ?? 0) + 1
                        newj2len[j] = k
                        if k > bestsize { besti = i - k + 1; bestj = j - k + 1; bestsize = k }
                    }
                }
                j2len = newj2len
            }
        }
        return (besti, bestj, bestsize)
    }

    private static func matches(_ a: [Character], _ alo: Int, _ ahi: Int, _ b: [Character], _ blo: Int, _ bhi: Int) -> Int {
        let m = longest(a, alo, ahi, b, blo, bhi)
        guard m.size > 0 else { return 0 }
        var n = m.size
        if alo < m.i && blo < m.j { n += matches(a, alo, m.i, b, blo, m.j) }
        if m.i + m.size < ahi && m.j + m.size < bhi { n += matches(a, m.i + m.size, ahi, b, m.j + m.size, bhi) }
        return n
    }
}

/// SequenceMatcher sobre listas (palavras): blocos iguais e trechos que faltam em `a`.
enum SeqTokens {
    static func blocks(_ a: [String], _ b: [String]) -> [(i: Int, j: Int, size: Int)] {
        var out: [(Int, Int, Int)] = []
        func rec(_ alo: Int, _ ahi: Int, _ blo: Int, _ bhi: Int) {
            guard alo < ahi, blo < bhi else { return }
            var besti = alo, bestj = blo, best = 0
            var j2len: [Int: Int] = [:]
            for i in alo..<ahi {
                var n: [Int: Int] = [:]
                for j in blo..<bhi where a[i] == b[j] {
                    let k = (j2len[j - 1] ?? 0) + 1
                    n[j] = k
                    if k > best { besti = i - k + 1; bestj = j - k + 1; best = k }
                }
                j2len = n
            }
            guard best > 0 else { return }
            rec(alo, besti, blo, bestj)
            out.append((besti, bestj, best))
            rec(besti + best, ahi, bestj + best, bhi)
        }
        rec(0, a.count, 0, b.count)
        return out.map { (i: $0.0, j: $0.1, size: $0.2) }
    }
    static func missing(_ a: [String], _ b: [String]) -> [String] {
        var covered = [Bool](repeating: false, count: a.count)
        for bl in blocks(a, b) { for k in 0..<bl.size { covered[bl.i + k] = true } }
        return a.indices.filter { !covered[$0] }.map { a[$0] }
    }
}

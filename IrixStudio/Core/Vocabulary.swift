import Foundation

/// Dicionário que aprende com as suas correções de legenda: o que você corrigiu uma vez
/// ("Cassie" → "Cassi", "anti vegf" → "anti-VEGF") sai certo sozinho nos próximos vídeos.
enum Vocabulary {
    struct Entry: Codable, Hashable, Identifiable {
        var id: String { from }
        var from: String      // forma ouvida, normalizada (minúsculas, sem pontuação), até 3 palavras
        var to: String        // como você escreve
        var hits: Int = 0
    }

    static var url: URL { IrixSettings.dataDir.appendingPathComponent("dicionario.json") }
    static func all() -> [Entry] { (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))) ?? [] }
    static func save(_ list: [Entry]) {
        if let d = try? JSONEncoder().encode(list.sorted { $0.from < $1.from }) { try? d.write(to: url, options: .atomic) }
    }
    static func remove(_ from: String) { save(all().filter { $0.from != from }) }
    static func add(_ from: String, _ to: String) {
        let f = norm(from), t = to.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty, !t.isEmpty else { return }
        guard f.split(separator: " ").count <= 3, t.split(separator: " ").count <= 4 else { return }
        var list = all().filter { $0.from != f }
        list.append(Entry(from: f, to: t))
        save(list)
    }

    static func norm(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: " ")))
            .joined().split(separator: " ").joined(separator: " ")
    }
    private static func tokens(_ s: String) -> [String] { s.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init) }

    /// aprende com uma legenda corrigida: só a parte que mudou, se for curta (palavra ou expressão)
    @discardableResult
    static func learn(old: String, new: String) -> [Entry] {
        let a = tokens(old), b = tokens(new)
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var i = 0
        while i < a.count && i < b.count && norm(a[i]) == norm(b[i]) && a[i].trimmingCharacters(in: .punctuationCharacters) == b[i].trimmingCharacters(in: .punctuationCharacters) { i += 1 }
        var ja = a.count - 1, jb = b.count - 1
        while ja >= i && jb >= i && norm(a[ja]) == norm(b[jb]) && a[ja].trimmingCharacters(in: .punctuationCharacters) == b[jb].trimmingCharacters(in: .punctuationCharacters) { ja -= 1; jb -= 1 }
        guard ja >= i, jb >= i else { return [] }                     // só apagou ou só acrescentou palavras
        let from = a[i...ja].joined(separator: " "), to = b[i...jb].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:")) }.joined(separator: " ")
        guard ja - i < 3, jb - i < 4, !norm(from).isEmpty, !to.isEmpty else { return [] }   // reescreveu a frase: não é vocabulário
        // troca só de maiúscula vale para siglas (CBV, VEGF), não para começo de frase
        if from.lowercased().trimmingCharacters(in: .punctuationCharacters) == to.lowercased() && to.filter(\.isUppercase).count < 2 { return [] }
        add(from, to)
        return [Entry(from: norm(from), to: to)]
    }

    /// aplica o dicionário nas palavras transcritas (mantém tempos; expressões viram as palavras que você escreve)
    static func apply(_ words: [Word]) -> (words: [Word], fixes: Int) {
        let list = all()
        guard !list.isEmpty, !words.isEmpty else { return (words, 0) }
        let byLen = Dictionary(grouping: list) { $0.from.split(separator: " ").count }
        let maxLen = byLen.keys.max() ?? 1
        var out: [Word] = []
        var used: [String: Int] = [:]
        var i = 0
        while i < words.count {
            var matched = false
            for n in stride(from: min(maxLen, words.count - i), through: 1, by: -1) {
                guard let cands = byLen[n] else { continue }
                let seg = Array(words[i..<(i + n)])
                let key = norm(seg.map(\.text).joined(separator: " "))
                guard let e = cands.first(where: { $0.from == key }) else { continue }
                let trail = String(seg.last!.text.reversed().prefix { ".,!?;:…".contains($0) }.reversed())
                let parts = tokens(e.to)
                let t0 = seg.first!.start, t1 = seg.last!.end
                let chars = Double(parts.reduce(0) { $0 + $1.count })
                var t = t0
                for (k, part) in parts.enumerated() {
                    let d = (t1 - t0) * Double(part.count) / max(chars, 1)
                    out.append(Word(text: part + (k == parts.count - 1 ? trail : ""), start: t, end: k == parts.count - 1 ? t1 : t + d))
                    t += d
                }
                used[e.from, default: 0] += 1
                i += n; matched = true
                break
            }
            if !matched { out.append(words[i]); i += 1 }
        }
        if !used.isEmpty {
            save(list.map { var x = $0; x.hits += used[x.from] ?? 0; return x })
        }
        return (out, used.values.reduce(0, +))
    }
}

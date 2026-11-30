import Foundation

/// emojis e palavras-chave coloridas nas legendas (estilo vídeos virais)
enum CaptionExtras {
    /// radical da palavra (sem acento) → emoji
    static let emojis: [(String, String)] = [
        ("trein", "💪"), ("academia", "🏋️"), ("muscul", "💪"), ("forca", "💪"), ("corr", "🏃"), ("caminh", "🚶"), ("dieta", "🥗"), ("comida", "🍽️"), ("comer", "🍽️"),
        ("proteina", "🥩"), ("agua", "💧"), ("cafe", "☕"), ("dorm", "😴"), ("sono", "😴"), ("acord", "⏰"), ("tempo", "⏳"), ("hora", "⏰"), ("dinheiro", "💰"),
        ("reais", "💰"), ("lucro", "📈"), ("vend", "💸"), ("grana", "💰"), ("pix", "💸"), ("cresc", "📈"), ("result", "📊"), ("meta", "🎯"), ("objetivo", "🎯"),
        ("foco", "🎯"), ("ideia", "💡"), ("dica", "💡"), ("segredo", "🤫"), ("cuidado", "⚠️"), ("perig", "⚠️"), ("erro", "❌"), ("errado", "❌"), ("nunca", "🚫"),
        ("certo", "✅"), ("verdade", "✅"), ("mentira", "🤥"), ("mito", "🤔"), ("pergunt", "❓"), ("duvida", "🤔"), ("amor", "❤️"), ("coracao", "❤️"), ("feliz", "😄"),
        ("triste", "😢"), ("medo", "😨"), ("raiva", "😤"), ("fogo", "🔥"), ("incrivel", "🔥"), ("top", "🔥"), ("pele", "✨"), ("beleza", "✨"), ("estetica", "✨"),
        ("rosto", "🙂"), ("olho", "👀"), ("olha", "👀"), ("atencao", "👀"), ("saude", "🩺"), ("medic", "🩺"), ("hospital", "🏥"), ("remedio", "💊"), ("vacina", "💉"),
        ("celular", "📱"), ("instagram", "📱"), ("video", "🎬"), ("foto", "📸"), ("livro", "📚"), ("estud", "📚"), ("trabalh", "💼"), ("empresa", "🏢"), ("equipe", "🤝"),
        ("casa", "🏠"), ("viag", "✈️"), ("praia", "🏖️"), ("sol", "☀️"), ("chuva", "🌧️"), ("planeta", "🌍"), ("mundo", "🌍"), ("carro", "🚗"), ("musica", "🎵"),
        ("ganh", "🏆"), ("venc", "🏆"), ("sucesso", "🏆"), ("comec", "🚀"), ("rapid", "⚡"), ("energia", "⚡"), ("cigarro", "🚬"), ("bebida", "🍺"), ("cerveja", "🍺"),
        ("filho", "👶"), ("familia", "👨‍👩‍👧"), ("amigo", "🤝"), ("comenta", "💬"), ("segue", "👉"), ("salva", "📌"), ("compartilh", "📤"), ("link", "🔗")]

    static func emoji(for text: String) -> String? {
        for w in TextUtil.stripAccents(TextUtil.norm(text)).split(separator: " ").map(String.init) where w.count >= 3 {
            if let e = emojis.first(where: { w.hasPrefix($0.0) }) { return e.1 }
        }
        return nil
    }

    /// marca palavras importantes (no máximo uma por legenda) e coloca emojis espaçados
    static func apply(_ caps: inout [CaptionEvent], keywords: [String], emojis: Bool, keys: Bool) {
        let kw = Set(keywords.map { TextUtil.stripAccents(TextUtil.norm($0)) })
        var lastEmoji = -10.0
        for k in caps.indices {
            if keys {
                var best: (Int, Int)? = nil
                for (j, w) in caps[k].words.enumerated() {
                    let n = TextUtil.stripAccents(TextUtil.norm(w.text.trimmingCharacters(in: .punctuationCharacters)))
                    guard n.count >= 4 || n.contains(where: \.isNumber), !TextUtil.stopwords.contains(n) else { continue }
                    var sc = n.count
                    if kw.contains(n) { sc += 20 }
                    if n.contains(where: \.isNumber) { sc += 15 }
                    if emoji(for: n) != nil { sc += 8 }
                    if best == nil || sc > best!.1 { best = (j, sc) }
                }
                if let b = best, b.1 >= 12 || caps[k].emphasis { caps[k].words[b.0].key = true }
            }
            if emojis, caps[k].outStart - lastEmoji >= 2.5, let e = emoji(for: caps[k].text) {
                caps[k].emoji = e; lastEmoji = caps[k].outStart
            }
        }
    }
}

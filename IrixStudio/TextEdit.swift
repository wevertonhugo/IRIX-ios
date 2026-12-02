import SwiftUI
import AVFoundation

/// Editar pelo texto: a fala aparece escrita; tocar numa palavra (e depois em outra) seleciona um trecho,
/// que sai do vídeo na hora (prévia ao vivo) ou volta para ele.
struct TextEditSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var selA: Int?
    @State private var selB: Int?
    @State private var msg = ""
    @State private var translating = false

    private var words: [Word] { studio.tr?.words ?? [] }
    private var sentences: [Sentence] { studio.an?.sentences ?? [] }
    private var range: ClosedRange<Int>? {
        guard let a = selA else { return nil }
        let b = selB ?? a
        return min(a, b)...max(a, b)
    }
    private func inVideo(_ i: Int) -> Bool {
        guard let tl = studio.editTl, i < words.count else { return false }
        let w = words[i]
        return tl.mapTime((w.start + w.end) / 2) != nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Toque numa palavra para começar a seleção e em outra para terminar. Riscado = fora do vídeo.")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(sentences, id: \.id) { s in
                            FlowLayout(spacing: 4) {
                                ForEach(s.wordIdx.filter { $0 < words.count }, id: \.self) { i in wordChip(i) }
                            }
                        }
                    }.padding()
                }
                bottomBar
            }
            .navigationTitle("Editar pelo texto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Traduzir legendas para inglês") { translate("en") }
                        Button("Traduzir legendas para espanhol") { translate("es") }
                    } label: { Label("Traduzir", systemImage: "globe") }.disabled(translating)
                }
            }
        }
    }

    private func wordChip(_ i: Int) -> some View {
        let on = inVideo(i)
        let sel = range?.contains(i) ?? false
        return Text(words[i].text)
            .font(.body)
            .strikethrough(!on, color: .red)
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .background(sel ? irixAccent.opacity(0.55) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .onTapGesture {
                if selA == nil || selB != nil { selA = i; selB = nil } else { selB = i }
                msg = ""
                // pula o player para a palavra (se estiver no vídeo)
                if let t = studio.editTl?.mapTime(words[i].start) { studio.player?.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
            }
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if translating { ProgressView("Traduzindo as legendas…") }
            if !msg.isEmpty { Text(msg).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            if let r = range {
                let anyIn = r.contains { inVideo($0) }
                let anyOut = r.contains { !inVideo($0) }
                Text(Self.quote(r.map { words[$0].text }.joined(separator: " "))).font(.caption).lineLimit(2)
                HStack(spacing: 10) {
                    if anyIn {
                        Button(role: .destructive) { remove(r) } label: { Label("Tirar do vídeo", systemImage: "scissors").frame(maxWidth: .infinity).padding(10).background(Color.red.opacity(0.25), in: RoundedRectangle(cornerRadius: 10)) }
                    }
                    if anyOut {
                        Button { restore(r) } label: { Label("Voltar para o vídeo", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity).padding(10).background(Color.green.opacity(0.25), in: RoundedRectangle(cornerRadius: 10)) }
                    }
                    Button { selA = nil; selB = nil } label: { Image(systemName: "xmark").padding(10) }
                }.font(.callout.weight(.semibold))
            } else {
                Text("Nenhuma palavra selecionada").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    static func quote(_ s: String) -> String { "\u{201C}" + String(s.prefix(80)) + "\u{201D}" }

    private func remove(_ r: ClosedRange<Int>) {
        guard let tl = studio.editTl else { return }
        let inside = r.filter { inVideo($0) }
        guard let f = inside.first, let l = inside.last,
              let a = tl.mapTime(words[f].start + 0.005) ?? tl.mapTime((words[f].start + words[f].end) / 2),
              let b = tl.mapTime(words[l].end - 0.005) ?? tl.mapTime((words[l].start + words[l].end) / 2) else { return }
        let txt = inside.map { words[$0].text }.joined(separator: " ")
        studio.dropOutRange(max(0, a - 0.02), b + 0.02, "tirar \"\(txt.prefix(40))\"")
        msg = "Tirado. A prévia já mostra sem esse trecho; toque em Salvar vídeo quando terminar."
        selA = nil; selB = nil
    }

    private func restore(_ r: ClosedRange<Int>) {
        studio.restoreWords(r)
        msg = "Vai voltar para o vídeo. Essa mudança aparece quando você salvar (ela muda a montagem)."
        selA = nil; selB = nil
    }

    private func translate(_ lang: String) {
        translating = true; msg = ""
        Task {
            msg = await studio.translateCaptions(to: lang)
            translating = false
        }
    }
}

/// palavras em linha que quebram sozinhas
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { x = 0; y += lineH + spacing; lineH = 0 }
            x += s.width + spacing; lineH = max(lineH, s.height); width = max(width, x)
        }
        return CGSize(width: min(maxW, width), height: y + lineH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += lineH + spacing; lineH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; lineH = max(lineH, s.height)
        }
    }
}

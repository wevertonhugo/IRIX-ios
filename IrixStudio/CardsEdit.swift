import SwiftUI
import AVFoundation

/// editar os cartões animados: texto, destaque, etiqueta, tipo, ícone, tempo; apagar e criar
struct CardsEditSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var cards: [MotionCard] = []
    @State private var loaded = false
    @State private var color = MotionCards.defaultColor
    static let palette: [(String, String)] = [("#FF7A1A", "Laranja"), ("#FFD500", "Amarelo"), ("#2EE59D", "Verde"), ("#3DA5FF", "Azul"), ("#8B5CFF", "Roxo"), ("#FF4FA3", "Rosa"), ("#FF3B30", "Vermelho"), ("#FFFFFF", "Branco")]

    static let kinds: [(String, String)] = [("titulo", "Título"), ("numero", "Número"), ("lista", "Lista"), ("comando", "Comando digitado"), ("icone", "Ícone"),
                                            ("grafico", "Gráfico de barras"), ("checklist", "Checklist"), ("editor", "Linha do tempo (editor)"),
                                            ("holofote", "Holofote (texto atrás de você)"), ("documentario", "Documentário (P&B)"), ("vidro", "Widgets de vidro"), ("orbita", "Órbita 3D"),
                                            ("ui_prompt", "Painel: comando digitado"), ("ui_analise", "Painel: análise da edição"), ("ui_chat", "Painel: chat com a IA"),
                                            ("ui_audio", "Painel: áudio"), ("ui_conteudo", "Painel: conteúdo"), ("ui_camadas", "Painel: camadas"),
                                            ("frase", "Frase com desfoque"), ("notificacao", "Notificação no topo")]
    static let iconKeys = MotionCards.icons.keys.sorted()

    var body: some View {
        NavigationStack {
            Form {
                if cards.isEmpty {
                    Section { Text("Este vídeo ainda não tem cartões. Pause o vídeo no ponto desejado e toque em \"Novo cartão aqui\".").foregroundStyle(.secondary) }
                }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(Self.palette, id: \.0) { hex, name in
                                Button { color = hex } label: {
                                    VStack(spacing: 4) {
                                        Circle().fill(Color(uiColor: CaptionRenderer.color(hex: hex) ?? .orange)).frame(width: 34, height: 34)
                                            .overlay(Circle().stroke(Color.white, lineWidth: color.uppercased() == hex ? 3 : 0))
                                        Text(name).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.padding(.vertical, 4)
                    }
                    ColorPicker("Outra cor", selection: Binding(get: { Color(uiColor: CaptionRenderer.color(hex: color) ?? .orange) },
                                                                 set: { color = Self.hex($0) }), supportsOpacity: false)
                } header: { Text("Cor dos cartões") } footer: { Text("Vale para todos os cartões deste vídeo: destaque, ícones, etiqueta, linha e brilho.") }
                ForEach($cards.indices, id: \.self) { k in cardSection(k) }
                Section {
                    Button { addHere() } label: { Label("Novo cartão aqui (\(String(format: "%.1f", now)) s)", systemImage: "plus.rectangle.on.rectangle") }
                } footer: {
                    Text("Ao concluir, a prévia mostra os cartões na hora. Para gravar no vídeo final, toque em Salvar vídeo. Os seus cartões ficam guardados nas próximas edições deste vídeo.")
                }
            }
            .navigationTitle("Cartões animados").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Concluir") { save() }.bold() }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                cards = (studio.editTl?.cards ?? []).sorted { $0.start < $1.start }
                color = (studio.editTl?.cardColor ?? studio.params.cardColor).uppercased()
            }
        }
    }

    private var now: Double { max(0, studio.player?.currentTime().seconds ?? 0) }

    @ViewBuilder private func cardSection(_ k: Int) -> some View {
        Section {
            Picker("Tipo", selection: $cards[k].kind) { ForEach(Self.kinds, id: \.0) { Text($0.1).tag($0.0) } }
            TextField("Etiqueta (ex.: DICA, HOJE)", text: Binding(get: { cards[k].tag }, set: { cards[k].tag = $0.uppercased() }))
            switch cards[k].kind {
            case "lista":
                TextField("Título da lista (opcional)", text: $cards[k].title)
                TextField("Itens separados por vírgula", text: Binding(get: { cards[k].items.joined(separator: ", ") },
                                                                    set: { cards[k].items = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4).map { $0 } }), axis: .vertical)
            case "numero":
                TextField("Texto pequeno de cima (ex.: gastava)", text: $cards[k].top)
                TextField("Valor grande (ex.: MILHARES, R$ 500, 80%)", text: $cards[k].title)
                TextField("Texto de baixo (ex.: de reais)", text: $cards[k].sub)
            case "comando":
                TextField("O que aparece sendo digitado", text: $cards[k].title, axis: .vertical)
            case "grafico":
                TextField("Título do gráfico", text: $cards[k].title)
                itemsField(k, "Barras: Rótulo: valor, separadas por ponto e vírgula (ex.: Papai: 2,3 mi; Duelo: 512 mil)", sep: ";")
            case "checklist":
                TextField("Título (opcional)", text: $cards[k].title)
                itemsField(k, "Passos separados por vírgula")
            case "editor":
                TextField("Nome do painel (ex.: IRIX renderiza)", text: $cards[k].title)
                itemsField(k, "Trilhas separadas por vírgula (opcional)")
            case "holofote":
                TextField("Texto neon (1 a 3 palavras)", text: $cards[k].title)
            case "documentario":
                itemsField(k, "Frases curtas separadas por vírgula (ex.: UM VÍDEO., 7 EFEITOS.)")
                TextField("Palavra em destaque (colorida)", text: $cards[k].highlight)
                TextField("Rótulo pequeno do topo (opcional)", text: $cards[k].sub)
            case "vidro":
                TextField("Número ou palavra grande", text: $cards[k].title)
                TextField("Legenda do número", text: $cards[k].sub)
                itemsField(k, "3 widgets: Rótulo: valor; separados por ponto e vírgula", sep: ";")
            case "orbita":
                itemsField(k, "Nomes nas telas, separados por vírgula")
            case "ui_prompt":
                TextField("Comando digitado (ex.: edita esse vídeo)", text: $cards[k].title)
                itemsField(k, "Caixa ao lado: 3 palavras, a do meio grande (ex.: APENAS, 1, PROMPT)")
            case "ui_chat":
                TextField("Mensagem digitada", text: $cards[k].title)
            case "ui_analise":
                Text("Usa os números reais da edição (duração bruta e final, cortes, erros).").font(.caption).foregroundStyle(.secondary)
            case "ui_audio", "ui_conteudo":
                TextField("Rótulo do painel", text: $cards[k].title)
            case "ui_camadas":
                itemsField(k, "Camadas separadas por vírgula (ex.: CORTE, MOTION, SOM)")
            case "frase":
                TextField("Frase", text: $cards[k].title, axis: .vertical)
            case "notificacao":
                TextField("Nome", text: $cards[k].title)
                TextField("Mensagem", text: $cards[k].sub, axis: .vertical)
            default:
                TextField("Título", text: $cards[k].title, axis: .vertical)
                TextField("Palavra em destaque (colorida)", text: $cards[k].highlight)
                TextField("Texto de baixo (opcional)", text: $cards[k].sub)
            }
            if !["comando", "grafico", "checklist", "editor", "holofote", "documentario", "vidro", "orbita"].contains(cards[k].kind) && !LiveUIRenderer.kinds.contains(cards[k].kind) {
                Picker("Ícone", selection: Binding(get: { Self.iconKeys.first { MotionCards.icons[$0] == cards[k].icon } ?? "animacao" },
                                                   set: { cards[k].icon = MotionCards.icons[$0] ?? "sparkles" })) {
                    ForEach(Self.iconKeys, id: \.self) { key in Label(key.capitalized, systemImage: MotionCards.icons[key] ?? "sparkles").tag(key) }
                }
            }
            Stepper(String(format: "Começa em %.1f s", cards[k].start), value: Binding(get: { cards[k].start }, set: { v in
                let d = cards[k].end - cards[k].start
                cards[k].start = max(0, (v * 10).rounded() / 10); cards[k].end = cards[k].start + d
            }), step: 0.5)
            Stepper(String(format: "Duração %.1f s", cards[k].end - cards[k].start), value: Binding(get: { cards[k].end - cards[k].start }, set: { v in
                cards[k].end = cards[k].start + max(1.5, min(10, v))
            }), step: 0.5)
            HStack {
                Button { studio.player?.seek(to: CMTime(seconds: cards[k].start + 0.6, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) } label: { Label("Ver no vídeo", systemImage: "play.rectangle") }
                Spacer()
                Button(role: .destructive) { cards.remove(at: k) } label: { Label("Apagar", systemImage: "trash") }
            }.buttonStyle(.borderless)
        } header: {
            Text(String(format: "Cartão %d · %.1f s", k + 1, cards[k].start))
        }
    }

    private func itemsField(_ k: Int, _ hint: String, sep: Character = ",") -> some View {
        TextField(hint, text: Binding(get: { cards[k].items.joined(separator: sep == ";" ? "; " : ", ") },
                                      set: { cards[k].items = $0.split(separator: sep).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(7).map { $0 } }), axis: .vertical)
    }

    static func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }

    private func addHere() {
        let t = (now * 10).rounded() / 10
        var c = MotionCard(kind: "titulo", start: t, end: t + 3, title: "Seu título", tag: "", icon: MotionCards.icons["ideia"]!)
        let pushes = (studio.editTl?.cards ?? []).map(\.push)
        c.push = pushes.isEmpty ? 0.16 : pushes.reduce(0, +) / Double(pushes.count)
        cards.append(c)
        cards.sort { $0.start < $1.start }
    }

    private func save() {
        // um cartão por vez: se dois se cruzam, o de cima termina antes do próximo
        var list = cards.filter { !($0.title.trimmingCharacters(in: .whitespaces).isEmpty && $0.items.isEmpty && !["editor", "vidro"].contains($0.kind) && !$0.kind.hasPrefix("ui_")) }.map { c -> MotionCard in
            var c = c; if FxRenderer.kinds.contains(c.kind) || LiveUIRenderer.kinds.contains(c.kind) { c.push = 0 } else if c.push < 0.01 { c.push = 0.16 }; return c
        }.sorted { $0.start < $1.start }
        for i in list.indices.dropLast() where list[i].end > list[i + 1].start - 0.1 { list[i].end = max(list[i].start + 1, list[i + 1].start - 0.1) }
        if let d = studio.editTl?.duration { list = list.filter { $0.start < d - 0.5 }.map { var c = $0; c.end = min(c.end, d); return c } }
        let final = list, col = color
        studio.screenEdit("cartões animados editados") { $0.cards = true; $0.cardsManual = final; $0.cardColor = col }
        studio.live { t in
            t.cards = final
            t.cardColor = col
        }
        dismiss()
    }
}

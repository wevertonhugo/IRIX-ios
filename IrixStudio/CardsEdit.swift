import SwiftUI
import PhotosUI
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
                                            ("antes_depois", "Antes e depois"), ("riscado", "Frase riscada"), ("apps", "Ícones com notificação"), ("proibido", "Ícones proibidos"),
                                            ("cta", "Botão com cursor e seta"), ("preco", "Etiqueta de preço"), ("selo", "Selo redondo"), ("objeto", "Objeto sobre a cabeça"), ("circulo", "Círculo desenhado")]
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
                TextField("Nome do painel (ex.: Editto renderiza)", text: $cards[k].title)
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
            case "antes_depois":
                TextField("Texto no DEPOIS (opcional)", text: $cards[k].title)
                Text("As miniaturas usam o próprio vídeo: ANTES sem tratamento, DEPOIS editado.").font(.caption).foregroundStyle(.secondary)
            case "riscado":
                TextField("Frase que leva o risco", text: $cards[k].title, axis: .vertical)
            case "apps", "proibido":
                itemsField(k, "Nomes separados por vírgula")
                PhotosPicker(selection: Binding(get: { [] }, set: { items in Task { await addLogos(k, items) } }), maxSelectionCount: 5, matching: .images) {
                    Label("Usar imagens de logos (opcional)", systemImage: "photo.on.rectangle")
                }
                if cards[k].items.contains(where: { $0.hasPrefix("/") }) { Button("Voltar para ícones genéricos") { cards[k].items = cards[k].items.filter { !$0.hasPrefix("/") } }.font(.caption) }
            case "cta":
                TextField("Texto do botão (ex.: Saiba mais)", text: $cards[k].title)
                TextField("Rabisco apontando (ex.: aqui)", text: $cards[k].sub)
            case "preco":
                TextField("Preço (ex.: R$ 37)", text: $cards[k].title)
                TextField("Preço antigo riscado (opcional)", text: $cards[k].sub)
            case "selo":
                TextField("Número (ex.: 30)", text: $cards[k].title)
                TextField("Texto pequeno (ex.: dias)", text: $cards[k].sub)
            case "objeto":
                TextField("Etiqueta (opcional, ex.: R$ 0,00)", text: $cards[k].sub)
            case "circulo":
                circleSliders(k)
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
                if PackFxRenderer.isPack(cards[k].kind) {
                    Text("Efeito especial: \(PackFxRenderer.name(cards[k].kind))").font(.subheadline)
                } else if StyleFxRenderer.isStyle(cards[k].kind) {
                    Text("Estilo: \(StyleFxRenderer.name(cards[k].kind))").font(.subheadline)
                    if cards[k].kind == "st_capitulo" { TextField("Número", text: $cards[k].tag) }
                    if cards[k].kind == "st_abertura" { TextField("Subtítulo", text: $cards[k].sub) }
                    if cards[k].kind == "st_fim" { TextField("Palavras em destaque", text: $cards[k].highlight) }
                    if cards[k].kind == "st_serie" { TextField("Parte em destaque (ex.: 3º DIA)", text: $cards[k].highlight); TextField("Ícone (emoji, opcional)", text: $cards[k].icon) }
                    if cards[k].kind == "st_cta" { TextField("Segunda parte (ex.: Salva)", text: $cards[k].sub) }
                    if cards[k].kind == "st_il" {
                        Picker("Ilustração", selection: $cards[k].icon) { ForEach(DiaryPlanner.scenes, id: \.id) { Text($0.name).tag($0.id) } }
                    }
                    if !["st_dolly", "st_rosto", "st_corpo", "st_explosao", "st_dedo", "st_painel", "st_look", "st_il", "st_borrado", "st_maos"].contains(cards[k].kind) {
                        TextField("Texto", text: $cards[k].title, axis: .vertical)
                    }
                    if cards[k].kind == "st_titulo" {
                        TextField("Palavra em letra cursiva", text: $cards[k].sub)
                        TextField("Última linha", text: $cards[k].top)
                        TextField("Número do selo (opcional)", text: $cards[k].tag)
                    }
                    if cards[k].kind == "st_faixa" { TextField("Texto pequeno", text: $cards[k].sub) }
                    if cards[k].kind == "st_atras" { TextField("Palavra para riscar (opcional)", text: $cards[k].highlight) }
                    if cards[k].kind == "st_dedo" { TextField("Emoji (ex.: 🤖) ou deixe vazio para o ícone", text: $cards[k].title) }
                    if ["st_nuvem", "st_ondas"].contains(cards[k].kind) {
                        TextField("Palavras (separe por vírgula)", text: Binding(get: { cards[k].items.joined(separator: ", ") },
                                                                                set: { cards[k].items = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }))
                    }
                } else {
                TextField("Título", text: $cards[k].title, axis: .vertical)
                TextField("Palavra em destaque (colorida)", text: $cards[k].highlight)
                TextField("Texto de baixo (opcional)", text: $cards[k].sub)
                }
            }
            if !(cards[k].kind.hasPrefix("fx_") || cards[k].kind.hasPrefix("fx2_") || cards[k].kind == "st_dolly") {
                ColorPicker(cards[k].kind.hasPrefix("ov_") ? "Cor desta camada" : StyleFxRenderer.isStyle(cards[k].kind) || FxRenderer.kinds.contains(cards[k].kind) ? "Cor deste efeito" : "Cor deste cartão", selection: Binding(
                    get: { Color(uiColor: CaptionRenderer.color(hex: cards[k].color ?? StyleFxRenderer.info(cards[k].kind)?.color ?? color) ?? .orange) },
                    set: { cards[k].color = Self.hex($0) }), supportsOpacity: false)
            }
            if !StyleFxRenderer.isStyle(cards[k].kind) && !PackFxRenderer.isPack(cards[k].kind) && !["comando", "grafico", "checklist", "editor", "holofote", "documentario", "vidro", "orbita"].contains(cards[k].kind) && !LiveUIRenderer.kinds.contains(cards[k].kind) && !(OverlayRenderer.kinds.contains(cards[k].kind) && cards[k].kind != "objeto") {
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

    private func circleSliders(_ k: Int) -> some View {
        let v = (cards[k].items.first ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        let cur = v.count == 4 ? v : [0.5, 0.62, 0.6, 0.09]
        func bind(_ i: Int) -> Binding<Double> {
            Binding(get: { cur[i] }, set: { nv in var c = cur; c[i] = nv; cards[k].items = [c.map { String(format: "%.3f", $0) }.joined(separator: ",")] })
        }
        return VStack(alignment: .leading) {
            Text("Onde fica o círculo (veja na prévia depois de concluir)").font(.caption).foregroundStyle(.secondary)
            HStack { Text("Lado").frame(width: 70, alignment: .leading); Slider(value: bind(0), in: 0.1...0.9) }
            HStack { Text("Altura").frame(width: 70, alignment: .leading); Slider(value: bind(1), in: 0.05...0.95) }
            HStack { Text("Largura").frame(width: 70, alignment: .leading); Slider(value: bind(2), in: 0.1...0.95) }
            HStack { Text("Altura do traço").frame(width: 70, alignment: .leading); Slider(value: bind(3), in: 0.03...0.4) }
        }
    }

    private func addLogos(_ k: Int, _ items: [PhotosPickerItem]) async {
        var paths: [String] = []
        for it in items { if let m = try? await it.loadTransferable(type: PickedMedia.self) { paths.append(m.url.path) } }
        guard !paths.isEmpty, k < cards.count else { return }
        cards[k].items = paths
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
        var list = cards.filter { !($0.title.trimmingCharacters(in: .whitespaces).isEmpty && $0.items.isEmpty && !["editor", "vidro", "antes_depois", "circulo", "objeto", "cta"].contains($0.kind) && !$0.kind.hasPrefix("ui_") && !PackFxRenderer.isPack($0.kind) && !StyleFxRenderer.isStyle($0.kind)) }.map { c -> MotionCard in
            var c = c; if StyleFxRenderer.isStyle(c.kind) || PackFxRenderer.isPack(c.kind) || FxRenderer.kinds.contains(c.kind) || LiveUIRenderer.kinds.contains(c.kind) || (OverlayRenderer.kinds.contains(c.kind) && !["antes_depois", "apps", "proibido"].contains(c.kind)) { c.push = 0 } else if c.push < 0.01 { c.push = 0.16 }; return c
        }.sorted { $0.start < $1.start }
        let main = list.indices.filter { !PackFxRenderer.isPack(list[$0].kind) && !StyleFxRenderer.isStyle(list[$0].kind) }
        for (a, b) in zip(main, main.dropFirst()) where list[a].end > list[b].start - 0.1 { list[a].end = max(list[a].start + 1, list[b].start - 0.1) }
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

/// galeria de estilos de legenda: prévia de cada estilo com cada cor de destaque
struct CaptionGallerySheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var color = "amarelo"
    static let styles: [(String, String)] = [("karaoke", "Karaokê"), ("moderna", "Moderna"), ("impacto", "Impacto"), ("caixa", "Caixa"),
                                             ("classica", "Clássica"), ("minima", "Mínima"), ("diario", "Diário"), ("elegante", "Elegante")]
        + CaptionRenderer.templateOrder.map { ($0, CaptionRenderer.templates[$0]?.name ?? $0) }
    static let colors = ["amarelo", "verde", "rosa", "roxo", "ciano", "laranja", "branco"]

    var body: some View {
        NavigationStack {
            ScrollView {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Self.colors, id: \.self) { c in
                            Button { color = c } label: {
                                Circle().fill(Color(uiColor: CaptionRenderer.highlights[c] ?? .yellow)).frame(width: 30, height: 30)
                                    .overlay(Circle().stroke(Color.white, lineWidth: color == c ? 3 : 0))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(Self.styles, id: \.0) { id, name in
                        Button {
                            studio.params.captionStyle = id; studio.params.captionHighlight = color; studio.params.captions = true
                            dismiss()
                        } label: {
                            VStack(spacing: 6) {
                                Image(uiImage: Self.preview(id, color)).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(studio.params.captionStyle == id ? irixAccent : .clear, lineWidth: 3))
                                Text(name).font(.caption.weight(.semibold))
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding()
                Text("Os 12 modelos do banco de legendas (Viral Hormozi até Retrô VHS) usam as cores próprias do modelo; a cor escolhida acima vale para os estilos clássicos. Toque num estilo para usar. Depois dá para mudar fonte, tamanho e posição nas opções de legenda.").font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            }
            .navigationTitle("Estilos de legenda").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
    }

    /// desenha uma amostra do estilo (sem precisar de vídeo)
    static func preview(_ style: String, _ color: String) -> UIImage {
        let size = CGSize(width: 360, height: 300)
        if let tp = CaptionRenderer.templates[style] {
            let words = CaptionRenderer.tplCase("Isso muda o seu jogo hoje", tp, "auto").split(separator: " ").map(String.init)
            let parts = words.enumerated().map { i, w in (w, tp.wordHi && i == 2 && style != "hormozi" ? tp.accent : i == 4 ? tp.key : tp.text) }
            let font = CaptionRenderer.uiFont(tp.font, size: 640 * CGFloat(tp.rel) * 0.62)
            let cap = CaptionRenderer.templateImage(style, parts: parts, hi: tp.wordHi ? 2 : nil, font: font, maxWidth: size.width - 30)
            return UIGraphicsImageRenderer(size: size).image { ctx in
                let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(red: 0.25, green: 0.22, blue: 0.2, alpha: 1).cgColor, UIColor(red: 0.1, green: 0.12, blue: 0.14, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
                ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
                if let cap {
                    let k = min(1, (size.width - 10) / cap.size.width)
                    let w = cap.size.width * k, h = cap.size.height * k
                    cap.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
                }
            }
        }
        guard let d = CaptionRenderer.defs[style] else { return UIImage() }
        let acc = CaptionRenderer.highlights[color] ?? d.accent
        let upper = ["karaoke", "moderna", "impacto"].contains(style)
        let words = (upper ? "VOCÊ PRECISA DISSO" : style == "minima" ? "você precisa disso" : "Você precisa disso").split(separator: " ").map(String.init)
        let fsz = min(64, 640 * CGFloat(d.rel) * 0.62)
        let font = CaptionRenderer.uiFont(d.font, size: fsz)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let g = ctx.cgContext
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(red: 0.25, green: 0.22, blue: 0.2, alpha: 1).cgColor, UIColor(red: 0.1, green: 0.12, blue: 0.14, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
            g.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            let para = NSMutableParagraphStyle(); para.alignment = .center
            let text = NSMutableAttributedString()
            for (i, w) in words.enumerated() {
                let col: UIColor = (style == "karaoke" ? i <= 1 : i == 1) ? acc : d.prim
                text.append(NSAttributedString(string: (i == 0 ? "" : " ") + w, attributes: [.font: font, .foregroundColor: col, .paragraphStyle: para]))
            }
            let r = text.boundingRect(with: CGSize(width: size.width - 40, height: 400), options: [.usesLineFragmentOrigin], context: nil)
            let box = CGRect(x: 20, y: (size.height - r.height) / 2, width: size.width - 40, height: r.height)
            if d.box {
                g.setFillColor(UIColor.black.withAlphaComponent(0.6).cgColor)
                g.fill(CGRect(x: (size.width - r.width) / 2 - 12, y: box.minY - 6, width: r.width + 24, height: r.height + 12))
            } else if d.border > 0 {
                let stroke = NSMutableAttributedString(attributedString: text)
                stroke.addAttributes([.strokeColor: d.outline, .strokeWidth: d.border * 1.4, .foregroundColor: d.outline], range: NSRange(location: 0, length: stroke.length))
                stroke.draw(with: box, options: [.usesLineFragmentOrigin], context: nil)
            }
            if d.shadow > 0 { g.setShadow(offset: CGSize(width: 0, height: 2), blur: CGFloat(d.shadow * 3), color: UIColor.black.withAlphaComponent(0.6).cgColor) }
            text.draw(with: box, options: [.usesLineFragmentOrigin], context: nil)
        }
    }
}

import SwiftUI
import PhotosUI
import AVFoundation
import CoreImage

// MARK: tira de quadros do vídeo (toque para ir ao ponto)
struct FilmStrip: View {
    let url: URL
    let player: AVPlayer
    let duration: Double
    @State private var frames: [UIImage] = []
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                HStack(spacing: 2) {
                    ForEach(frames.indices, id: \.self) { k in Image(uiImage: frames[k]).resizable().scaledToFill().frame(width: (g.size.width - 14) / 8, height: 50).clipped() }
                    if frames.isEmpty { Rectangle().fill(IX.card2) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(IX.yellow, lineWidth: 2))
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    let p = duration > 0 ? max(0, min(1, player.currentTime().seconds / duration)) : 0
                    Capsule().fill(IX.violet).frame(width: 3, height: 62).offset(x: g.size.width * p - 1.5)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let p = max(0, min(1, v.location.x / g.size.width))
                player.seek(to: CMTime(seconds: p * duration, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            })
        }
        .frame(height: 62)
        .task(id: url) { frames = await Self.thumbs(url, count: 8) }
    }
    static func thumbs(_ url: URL, count: Int) async -> [UIImage] {
        let a = AVURLAsset(url: url)
        guard let d = try? await a.load(.duration).seconds, d > 0 else { return [] }
        let gen = AVAssetImageGenerator(asset: a); gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: 160, height: 160)
        var out: [UIImage] = []
        for k in 0..<count {
            if let r = try? await gen.image(at: CMTime(seconds: d * (Double(k) + 0.5) / Double(count), preferredTimescale: 600)) { out.append(UIImage(cgImage: r.image)) }
        }
        return out
    }
    static func frame(_ url: URL, at t: Double, max: CGFloat = 540) async -> CGImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url)); gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: max, height: max * 2)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        return try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
}

// MARK: todas as ferramentas
struct AllToolsSheet: View {
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    let tools: [(String, String, String)] = [("teleprompter", "text.viewfinder", "Teleprompter"), ("roteiro", "doc.text.fill", "Roteiro com IA"), ("stories", "circle.dashed.inset.filled", "Stories do momento"),
                                             ("narrado", "waveform", "Vídeo narrado (seu áudio + imagens)"), ("ideias", "lightbulb.fill", "Banco de ideias"), ("agenda", "calendar", "Agenda de posts"),
                                             ("videos", "play.rectangle.on.rectangle", "Meus vídeos, juntar e fila")]
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(tools, id: \.0) { k, icon, title in
                        Button { onPick(k) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: icon).font(.title3).foregroundStyle(IX.gradDiag).frame(width: 44, height: 44).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                                Text(title).font(.body.weight(.semibold)).foregroundStyle(.white)
                                Spacer(); Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.4))
                            }.padding(12).background(IX.card, in: RoundedRectangle(cornerRadius: 16))
                        }.buttonStyle(.plain)
                    }
                }.padding()
            }
            .background(IX.bg)
            .navigationTitle("Ferramentas").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
    }
}

// MARK: efeitos especiais (galeria com prévia no seu vídeo, mockup Editto)
struct EffectsGallerySheet: View {
    @ObservedObject var studio: Studio
    var onCards: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var previews: [String: UIImage] = [:]
    @State private var msg = ""
    @State private var working = false
    @State private var selected = "holofote"
    @State private var section = "destaques"
    @State private var duration = 4.0
    @State private var packPreviews: [String: UIImage] = [:]
    @State private var stylePreviews: [String: UIImage] = [:]
    @State private var colors: [String: String] = [:]
    @State private var smallBase: CIImage?
    @State private var player: AVAudioPlayer?
    static let items: [(String, String)] = [("holofote", "Holofote"), ("documentario", "Documentário"), ("vidro", "Vidro"), ("orbita", "Órbita 3D"), ("cartoes", "Cartões\nAnimados"), ("checklist", "Linha do\nTempo")]
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("", selection: $section) {
                    Text("Destaques").tag("destaques"); Text("Estilos").tag("estilos"); Text("Filtros").tag("filtros"); Text("Camadas").tag("camadas"); Text("Sons").tag("sons")
                }.pickerStyle(.segmented).padding(.horizontal)
                .onChange(of: section) { _, v in selected = pick(for: v) }
                if let def = defaultColor(selected) {
                    ColorPicker("Cor do efeito", selection: Binding(get: { Color(hexString: colors[selected] ?? def) ?? .orange },
                                                                     set: { colors[selected] = $0.hexString; refreshStyle(selected) }), supportsOpacity: false)
                        .padding(.horizontal)
                }
                if section == "camadas" {
                    HStack {
                        ColorPicker("Cor da camada", selection: Binding(get: { Color(hexString: colors[selected] ?? "#FFFFFF") ?? .white },
                                                                          set: { colors[selected] = $0.hexString; refreshPack(selected) }), supportsOpacity: false)
                        if colors[selected] != nil { Button("Original") { colors[selected] = nil; refreshPack(selected) }.font(.caption) }
                    }.padding(.horizontal)
                }
                if section == "filtros" || section == "camadas" {
                    Picker("Duração", selection: $duration) { Text("2 s").tag(2.0); Text("4 s").tag(4.0); Text("8 s").tag(8.0); Text("Vídeo todo").tag(0.0) }
                        .pickerStyle(.segmented).padding(.horizontal)
                }
                ScrollView {
                    sectionContent
                    hintText
                }
                Button { apply(selected) } label: { IXGold(title: working ? "Aplicando…" : "Aplicar") }.buttonStyle(.plain).disabled(working).padding(.horizontal).padding(.bottom, 8)
            }
            .background(IX.bg)
            .navigationTitle("Efeitos Especiais").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(.white) } } }
            .task { await loadPreviews(); await loadPackPreviews() }
        }
    }
    @ViewBuilder private var sectionContent: some View {
        if section == "sons" { soundsList }
        else if section == "estilos" { stylesGrid }
        else if section != "destaques" { packGrid }
        else {
            highlightsGrid
            HStack(spacing: 14) {
                Image(systemName: "diamond.fill").font(.title).foregroundStyle(LinearGradient(colors: [IX.blue, IX.violet], startPoint: .top, endPoint: .bottom))
                Text("Deixe seus vídeos ainda mais profissionais!").font(.subheadline).foregroundStyle(.white.opacity(0.85))
                Spacer()
            }
            .padding(18).background(IX.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(IX.stroke)).padding(.horizontal).padding(.top, 14)
        }
    }
    private var hint: String {
        if working { return "A IA está lendo o que você fala nesse ponto…" }
        if !msg.isEmpty { return msg }
        if section == "sons" { return "Pause no ponto desejado, escolha o som (toque para ouvir) e toque em Aplicar." }
        if section == "estilos" { return StyleFxRenderer.info(selected)?.tracking == true ? "Pause no ponto desejado, escolha o estilo e a cor e toque em Aplicar. Este segue o seu rosto, corpo ou mão, então a exportação fica um pouco mais lenta." : "Pause no ponto desejado, escolha o estilo e a cor e toque em Aplicar. O texto sai do que você fala ali, e dá para editar em Figurinha (cartões)." }
        if section == "destaques" { return "Pause o vídeo no ponto desejado, escolha o efeito e toque em Aplicar. Ele entra por 4 segundos ali, com o texto tirado da sua fala." }
        return "Pause no ponto desejado, escolha o efeito e a duração e toque em Aplicar. Ele aparece na prévia na hora."
    }
    private var hintText: some View {
        Text(hint).font(.caption).foregroundStyle(msg.isEmpty ? Color.secondary : Color.green).padding(.horizontal).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var highlightsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
            ForEach(Self.items, id: \.0) { k, name in
                Button { selected = k } label: { highlightTile(k, name) }.buttonStyle(.plain)
            }
        }.padding(.horizontal).padding(.top, 8)
    }
    private func highlightTile(_ k: String, _ name: String) -> some View {
        VStack(spacing: 8) {
            tileImage(k)
                .frame(height: 104).frame(maxWidth: .infinity).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected == k ? IX.gold : .clear, lineWidth: 2.5))
                .overlay(alignment: .topTrailing) { if selected == k { Image(systemName: "checkmark.circle.fill").foregroundStyle(IX.gold).padding(5) } }
            Text(name).font(.caption.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
        }
    }
    private func pick(for v: String) -> String {
        v == "estilos" ? StyleFxRenderer.items[0].id : v == "filtros" ? PackFxRenderer.filters[0].id : v == "camadas" ? PackFxRenderer.overlays[0].id : v == "sons" ? PackFxRenderer.sounds[0].id : "holofote"
    }
    @ViewBuilder private func tileImage(_ k: String) -> some View {
        switch k {
        case "cartoes":
            LinearGradient(colors: [Color(red: 0.12, green: 0.15, blue: 0.5), Color(red: 0.25, green: 0.1, blue: 0.55)], startPoint: .top, endPoint: .bottom)
                .overlay(HStack(alignment: .bottom, spacing: 6) {
                    ForEach([0.35, 0.6, 0.85], id: \.self) { h in RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [IX.pink, IX.violet], startPoint: .top, endPoint: .bottom)).frame(width: 14, height: 60 * h) }
                })
        case "checklist":
            ZStack {
                if let ui = previews["orbita"] ?? previews["holofote"] { Image(uiImage: ui).resizable().scaledToFill().opacity(0.6) } else { IX.card2 }
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill([IX.gold, IX.violet, Color(red: 0.25, green: 0.6, blue: 1.0)][i]).frame(width: 12, height: 12)
                        if i < 2 { Rectangle().fill(.white.opacity(0.7)).frame(width: 22, height: 2) }
                    }
                }.offset(y: 26)
            }
        default:
            if let ui = previews[k] { Image(uiImage: ui).resizable().scaledToFill() }
            else { LinearGradient(colors: [IX.card2, IX.card], startPoint: .top, endPoint: .bottom).overlay(studio.current == nil ? AnyView(Image(systemName: "sparkles").foregroundStyle(.secondary)) : AnyView(ProgressView())) }
        }
    }
    private var packGrid: some View {
        let items: [(String, String)] = section == "filtros" ? PackFxRenderer.filters.map { ($0.id, $0.name) } : PackFxRenderer.overlays.map { ($0.id, $0.name) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
            ForEach(items, id: \.0) { k, name in
                Button { selected = k } label: {
                    VStack(spacing: 6) {
                        Group {
                            if let ui = packPreviews[k] { Image(uiImage: ui).resizable().scaledToFill() }
                            else { LinearGradient(colors: [IX.card2, IX.card], startPoint: .top, endPoint: .bottom).overlay(ProgressView()) }
                        }
                        .frame(height: 104).frame(maxWidth: .infinity).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected == k ? IX.gold : .clear, lineWidth: 2.5))
                        .overlay(alignment: .topTrailing) { if selected == k { Image(systemName: "checkmark.circle.fill").foregroundStyle(IX.gold).padding(5) } }
                        Text(name).font(.caption.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
                    }
                }.buttonStyle(.plain)
            }
        }.padding(.horizontal).padding(.top, 8)
    }

    private func defaultColor(_ k: String) -> String? {
        if StyleFxRenderer.isStyle(k) { return StyleFxRenderer.info(k)?.color }
        if FxRenderer.kinds.contains(k) { return studio.params.cardColor }
        return nil
    }
    private var stylesGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
            ForEach(StyleFxRenderer.items, id: \.id) { it in
                Button { selected = it.id } label: {
                    VStack(spacing: 6) {
                        Group {
                            if let ui = stylePreviews[it.id] { Image(uiImage: ui).resizable().scaledToFill() }
                            else { LinearGradient(colors: [IX.card2, IX.card], startPoint: .top, endPoint: .bottom).overlay(Image(systemName: it.icon).font(.title2).foregroundStyle(.white.opacity(0.7))) }
                        }
                        .frame(height: 104).frame(maxWidth: .infinity).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected == it.id ? IX.gold : .clear, lineWidth: 2.5))
                        .overlay(alignment: .topTrailing) { if selected == it.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(IX.gold).padding(5) } }
                        .overlay(alignment: .bottomLeading) { if it.tracking { Image(systemName: "figure.wave").font(.caption2).padding(4).background(.black.opacity(0.5), in: Circle()).foregroundStyle(.white).padding(4) } }
                        Text(it.name).font(.caption.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
                    }
                }.buttonStyle(.plain)
            }
        }.padding(.horizontal).padding(.top, 8)
    }
    private func refreshPack(_ k: String) {
        guard let base = smallBase else { return }
        let out = PackFxRenderer.render(k, base, t: 0.4, amount: 0.75, tint: colors[k].flatMap { CaptionRenderer.color(hex: $0) })
        if let cg = CIContext().createCGImage(out, from: base.extent) { packPreviews[k] = UIImage(cgImage: cg) }
    }
    private func refreshStyle(_ k: String) {
        guard StyleFxRenderer.isStyle(k), let base = smallBase else { return }
        let out = StyleFxRenderer.preview(k, base, color: colors[k])
        if let cg = CIContext().createCGImage(out, from: base.extent) { stylePreviews[k] = UIImage(cgImage: cg) }
    }

    private var soundsList: some View {
        VStack(spacing: 8) {
            ForEach(PackFxRenderer.sounds, id: \.id) { snd in
                Button {
                    selected = snd.id
                    if let u = Bundle.main.url(forResource: snd.id, withExtension: "wav") { player = try? AVAudioPlayer(contentsOf: u); player?.play() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected == snd.id ? "speaker.wave.2.fill" : "speaker.wave.1").foregroundStyle(selected == snd.id ? IX.gold : .white.opacity(0.7)).frame(width: 26)
                        Text(snd.name).foregroundStyle(.white)
                        Spacer()
                        if selected == snd.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(IX.gold) }
                    }
                    .padding(14).background(IX.card, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected == snd.id ? IX.gold : IX.stroke))
                }.buttonStyle(.plain)
            }
        }.padding(.horizontal).padding(.top, 8)
    }

    /// prévia de cada filtro e camada no quadro pausado (ou numa imagem de exemplo)
    private func loadPackPreviews() async {
        var base: CIImage
        if let v = studio.current, let cg = await FilmStrip.frame(v.url, at: max(0.5, studio.player?.currentTime().seconds ?? 1)) {
            let ci = CIImage(cgImage: cg)
            let k = 270 / ci.extent.width
            base = ci.transformed(by: CGAffineTransform(scaleX: k, y: k))
        } else {
            base = CIImage(color: CIColor(red: 0.2, green: 0.22, blue: 0.35)).cropped(to: CGRect(x: 0, y: 0, width: 270, height: 480))
                .applyingFilter("CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 480), "inputPoint1": CIVector(x: 270, y: 0),
                                                              "inputColor0": CIColor(red: 0.45, green: 0.3, blue: 0.9), "inputColor1": CIColor(red: 0.95, green: 0.5, blue: 0.25)])
                .cropped(to: CGRect(x: 0, y: 0, width: 270, height: 480))
        }
        base = base.transformed(by: CGAffineTransform(translationX: -base.extent.minX, y: -base.extent.minY))
        smallBase = base
        let ctx = CIContext()
        for it in StyleFxRenderer.items {
            let out = StyleFxRenderer.preview(it.id, base, color: colors[it.id])
            if let cg = ctx.createCGImage(out, from: base.extent) { stylePreviews[it.id] = UIImage(cgImage: cg) }
            await Task.yield()
        }
        let ids = PackFxRenderer.filters.map(\.id) + PackFxRenderer.overlays.map(\.id)
        for id in ids {
            let out = PackFxRenderer.render(id, base, t: 0.4, amount: 0.75)
            if let cg = ctx.createCGImage(out, from: base.extent) { packPreviews[id] = UIImage(cgImage: cg) }
            await Task.yield()
        }
    }

    private func loadPreviews() async {
        guard let v = studio.current else { return }
        let t = max(0.5, studio.player?.currentTime().seconds ?? 1)
        guard let cg = await FilmStrip.frame(v.url, at: t) else { return }
        let ci = CIImage(cgImage: cg)
        let title = studio.coverTitle().split(separator: " ").prefix(2).joined(separator: " ")
        let ctx = CIContext()
        for (k, _) in Self.items where FxRenderer.kinds.contains(k) {
            let out = FxRenderer.preview(k, ci, title: title.isEmpty ? "Editto" : title)
            await Task.yield()
            if let im = ctx.createCGImage(out, from: CGRect(x: 0, y: 0, width: ci.extent.width, height: ci.extent.height)) { previews[k] = UIImage(cgImage: im) }
        }
    }
    private func apply(_ k: String) {
        guard studio.current != nil else { msg = "Abra um vídeo no editor para colocar efeitos."; return }
        if section == "sons" {
            studio.addSfx(k, atOut: max(0, studio.player?.currentTime().seconds ?? 0))
            msg = "Som colocado no ponto pausado. Ele entra no vídeo final quando você tocar em Salvar vídeo."
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { dismiss() }
            return
        }
        if PackFxRenderer.isPack(k) {
            var pc = MotionCard(kind: k, start: 0, end: max(2, duration), push: 0)
            if k.hasPrefix("ov_") { pc.color = colors[k] }
            studio.addCardHere(pc, whole: duration == 0)
            msg = "\(PackFxRenderer.name(k)) colocado. Veja na prévia; para gravar no vídeo final, toque em Salvar vídeo."
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { dismiss() }
            return
        }
        switch k {
        case "cartoes":
            dismiss(); onCards(); return
        case "zoom":
            studio.screenEdit("zoom dinâmico") { $0.intensity = 1 }; studio.live { _ in }
            msg = "Zoom dinâmico marcado: entra quando você tocar em Salvar vídeo."
        case "blur":
            studio.screenEdit("blur de fundo") { $0.bgMode = "blur" }; studio.live { _ in }
            msg = "Blur de fundo marcado: entra quando você tocar em Salvar vídeo."
        default:
            working = true
            Task {
                var c = await studio.fxFromSpeech(k)
                if let hex = colors[k] { c.color = hex }
                studio.addCardHere(c)
                working = false
                msg = "Efeito colocado com o que você fala nesse ponto. Veja na prévia; para gravar no vídeo final, toque em Salvar vídeo."
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { dismiss() }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { dismiss() }
    }
}

// MARK: B-roll com IA (busca visual)
struct BrollSearchSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var cat = "Todos"
    @State private var results: [(BrollCandidate, BrollSource)] = []
    @State private var picked: Int?
    @State private var loading = false
    @State private var inserting = false
    static let cats: [(String, String)] = [("Todos", ""), ("Natureza", "nature landscape"), ("Tecnologia", "technology"), ("Cidade", "city skyline"), ("Pessoas", "people lifestyle"), ("Saúde", "health care"), ("Negócios", "business office")]
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                    TextField("Buscar vídeos...", text: $query).submitLabel(.search).onSubmit { Task { await search() } }
                }
                .padding(12).background(IX.card2, in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.cats, id: \.0) { name, _ in
                            Button { cat = name; Task { await search() } } label: {
                                Text(name).font(.caption.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(cat == name ? AnyShapeStyle(IX.grad) : AnyShapeStyle(IX.card2), in: Capsule()).foregroundStyle(.white)
                            }
                        }
                    }.padding(.horizontal)
                }
                ScrollView {
                    if loading { ProgressView().padding(.top, 40) }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(results.indices, id: \.self) { k in
                            let c = results[k].0
                            Button { picked = k } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    AsyncImage(url: URL(string: c.thumb)) { $0.resizable().scaledToFill() } placeholder: { IX.card2 }
                                        .frame(height: 120).frame(maxWidth: .infinity).clipped()
                                    Image(systemName: picked == k ? "checkmark.circle.fill" : (c.kind == "image" ? "photo" : "arrow.down.circle"))
                                        .font(.title3).foregroundStyle(.white).padding(6).background(.black.opacity(0.35), in: Circle()).padding(6)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(picked == k ? IX.violet : .clear, lineWidth: 3))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal)
                    if !loading && results.isEmpty { Text("Busque um assunto ou escolha uma categoria.").font(.caption).foregroundStyle(.secondary).padding(.top, 30) }
                }
                Button { Task { await insert() } } label: { IXButton(title: inserting ? "Inserindo…" : "Inserir no seu vídeo") }
                    .disabled(picked == nil || inserting).opacity(picked == nil ? 0.5 : 1).padding(.horizontal).padding(.bottom, 6)
            }
            .background(IX.bg)
            .navigationTitle("B-roll com IA").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "chevron.left") } } }
            .task { if query.isEmpty { query = studio.coverTitle().split(separator: " ").prefix(2).joined(separator: " ") }; await search() }
        }
    }
    private func search() async {
        let extra = Self.cats.first { $0.0 == cat }?.1 ?? ""
        let q = [query, extra].filter { !$0.isEmpty }.joined(separator: " ")
        guard !q.isEmpty else { return }
        loading = true; picked = nil
        var out: [(BrollCandidate, BrollSource)] = []
        for src in Broll.sources(studio.settings) {
            if let r = try? await src.safeSearch(q, lang: "pt") { out += r.prefix(8).map { ($0, src) } }
            if out.count >= 24 { break }
        }
        results = out.filter { !$0.0.thumb.isEmpty }
        loading = false
    }
    private func insert() async {
        guard let k = picked else { return }
        inserting = true
        let ok = await studio.insertBrollCandidate(results[k].0, from: results[k].1)
        inserting = false
        if ok { dismiss() }
    }
}

// MARK: vídeo pronto
struct VideoReadySheet: View {
    @ObservedObject var studio: Studio
    var onShare: (URL) -> Void
    var onEdit: () -> Void
    @State private var thumb: UIImage?
    @State private var posting = false
    var body: some View {
        VStack(spacing: 18) {
            Spacer().frame(height: 20)
            Image(systemName: "checkmark").font(.system(size: 30, weight: .bold)).foregroundStyle(.white).frame(width: 64, height: 64).background(Color.green, in: Circle())
            Text("Vídeo Pronto!").font(.title2.weight(.bold)).foregroundStyle(.white)
            Text(studio.savedToPhotos ? "Seu vídeo foi salvo com sucesso\nna sua galeria." : "Salvando na sua galeria…").font(.subheadline).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            ZStack {
                if let t = thumb { Image(uiImage: t).resizable().scaledToFill() } else { IX.card2 }
                Image(systemName: "play.fill").font(.title).foregroundStyle(.white).frame(width: 60, height: 60).background(.black.opacity(0.35), in: Circle())
            }
            .frame(width: 220, height: 220).clipShape(RoundedRectangle(cornerRadius: 18))
            Spacer()
            Button { Task { posting = true; if let u = await studio.deliverableURL() { onShare(u) }; posting = false } } label: {
                HStack { Image(systemName: "camera.circle.fill"); Text(posting ? "Preparando…" : "Compartilhar no Instagram") }.font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 16).background(IX.grad, in: Capsule())
            }
            Button { Task { _ = await studio.saveToPhotos() } } label: {
                HStack { Image(systemName: "square.and.arrow.down"); Text(studio.savedToPhotos ? "Salvo no Fotos" : "Salvar no Fotos") }.font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 15).background(IX.card2, in: Capsule())
            }.disabled(studio.savedToPhotos)
            Button(action: onEdit) {
                HStack { Image(systemName: "square.and.pencil"); Text("Editar novamente") }.font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 15).background(IX.card2, in: Capsule())
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(IX.bg.ignoresSafeArea())
        .task { if let v = studio.current, let cg = await FilmStrip.frame(v.url, at: min(2, v.duration / 2), max: 440) { thumb = UIImage(cgImage: cg) } }
    }
}

// MARK: perfil
struct ProfileView: View {
    @ObservedObject var studio: Studio
    var openSettings: () -> Void
    var openReport: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("perfil_nome") private var name = ""
    @AppStorage("perfil_usuario") private var handle = ""
    @AppStorage("perfil_email") private var email = ""
    @AppStorage("perfil_telefone") private var phone = ""
    @AppStorage("perfil_local") private var place = ""
    @State private var photo: UIImage? = ProfileView.loadPhoto()
    @State private var pick: PhotosPickerItem?
    @State private var editing = false
    @State private var info: (String, String)? = nil
    @State private var confirmOut = false
    static var photoURL: URL { IrixSettings.dataDir.appendingPathComponent("perfil.jpg") }
    static func loadPhoto() -> UIImage? { UIImage(contentsOfFile: photoURL.path) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // foto com anel em degradê
                    ZStack(alignment: .bottomTrailing) {
                        Group {
                            if let p = photo { Image(uiImage: p).resizable().scaledToFill() }
                            else { Image(systemName: "person.fill").font(.system(size: 54)).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity).background(IX.card2) }
                        }
                        .frame(width: 132, height: 132).clipShape(Circle())
                        .padding(6)
                        .overlay(Circle().stroke(AngularGradient(colors: [IX.violet, .cyan, IX.purple, IX.violet], center: .center), lineWidth: 4))
                        .shadow(color: IX.violet.opacity(0.7), radius: 18)
                        PhotosPicker(selection: $pick, matching: .images) {
                            Image(systemName: "camera.fill").font(.subheadline).foregroundStyle(.white).frame(width: 38, height: 38).background(Color(red: 0.2, green: 0.45, blue: 0.85), in: Circle()).overlay(Circle().stroke(IX.bg, lineWidth: 3))
                        }
                    }
                    .padding(.top, 8)
                    VStack(spacing: 4) {
                        Text(name.isEmpty ? "Seu nome" : name).font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                        Text(handle.isEmpty ? "@seuusuario" : (handle.hasPrefix("@") ? handle : "@" + handle)).font(.subheadline).foregroundStyle(.white.opacity(0.6))
                    }
                    HStack(spacing: 6) { Image(systemName: "diamond.fill").foregroundStyle(.cyan); Text("Pro Member").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85)) }
                        .padding(.horizontal, 16).padding(.vertical, 8).background(Color.white.opacity(0.1), in: Capsule())

                    card("INFORMAÇÕES PESSOAIS") {
                        row("envelope", "E-mail", email.isEmpty ? "Toque para adicionar" : email) { editing = true }
                        row("phone", "Telefone", phone.isEmpty ? "Toque para adicionar" : phone) { editing = true }
                        row("mappin.and.ellipse", "Localização", place.isEmpty ? "Toque para adicionar" : place) { editing = true }
                    }
                    card("CONFIGURAÇÕES DA CONTA") {
                        row("pencil", "Editar Perfil", nil) { editing = true }
                        row("bell", "Notificações", nil) { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) } }
                        row("wallet.pass", "Assinatura & Planos", nil) { info = ("Assinatura & Planos", "Você está usando o Editto completo, com todos os recursos liberados. As IAs usadas (Gemini, Groq e a do iPhone) são grátis.") }
                        row("lock", "Privacidade e Segurança", nil) { info = ("Privacidade e Segurança", "Seus vídeos, roteiros, ideias e chaves de IA ficam só neste iPhone. Para guardar uma cópia, use Ajustes → Backup. A IA recebe só o texto da fala quando você pede algo a ela.") }
                        row("gearshape", "Ajustes do app", nil) { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { openSettings() } }
                        row("questionmark.circle", "Ajuda & Suporte", nil) { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { openReport() } }
                        Divider().overlay(IX.stroke).padding(.top, 4)
                        Button { confirmOut = true } label: { Text("Sair da Conta").font(.body.weight(.medium)).foregroundStyle(Color(red: 1, green: 0.4, blue: 0.4)).frame(maxWidth: .infinity).padding(.vertical, 10) }
                    }
                    Text(IX.version).font(.caption2).foregroundStyle(.white.opacity(0.35))
                }
                .padding()
            }
            .background(ProfileView.stars.ignoresSafeArea())
            .navigationTitle("Perfil").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "chevron.left") } } }
            .onChange(of: pick) { _, it in
                Task {
                    if let it, let d = try? await it.loadTransferable(type: Data.self), let ui = UIImage(data: d) {
                        let sq = Self.square(ui, 600)
                        try? sq.jpegData(compressionQuality: 0.85)?.write(to: Self.photoURL)
                        photo = sq
                    }
                    pick = nil
                }
            }
            .sheet(isPresented: $editing) { ProfileEditSheet() }
            .alert(info?.0 ?? "", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) { Button("OK") {} } message: { Text(info?.1 ?? "") }
            .confirmationDialog("Sair da conta apaga o seu nome, contato e foto deste perfil. Os vídeos e as ideias continuam no app.", isPresented: $confirmOut, titleVisibility: .visible) {
                Button("Sair e limpar o perfil", role: .destructive) {
                    name = ""; handle = ""; email = ""; phone = ""; place = ""
                    try? FileManager.default.removeItem(at: Self.photoURL); photo = nil
                }
            }
        }
    }

    static var stars: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.03, green: 0.04, blue: 0.1), IX.bg], startPoint: .top, endPoint: .bottom)
            Canvas { ctx, size in
                var rng = SystemRandomNumberGenerator()
                for _ in 0..<70 {
                    let x = CGFloat.random(in: 0...size.width, using: &rng), y = CGFloat.random(in: 0...size.height * 0.5, using: &rng)
                    let r = CGFloat.random(in: 0.6...1.6, using: &rng)
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(Double.random(in: 0.2...0.7, using: &rng))))
                }
            }
            RadialGradient(colors: [IX.orange.opacity(0.12), .clear], center: .bottomTrailing, startRadius: 10, endRadius: 400)
        }
    }

    static func square(_ ui: UIImage, _ side: CGFloat) -> UIImage {
        let s = min(ui.size.width, ui.size.height)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            let sc = side / s
            ui.draw(in: CGRect(x: -(ui.size.width - s) / 2 * sc, y: -(ui.size.height - s) / 2 * sc, width: ui.size.width * sc, height: ui.size.height * sc))
        }
    }

    @ViewBuilder private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.55)).padding(.bottom, 4)
            content()
        }
        .padding(16)
        .background(LinearGradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.12)))
    }

    private func row(_ icon: String, _ title: String, _ sub: String?, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3).foregroundStyle(LinearGradient(colors: [.cyan, IX.violet], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body).foregroundStyle(.white)
                    if let sub { Text(sub).font(.caption).foregroundStyle(.white.opacity(0.55)) }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct ProfileEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("perfil_nome") private var name = ""
    @AppStorage("perfil_usuario") private var handle = ""
    @AppStorage("perfil_email") private var email = ""
    @AppStorage("perfil_telefone") private var phone = ""
    @AppStorage("perfil_local") private var place = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Perfil") {
                    TextField("Nome", text: $name).textContentType(.name)
                    TextField("Usuário do Instagram (ex.: @seuperfil)", text: $handle).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Informações pessoais") {
                    TextField("E-mail", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).textContentType(.emailAddress)
                    TextField("Telefone", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    TextField("Localização (cidade, estado)", text: $place)
                }
                Section { Text("Esses dados ficam só neste iPhone.").font(.caption).foregroundStyle(.secondary) }
            }
            .navigationTitle("Editar Perfil").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() }.bold() } }
        }
    }
}

// MARK: escolher o vídeo para o carrossel ou o B-roll
struct ProjectPickSheet: View {
    @ObservedObject var studio: Studio
    let title: String
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(studio.projects) { p in
                        Button { onPick(p.id) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Group {
                                    if let ui = UIImage(contentsOfFile: p.thumb.path) { Image(uiImage: ui).resizable().scaledToFill() } else { IX.card2 }
                                }
                                .frame(height: 160).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 12))
                                Text(p.title).font(.caption2.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding()
            }
            .background(IX.bg)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
    }
}

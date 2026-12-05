import SwiftUI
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

// MARK: efeitos especiais (galeria com prévia no seu vídeo)
struct EffectsGallerySheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var previews: [String: UIImage] = [:]
    @State private var msg = ""
    static let items: [(String, String)] = [("holofote", "Holofote"), ("documentario", "Documentário"), ("vidro", "Vidro"), ("orbita", "Órbita 3D"), ("zoom", "Zoom Dinâmico"), ("blur", "Blur de Fundo")]
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(Self.items, id: \.0) { k, name in
                        Button { apply(k) } label: {
                            ZStack(alignment: .bottom) {
                                Group {
                                    if let ui = previews[k] { Image(uiImage: ui).resizable().scaledToFill() }
                                    else { LinearGradient(colors: [IX.card2, IX.card], startPoint: .top, endPoint: .bottom).overlay(ProgressView()) }
                                }
                                .frame(height: 210).frame(maxWidth: .infinity).clipped()
                                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                                Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.bottom, 10)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(IX.stroke))
                        }.buttonStyle(.plain)
                    }
                }.padding()
                Text(msg.isEmpty ? "Pause o vídeo no ponto desejado e toque num efeito. Holofote, documentário, vidro e órbita entram por 4 segundos ali; zoom e blur valem para o vídeo todo." : msg)
                    .font(.caption).foregroundStyle(msg.isEmpty ? Color.secondary : Color.green).padding(.horizontal)
            }
            .background(IX.bg)
            .navigationTitle("Efeitos Especiais").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark") } } }
            .task { await loadPreviews() }
        }
    }
    private func loadPreviews() async {
        guard let v = studio.current else { return }
        let t = max(0.5, studio.player?.currentTime().seconds ?? 1)
        guard let cg = await FilmStrip.frame(v.url, at: t) else { return }
        let ci = CIImage(cgImage: cg)
        let title = studio.coverTitle().split(separator: " ").prefix(2).joined(separator: " ")
        let ctx = CIContext()
        for (k, _) in Self.items {
            let out = FxRenderer.preview(k, ci, title: title.isEmpty ? "IRIX" : title)
            await Task.yield()
            if let im = ctx.createCGImage(out, from: CGRect(x: 0, y: 0, width: ci.extent.width, height: ci.extent.height)) { previews[k] = UIImage(cgImage: im) }
        }
    }
    private func apply(_ k: String) {
        switch k {
        case "zoom":
            studio.queue("zoom dinâmico") { $0.intensity = 1 }
            Task { await studio.applyPending() }
            msg = "Zoom dinâmico ligado: o IRIX refaz o vídeo com mais zooms nos cortes."
        case "blur":
            studio.queue("blur de fundo") { $0.bgMode = "blur" }
            Task { await studio.applyPending() }
            msg = "Blur de fundo ligado: o IRIX refaz o vídeo com o fundo desfocado."
        default:
            let title = studio.coverTitle().split(separator: " ").prefix(3).joined(separator: " ")
            var c = MotionCard(kind: k, start: 0, end: 4, title: title.isEmpty ? "IRIX" : title, push: 0)
            if k == "documentario" { c.items = title.split(separator: " ").map { String($0).uppercased() + "." }; c.title = "" }
            if k == "vidro" { c.title = "1"; c.sub = "vídeo"; c.items = ["Visualizações: 0", "Agora: editando", "HD"] }
            if k == "orbita" { c.items = ["Vídeo", "Legenda", "Áudio", "Capa"] }
            studio.addCardHere(c)
            msg = "Efeito colocado. Veja na prévia; para gravar no vídeo final, toque em Salvar vídeo."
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

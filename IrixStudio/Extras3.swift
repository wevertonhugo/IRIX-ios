import SwiftUI
import AppIntents
import Photos

// MARK: relatório de problemas

struct ReportSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    var body: some View { NavigationStack { ReportForm(studio: studio).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } } } }
}

struct ReportForm: View {
    var studio: Studio? = nil
    @State private var note = ""
    @State private var file: URL?
    var body: some View {
        Form {
            Section {
                TextField("O que aconteceu? (ex.: travou ao montar o vídeo, a legenda sumiu…)", text: $note, axis: .vertical).lineLimit(3...8)
            } footer: { Text("O relatório junta a versão do app, o modelo do iPhone, as opções do vídeo e o registro do que o app fez. Não leva suas chaves de IA nem os vídeos.") }
            Section {
                Button { file = IrixLog.report(studio: studio, note: note) } label: { Label("Gerar e enviar relatório", systemImage: "square.and.arrow.up") }
            } footer: { Text("Depois é só mandar o arquivo no chat do Claude.") }
        }
        .navigationTitle("Relatório de problemas").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } })) { if let f = file { ActivitySheet(items: [f]) } }
    }
}

// MARK: carrossel

struct CarouselSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var count = 6
    @State private var cta = "Salva e manda pra quem precisa ver 📌"
    @State private var slides: [UIImage] = []
    @State private var working = false
    @State private var msg = ""
    @State private var page = 0
    @State private var showOpts = false
    @State private var editMore = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    if slides.isEmpty {
                        RoundedRectangle(cornerRadius: 22).fill(LinearGradient(colors: [Color(red: 0.15, green: 0.2, blue: 0.4), Color(red: 0.35, green: 0.2, blue: 0.3), Color(red: 0.2, green: 0.12, blue: 0.1)], startPoint: .top, endPoint: .bottom))
                            .overlay(alignment: .topLeading) {
                                (Text("Os\nmelhores\n") + Text("momentos").foregroundColor(IX.gold)).font(.system(size: 38, weight: .heavy)).foregroundStyle(.white).padding(24)
                            }
                            .overlay {
                                VStack(spacing: 12) {
                                    if working { ProgressView().tint(.white); Text("Montando os slides…").font(.caption).foregroundStyle(.white.opacity(0.85)) }
                                    else if studio.current == nil { Text("Abra um vídeo para montar o carrossel.").font(.caption).foregroundStyle(.white.opacity(0.85)) }
                                    else { Button { Task { await make() } } label: { Text("Montar carrossel").font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 10).background(.black.opacity(0.45), in: Capsule()) } }
                                }.offset(y: 80)
                            }
                            .padding(.horizontal, 16)
                    } else {
                        TabView(selection: $page) {
                            ForEach(slides.indices, id: \.self) { i in
                                Image(uiImage: slides[i]).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 22)).padding(.horizontal, 16).tag(i)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .overlay(alignment: .topTrailing) {
                            Text("\(page + 1) / \(slides.count)").font(.caption.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white).padding(28)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if page < slides.count - 1 { HStack(spacing: 6) { Text("Arrasta"); Image(systemName: "arrow.right") }.font(.headline).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.45), in: Capsule()).padding(30) }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                if editMore && !slides.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(slides.indices, id: \.self) { i in
                                Button { page = i } label: {
                                    Image(uiImage: slides[i]).resizable().scaledToFill().frame(width: 52, height: 64).clipShape(RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(page == i ? IX.gold : .clear, lineWidth: 2.5))
                                }
                            }
                        }.padding(.horizontal)
                    }
                    HStack {
                        Stepper("Slides: \(count)", value: $count, in: 4...10).foregroundStyle(.white).font(.subheadline)
                        Button("Refazer") { Task { await make() } }.font(.subheadline.weight(.semibold))
                    }.padding(.horizontal)
                }
                if !msg.isEmpty { Text(msg).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal) }
                Button { Task { await save() } } label: { IXButton(title: "Salvar no Fotos", icon: nil) }.buttonStyle(.plain).disabled(slides.isEmpty).opacity(slides.isEmpty ? 0.5 : 1).padding(.horizontal)
                Button { editMore.toggle() } label: { Text(editMore ? "Fechar edição" : "Editar mais").font(.footnote).foregroundStyle(.white.opacity(0.8)) }.buttonStyle(.plain).disabled(slides.isEmpty)
            }
            .padding(.vertical)
            .background(IX.bg)
            .navigationTitle("Carrossel").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(.white) } } }
            .task { if slides.isEmpty && studio.current != nil { await make() } }
        }
    }
    private func make() async {
        guard let v = studio.current, let tr = studio.tr, let an = studio.an else { return }
        working = true; msg = ""
        let plan = CarouselMaker.plan(tr, an, v.timeline, count: count, title: studio.coverTitle(), cta: cta)
        let accent = CaptionRenderer.color(hex: v.params.captionKeyColor) ?? UIColor(red: 1, green: 0.84, blue: 0, alpha: 1)
        slides = await CarouselMaker.render(plan, video: v.url, accent: accent)
        working = false
        if slides.isEmpty { msg = "Não consegui montar os slides deste vídeo." } else { page = 0; msg = "No Instagram: novo post → selecione vários → escolha os slides na ordem." }
    }
    private func save() async {
        var ok = 0
        msg = "Salvando…"
        for s in slides { if await studio.saveImageToPhotos(s) { ok += 1 } }
        msg = ok == slides.count ? "\(ok) slides salvos nas Fotos, no álbum \"Editto · Carrosséis\" ✓" : ok == 0 ? (studio.errorMessage ?? "Não consegui salvar. Confira em Ajustes do iPhone → Editto → Fotos.") : "\(ok) de \(slides.count) slides salvos."
    }
}

// MARK: ganchos prontos

struct HooksSheet: View {
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    var body: some View {
        NavigationStack {
            List {
                ForEach(HookLibrary.themes, id: \.0) { theme in
                    let items = theme.1.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
                    if !items.isEmpty {
                        Section(theme.0) {
                            ForEach(items, id: \.self) { h in Button { onPick(h); dismiss() } label: { Text(h).foregroundStyle(.primary) } }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Buscar gancho")
            .navigationTitle("Ganchos prontos").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
    }
}

// MARK: áreas cobertas pelos apps (guia sobre a prévia)

struct SafeAreaGuide: View {
    let platform: String     // instagram | tiktok | youtube
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let z = Self.zones[platform] ?? Self.zones["instagram"]!
            ZStack(alignment: .topLeading) {
                ForEach(z.indices, id: \.self) { i in
                    let r = z[i]
                    Rectangle().fill(Color.red.opacity(0.28)).overlay(Rectangle().stroke(Color.red.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [4])))
                        .frame(width: w * r.width, height: h * r.height).offset(x: w * r.minX, y: h * r.minY)
                }
            }
        }
        .allowsHitTesting(false)
    }
    /// regiões aproximadas (fração do quadro 9:16) onde cada app põe botões, nome e legenda
    static let zones: [String: [CGRect]] = [
        "instagram": [CGRect(x: 0, y: 0, width: 1, height: 0.09), CGRect(x: 0.84, y: 0.45, width: 0.16, height: 0.45), CGRect(x: 0, y: 0.8, width: 0.84, height: 0.2)],
        "tiktok": [CGRect(x: 0, y: 0, width: 1, height: 0.11), CGRect(x: 0.83, y: 0.38, width: 0.17, height: 0.5), CGRect(x: 0, y: 0.78, width: 0.83, height: 0.22)],
        "youtube": [CGRect(x: 0, y: 0, width: 1, height: 0.08), CGRect(x: 0.84, y: 0.5, width: 0.16, height: 0.4), CGRect(x: 0, y: 0.82, width: 0.84, height: 0.18)],
    ]
}

// MARK: Siri e Atalhos

struct RecordIntent: AppIntent {
    static var title: LocalizedStringResource = "Gravar no teleprompter"
    static var description = IntentDescription("Abre o Editto direto no teleprompter.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "abrir_teleprompter")
        return .result()
    }
}

struct NewIdeaIntent: AppIntent {
    static var title: LocalizedStringResource = "Nova ideia de vídeo"
    static var description = IntentDescription("Guarda uma ideia no banco de ideias do Editto.")
    @Parameter(title: "Ideia") var text: String
    func perform() async throws -> some IntentResult & ProvidesDialog {
        Ideas.upsert(Idea(text: text, profile: Presets.activeProfile))
        return .result(dialog: "Ideia guardada no Editto.")
    }
}

struct OpenIdeasIntent: AppIntent {
    static var title: LocalizedStringResource = "Abrir ideias"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "abrir_ideias")
        return .result()
    }
}

struct IrixShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecordIntent(), phrases: ["Gravar no \(.applicationName)", "Abrir teleprompter do \(.applicationName)"], shortTitle: "Gravar", systemImageName: "video.fill")
        AppShortcut(intent: NewIdeaIntent(), phrases: ["Nova ideia no \(.applicationName)", "Guardar ideia no \(.applicationName)"], shortTitle: "Nova ideia", systemImageName: "lightbulb")
        AppShortcut(intent: OpenIdeasIntent(), phrases: ["Abrir ideias do \(.applicationName)"], shortTitle: "Ideias", systemImageName: "list.bullet")
    }
}

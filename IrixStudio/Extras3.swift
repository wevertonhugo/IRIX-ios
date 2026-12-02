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
    @State private var count = 7
    @State private var cta = "Salva e manda pra quem precisa ver 📌"
    @State private var slides: [UIImage] = []
    @State private var working = false
    @State private var msg = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Stepper("Slides: \(count)", value: $count, in: 4...10)
                    TextField("Último slide", text: $cta).textFieldStyle(.roundedBorder)
                    Button { Task { await make() } } label: { Label(working ? "Montando…" : (slides.isEmpty ? "Montar carrossel" : "Montar de novo"), systemImage: "rectangle.stack").frame(maxWidth: .infinity).padding(10).background(irixAccent, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.white) }.disabled(working)
                    if !slides.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 10) { ForEach(slides.indices, id: \.self) { i in Image(uiImage: slides[i]).resizable().scaledToFit().frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 10)) } }
                        }
                        Button { Task { await save() } } label: { Label("Salvar os \(slides.count) slides nas Fotos", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity).padding(10).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12)) }
                        Text("No Instagram: novo post → selecione vários → escolha os slides na ordem. O texto do post fica em \"Texto do post\".").font(.caption2).foregroundStyle(.secondary)
                    }
                    if !msg.isEmpty { Text(msg).font(.caption) }
                }.padding()
            }
            .navigationTitle("Carrossel").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
    }
    private func make() async {
        guard let v = studio.current, let tr = studio.tr, let an = studio.an else { return }
        working = true; msg = ""
        let plan = CarouselMaker.plan(tr, an, v.timeline, count: count, title: studio.coverTitle(), cta: cta)
        let accent = CaptionRenderer.color(hex: v.params.captionKeyColor) ?? UIColor(red: 1, green: 0.84, blue: 0, alpha: 1)
        slides = await CarouselMaker.render(plan, video: v.url, accent: accent)
        working = false
        if slides.isEmpty { msg = "Não consegui montar os slides deste vídeo." }
    }
    private func save() async {
        var ok = 0
        for s in slides { if await studio.saveImageToPhotos(s) { ok += 1 } }
        msg = "\(ok) slide(s) salvos nas Fotos ✓"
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
    static var description = IntentDescription("Abre o IRIX direto no teleprompter.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "abrir_teleprompter")
        return .result()
    }
}

struct NewIdeaIntent: AppIntent {
    static var title: LocalizedStringResource = "Nova ideia de vídeo"
    static var description = IntentDescription("Guarda uma ideia no banco de ideias do IRIX.")
    @Parameter(title: "Ideia") var text: String
    func perform() async throws -> some IntentResult & ProvidesDialog {
        Ideas.upsert(Idea(text: text, profile: Presets.activeProfile))
        return .result(dialog: "Ideia guardada no IRIX.")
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

struct StoriesIntent: AppIntent {
    static var title: LocalizedStringResource = "Story do momento"
    static var description = IntentDescription("Abre o IRIX para criar stories sobre o que você está fazendo agora.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("", forKey: "abrir_stories_id")
        UserDefaults.standard.set("-", forKey: "abrir_stories")
        return .result()
    }
}

struct IrixShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecordIntent(), phrases: ["Gravar no \(.applicationName)", "Abrir teleprompter do \(.applicationName)"], shortTitle: "Gravar", systemImageName: "video.fill")
        AppShortcut(intent: NewIdeaIntent(), phrases: ["Nova ideia no \(.applicationName)", "Guardar ideia no \(.applicationName)"], shortTitle: "Nova ideia", systemImageName: "lightbulb")
        AppShortcut(intent: StoriesIntent(), phrases: ["Story no \(.applicationName)", "Stories do \(.applicationName)"], shortTitle: "Story agora", systemImageName: "circle.dashed.inset.filled")
        AppShortcut(intent: OpenIdeasIntent(), phrases: ["Abrir ideias do \(.applicationName)"], shortTitle: "Ideias", systemImageName: "list.bullet")
    }
}

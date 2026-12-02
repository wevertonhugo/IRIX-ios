import SwiftUI
import AVKit

/// "Meus vídeos": projetos guardados no iPhone
struct ProjectsList: View {
    @ObservedObject var studio: Studio
    @State private var confirmDelete: String?
    var body: some View {
        if !studio.projects.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Meus vídeos").font(.headline)
                ForEach(studio.projects) { p in
                    HStack(spacing: 12) {
                        Group {
                            if let ui = UIImage(contentsOfFile: p.thumb.path) { Image(uiImage: ui).resizable().scaledToFill() }
                            else { Color.white.opacity(0.08).overlay(Image(systemName: "film").foregroundStyle(.secondary)) }
                        }
                        .frame(width: 54, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text("\(p.versions) versão(ões) · \(String(format: "%.0f s", p.duration)) · \(p.updated.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { confirmDelete = p.id } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { Task { await studio.openProject(p.id) } }
                    .padding(8)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
                Text("Os vídeos ficam guardados no iPhone, com todas as versões. Toque para continuar editando.").font(.caption2).foregroundStyle(.secondary)
            }
            .confirmationDialog("Apagar este projeto e todas as versões dele?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
                Button("Apagar", role: .destructive) { if let id = confirmDelete { studio.deleteProject(id) }; confirmDelete = nil }
            } message: { Text("O que você já salvou nas Fotos continua lá.") }
        }
    }
}

/// perfil dos próximos vídeos (um kit por Instagram: estilo, logo, cores, legenda, trilha e efeitos)
struct ProfilePicker: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Perfil dos próximos vídeos").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Últimas escolhas", "")
                    ForEach(studio.presets) { pr in chip(pr.name, pr.name) }
                }
            }
            if studio.presets.isEmpty {
                Text("Crie um perfil para cada Instagram: abra um vídeo, ajuste estilo, logo, cores, legenda, trilha e efeitos, e em Predefinições toque em Salvar atuais (ex.: \"Gestão\" e \"Pessoal\"). Depois é só escolher aqui antes de abrir o vídeo.").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
    private func chip(_ title: String, _ key: String) -> some View {
        Button { studio.setProfile(key) } label: {
            Label(title, systemImage: studio.activeProfile == key ? "checkmark.circle.fill" : "circle")
                .font(.callout.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                .background(studio.activeProfile == key ? irixAccent : Color.white.opacity(0.1), in: Capsule())
        }.buttonStyle(.plain)
    }
}

/// predefinições: aplicar, salvar as opções atuais, apagar
struct PresetsBar: View {
    @ObservedObject var studio: Studio
    @State private var naming = false
    @State private var name = ""
    @State private var applied = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(studio.presets) { pr in
                        Button { studio.applyPreset(pr.name); applied = pr.name } label: {
                            Text(pr.name).font(.callout.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                                .background(applied == pr.name ? irixAccent : Color.white.opacity(0.1), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Apagar \"\(pr.name)\"", role: .destructive) { studio.deletePreset(pr.name) } }
                    }
                    Button { name = ""; naming = true } label: { Label("Salvar atuais", systemImage: "plus").font(.callout) }.buttonStyle(.bordered)
                }
            }
            Text(studio.presets.isEmpty ? "Ajuste as opções e toque em Salvar atuais para criar uma predefinição (ex.: \"Reels pessoal\", \"Reels gestão\"). As últimas escolhas já ficam lembradas." :
                    "Toque para aplicar neste vídeo. Segure para apagar. Perfil dos vídeos novos: \(studio.activeProfile.isEmpty ? "últimas escolhas" : studio.activeProfile) (troque na tela inicial).").font(.caption2).foregroundStyle(.secondary)
        }
        .alert("Nome da predefinição", isPresented: $naming) {
            TextField("Ex.: Reels pessoal", text: $name)
            Button("Salvar") { studio.savePreset(name); applied = name.trimmingCharacters(in: .whitespaces) }
            Button("Salvar e usar como perfil") { studio.savePreset(name); applied = name.trimmingCharacters(in: .whitespaces); studio.setProfile(applied) }
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Guarda estilo, legendas, cortes, cor, áudio, B-roll, logo, trilha e efeitos.") }
    }
}

/// texto pronto para o post
struct PostTextSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var loading = false
    @State private var copied = false
    @State private var shareVideo: URL?
    @State private var igMsg = ""
    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                if loading { ProgressView("Escrevendo…").padding() }
                Button {
                    Task {
                        let ok = await studio.postToInstagram(text: text)
                        copied = true
                        if ok { igMsg = "Texto copiado. No Instagram, escolha Reels e cole o texto na legenda." }
                        else { igMsg = "Não consegui abrir o Instagram direto. Texto copiado: escolha o Instagram na lista para enviar o vídeo."; shareVideo = await studio.deliverableURL() }
                    }
                } label: { Label("Postar no Instagram", systemImage: "paperplane.fill").frame(maxWidth: .infinity).padding(10)
                    .background(LinearGradient(colors: [.purple, .pink, .orange], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.white) }
                    .disabled(loading || text.isEmpty)
                if !igMsg.isEmpty { Text(igMsg).font(.caption).foregroundStyle(.secondary) }
                TextEditor(text: $text).font(.callout).scrollContentBackground(.hidden).padding(8)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    Button { UIPasteboard.general.string = text; copied = true } label: { Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    ShareLink(item: text) { Label("Enviar", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                }
                if studio.settings.llm != nil {
                    Button("Escrever de novo com IA") { Task { await make(ai: true) } }.font(.callout).disabled(loading)
                }
                Text("Você pode editar o texto acima antes de copiar. Os créditos das imagens e da trilha já vão no final.").font(.caption2).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("Texto do post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
            .task { if text.isEmpty { await make(ai: studio.settings.llm != nil) } }
            .sheet(isPresented: Binding(get: { shareVideo != nil }, set: { if !$0 { shareVideo = nil } })) { if let u = shareVideo { ActivitySheet(items: [u]) } }
        }
    }
    private func make(ai: Bool) async { loading = true; copied = false; text = await studio.postText(useAI: ai); loading = false }
}

/// folha de compartilhar do iPhone (para mandar o vídeo ao Instagram quando não dá para abrir direto)
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// opções para trocar um B-roll
struct BrollAlternativesSheet: View {
    @ObservedObject var studio: Studio
    let item: BrollItem
    @Environment(\.dismiss) private var dismiss
    @State private var options: [(BrollCandidate, BrollSource)] = []
    @State private var loading = true
    @State private var applying: String?
    @State private var previewing: AVPlayer?
    let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Trecho de \(String(format: "%.1f", item.outStart)) s: \"\(item.text ?? item.query)\"").font(.callout)
                    if loading { HStack { ProgressView(); Text("Buscando opções…") } }
                    if !loading && options.isEmpty { Text("Não achei outras opções para esse trecho. Tente pelo B-roll → Inserir com uma busca sua.").font(.caption).foregroundStyle(.orange) }
                    LazyVGrid(columns: cols, spacing: 8) {
                        ForEach(options.indices, id: \.self) { k in
                            let c = options[k].0
                            Button { Task { await pick(k) } } label: {
                                ZStack(alignment: .bottomLeading) {
                                    AsyncImage(url: URL(string: c.thumb)) { img in img.resizable().scaledToFill() } placeholder: {
                                        Color.white.opacity(0.08).overlay(Image(systemName: c.kind == "image" ? "photo" : "film").foregroundStyle(.secondary))
                                    }
                                    .frame(height: 150).frame(maxWidth: .infinity).clipped()
                                    Text("\(c.provider)\(c.kind == "video" ? " · vídeo" : "")").font(.caption2.weight(.semibold)).padding(4).background(.black.opacity(0.55))
                                    if applying == "\(c.provider):\(c.id)" { Color.black.opacity(0.5); ProgressView() }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .disabled(applying != nil)
                        }
                    }
                    Text("Toque numa opção para usar. A troca é aplicada sozinha em seguida.").font(.caption2).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Trocar imagem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
            .task {
                var ex = Set<String>()
                if let k = item.candKey { ex.insert(k) }
                options = await Broll.alternatives(item, sources: Broll.sources(studio.settings), exclude: ex)
                loading = false
            }
        }
    }
    private func pick(_ k: Int) async {
        let (c, src) = options[k]
        applying = "\(c.provider):\(c.id)"
        let ok = await studio.replaceBroll(item, with: c, from: src)
        applying = nil
        if ok { dismiss() }
    }
}

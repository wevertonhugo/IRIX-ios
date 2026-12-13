import SwiftUI
import PhotosUI

/// aba Templates: modelos de legenda (valem para os próximos vídeos) e todas as ferramentas
struct TemplatesTab: View {
    @ObservedObject var studio: Studio
    var onTool: (String) -> Void
    @State private var chosen = (Presets.startParams() ?? EditParams()).captionStyle
    @State private var previews: [String: UIImage] = [:]
    @State private var diaryOn = (Presets.startParams() ?? EditParams()).illustrations
    static let tools: [(String, String, String, Color)] = [
        ("teleprompter", "text.viewfinder", "Teleprompter", IX.violet), ("roteiro", "sparkles", "Roteiro com IA", IX.violet),
        ("stories", "bolt.fill", "Stories do Momento", IX.gold), ("galeria", "wand.and.stars", "Editar vídeo", IX.pink),
        ("narrado", "waveform", "Vídeo narrado", IX.orange), ("juntar", "square.stack.3d.up", "Juntar vídeos", IX.blue),
        ("carrossel", "rectangle.stack.fill", "Carrossel", IX.pink), ("broll", "photo.stack.fill", "B-roll IA", IX.orange),
        ("ideias", "lightbulb", "Ideias", IX.gold), ("agenda", "calendar", "Calendário", Color(red: 0.25, green: 0.6, blue: 1.0)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Templates").font(.title2.weight(.bold)).foregroundStyle(.white)
            Text("Ferramentas").font(.headline).foregroundStyle(.white)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(Self.tools, id: \.0) { k, icon, title, color in
                    Button { onTool(k) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(color)
                            Text(title).font(.caption.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity).frame(height: 88)
                        .background(IX.card, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(IX.stroke))
                    }.buttonStyle(.plain)
                }
            }
            Button {
                var p = Presets.last() ?? EditParams()
                DiaryPlanner.applyPreset(&p)
                Presets.remember(p); chosen = "diario"
                if studio.sourceURL == nil { DiaryPlanner.applyPreset(&studio.params) }
                diaryOn = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "book.closed.fill").font(.title2).foregroundStyle(IX.gold)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Estilo Diário").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        Text(diaryOn ? "Ativado para os próximos vídeos" : "Selo da série, legenda pequena, ilustrações animadas e chamada final, como o seu Reels do 3º dia").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: diaryOn ? "checkmark.circle.fill" : "chevron.right").foregroundStyle(diaryOn ? IX.gold : .secondary)
                }
                .padding(14).background(IX.card, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(diaryOn ? IX.gold : IX.stroke))
            }.buttonStyle(.plain).padding(.top, 6)
            Text("Modelos de legenda").font(.headline).foregroundStyle(.white).padding(.top, 8)
            Text("Toque num modelo para usar nos próximos vídeos. No editor dá para trocar a qualquer hora.").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(CaptionGallerySheet.styles, id: \.0) { id, name in
                    Button { choose(id) } label: {
                        VStack(spacing: 6) {
                            Group {
                                if let ui = previews[id] { Image(uiImage: ui).resizable().scaledToFill() } else { IX.card2 }
                            }
                            .frame(height: 96).frame(maxWidth: .infinity).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(chosen == id ? IX.gold : IX.stroke, lineWidth: chosen == id ? 2.5 : 1))
                            .overlay(alignment: .topTrailing) { if chosen == id { Image(systemName: "checkmark.circle.fill").foregroundStyle(IX.gold).padding(6) } }
                            Text(name).font(.caption.weight(.semibold)).foregroundStyle(.white)
                        }
                    }.buttonStyle(.plain)
                }
            }
        }
        .task {
            for (id, _) in CaptionGallerySheet.styles where previews[id] == nil {
                previews[id] = CaptionGallerySheet.preview(id, "amarelo")
                await Task.yield()
            }
        }
    }

    private func choose(_ id: String) {
        chosen = id
        var p = Presets.last() ?? EditParams()
        p.captionStyle = id; p.captions = true
        Presets.remember(p)
        if studio.sourceURL == nil { studio.params.captionStyle = id; studio.params.captions = true }
    }
}

/// aba Mais (mockup): perfil, atalhos, ajuda e assinatura
struct MoreTab: View {
    @ObservedObject var studio: Studio
    var openProjects: () -> Void
    var openTemplates: () -> Void
    var openSettings: () -> Void
    var openReport: () -> Void
    var openProfile: () -> Void
    @AppStorage("perfil_nome") private var name = ""
    @AppStorage("perfil_usuario") private var handle = ""
    @State private var photo: UIImage? = ProfileView.loadPhoto()
    @State private var info: (String, String)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button(action: openProfile) {
                HStack(spacing: 16) {
                    Group {
                        if let p = photo { Image(uiImage: p).resizable().scaledToFill() }
                        else { Image(systemName: "person.fill").font(.system(size: 30)).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity).background(IX.card2) }
                    }
                    .frame(width: 76, height: 76).clipShape(Circle())
                    .padding(3).overlay(Circle().stroke(LinearGradient(colors: IXPlayMark.colors, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2.5))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name.isEmpty ? "Seu nome" : name).font(.title3.weight(.semibold)).foregroundStyle(.white)
                        Text(handle.isEmpty ? "@editto.app" : (handle.hasPrefix("@") ? handle : "@" + handle)).font(.subheadline).foregroundStyle(.white.opacity(0.6))
                        HStack(spacing: 4) { Image(systemName: "star.fill"); Text("Premium · todos os recursos") }
                            .font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 4).background(IX.violet, in: Capsule())
                    }
                    Spacer()
                }
            }.buttonStyle(.plain)
            VStack(spacing: 0) {
                row("folder", "Meus Projetos", openProjects)
                row("square.grid.2x2", "Biblioteca de Templates", openTemplates)
                row("gearshape", "Configurações", openSettings)
                row("questionmark.circle", "Ajuda e Relatório de Problemas", openReport)
                row("info.circle", "Sobre o Editto") { info = ("Editto \(IX.version)", "Crie. Edite. Publique.\nVídeos incríveis com inteligência, em segundos. A edição acontece no próprio iPhone e as IAs usadas (Gemini, Groq e a do iPhone) são grátis.") }
            }
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "diamond.fill").font(.system(size: 30)).foregroundStyle(LinearGradient(colors: [IX.gold, IX.orange], startPoint: .top, endPoint: .bottom))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Crie sem limites").font(.subheadline.weight(.semibold)).foregroundStyle(Color(red: 0.6, green: 0.65, blue: 1.0))
                        Text("Tenha acesso a todos os recursos e exportações em alta qualidade.").font(.caption).foregroundStyle(.white.opacity(0.75))
                    }
                }
                Button { info = ("Assinatura", "Você está com todos os recursos do Editto liberados. A assinatura para quem comprar o app chega na versão da App Store.") } label: { IXGold(title: "Gerenciar Assinatura", full: false) }.buttonStyle(.plain)
            }
            .padding(16).frame(maxWidth: .infinity)
            .background(IX.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(IX.stroke))
        }
        .onAppear { photo = ProfileView.loadPhoto() }
        .alert(info?.0 ?? "", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) { Button("OK") {} } message: { Text(info?.1 ?? "") }
    }

    private func row(_ icon: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.body).foregroundStyle(.white.opacity(0.8)).frame(width: 26)
                Text(title).font(.body).foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(.vertical, 13).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// ao escolher vários vídeos: montagem do dia (a IA escolhe os melhores takes) ou juntar inteiros
struct MontageSheet: View {
    let count: Int
    var onMontage: (Montage.Options) -> Void
    var onJoin: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var o = Montage.Options()
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Montagem do dia", systemImage: "film.stack").font(.headline)
                        Text("A IA analisa os \(count) vídeos, escolhe o melhor trecho de cada um (nítido, bem iluminado, sem tremer), põe em ordem de horário, cria capítulos e junta com transições suaves, visual de documentário, relógio e trilha. Takes com fala ficam inteiros, com legenda.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Textos (opcional)") {
                    TextField("Título de abertura (vazio = a IA sugere)", text: $o.title)
                    TextField("Subtítulo, ex.: Parte 2", text: $o.subtitle)
                    TextField("Texto final, ex.: Continua na Parte 3", text: $o.ending)
                }
                Section("Ajustes") {
                    HStack { Text("Duração"); Slider(value: $o.target, in: 30...150, step: 5); Text("\(Int(o.target)) s").monospacedDigit().frame(width: 48) }
                    Toggle("Capítulos (ex.: 01 A CHEGADA)", isOn: $o.chapters)
                    Toggle("Horário de cada cena no canto", isOn: $o.clock)
                }
                Section {
                    Button { dismiss(); onMontage(o) } label: { Label("Fazer a montagem do dia", systemImage: "sparkles").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(IX.violet)
                    Button { dismiss(); onJoin() } label: { Text("Só juntar os vídeos inteiros").frame(maxWidth: .infinity) }
                }
            }
            .scrollContentBackground(.hidden).background(IX.bg)
            .navigationTitle("\(count) vídeos").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark") } } }
        }
    }
}

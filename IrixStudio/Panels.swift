import SwiftUI
import UIKit
import PhotosUI
import AVKit
import AVFoundation
import UniformTypeIdentifiers

/// Chat com fila de alterações (SOLICITAR ALTERAÇÕES), nova versão e desfazer, como no Windows v0.3.
struct ChatPanel: View {
    @ObservedObject var studio: Studio
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chat").font(.headline)
            ForEach(studio.chat.suffix(12)) { m in
                HStack {
                    if m.fromUser { Spacer(minLength: 40) }
                    Text(m.text).font(.callout).padding(10)
                        .background(m.fromUser ? irixAccent.opacity(0.35) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    if !m.fromUser { Spacer(minLength: 40) }
                }
            }
            HStack {
                TextField("Ex.: deixe mais impactante, legendas maiores…", text: $text, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
                Button {
                    let t = text; text = ""
                    Task { await studio.send(t) }
                } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !studio.pending.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Alterações pendentes").font(.caption.weight(.semibold))
                    ForEach(Array(studio.pending.enumerated()), id: \.offset) { _, p in Text("• \(p)").font(.caption).foregroundStyle(.secondary) }
                }
                Toggle("Criar como nova versão", isOn: $studio.pendingBranch).font(.callout)
                HStack {
                    Button {
                        Task { await studio.applyPending() }
                    } label: {
                        Text("SOLICITAR ALTERAÇÕES (\(studio.pending.count))").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(10)
                            .background(irixAccent, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.white)
                    }
                    Button("Descartar") { studio.discardPending() }.font(.caption)
                }
            }
            if let v = studio.current, !v.history.isEmpty {
                Button { studio.undo() } label: { Label("Desfazer o último ajuste", systemImage: "arrow.uturn.backward") }.font(.callout)
            }
        }
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// B-roll do vídeo: lista (remover), inserir sua mídia ou uma busca no ponto pausado, trocar imagens, créditos.
struct BrollPanel: View {
    @ObservedObject var studio: Studio
    let v: VersionInfo
    @State private var pick: PhotosPickerItem?
    @State private var query = ""
    @State private var dur = 3.0
    @State private var swap: TimelineEditor.AltItem?
    @State private var ask = ""
    @State private var asking = false
    @State private var answer = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("B-roll e mídias").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Peça à IA (ex.: troca todos por imagens de hospital)", text: $ask, axis: .vertical).lineLimit(1...3).textFieldStyle(.roundedBorder)
                    Button { send(ask) } label: { Image(systemName: asking ? "hourglass" : "sparkles").font(.title3) }.disabled(ask.trimmingCharacters(in: .whitespaces).isEmpty || asking || studio.busy)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["Trocar os que não combinam com a fala", "Imagens mais sérias e profissionais", "Sem textos na tela", "Mais imagens", "Menos imagens"], id: \.self) { s in
                            Button(s) { send(s) }.font(.caption).padding(.horizontal, 10).padding(.vertical, 6).background(Color.white.opacity(0.1), in: Capsule()).buttonStyle(.plain).disabled(asking || studio.busy)
                        }
                    }
                }
                if !answer.isEmpty { Text(answer).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(10).background(irixAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            if v.timeline.broll.isEmpty { Text("Nenhum B-roll nesta versão.").font(.caption).foregroundStyle(.secondary) }
            ForEach(Array(v.timeline.broll.enumerated()), id: \.offset) { _, b in
                HStack(alignment: .top) {
                    Image(systemName: b.kind == "image" ? "photo" : b.kind == "word" ? "textformat" : b.kind == "versus" ? "rectangle.split.2x1" : "film").foregroundStyle(b.manual ? .yellow : irixAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%.1f–%.1fs · %@", b.outStart, b.outEnd, b.query)).font(.caption.weight(.semibold))
                        Text(b.manual ? (b.reason.isEmpty ? "sua mídia" : b.reason) : String(format: "%@ · %@ · relevância %.2f", b.concept ?? "", b.provider, b.relevance))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { swap = TimelineEditor.AltItem(b: b) } label: { Image(systemName: "arrow.triangle.2.circlepath") }.font(.caption).buttonStyle(.borderless)
                    Button { studio.removeBroll(b) } label: { Image(systemName: "trash") }.font(.caption).buttonStyle(.borderless)
                }
            }
            .sheet(item: $swap) { a in BrollAlternativesSheet(studio: studio, item: a.b) }
            Divider()
            Text("Inserir no ponto pausado do vídeo").font(.caption.weight(.semibold))
            Stepper(String(format: "Duração: %.1f s", dur), value: $dur, in: 1...8, step: 0.5).font(.callout)
            PhotosPicker(selection: $pick, matching: .any(of: [.images, .videos])) {
                Label("＋ Inserir foto ou vídeo seu aqui", systemImage: "photo.badge.plus")
            }
            .onChange(of: pick) { _, it in Task { await studio.insertBroll(it, dur: dur); pick = nil } }
            HStack {
                TextField("Buscar no banco (ex.: cigarro quebrado)", text: $query).textFieldStyle(.roundedBorder)
                Button("🔎 Inserir") { let q = query; query = ""; Task { await studio.insertBroll(nil, query: q, dur: dur) } }.disabled(query.isEmpty)
            }
            HStack {
                Button("Trocar o B-roll") { studio.queue("trocar as imagens de B-roll") { $0.broll = "on"; $0.brollSeed += 1 } }
                Spacer()
                Button("Sem B-roll") { studio.queue("sem B-roll") { $0.broll = "off" } }
            }.font(.callout)
            if !v.timeline.broll.isEmpty {
                DisclosureGroup("Créditos das imagens e da trilha") { Text(Broll.creditsText(v.timeline) + (v.params.musicCredit.isEmpty || !v.params.music ? "" : "\n" + v.params.musicCredit)).font(.caption2).textSelection(.enabled) }.font(.caption)
            }
        }
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        asking = true; answer = "Pensando e refazendo o vídeo…"
        studio.player?.pause()
        Task {
            let r = await studio.brollCommand(t)
            answer = r; asking = false; ask = ""
        }
    }
}

/// Relatório do Revisor de Qualidade (critérios mensuráveis) e correções automáticas.
struct ReviewPanel: View {
    let v: VersionInfo
    @State private var open = false
    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(v.autoFixes, id: \.self) { Text("✔︎ \($0)").font(.caption).foregroundStyle(.green) }
                ForEach(v.qa) { c in
                    VStack(alignment: .leading, spacing: 1) {
                        Text((c.passed ? "✅ " : "⚠️ ") + c.criterion).font(.caption)
                        Text("Medido: \(c.measured)" + (c.detail.isEmpty ? "" : " — \(c.detail)")).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                ForEach(v.notes, id: \.self) { Text("• \($0)").font(.caption2).foregroundStyle(.secondary) }
            }.padding(.top, 6)
        } label: {
            let failed = v.qa.filter { !$0.passed }.count
            Text("Revisor: \(v.qa.count - failed) de \(v.qa.count) critérios atendidos").font(.subheadline)
        }
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Mídias extras, logo e trilha (antes de criar ou como ajuste).
struct MediaOptions: View {
    @ObservedObject var studio: Studio
    @State private var showFree = false
    @State private var extra: [PhotosPickerItem] = []
    @State private var logo: PhotosPickerItem?
    @State private var showMusic = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("B-roll automático", selection: $studio.params.broll) { Text("Automático").tag("auto"); Text("Ligado").tag("on"); Text("Desligado").tag("off") }.pickerStyle(.segmented)
            Stepper("Quantidade de B-roll: \(["menos", "normal", "mais"][studio.params.brollAmount + 1])", value: $studio.params.brollAmount, in: -1...1)
            Picker("Onde aparece", selection: $studio.params.brollLayout) { Text("Tela toda").tag("full"); Text("Faixa no topo").tag("topo") }.pickerStyle(.segmented)
            Picker("Ritmo", selection: $studio.params.brollRhythm) { Text("Uma por frase").tag("frase"); Text("Uma por palavra").tag("palavra") }.pickerStyle(.segmented)
            Toggle("Cartões com a palavra (letras 3D antes da imagem)", isOn: $studio.params.brollCards)
            Toggle("Comparação \"A ou B\" quando você fala \"isso ou aquilo\"", isOn: $studio.params.brollVersus)
            Text("Faixa no topo: a imagem ocupa a parte de cima e se desfaz em degradê sobre você, que continua aparecendo. Uma por palavra: cada palavra importante que você fala vira uma imagem rápida.").font(.caption2).foregroundStyle(.secondary)
            if Broll.sources(studio.settings).isEmpty { Text("Sem banco de imagens: ligue o Openverse ou coloque a chave do Pixabay em Ajustes (⚙︎).").font(.caption2).foregroundStyle(.orange) }
            PhotosPicker(selection: $extra, maxSelectionCount: 30, matching: .any(of: [.images, .videos])) {
                Label("＋ Mídias extras (o Editto escolhe onde entram)", systemImage: "square.stack.3d.up")
            }
            .onChange(of: extra) { _, items in Task { await studio.addExtraMedia(items); extra = [] } }
            if !studio.params.extraMedia.isEmpty {
                HStack {
                    Text("\(studio.params.extraMedia.count) mídia(s) extra(s)").font(.caption)
                    Spacer()
                    Button("Limpar") { studio.params.extraMedia = [] }.font(.caption)
                }
            }
            HStack {
                PhotosPicker(selection: $logo, matching: .images) { Label(studio.params.logoPath == nil ? "◎ Logo" : "◎ Trocar logo", systemImage: "seal") }
                    .onChange(of: logo) { _, it in Task { await studio.setLogo(it); logo = nil } }
                Spacer()
                if studio.params.logoPath != nil { Button("Sem logo") { studio.params.logoPath = nil }.font(.caption) }
            }
            if studio.params.logoPath != nil {
                Picker("Posição da logo", selection: $studio.params.logoPos) {
                    Text("Automática").tag("auto"); ForEach(Logo.posNames.sorted(by: { $0.key < $1.key }), id: \.key) { Text($0.value.capitalized).tag($0.key) }
                }
                Stepper(String(format: "Tamanho da logo: %.0f%%", studio.params.logoScale * 100), value: $studio.params.logoScale, in: 0.5...2, step: 0.2)
                Text("PNG com fundo transparente é o ideal; em JPG com fundo liso o fundo é removido. A logo vale só para este vídeo.").font(.caption2).foregroundStyle(.secondary)
            }
            Toggle("Trilha de fundo", isOn: $studio.params.music)
            if studio.params.music {
                HStack {
                    Text(studio.params.musicPath.map { ($0 as NSString).lastPathComponent } ?? "Base ambiente gerada no iPhone").font(.caption)
                    Spacer()
                    Button("Escolher arquivo") { showMusic = true }.font(.caption)
                    if studio.params.musicPath != nil { Button("Gerada") { studio.params.musicPath = nil; studio.params.musicCredit = "" }.font(.caption) }
                }
                Button { showFree = true } label: { Label("Buscar trilha grátis (Openverse)", systemImage: "music.note.list") }.font(.callout)
                if !studio.params.musicCredit.isEmpty { Text(studio.params.musicCredit).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "Volume da trilha: %.0f dB (com ducking sob a voz)", studio.params.musicLevelDb)).font(.subheadline)
                    Slider(value: $studio.params.musicLevelDb, in: -36...(-12))
                }
            }
        }
        .fileImporter(isPresented: $showMusic, allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav]) { r in
            if case .success(let url) = r { studio.setMusic(url); studio.params.musicCredit = "" }
        }
        .sheet(isPresented: $showFree) { FreeMusicSheet(studio: studio) }
    }
}

/// fundo, velocidade, ritmo da trilha e tela final
struct FinishOptions: View {
    @ObservedObject var studio: Studio
    @State private var bgPick: PhotosPickerItem?
    @State private var customCTA = ""
    static let ctas = ["Comenta aqui 👇", "Salva esse vídeo 📌", "Me segue para mais ✨", "Manda pra alguém que precisa ver 📲", "Link na bio 🔗"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(studio.params.retouch < 0.01 ? "Retoque da pele: desligado" : String(format: "Retoque da pele: %.0f%%", studio.params.retouch * 100)).font(.subheadline)
            Slider(value: $studio.params.retouch, in: 0...1, step: 0.1)
            Toggle("Luz suave no rosto", isOn: $studio.params.faceLight)
            Text("O retoque e a luz valem só em volta do rosto; o resto da imagem continua nítido.").font(.caption2).foregroundStyle(.secondary)
            Divider()
            Text("Fundo atrás de você").font(.subheadline)
            Picker("Fundo", selection: $studio.params.bgMode) {
                Text("Original").tag(""); Text("Desfocado").tag("blur"); Text("Cor").tag("color"); Text("Foto").tag("image")
            }.pickerStyle(.segmented)
            if studio.params.bgMode == "color" {
                ColorPicker("Cor do fundo", selection: Binding(get: { Color(hexString: studio.params.bgColor) ?? .blue },
                                                             set: { studio.params.bgColor = $0.hexString }), supportsOpacity: false)
            }
            if studio.params.bgMode == "image" {
                PhotosPicker(selection: $bgPick, matching: .images) {
                    Label(studio.params.bgImage == nil ? "Escolher a foto do fundo" : "Trocar a foto do fundo", systemImage: "photo")
                }
                .onChange(of: bgPick) { _, it in Task { await studio.setBackgroundImage(it); bgPick = nil } }
            }
            if !studio.params.bgMode.isEmpty {
                Text("Funciona em qualquer vídeo: o iPhone separa você do fundo quadro a quadro (deixa a edição um pouco mais demorada).").font(.caption2).foregroundStyle(.secondary)
            }
            Divider()
            Picker("Velocidade", selection: $studio.params.speed) {
                Text("1×").tag(1.0); Text("1,1×").tag(1.1); Text("1,2×").tag(1.2); Text("1,3×").tag(1.3)
            }.pickerStyle(.segmented)
            Text("Acelera o vídeo inteiro sem deixar a voz fina. 1,1× já prende mais a atenção sem parecer acelerado. A prévia ao vivo toca em 1×.").font(.caption2).foregroundStyle(.secondary)
            Divider()
            Toggle("Imagens e efeitos no ritmo da trilha", isOn: $studio.params.beatSync)
            if studio.params.beatSync && !studio.params.music { Text("Ligue a trilha de fundo para usar o ritmo.").font(.caption2).foregroundStyle(.orange) }
            Divider()
            Text("Tela final (chamada nos últimos segundos)").font(.subheadline)
            Picker("Tela final", selection: $studio.params.endCard) {
                Text("Sem").tag("")
                ForEach(Self.ctas, id: \.self) { Text($0).tag($0) }
                if !studio.params.endCard.isEmpty && !Self.ctas.contains(studio.params.endCard) { Text(studio.params.endCard).tag(studio.params.endCard) }
            }
            HStack {
                TextField("Ou escreva a sua", text: $customCTA).textFieldStyle(.roundedBorder)
                Button("Usar") { let t = customCTA.trimmingCharacters(in: .whitespaces); if !t.isEmpty { studio.params.endCard = t } }.disabled(customCTA.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

/// reagir, barra de progresso, figurinhas e transições
struct ExtrasOptions: View {
    @ObservedObject var studio: Studio
    @State private var reactPick: PhotosPickerItem?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Reagir (comentar outro vídeo, notícia ou print)").font(.subheadline)
            HStack {
                PhotosPicker(selection: $reactPick, matching: .any(of: [.videos, .images])) {
                    Label(studio.params.reactPath == nil ? "Escolher o que vai comentar" : "Trocar", systemImage: "rectangle.on.rectangle")
                }
                .onChange(of: reactPick) { _, it in Task { await studio.setReactMedia(it); reactPick = nil } }
                Spacer()
                if studio.params.reactPath != nil { Button("Tirar") { studio.params.reactPath = nil }.font(.caption) }
            }
            if studio.params.reactPath != nil {
                Picker("Formato", selection: $studio.params.reactLayout) { Text("Você num quadro").tag("pip"); Text("Tela dividida").tag("split") }.pickerStyle(.segmented)
                Text("O conteúdo ocupa o vídeo inteiro (sem som) e você aparece junto, falando. As outras imagens de B-roll ficam de fora.").font(.caption2).foregroundStyle(.secondary)
            }
            Divider()
            Toggle("Barra de progresso no topo", isOn: $studio.params.progressBar)
            Toggle("Cartões animados no topo (estilo motion)", isOn: $studio.params.cards)
            if studio.params.cards {
                Picker("Cor dos cartões", selection: $studio.params.cardColor) {
                    Text("Laranja").tag("#FF7A1A"); Text("Amarelo").tag("#FFD500"); Text("Verde").tag("#2EE59D"); Text("Azul").tag("#3DA5FF"); Text("Roxo").tag("#8B5CFF"); Text("Rosa").tag("#FF4FA3"); Text("Vermelho").tag("#FF3B30"); Text("Branco").tag("#FFFFFF")
                }
                Text("A IA escolhe os melhores momentos da fala e cria cartões de título, número, lista, comando digitado e ícone, com efeito sonoro na entrada. O vídeo desce enquanto o cartão aparece, para não cobrir o rosto.").font(.caption2).foregroundStyle(.secondary)
            }
            Toggle("Estilos automáticos (a IA escolhe 2 a 4: texto atrás, título misto, sol, faixa…)", isOn: $studio.params.styles)
            Toggle("Ilustrações animadas (luz, sol, horário, treino…) e desfoque quando falar de visão borrada", isOn: $studio.params.illustrations)
            HStack {
                Text("Selo no canto")
                TextField("vazio = sem · auto = da fala · 3º DIA|PÓS-CIRURGIA", text: $studio.params.seriesTag).textInputAutocapitalization(.characters).multilineTextAlignment(.trailing).font(.caption)
            }
            Toggle("Chamada final em pílula (💬 Comenta sua dúvida | 🔖 Salva)", isOn: $studio.params.ctaPill)
            Button { DiaryPlanner.applyPreset(&studio.params) } label: { Label("Usar o estilo Diário (como o seu Reels do 3º dia)", systemImage: "book.closed") }
            Text("Diário: tira as tentativas erradas, legenda pequena com palavra amarela, selo da série no canto, ilustrações animadas nas palavras certas e chamada no fim. Para as suas fotos e vídeos (academia, almoço, clínica…) entrarem nos momentos certos, adicione em Mídias.").font(.caption2).foregroundStyle(.secondary)
            Toggle("Efeitos especiais (holofote, documentário, vidro, órbita)", isOn: $studio.params.fx)
            if studio.params.fx {
                Text("A IA escolhe até 2 momentos fortes: texto neon atrás da sua cabeça, você em preto e branco com frases atrás, widgets de vidro em volta ou telas girando ao seu redor. Usam o recorte da pessoa, então a edição fica um pouco mais lenta.").font(.caption2).foregroundStyle(.secondary)
            }
            Toggle("Figurinhas animadas (✅ ❌ 📌 💡 ⚠️) quando você fala", isOn: $studio.params.stickers)
            Picker("Transições entre frases", selection: $studio.params.transitions) {
                Text("Sem").tag("off"); Text("Variadas").tag("auto"); Text("Clarão").tag("flash"); Text("Zoom").tag("zoom"); Text("Glitch").tag("glitch"); Text("Pontinhos").tag("pontos"); Text("Chicote").tag("chicote")
                Text("Zoom com desfoque").tag("zoomblur"); Text("Anel de luz").tag("anel"); Text("Preto e branco").tag("pb")
            }
            if ["auto", "anel"].contains(studio.params.transitions) {
                ColorPicker("Cor das transições", selection: Binding(get: { Color(hexString: studio.params.transitionColor ?? studio.params.cardColor) ?? .orange },
                                                                     set: { studio.params.transitionColor = $0.hexString }), supportsOpacity: false)
            }
            Text("As transições entram só quando muda de frase, no máximo a cada 3 s.").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// narração com a voz do iPhone
struct NarrationSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @AppStorage("narr_modo") private var mode = "meu"      // meu (seu áudio) | voz (voz do iPhone)
    @State private var text = ""
    @State private var voice = Narration.voices.first?.identifier ?? ""
    @State private var rate: Float = 1
    @State private var synth = AVSpeechSynthesizer()
    // seu áudio
    @State private var importAudio = false
    @State private var audioURL: URL?
    @State private var audioDur = 0.0
    @State private var audioMsg = ""
    // imagens e logo
    @State private var picks: [PhotosPickerItem] = []
    @State private var images: [String] = []
    @State private var loadingImages = false
    @AppStorage("narr_inteira") private var fit = true
    @State private var logoPick: PhotosPickerItem?
    @State private var logo: String? = Presets.params(Presets.activeProfile)?.logoPath
    @State private var useLogo = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Áudio", selection: $mode) { Text("Meu áudio").tag("meu"); Text("Voz do iPhone").tag("voz") }.pickerStyle(.segmented)
                }
                if mode == "meu" { myAudio } else { iphoneVoice }
                imagesSection
                logoSection
                Section {
                    Button { create() } label: { Label("Criar o vídeo narrado", systemImage: "waveform.badge.plus").frame(maxWidth: .infinity) }
                        .bold().disabled(!ready)
                } footer: {
                    Text(mode == "meu" ? "Depois de montar, o Editto transcreve o áudio, coloca legenda, trata o som e a trilha, como num vídeo gravado." :
                         images.isEmpty ? "Sem imagens suas, o Editto coloca uma imagem automática em cada frase." : "As suas imagens entram no tempo da fala, na ordem escolhida.")
                }
            }
            .navigationTitle("Narração").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { synth.stopSpeaking(at: .immediate); dismiss() } } }
            .fileImporter(isPresented: $importAudio, allowedContentTypes: [.audio, .movie, .mpeg4Audio, .mp3, .wav, .aiff]) { r in
                if case .success(let u) = r { Task { await takeAudio(u) } }
            }
            .onChange(of: picks) { _, items in Task { await loadImages(items) } }
            .onChange(of: logoPick) { _, it in
                Task { if let it, let m = try? await it.loadTransferable(type: PickedMedia.self) { logo = m.url.path; useLogo = true }; logoPick = nil }
            }
        }
    }

    private var ready: Bool {
        if loadingImages { return false }
        if mode == "meu" { return audioURL != nil && !images.isEmpty }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var myAudio: some View {
        Section {
            Button { importAudio = true } label: { Label(audioURL == nil ? "Escolher o áudio" : "Trocar o áudio", systemImage: "music.note") }
            if let u = audioURL {
                HStack { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green); Text(u.lastPathComponent).lineLimit(1); Spacer(); Text(Self.mmss(audioDur)).monospacedDigit().foregroundStyle(.secondary) }.font(.callout)
            }
            if !audioMsg.isEmpty { Text(audioMsg).font(.caption).foregroundStyle(.orange) }
        } header: { Text("Seu áudio") } footer: {
            Text("Áudio do app Arquivos (m4a, mp3, wav) ou um vídeo, do qual o Editto usa só o som. Do Gravador: abra a gravação, toque em compartilhar → Salvar em Arquivos. Áudio do WhatsApp (.opus) não abre: grave pelo Gravador.")
        }
    }

    private var iphoneVoice: some View {
        Group {
            Section {
                TextEditor(text: $text).frame(minHeight: 160)
            } header: { Text("Texto da narração") } footer: { Text("Escreva ou cole o roteiro. O Editto gera a voz, transcreve e coloca legenda.") }
            Section("Voz") {
                Picker("Voz", selection: $voice) {
                    ForEach(Narration.voices, id: \.identifier) { v in Text(v.name + (v.quality == .premium ? " (premium)" : v.quality == .enhanced ? " (melhorada)" : "")).tag(v.identifier) }
                }
                VStack(alignment: .leading) {
                    Text(String(format: "Velocidade da fala: %.0f%%", rate * 100)).font(.caption)
                    Slider(value: $rate, in: 0.8...1.25)
                }
                Button("▶ Ouvir o começo") {
                    synth.stopSpeaking(at: .immediate)
                    synth.speak(Narration.utterance(String(text.prefix(180)), voice: voice, rate: rate))
                }.disabled(text.isEmpty)
                Text("Vozes melhores: Ajustes do iPhone → Acessibilidade → Conteúdo Falado → Vozes → Português (Brasil). Baixe uma voz \"Melhorada\" ou \"Premium\".").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var imagesSection: some View {
        Section {
            PhotosPicker(selection: $picks, maxSelectionCount: 40, selectionBehavior: .ordered, matching: .images, photoLibrary: .shared()) {
                Label(images.isEmpty ? "Escolher as imagens (na ordem)" : "Trocar as imagens (\(images.count))", systemImage: "photo.on.rectangle.angled")
            }
            if loadingImages { ProgressView("Carregando as imagens…") }
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(images.enumerated()), id: \.offset) { k, path in
                            ZStack(alignment: .topLeading) {
                                if let ui = UIImage(contentsOfFile: path) { Image(uiImage: ui).resizable().scaledToFill().frame(width: 54, height: 96).clipShape(RoundedRectangle(cornerRadius: 6)) }
                                Text("\(k + 1)").font(.caption2.bold()).padding(3).background(.black.opacity(0.6), in: Circle()).foregroundStyle(.white).padding(2)
                            }
                        }
                    }
                }
                if mode == "meu" && audioDur > 0 {
                    Text("Cerca de \(String(format: "%.1f", audioDur / Double(images.count))) s por imagem. O Editto troca cada imagem na pausa da fala mais próxima, nunca no meio de uma palavra.").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Mostrar fotos deitadas inteiras", isOn: $fit)
            }
        } header: { Text("Imagens") } footer: {
            Text("A ordem de seleção é a ordem no vídeo. Cada imagem ganha um zoom lento e uma passagem suave para a próxima." + (fit ? " Fotos deitadas ou quadradas aparecem inteiras, sobre um fundo desfocado da própria foto." : " Todas preenchem a tela (fotos deitadas são cortadas nas laterais)."))
        }
    }

    private var logoSection: some View {
        Section("Logo") {
            if let l = logo, let ui = UIImage(contentsOfFile: l) {
                HStack {
                    Image(uiImage: ui).resizable().scaledToFit().frame(width: 44, height: 44)
                    Toggle("Colocar a logo", isOn: $useLogo)
                }
            }
            PhotosPicker(selection: $logoPick, matching: .images) { Label(logo == nil ? "Escolher a logo" : "Trocar a logo", systemImage: "seal") }
            if logo != nil { Text("Depois dá para mudar posição, tamanho e transparência da logo nas opções do vídeo.").font(.caption2).foregroundStyle(.secondary) }
        }
    }

    private func takeAudio(_ u: URL) async {
        audioMsg = ""
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        let dst = IrixSettings.mediaDir.appendingPathComponent("audio_\(UUID().uuidString.prefix(6))_\(u.lastPathComponent)")
        do {
            try FileManager.default.copyItem(at: u, to: dst)
            let a = AVURLAsset(url: dst)
            guard try await !a.loadTracks(withMediaType: .audio).isEmpty else { audioMsg = "Esse arquivo não tem áudio que o iPhone consiga ler."; return }
            audioDur = try await a.load(.duration).seconds
            audioURL = dst
        } catch { audioMsg = "Não consegui abrir esse áudio: \(error.localizedDescription)" }
    }

    private func loadImages(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        loadingImages = true
        var out: [String] = []
        for it in items { if let m = try? await it.loadTransferable(type: PickedMedia.self) { out.append(m.url.path) } }
        images = out
        loadingImages = false
    }

    private func create() {
        synth.stopSpeaking(at: .immediate)
        let lg = useLogo ? logo : nil
        let imgs = images, t = text, f = fit
        dismiss()
        if mode == "meu", let a = audioURL {
            Task { await studio.narratedVideo(audio: a, images: imgs, logo: lg, fit: f) }
        } else {
            Task { await studio.narrate(t, voice: voice, rate: rate, images: imgs, logo: lg, fit: f) }
        }
    }

    static func mmss(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// banco de ideias
struct IdeasSheet: View {
    @ObservedObject var studio: Studio
    var onRecord: (String) -> Void
    var onScript: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var list = Ideas.all()
    @State private var draft = ""
    @State private var photo: PhotosPickerItem?
    @State private var photoPath: String?
    @State private var schedule: Idea?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Nova ideia (dica: toque no microfone do teclado e fale)", text: $draft, axis: .vertical).lineLimit(2...6)
                    HStack {
                        PhotosPicker(selection: $photo, matching: .images) { Label(photoPath == nil ? "Print ou foto" : "Foto anexada ✓", systemImage: "photo") }
                            .buttonStyle(.borderless)
                            .onChange(of: photo) { _, it in
                                Task {
                                    if let it, let m = try? await it.loadTransferable(type: PickedMedia.self) {
                                        // guarda a foto junto com as ideias (o arquivo do seletor é temporário)
                                        let dir = IrixSettings.dataDir.appendingPathComponent("ideias_fotos", isDirectory: true)
                                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                                        let dst = dir.appendingPathComponent("ideia_\(UUID().uuidString.prefix(8)).\(m.url.pathExtension.isEmpty ? "jpg" : m.url.pathExtension)")
                                        if (try? FileManager.default.copyItem(at: m.url, to: dst)) != nil { photoPath = dst.path } else { photoPath = m.url.path }
                                    }
                                    photo = nil
                                }
                            }
                        if photoPath != nil { Button { photoPath = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.borderless) }
                        Spacer()
                        Button("Guardar") {
                            let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                            Ideas.upsert(Idea(text: t.isEmpty ? "Ideia da foto" : t, profile: studio.activeProfile, image: photoPath))
                            draft = ""; photoPath = nil; list = Ideas.all()
                        }
                        .buttonStyle(.borderless).bold()
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && photoPath == nil)
                    }
                }
                Section("Ideias (\(list.count))") {
                    if list.isEmpty { Text("Nenhuma ainda. Guarde aqui o que vier na cabeça.").foregroundStyle(.secondary) }
                    ForEach(list) { i in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top) {
                                if let ip = i.image, let ui = UIImage(contentsOfFile: ip) { Image(uiImage: ui).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 8)) }
                                VStack(alignment: .leading) {
                                    Text(i.text).strikethrough(i.used)
                                    Text(i.created.formatted(date: .abbreviated, time: .omitted) + (i.profile.isEmpty ? "" : " · \(i.profile)")).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            HStack(spacing: 14) {
                                Button("Roteiro com IA") { mark(i); dismiss(); onScript(i.text) }
                                Button("Teleprompter") { mark(i); dismiss(); onRecord(i.text) }
                                Button("Agendar") { schedule = i }
                            }.font(.caption).buttonStyle(.borderless)
                        }
                    }
                    .onDelete { idx in for k in idx { Ideas.delete(list[k].id) }; list = Ideas.all() }
                }
            }
            .navigationTitle("Ideias").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
            .sheet(item: $schedule) { i in AgendaEditor(post: PlannedPost(date: Date().addingTimeInterval(86400), profile: i.profile, title: i.text), presets: studio.presets.map(\.name)) }
        }
    }
    private func mark(_ i: Idea) { var x = i; x.used = true; Ideas.upsert(x) }
}

/// calendário de posts
struct AgendaSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var list = Agenda.all()
    @State private var editing: PlannedPost?
    var body: some View {
        NavigationStack {
            List {
                let groups = Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.date) }
                if list.isEmpty { Text("Nada planejado. Toque em + para marcar um post; o iPhone avisa no horário.").foregroundStyle(.secondary) }
                ForEach(groups.keys.sorted(), id: \.self) { day in
                    Section(day.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                        ForEach(groups[day] ?? []) { p in
                            HStack {
                                Button { var x = p; x.done.toggle(); Agenda.upsert(x); list = Agenda.all() } label: { Image(systemName: p.done ? "checkmark.circle.fill" : "circle").foregroundStyle(p.done ? .green : .secondary) }.buttonStyle(.borderless)
                                VStack(alignment: .leading) {
                                    Text(p.title.isEmpty ? "Post" : p.title).strikethrough(p.done)
                                    Text(p.date.formatted(date: .omitted, time: .shortened) + (p.profile.isEmpty ? "" : " · \(p.profile)")).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { editing = p }
                        }
                        .onDelete { idx in let items = groups[day] ?? []; for k in idx { Agenda.delete(items[k].id) }; list = Agenda.all() }
                    }
                }
            }
            .navigationTitle("Agenda de posts").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button { editing = PlannedPost(date: Date().addingTimeInterval(3600), profile: studio.activeProfile, title: "") } label: { Image(systemName: "plus") } }
            }
            .sheet(item: $editing, onDismiss: { list = Agenda.all() }) { p in AgendaEditor(post: p, presets: studio.presets.map(\.name)) }
        }
    }
}

struct AgendaEditor: View {
    @State var post: PlannedPost
    let presets: [String]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("O que vai postar", text: $post.title, axis: .vertical)
                DatePicker("Quando", selection: $post.date)
                Picker("Perfil", selection: $post.profile) {
                    Text("Sem perfil").tag("")
                    ForEach(presets, id: \.self) { Text($0).tag($0) }
                    if !post.profile.isEmpty && !presets.contains(post.profile) { Text(post.profile).tag(post.profile) }
                }
                Toggle("Já postei", isOn: $post.done)
            }
            .navigationTitle("Post planejado").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salvar") { Agenda.upsert(post); dismiss() } }
            }
        }
    }
}

extension Color {
    init?(hexString: String) {
        var h = hexString.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self = Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hexString: String {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}

/// trilhas grátis (Openverse): busca, ouve antes e usa
struct FreeMusicSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [FreeTrack] = []
    @State private var loading = false
    @State private var message = ""
    @State private var playing: String?
    @State private var player: AVPlayer?
    @State private var saving: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Buscar (em inglês funciona melhor: lofi, piano...)", text: $query).submitLabel(.search).onSubmit { Task { await run(query) } }
                        Button("Buscar") { Task { await run(query) } }.disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || loading)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(FreeMusic.moods, id: \.0) { m in Button(m.1) { query = m.0; Task { await run(m.0) } }.buttonStyle(.bordered).font(.caption) } }
                    }
                } footer: { Text("Músicas com licença Creative Commons ou domínio público que permitem postar. Quando a licença pede (CC BY), coloque o crédito na legenda do post: ele aparece aqui depois que você escolher.") }
                if loading { HStack { ProgressView(); Text("Buscando…") } }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.orange) }
                ForEach(results) { t in
                    HStack(spacing: 10) {
                        Button { toggle(t) } label: { Image(systemName: playing == t.id ? "stop.circle.fill" : "play.circle.fill").font(.title2) }.buttonStyle(.plain)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.subheadline).lineLimit(1)
                            Text("\(t.creator) · \(t.duration > 0 ? String(format: "%d:%02d", Int(t.duration) / 60, Int(t.duration) % 60) : "?") · \(t.license)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if saving == t.id { ProgressView() } else { Button("Usar") { Task { await use(t) } }.buttonStyle(.borderedProminent).font(.caption) }
                    }
                }
            }
            .navigationTitle("Trilha grátis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { player?.pause(); dismiss() } } }
            .task { if results.isEmpty { query = FreeMusic.moodFor(style: studio.params.style); await run(query) } }
            .onDisappear { player?.pause() }
        }
    }

    private func run(_ q: String) async {
        loading = true; message = ""
        do {
            results = try await FreeMusic.search(q)
            if results.isEmpty { message = "Nada encontrado. Tente outra palavra (em inglês costuma achar mais)." }
        } catch { message = "Não consegui buscar: \(error.localizedDescription)" }
        loading = false
    }

    private func toggle(_ t: FreeTrack) {
        if playing == t.id { player?.pause(); playing = nil; return }
        guard let u = URL(string: t.url) else { return }
        AudioRoute.playback()
        player = AVPlayer(url: u); player?.play(); playing = t.id
    }

    private func use(_ t: FreeTrack) async {
        saving = t.id
        do {
            let path = try await FreeMusic.download(t)
            player?.pause(); playing = nil
            studio.params.musicPath = path; studio.params.music = true
            studio.params.musicCredit = t.credit
            dismiss()
        } catch { message = "Não consegui baixar esta trilha: \(error.localizedDescription)" }
        saving = nil
    }
}

/// Ajustes: bancos de imagens e IA externa (as chaves ficam só neste iPhone).
struct SettingsView: View {
    @ObservedObject var s = IrixSettings.shared
    var onRestore: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var testResult = ""
    @State private var testing = false
    @State private var pickFolder = false
    @State private var photosOn = PhotoLibrarySource.enabled
    @State private var albumSel = PhotoLibrarySource.albumId ?? ""
    @State private var albums: [(id: String, title: String)] = []
    @State private var photoMsg = ""
    @State private var indexing = false

    private func indexNow(full: Bool = false) async {
        indexing = true
        photoMsg = "Lendo a galeria…"
        var last = (indexed: 0, total: 0), prev = -1
        repeat {
            prev = last.indexed
            last = await PhotoLibrarySource.updateIndex(budget: 400) { n, t in Task { @MainActor in photoMsg = "Lendo a galeria… \(n) de \(t)" } }
        } while full && last.indexed < last.total && last.indexed > prev
        photoMsg = "\(last.0) de \(last.1) itens prontos para B-roll"
        indexing = false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("B-roll (bancos de imagens)") {
                    TextField("Chave Pixabay (vídeos)", text: $s.pixabayKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Chave Pexels (opcional)", text: $s.pexelsKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Chave Unsplash (fotos)", text: $s.unsplashKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Chave Coverr (vídeos)", text: $s.coverrKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Chave GIPHY (GIFs e reações)", text: $s.giphyKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Toggle("NASA (espaço e planetas, sem chave)", isOn: $s.nasaOn)
                    Toggle("Usar fotos do Openverse (sem chave)", isOn: $s.openverseOn)
                    HStack {
                        Text(LocalLibrarySource.saved().map { "Sua pasta de clipes: \($0.folder.lastPathComponent)" } ?? "Sua pasta de clipes: nenhuma").font(.callout)
                        Spacer()
                        Button("Escolher") { pickFolder = true }
                    }
                    Toggle("Usar fotos e vídeos do iPhone como B-roll", isOn: Binding(get: { photosOn }, set: { on in
                        Task {
                            let ok = on ? await PhotoLibrarySource.requestAccess() : true
                            if !ok { photoMsg = "Sem acesso às Fotos. Libere em Ajustes do iPhone → Apps → Editto → Fotos → Acesso total."; return }
                            photosOn = on; UserDefaults.standard.set(on, forKey: PhotoLibrarySource.enabledKey)
                            if on { albums = PhotoLibrarySource.albums(); await indexNow() }
                        }
                    }))
                    if photosOn {
                        Picker("De onde", selection: Binding(get: { albumSel }, set: { albumSel = $0; UserDefaults.standard.set($0.isEmpty ? nil : $0, forKey: PhotoLibrarySource.albumKey); Task { await indexNow() } })) {
                            Text("Toda a galeria").tag("")
                            ForEach(albums, id: \.id) { Text($0.title).tag($0.id) }
                        }
                        HStack {
                            Text(photoMsg).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button(indexing ? "Lendo…" : "Ler a galeria agora") { Task { await indexNow(full: true) } }.disabled(indexing)
                        }
                        Text("A leitura acontece só no iPhone (nada é enviado). O Editto reconhece o que aparece em cada foto ou vídeo e usa quando combina com a fala. Dica: crie um álbum \"B-roll\" com as suas cenas e escolha ele acima.").font(.caption2)
                    } else if !photoMsg.isEmpty { Text(photoMsg).font(.caption).foregroundStyle(.orange) }
                    Text("Chaves grátis: coverr.co/developers e developers.giphy.com. Ordem: sua pasta → suas Fotos → vídeos (Pixabay, Pexels, Coverr, NASA, GIPHY) → fotos (Unsplash, Openverse). Foto só entra quando nenhum vídeo é relevante. Na sua pasta, o nome do arquivo descreve o clipe (ex.: cigarro_quebrado.mp4).").font(.caption2)
                }
                BackupSection(onRestore: onRestore)
                Section("Ajuda") {
                    NavigationLink { ReportForm() } label: { Label("Algo deu errado? Gerar relatório", systemImage: "ladybug") }
                    Text("Siri e Atalhos: diga \"Gravar no Editto\" ou \"Nova ideia no Editto\". No app Atalhos você pode pôr esses atalhos na Tela de Início ou no botão de Ação.").font(.caption2).foregroundStyle(.secondary)
                }
                Section {
                    RawSaveToggle()
                } header: { Text("Gravação") } footer: { Text("Quando você grava pelo Editto, o vídeo original vai para o álbum \"Editto · Gravações\" nas Fotos, antes de qualquer corte.") }
                Section("Legendas") {
                    NavigationLink { VocabularyView() } label: { Label("Dicionário de correções (\(Vocabulary.all().count))", systemImage: "character.book.closed") }
                }
                Section("Revisor") {
                    Toggle("Revisão completa (re-transcreve o vídeo final e corrige sozinho)", isOn: $s.qaAuto)
                }
                Section("IA integrada (grátis)") {
                    Picker("Usar", selection: $s.llmProvider) {
                        Text("Gemini → Groq → iPhone (automática)").tag("auto"); Text("Anthropic").tag("anthropic"); Text("Nenhuma").tag("none")
                    }
                    if s.llmProvider == "auto" {
                        SecureField("Chave do Gemini (AIza…)", text: $s.geminiKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Link("Pegar a chave grátis do Gemini (aistudio.google.com/apikey)", destination: URL(string: "https://aistudio.google.com/apikey")!).font(.caption)
                        SecureField("Chave do Groq (gsk_…)", text: $s.groqKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Link("Pegar a chave grátis do Groq (console.groq.com/keys)", destination: URL(string: "https://console.groq.com/keys")!).font(.caption)
                        Text("O Editto usa o Gemini primeiro. Se ele falhar (limite grátis do dia, fora do ar ou chave recusada), troca sozinho para o Groq, sem você fazer nada. Com só uma das chaves, usa só ela.").font(.caption2)
                    }
                    if s.llmProvider == "anthropic" {
                        SecureField("Chave (sk-ant-…)", text: $s.llmKey)
                        TextField("Modelo", text: $s.llmModel).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Text("A chave vem de console.anthropic.com (API Keys). É paga à parte.").font(.caption2)
                    }
                    if s.llmProvider != "none" {
                        Toggle("Usar também a IA do iPhone (sem internet e sem limite)", isOn: $s.appleAI)
                        Text("IA do iPhone: \(LLMClient.appleStatus). Ela entra quando as outras falham ou acabam (ou sozinha, se você não tiver chaves). É mais simples que Gemini e Groq, mas funciona sem sinal.").font(.caption2)
                        Button(testing ? "Testando…" : "Testar conexão") { Task { testing = true; testResult = await (s.llm?.test() ?? "Coloque pelo menos uma chave ou ligue a IA do iPhone."); testing = false } }.disabled(testing)
                        if !testResult.isEmpty { Text(testResult).font(.caption) }
                        if !LLMClient.lastUsed.isEmpty { Text("Última resposta: \(LLMClient.lastUsed)").font(.caption2).foregroundStyle(.secondary) }
                        Text("Com a IA ligada: o chat entende pedidos livres, a análise e as buscas de B-roll ficam mais certeiras e o texto do post é escrito pela IA. As chaves ficam só neste iPhone.").font(.caption2)
                    }
                }
            }
            .onAppear { if photosOn && PhotoLibrarySource.authorized { albums = PhotoLibrarySource.albums(); let ix = PhotoLibrarySource.loadIndex(); photoMsg = "\(ix.count) itens lidos" } }
            .fileImporter(isPresented: $pickFolder, allowedContentTypes: [.folder]) { r in if case .success(let u) = r { LocalLibrarySource.save(u) } }
            .navigationTitle("Ajustes")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
    }
}

struct RawSaveToggle: View {
    @AppStorage("salvar_bruto") private var on = true
    var body: some View { Toggle("Salvar a gravação inteira, sem cortes, nas Fotos", isOn: $on) }
}

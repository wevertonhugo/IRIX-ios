import SwiftUI

/// stories do momento: diz o que está fazendo e o Editto monta falas curtas para gravar com o teleprompter
struct StoriesSheet: View {
    @ObservedObject var studio: Studio
    var initialActivity = ""
    var initialMomentId = ""
    var onRecord: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var activity = ""
    @State private var detail = ""
    @AppStorage("stories_estilo") private var style = "bastidor"
    @AppStorage("stories_qtd") private var count = 3
    @State private var ideas: [StoryIdea] = []
    @State private var seed = 0
    @State private var busy = false
    @State private var msg = ""
    @State private var momentId = ""
    @State private var routine = StoryKit.routine()
    @State private var adding = false
    @State private var newTitle = ""
    @State private var newTime = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()

    @State private var showMore = false
    @State private var showHelp = false
    static let mainChips: [(String, String)] = [("Treino", "dumbbell.fill"), ("Trabalho", "briefcase.fill"), ("Refeição", "fork.knife"), ("Bastidores", "camera.aperture")]
    static let chipIcons: [String: String] = ["Treino": "dumbbell", "Café da manhã": "cup.and.saucer", "Refeição": "fork.knife", "Trabalho": "briefcase", "Atendimento": "stethoscope",
                                              "Bastidores": "movieclapper", "Estudando": "book", "Fim do dia": "moon.fill"]
    static let styleIcons: [String: String] = ["bastidor": "person.crop.rectangle.stack.fill", "dica": "lightbulb.fill", "pergunta": "bubble.left.and.bubble.right.fill", "reflexao": "sparkles"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("O que você está\nfazendo agora?", text: $activity, axis: .vertical)
                        .font(.title3).lineLimit(2...4)
                        .padding(18).frame(minHeight: 78, alignment: .topLeading)
                        .background(IX.card2, in: RoundedRectangle(cornerRadius: 18))
                    FlowLayout(spacing: 10) {
                        ForEach(StoryKit.chips, id: \.self) { c in
                            Button { activity = c; momentId = "" } label: {
                                HStack(spacing: 8) { Image(systemName: Self.chipIcons[c] ?? "circle"); Text(c) }
                                    .font(.subheadline).foregroundStyle(.white)
                                    .padding(.horizontal, 16).padding(.vertical, 10)
                                    .background(activity == c ? IX.purple.opacity(0.45) : IX.card2, in: Capsule())
                                    .overlay(Capsule().stroke(activity == c ? IX.violet : .clear, lineWidth: 1.5))
                            }.buttonStyle(.plain)
                        }
                    }
                    if showMore || !detail.isEmpty {
                        TextField("Detalhe (opcional, ex.: treino de perna)", text: $detail).padding(12).background(IX.card2, in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        Button { showMore = true } label: { Label("Adicionar detalhe", systemImage: "plus").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7)) }.buttonStyle(.plain)
                    }
                    Text("Estilo da sua história").font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.top, 4)
                    HStack(spacing: 10) {
                        ForEach(StoryKit.styles.prefix(3), id: \.id) { st in
                            Button { style = st.id } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: Self.styleIcons[st.id] ?? "sparkles").font(.title2).foregroundStyle(.white)
                                    Text(st.name).font(.caption.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity).frame(height: 104)
                                .background(style == st.id ? AnyShapeStyle(LinearGradient(colors: [IX.blue, IX.violet.opacity(0.8)], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(IX.card2), in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(style == st.id ? Color(red: 0.45, green: 0.55, blue: 1.0) : IX.stroke, lineWidth: style == st.id ? 2 : 1))
                                .overlay(alignment: .topTrailing) { if style == st.id { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(IX.gold).background(Circle().fill(.black)).offset(x: 6, y: -6) } }
                            }.buttonStyle(.plain)
                        }
                    }
                    Button {
                        if studio.settings.llm != nil { Task { await buildAI() } }
                        else { seed += 1; ideas = StoryKit.make(activity: activity, detail: detail, style: style, count: count, seed: seed) }
                    } label: { IXButton(title: busy ? "A IA está escrevendo…" : "Criar Stories", icon: "sparkles") }.buttonStyle(.plain).disabled(busy).padding(.top, 4)
                    Button { seed += 1; ideas = StoryKit.make(activity: activity, detail: detail, style: style, count: count, seed: seed) } label: {
                        Text("Sem IA, só eu").font(.footnote).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: .infinity)
                    }.buttonStyle(.plain)
                    Stepper("\(count) stories", value: $count, in: 1...5).foregroundStyle(.white).font(.subheadline)
                    if !msg.isEmpty { Text(msg).font(.caption).foregroundStyle(.orange) }

                    if !ideas.isEmpty {
                        Text("Seus stories").font(.headline).foregroundStyle(.white).padding(.top, 6)
                        ForEach($ideas) { $s in
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("Fala", text: $s.text, axis: .vertical).lineLimit(1...5)
                                if !s.sticker.isEmpty { Label(s.sticker, systemImage: "face.smiling").font(.caption).foregroundStyle(IX.orange) }
                                HStack {
                                    Button { go(s.text) } label: { Label("Gravar este", systemImage: "video.fill").font(.callout.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8).background(IX.grad, in: Capsule()).foregroundStyle(.white) }
                                    Button { UIPasteboard.general.string = s.text } label: { Image(systemName: "doc.on.doc").padding(8).background(IX.card2, in: Circle()) }
                                    Spacer()
                                    Button { ideas.removeAll { $0.id == s.id } } label: { Image(systemName: "trash").foregroundStyle(.white.opacity(0.6)) }
                                }.buttonStyle(.plain)
                            }.padding(14).background(IX.card, in: RoundedRectangle(cornerRadius: 16))
                        }
                        if ideas.count > 1 { Button { go(StoryKit.joined(ideas)) } label: { IXChip(icon: "rectangle.stack.badge.play", title: "Gravar todos de uma vez") }.buttonStyle(.plain) }
                    }

                    Text("Rotina de stories").font(.headline).foregroundStyle(.white).padding(.top, 10)
                    VStack(spacing: 0) {
                        if routine.isEmpty {
                            Button { StoryKit.saveRoutine(StoryKit.suggested); routine = StoryKit.routine() } label: { Label("Usar rotina sugerida", systemImage: "wand.and.stars").frame(maxWidth: .infinity, alignment: .leading).padding(14) }
                        }
                        ForEach(routine) { m in
                            HStack {
                                Button { activity = m.title; momentId = m.id } label: {
                                    HStack {
                                        Text(m.timeText).monospacedDigit().foregroundStyle(.secondary)
                                        Text(m.title).foregroundStyle(.white)
                                        if m.doneToday { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                    }
                                }.buttonStyle(.plain)
                                Spacer()
                                Toggle("", isOn: Binding(get: { m.on }, set: { v in var x = m; x.on = v; StoryKit.upsert(x); routine = StoryKit.routine() })).labelsHidden()
                                Button { StoryKit.delete(m.id); routine = StoryKit.routine() } label: { Image(systemName: "trash").font(.caption).foregroundStyle(.white.opacity(0.5)) }.buttonStyle(.plain)
                            }.padding(.horizontal, 14).padding(.vertical, 10)
                            Divider().overlay(IX.stroke)
                        }
                        if adding {
                            VStack(spacing: 8) {
                                TextField("Momento (ex.: Treino)", text: $newTitle).padding(10).background(IX.card2, in: RoundedRectangle(cornerRadius: 10))
                                DatePicker("Horário", selection: $newTime, displayedComponents: .hourAndMinute)
                                Button("Adicionar") {
                                    let c = Calendar.current.dateComponents([.hour, .minute], from: newTime)
                                    let t = newTitle.trimmingCharacters(in: .whitespaces)
                                    if !t.isEmpty { StoryKit.upsert(.init(title: t, hour: c.hour ?? 12, minute: c.minute ?? 0)); routine = StoryKit.routine() }
                                    newTitle = ""; adding = false
                                }.bold()
                            }.padding(14)
                        } else {
                            Button { adding = true } label: { Label("Novo horário", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading).padding(14) }
                        }
                    }
                    .background(IX.card, in: RoundedRectangle(cornerRadius: 16))
                    Text("O Editto avisa todo dia nos horários ligados. Tocando no aviso, esta tela abre com o momento preenchido.").font(.caption2).foregroundStyle(.secondary)
                }
                .padding()
            }
            .background(IX.bg)
            .navigationTitle("Stories do Momento")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(.white) } }
                ToolbarItem(placement: .primaryAction) { Button { showHelp = true } label: { Image(systemName: "questionmark.square").foregroundStyle(.white.opacity(0.8)) } }
            }
            .alert("Stories do momento", isPresented: $showHelp) { Button("OK") {} } message: {
                Text("Diga o que está fazendo, escolha o estilo e o Editto escreve falas curtas (uns 10 segundos cada) para você gravar no teleprompter. Depois ele edita como sempre.")
            }
            .onAppear {
                if !initialActivity.isEmpty { activity = initialActivity; momentId = initialMomentId }
            }
        }
    }

    private func go(_ text: String) {
        if !momentId.isEmpty { StoryKit.markDone(momentId) }
        dismiss(); onRecord(text)
    }

    private func buildAI() async {
        guard let llm = studio.settings.llm else { return }
        busy = true; msg = ""
        do {
            let r = try await StoryKit.ai(llm, activity: activity, detail: detail, style: style, count: count, profile: studio.activeProfile)
            if r.isEmpty { msg = "A IA não devolveu os stories. Tente de novo ou monte sem IA." } else { ideas = r }
        } catch { msg = error.localizedDescription }
        busy = false
    }
}

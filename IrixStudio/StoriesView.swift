import SwiftUI

/// stories do momento: diz o que está fazendo e o IRIX monta falas curtas para gravar com o teleprompter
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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("O que você está fazendo agora?", text: $activity)
                    FlowLayout(spacing: 6) {
                        ForEach(StoryKit.chips, id: \.self) { c in
                            Button(c) { activity = c; momentId = "" }
                                .font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                                .background(activity == c ? irixAccent : Color.white.opacity(0.1), in: Capsule()).foregroundStyle(.white)
                                .buttonStyle(.plain)
                        }
                    }
                    TextField("Detalhe (opcional, ex.: treino de perna)", text: $detail)
                } header: { Text("Agora") } footer: { Text("Dica: toque no microfone do teclado e fale, sem digitar.") }

                Section("Como") {
                    Picker("Estilo", selection: $style) { ForEach(StoryKit.styles, id: \.id) { Text($0.name).tag($0.id) } }
                    Text(StoryKit.styles.first { $0.id == style }?.hint ?? "").font(.caption).foregroundStyle(.secondary)
                    Stepper("\(count) stories", value: $count, in: 1...5)
                    if studio.settings.llm != nil {
                        Button { Task { await buildAI() } } label: { Label(busy ? "A IA está escrevendo…" : "Criar com IA", systemImage: "sparkles") }.bold().disabled(busy)
                    }
                    Button(ideas.isEmpty ? "Montar sem IA" : "Montar outro (sem IA)") { seed += 1; ideas = StoryKit.make(activity: activity, detail: detail, style: style, count: count, seed: seed) }
                    if !msg.isEmpty { Text(msg).font(.caption).foregroundStyle(.orange) }
                }

                if !ideas.isEmpty {
                    Section {
                        ForEach($ideas) { $s in
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("Fala", text: $s.text, axis: .vertical).lineLimit(1...5)
                                if !s.sticker.isEmpty { Label(s.sticker, systemImage: "face.smiling").font(.caption).foregroundStyle(irixAccent) }
                                HStack {
                                    Button { go(s.text) } label: { Label("Gravar este", systemImage: "video.fill") }.buttonStyle(.borderedProminent)
                                    Button { UIPasteboard.general.string = s.text } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.bordered)
                                }.font(.callout)
                            }.padding(.vertical, 4)
                        }
                        .onDelete { ideas.remove(atOffsets: $0) }
                        if ideas.count > 1 {
                            Button { go(StoryKit.joined(ideas)) } label: { Label("Gravar todos de uma vez", systemImage: "rectangle.stack.badge.play") }.bold()
                        }
                    } header: { Text("Seus stories") } footer: {
                        Text("Cada story tem até uns 10 segundos de fala. Depois de gravar, o IRIX edita como sempre (cortes, legendas e áudio). As figurinhas sugeridas você coloca no próprio Instagram.")
                    }
                }

                Section {
                    if routine.isEmpty {
                        Button { StoryKit.saveRoutine(StoryKit.suggested); routine = StoryKit.routine() } label: { Label("Usar rotina sugerida", systemImage: "wand.and.stars") }
                    }
                    ForEach(routine) { m in
                        HStack {
                            Button { activity = m.title; momentId = m.id } label: {
                                HStack {
                                    Text(m.timeText).monospacedDigit().foregroundStyle(.secondary)
                                    Text(m.title).foregroundStyle(.primary)
                                    if m.doneToday { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                }
                            }.buttonStyle(.plain)
                            Spacer()
                            Toggle("", isOn: Binding(get: { m.on }, set: { v in var x = m; x.on = v; StoryKit.upsert(x); routine = StoryKit.routine() })).labelsHidden()
                        }
                    }
                    .onDelete { idx in for i in idx { StoryKit.delete(routine[i].id) }; routine = StoryKit.routine() }
                    if adding {
                        TextField("Momento (ex.: Treino)", text: $newTitle)
                        DatePicker("Horário", selection: $newTime, displayedComponents: .hourAndMinute)
                        Button("Adicionar") {
                            let c = Calendar.current.dateComponents([.hour, .minute], from: newTime)
                            let t = newTitle.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty { StoryKit.upsert(.init(title: t, hour: c.hour ?? 12, minute: c.minute ?? 0)); routine = StoryKit.routine() }
                            newTitle = ""; adding = false
                        }.bold()
                    } else {
                        Button { adding = true } label: { Label("Novo horário", systemImage: "plus") }
                    }
                } header: { Text("Rotina de stories") } footer: {
                    Text("O IRIX avisa todo dia nos horários ligados. Tocando no aviso, esta tela já abre com o momento preenchido. O ✓ marca o que você já gravou hoje.")
                }
            }
            .navigationTitle("Stories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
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

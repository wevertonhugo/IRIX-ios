import SwiftUI
import UIKit
import PhotosUI
import AVKit
import UserNotifications

@main
struct IrixApp: App {
    init() {
        IrixLog.installCrashNote()
        VoiceKeys.shared.install()
        AudioRoute.playback(); AudioRoute.watch()
        let b = Bundle.main
        IrixLog.add("app aberto · v\(b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Updates.currentRun)) · \(IrixLog.deviceModel) · iOS \(UIDevice.current.systemVersion)")
    }
    var body: some Scene {
        WindowGroup { RootView().preferredColorScheme(.dark) }
    }
}

struct RootView: View {
    @State private var splash = true
    var body: some View {
        ZStack {
            ContentView()
            if splash { SplashView().transition(.opacity).zIndex(1) }
        }
        .task { try? await Task.sleep(nanoseconds: 1_500_000_000); withAnimation(.easeOut(duration: 0.4)) { splash = false } }
    }
}

/// avisos: no aviso de story, abre a tela de stories (sem delegate de app, com os métodos clássicos de callback)
final class IrixNotifications: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = IrixNotifications()
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let t = info["story"] as? String
        let id = info["story_id"] as? String ?? ""
        DispatchQueue.main.async {
            if let t {
                UserDefaults.standard.set(id, forKey: "abrir_stories_id")
                UserDefaults.standard.set(t, forKey: "abrir_stories")
            }
            completionHandler()
        }
    }
}

extension View {
    /// corta a cadeia de tipos do SwiftUI (telas com muitos modificadores podem estourar a pilha ao abrir)
    func erased() -> AnyView { AnyView(self) }
}

let irixAccent = Color(red: 0.55, green: 0.33, blue: 1.0)

struct ContentView: View {
    @StateObject private var studio = Studio()
    @State private var pick: PhotosPickerItem?
    @State private var showDecisions = false
    @State private var showSettings = false
    @State private var showCaptions = false
    @State private var showCanvas = false
    @State private var showFull = false
    @State private var showPost = false
    @State private var showCover = false
    @State private var showFormats = false
    @State private var showScript = false
    @State private var prompter: PrompterText?
    @State private var multi: [PhotosPickerItem] = []
    @State private var pendingMulti: [PhotosPickerItem] = []
    @State private var showMontage = false
    @State private var update: UpdateInfo?
    @State private var queueItems: [PhotosPickerItem] = []
    @State private var shareURL: URL?
    @State private var showTextEdit = false
    @State private var showCards = false
    @State private var showNarration = false
    @State private var showIdeas = false
    @State private var showAgenda = false
    @State private var askClips = false
    @State private var scriptTopic = ""
    @State private var showReport = false
    @State private var showCarousel = false
    @State private var guide = ""
    @AppStorage("abrir_teleprompter") private var openPrompterFlag = false
    @AppStorage("abrir_ideias") private var openIdeasFlag = false
    @AppStorage("abrir_stories") private var openStoriesFlag = ""
    @State private var showStories = false
    @State private var storyActivity = ""
    @State private var storyMoment = ""
    @State private var pendingHome: String?
    @State private var tab = 0
    @State private var showAllTools = false
    @State private var showEffects = false
    @State private var showBrollAI = false
    @State private var showReady = false
    @State private var needVideoMsg = false
    @State private var musicFocus = false
    @State private var showProfile = false
    @State private var pickFor: String?
    @State private var showNew = false
    @State private var pickGallery = false
    @State private var pickMany = false
    @State private var showEditorMore = false
    @State private var showSpeed = false
    @State private var showProfileFull = false
    @Environment(\.scenePhase) private var scenePhase
    struct PrompterText: Identifiable { let id = UUID(); let text: String }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    if let u = update { UpdateBanner(info: u) { update = nil } }
                    if let r = studio.interrupted, !studio.busy { interruptedBar(r) }
                    if studio.sourceURL == nil, let pid = pendingHome, !studio.busy {
                        Button { Task { await studio.openProject(pid); pendingHome = nil } } label: {
                            Label("Uma edição parou no meio. Toque para abrir o projeto e retomar.", systemImage: "exclamationmark.arrow.circlepath")
                                .font(.callout.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    if studio.sourceURL == nil {
                        switch tab {
                        case 1: videosTab
                        case 2: TemplatesTab(studio: studio, onTool: openTool)
                        case 3: MoreTab(studio: studio, openProjects: { tab = 1 }, openTemplates: { tab = 2 }, openSettings: { showSettings = true },
                                        openReport: { showReport = true }, openProfile: { showProfileFull = true })
                        default: homeTab
                        }
                    }
                    if studio.busy { processing }
                    if let v = studio.current, let player = studio.player, !studio.busy {
                        result(v, player)
                        if studio.liveTl != nil || !studio.liveRedo.isEmpty { liveBar }
                        ChatPanel(studio: studio)
                        BrollPanel(studio: studio, v: v)
                        ReviewPanel(v: v)
                    }
                    if studio.prepared && !studio.busy {
                        EditorOptions(studio: studio)
                        Button {
                            Task { await studio.createVersion() }
                        } label: {
                            Label(studio.versions.isEmpty ? "Editar vídeo" : "Criar nova versão com estas opções", systemImage: "wand.and.stars")
                                .font(.headline).frame(maxWidth: .infinity).padding()
                                .background(irixAccent, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.white)
                        }
                    }
                    if studio.sourceURL != nil && !studio.busy { pickButton(title: "Trocar vídeo", primary: false) }
                    if let msg = studio.errorMessage {
                        VStack(spacing: 8) {
                            Text(msg).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                            Button { showReport = true } label: { Label("Algo deu errado? Gerar relatório", systemImage: "ladybug") }.font(.caption)
                        }
                        .padding().frame(maxWidth: .infinity).background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding()
            }
            .background(IX.bg.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { if studio.sourceURL == nil { tabBar } }
            .toolbar(.hidden, for: .navigationBar)
            .task {
                IrixLog.add("tela inicial pronta")
                if UNUserNotificationCenter.current().delegate == nil { UNUserNotificationCenter.current().delegate = IrixNotifications.shared }
                pendingHome = Studio.projectWithPendingRender()
                update = await Updates.check()
            }
            .onChange(of: scenePhase) { _, ph in
                guard ph == .active else { return }
                if openPrompterFlag { openPrompterFlag = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { prompter = PrompterText(text: "") } }
                if openIdeasFlag { openIdeasFlag = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showIdeas = true } }
                openStoriesIfAsked()
                if studio.resumeOnActive && !studio.busy { Task { await studio.resumeInterrupted() } }
                if studio.sourceURL == nil { pendingHome = Studio.projectWithPendingRender() }
            }
            .erased()
            .sheet(isPresented: $showSettings) { SettingsView(onRestore: { studio.refreshProjects() }) }
            .sheet(isPresented: $showPost) { PostTextSheet(studio: studio) }
            .sheet(isPresented: $showTextEdit) { TextEditSheet(studio: studio) }
            .sheet(isPresented: $showCards) { CardsEditSheet(studio: studio) }
            .sheet(isPresented: $showNarration) { NarrationSheet(studio: studio) }
            .sheet(isPresented: $showReport) { ReportSheet(studio: studio) }
            .sheet(isPresented: $showCarousel) { CarouselSheet(studio: studio) }
            .sheet(isPresented: $showAgenda) { AgendaSheet(studio: studio) }
            .sheet(isPresented: $showIdeas) {
                IdeasSheet(studio: studio,
                           onRecord: { t in DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { prompter = PrompterText(text: t) } },
                           onScript: { t in scriptTopic = t; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showScript = true } })
            }
            .confirmationDialog("Quantos Reels tirar deste vídeo? Cada um vira uma versão.", isPresented: $askClips, titleVisibility: .visible) {
                ForEach([3, 4, 5], id: \.self) { n in Button("\(n) Reels") { Task { await studio.makeClips(count: n) } } }
            }
            .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) { if let u = shareURL { ActivitySheet(items: [u]) } }
            .erased()
            .sheet(isPresented: $showCover) { CoverSheet(studio: studio) }
            .sheet(isPresented: $showAllTools) { AllToolsSheet(onPick: { k in
                showAllTools = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { openTool(k) }
            }) }
            .sheet(isPresented: $showEffects) { EffectsGallerySheet(studio: studio, onCards: { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showCards = true } }) }
            .sheet(isPresented: Binding(get: { pickFor != nil }, set: { if !$0 { pickFor = nil } })) {
                ProjectPickSheet(studio: studio, title: pickFor == "carrossel" ? "Carrossel de qual vídeo?" : "B-roll em qual vídeo?") { id in
                    let what = pickFor
                    pickFor = nil
                    Task {
                        await studio.openProject(id)
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        if what == "carrossel" { showCarousel = true } else { showBrollAI = true }
                    }
                }
            }
            .photosPicker(isPresented: $pickGallery, selection: $pick, matching: .videos, photoLibrary: .shared())
            .photosPicker(isPresented: $pickMany, selection: $multi, maxSelectionCount: 40, selectionBehavior: .ordered, matching: .videos, photoLibrary: .shared())
            .sheet(isPresented: $showProfileFull) { ProfileView(studio: studio, openSettings: { showSettings = true }, openReport: { showReport = true }) }
            .sheet(isPresented: $showEditorMore) { editorMoreSheet }
            .confirmationDialog("Velocidade do vídeo", isPresented: $showSpeed, titleVisibility: .visible) {
                ForEach([1.0, 1.1, 1.2, 1.25, 1.5], id: \.self) { x in
                    Button(x == 1 ? "Normal (1×)" : String(format: "%g×", x)) { studio.screenEdit(String(format: "velocidade %g×", x)) { $0.speed = x }; studio.live { _ in } }
                }
            }
            .sheet(isPresented: $showProfile) { ProfileView(studio: studio, openSettings: { showSettings = true }, openReport: { showReport = true }) }
            .sheet(isPresented: $musicFocus) { NavigationStack { ScrollView { EditorOptions(studio: studio).padding() }.background(IX.bg).navigationTitle("Música, som e opções").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Aplicar") { musicFocus = false; Task { await studio.createVersion() } } }; ToolbarItem(placement: .cancellationAction) { Button("Fechar") { musicFocus = false } } } } }
            .sheet(isPresented: $showBrollAI) { BrollSearchSheet(studio: studio) }
            .sheet(isPresented: $showReady) { VideoReadySheet(studio: studio, onShare: { u in showReady = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shareURL = u } }, onEdit: { showReady = false }) }
            .sheet(isPresented: $showStories) { StoriesSheet(studio: studio, initialActivity: storyActivity, initialMomentId: storyMoment) { txt in DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { prompter = PrompterText(text: txt) } } }
            .onChange(of: openStoriesFlag) { _, _ in openStoriesIfAsked() }
            .sheet(isPresented: $showScript) { ScriptSheet(studio: studio, initialTopic: scriptTopic) { txt in DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { prompter = PrompterText(text: txt) } } }
            .fullScreenCover(item: $prompter) { pt in TeleprompterView(studio: studio, script: pt.text) }
            .confirmationDialog("Criar o mesmo vídeo em outro formato (vira uma versão nova)", isPresented: $showFormats, titleVisibility: .visible) {
                Button("4:5 Feed") { Task { await studio.exportFormats([.portrait]) } }
                Button("1:1 Quadrado") { Task { await studio.exportFormats([.square]) } }
                Button("4:5 e 1:1") { Task { await studio.exportFormats([.portrait, .square]) } }
                Button("16:9 YouTube") { Task { await studio.exportFormats([.horizontal]) } }
                Button("9:16 Reels") { Task { await studio.exportFormats([.vertical]) } }
            }
            .fullScreenCover(isPresented: $showCanvas) { if let v = studio.current { PositionCanvas(studio: studio, v: v) } }
            .fullScreenCover(isPresented: $showCaptions) { if let v = studio.current { CaptionEditor(studio: studio, v: v) } }
        }
        .tint(irixAccent)
        .onChange(of: pick) { _, item in Task { await studio.load(item) } }
        .onChange(of: queueItems) { _, items in guard !items.isEmpty else { return }; let its = items; queueItems = []; Task { await studio.processQueue(its) } }
        .onChange(of: multi) { _, items in
            guard !items.isEmpty else { return }
            let its = items; multi = []
            if its.count >= 2 { pendingMulti = its; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showMontage = true } }
            else { Task { await studio.mergeAndLoad(its) } }
        }
        .sheet(isPresented: $showMontage) {
            MontageSheet(count: pendingMulti.count, onMontage: { o in let its = pendingMulti; pendingMulti = []; Task { await studio.montage(its, o) } },
                         onJoin: { let its = pendingMulti; pendingMulti = []; Task { await studio.mergeAndLoad(its) } })
        }
    }

    /// edição que parou no meio
    private func interruptedBar(_ r: PendingRender) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("A edição parou no meio", systemImage: "exclamationmark.arrow.circlepath").font(.callout.weight(.semibold)).foregroundStyle(.orange)
            Text("Motivo: \(r.reason). Nada do que estava pronto se perdeu; retomar refaz essa edição com as mesmas escolhas.").font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { Task { await studio.resumeInterrupted() } } label: { Label("Retomar", systemImage: "play.fill").frame(maxWidth: .infinity).padding(8).background(Color.orange.opacity(0.3), in: RoundedRectangle(cornerRadius: 10)) }
                Button { studio.clearRender() } label: { Text("Descartar").padding(8).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10)) }
            }.font(.caption.weight(.semibold))
            Text("Dica: durante a edição a tela não apaga sozinha. Se for sair do app, o iPhone dá um tempo extra, mas pode pausar edições longas; ao voltar, ela retoma sozinha.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }

    /// edição ao vivo: as mexidas já estão tocando no player; o vídeo final só é gerado ao salvar
    private var liveBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if studio.liveUpdating { ProgressView().controlSize(.small) } else { Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.green) }
                Text(studio.liveUpdating ? "Atualizando a prévia…" : "Prévia ao vivo · \(studio.liveCount) mudança(s) ainda não salvas").font(.callout.weight(.semibold))
            }
            Text("O que você mexer na timeline, nas legendas ou no ✥ Posicionar aparece aqui na hora. O vídeo final só é gerado quando você tocar em Salvar.").font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { studio.undoLive() } label: { Label("Desfazer", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity).padding(8).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10)) }.disabled(studio.liveUndo.isEmpty)
                Button { studio.redoLive() } label: { Label("Refazer", systemImage: "arrow.uturn.forward").frame(maxWidth: .infinity).padding(8).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10)) }.disabled(studio.liveRedo.isEmpty)
            }.font(.caption.weight(.semibold))
            HStack(spacing: 10) {
                Button { Task { await studio.saveLive() } } label: { Label("Salvar vídeo", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity).padding(10).background(irixAccent, in: RoundedRectangle(cornerRadius: 10)).foregroundStyle(.white) }
                Button(role: .destructive) { studio.discardLive() } label: { Label("Descartar tudo", systemImage: "trash").frame(maxWidth: .infinity).padding(10).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10)) }
            }.font(.callout.weight(.semibold))
        }
        .padding(12)
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }

    private func openFull(_ player: AVPlayer) {
        showFull = true
        FullScreenPlayer.present(player) { showFull = false }
    }

    private var header: some View {
        Group {
            if studio.sourceURL == nil {
                if tab == 0 || tab == 3 {
                    HStack(spacing: 14) {
                        IXLogo(size: 26)
                        Spacer()
                        if tab == 0 {
                            Button { tab = 3 } label: { Image(systemName: "crown.fill").font(.subheadline).foregroundStyle(IX.gold).frame(width: 36, height: 36).background(IX.card2, in: Circle()) }
                            Button { showSettings = true } label: { Image(systemName: "gearshape.fill").font(.title3).foregroundStyle(.white.opacity(0.85)) }
                        } else {
                            HStack(spacing: 4) { Image(systemName: "crown.fill"); Text("Premium") }.font(.caption.weight(.bold)).foregroundStyle(IX.gold)
                                .padding(.horizontal, 10).padding(.vertical, 6).background(IX.gold.opacity(0.15), in: Capsule())
                        }
                    }
                }
            } else {
                IXTopBar(title: studio.busy ? "Editando" : "Editor", back: { if !studio.busy { studio.closeProject(); tab = 0 } }) {
                    if studio.current != nil && !studio.busy {
                        Button { Task { await studio.saveToPhotos(); showReady = true } } label: { IXGold(title: "Exportar", full: false) }
                    } else {
                        Button { showSettings = true } label: { Image(systemName: "gearshape").font(.title3).foregroundStyle(.white) }
                    }
                }
                .padding(.horizontal, -12)
            }
        }
    }

    // MARK: tela inicial (mockup Editto)
    private var homeTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { showNew = true } label: {
                HStack(spacing: 18) {
                    Image(systemName: "plus").font(.system(size: 30, weight: .regular)).foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Novo Projeto").font(.title3.weight(.semibold)).foregroundStyle(.white)
                        Text("Comece do zero ou com IA").font(.caption).foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer()
                }
                .padding(.horizontal, 24).frame(height: 92)
                .background(IX.grad, in: RoundedRectangle(cornerRadius: 22))
                .shadow(color: IX.violet.opacity(0.35), radius: 14, y: 6)
            }.buttonStyle(.plain)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                Button { scriptTopic = ""; showScript = true } label: { homeTile("sparkles", "Roteiro\ncom IA", IX.violet) }
                Button { storyActivity = ""; storyMoment = ""; showStories = true } label: { homeTile("bolt.fill", "Stories do\nMomento", IX.gold) }
                Button { tab = 1 } label: { homeTile("folder.fill", "Meus\nProjetos", Color(red: 0.25, green: 0.6, blue: 1.0)) }
                Button { showIdeas = true } label: { homeTile("lightbulb", "Ideias", IX.gold) }
            }.buttonStyle(.plain)
            HStack {
                Text("Projetos Recentes").font(.headline).foregroundStyle(.white)
                Spacer()
                Button { tab = 1 } label: { HStack(spacing: 2) { Text("Ver todos"); Image(systemName: "chevron.right") }.font(.caption).foregroundStyle(.white.opacity(0.7)) }
            }.padding(.top, 6)
            if studio.projects.isEmpty {
                Text("Seus vídeos editados aparecem aqui. Toque em Novo Projeto para começar.").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(studio.projects.prefix(10)) { p in
                            Button { Task { await studio.openProject(p.id) } } label: { recentCard(p) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if needVideoMsg { Text("Carrossel e B-roll usam um vídeo editado: crie um vídeo primeiro.").font(.caption).foregroundStyle(.secondary) }
        }
        .confirmationDialog("Novo projeto", isPresented: $showNew, titleVisibility: .visible) {
            Button("Gravar com teleprompter") { prompter = PrompterText(text: "") }
            Button("Escolher vídeo da galeria") { pickGallery = true }
            Button("Roteiro com IA") { scriptTopic = ""; showScript = true }
            Button("Vídeo narrado (áudio + imagens)") { showNarration = true }
            Button("Vários vídeos (montagem do dia)") { pickMany = true }
        }
    }

    private func homeTile(_ icon: String, _ title: String, _ color: Color) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 26, weight: .semibold)).foregroundStyle(color)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
        }
        .frame(maxWidth: .infinity).frame(height: 102)
        .background(IX.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(IX.stroke))
    }

    private func recentCard(_ p: ProjectSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let ui = UIImage(contentsOfFile: p.thumb.path) { Image(uiImage: ui).resizable().scaledToFill() }
                    else { LinearGradient(colors: [IX.card2, IX.card], startPoint: .top, endPoint: .bottom).overlay(Image(systemName: "film").foregroundStyle(.secondary)) }
                }
                .frame(width: 150, height: 92).clipped()
                Text(String(format: "%02d:%02d", Int(p.duration) / 60, Int(p.duration) % 60)).font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6)).padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(p.title).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            Text(Self.when(p.updated)).font(.caption2).foregroundStyle(.white.opacity(0.5))
        }
        .frame(width: 150)
    }

    static func when(_ d: Date) -> String {
        let cal = Calendar.current
        let h = d.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(d) { return "Hoje • \(h)" }
        if cal.isDateInYesterday(d) { return "Ontem • \(h)" }
        return d.formatted(.dateTime.day().month(.abbreviated)) + " • " + h
    }

    private func openTool(_ k: String) {
        switch k {
        case "narrado": showNarration = true
        case "ideias": showIdeas = true
        case "agenda": showAgenda = true
        case "teleprompter": prompter = PrompterText(text: "")
        case "roteiro": scriptTopic = ""; showScript = true
        case "stories": storyActivity = ""; storyMoment = ""; showStories = true
        case "galeria": pickGallery = true
        case "juntar": pickMany = true
        case "carrossel": if studio.projects.isEmpty { tab = 0; needVideoMsg = true } else { pickFor = "carrossel" }
        case "broll": if studio.projects.isEmpty { tab = 0; needVideoMsg = true } else { pickFor = "broll" }
        default: tab = 1
        }
    }

    private var videosTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Biblioteca").font(.title2.weight(.bold)).foregroundStyle(.white)
            Text("Seus projetos. Abra um vídeo para editar, montar o carrossel ou trocar o B-roll.").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                PhotosPicker(selection: $multi, maxSelectionCount: 40, selectionBehavior: .ordered, matching: .videos, photoLibrary: .shared()) { IXChip(icon: "square.stack.3d.up", title: "Juntar vídeos") }
                PhotosPicker(selection: $queueItems, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .videos, photoLibrary: .shared()) { IXChip(icon: "list.number", title: "Fila de vídeos") }
            }.buttonStyle(.plain)
            ProjectsList(studio: studio)
            if studio.projects.isEmpty { Text("Nenhum vídeo ainda.").foregroundStyle(.secondary) }
        }
    }

    private var tabBar: some View {
        HStack {
            tabItem(0, "house.fill", "Início") { tab = 0 }
            tabItem(1, "square.on.square", "Biblioteca") { tab = 1 }
            tabItem(2, "square.grid.2x2", "Templates") { tab = 2 }
            tabItem(3, "ellipsis", "Mais") { tab = 3 }
        }
        .padding(.top, 10).padding(.bottom, 2)
        .background(IX.bg.opacity(0.97).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(IX.stroke).frame(height: 1) }
    }
    private func tabItem(_ k: Int, _ icon: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 4) { Image(systemName: icon).font(.system(size: 19, weight: k == 3 ? .bold : .regular)); Text(title).font(.system(size: 10, weight: .medium)) }
                .foregroundStyle(tab == k ? IX.gold : Color.white.opacity(0.55))
                .frame(maxWidth: .infinity)
        }
    }

    private func openStoriesIfAsked() {
        guard !openStoriesFlag.isEmpty, !studio.busy else { return }
        storyActivity = openStoriesFlag == "-" ? "" : openStoriesFlag
        storyMoment = UserDefaults.standard.string(forKey: "abrir_stories_id") ?? ""
        openStoriesFlag = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showStories = true }
    }

    private func tile(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 6) { Image(systemName: icon).font(.title2); Text(title).font(.caption.weight(.semibold)) }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.white)
    }

    private func pickButton(title: String, primary: Bool) -> some View {
        PhotosPicker(selection: $pick, matching: .videos, photoLibrary: .shared()) {
            Label(title, systemImage: "video.badge.plus").font(.headline).frame(maxWidth: .infinity).padding()
                .background(primary ? irixAccent : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.white)
        }
    }

    private var processing: some View {
        VStack(spacing: 12) {
            ProgressView(value: studio.progress).tint(irixAccent)
            Text(studio.stage).font(.headline).multilineTextAlignment(.center)
            Text("Pode sair do app: o Editto avisa quando terminar. Em vídeos longos, deixar aberto é mais seguro.").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.vertical, 24)
    }

    /// play, tempo e tela cheia; tira de quadros; ferramentas (mockup Editto)
    private func editorControls(_ v: VersionInfo, _ player: AVPlayer) -> some View {
        VStack(spacing: 14) {
            HStack {
                Button { if player.rate > 0 { player.pause() } else { player.play() } } label: {
                    TimelineView(.periodic(from: .now, by: 0.3)) { _ in Image(systemName: player.rate > 0 ? "pause.fill" : "play.fill").font(.title2).foregroundStyle(.white).frame(width: 36) }
                }
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    let cur = max(0, player.currentTime().seconds)
                    Text(String(format: "%02d:%02d", Int(cur) / 60, Int(cur) % 60)).foregroundStyle(.white)
                    + Text(String(format: " / %02d:%02d", Int(v.duration) / 60, Int(v.duration) % 60)).foregroundStyle(.white.opacity(0.5))
                }
                .font(.subheadline.monospacedDigit().weight(.semibold))
                Spacer()
                Button { openFull(player) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.title3).foregroundStyle(.white).frame(width: 36) }
            }
            FilmStrip(url: v.url, player: player, duration: v.duration)
            HStack(spacing: 10) {
                bigTool("textformat", "Legenda", [IX.blue, IX.violet]) { studio.player?.pause(); showCaptions = true }
                bigTool("face.smiling.inverse", "Figurinha", [IX.gold, IX.orange]) { studio.player?.pause(); showCards = true }
                bigTool("music.note", "Música", [IX.pink, IX.violet]) { studio.player?.pause(); musicFocus = true }
                bigTool("sparkles", "Efeitos", [IX.violet, IX.blue]) { studio.player?.pause(); showEffects = true }
            }
            HStack {
                smallTool("scissors", "Cortar") { studio.player?.pause(); showTextEdit = true }
                smallTool("slider.horizontal.3", "Ajustar") { studio.player?.pause(); showCanvas = true }
                smallTool("gauge.with.needle", "Velocidade") { showSpeed = true }
                smallTool("ellipsis", "Mais") { studio.player?.pause(); showEditorMore = true }
            }
            TimelineEditor(studio: studio, v: v).padding(.horizontal, -16)
        }
    }
    private func bigTool(_ icon: String, _ title: String, _ colors: [Color], _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 24, weight: .bold)).foregroundStyle(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity).frame(height: 70)
            .background(IX.card2, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
    private func smallTool(_ icon: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 6) { Image(systemName: icon).font(.system(size: 20)); Text(title).font(.system(size: 11, weight: .medium)) }
                .foregroundStyle(.white).frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }

    /// tudo o que não cabe na barra do editor
    private var editorMoreSheet: some View {
        NavigationStack {
            List {
                Section("Editar") {
                    moreRow("text.badge.minus", "Editar pelo texto e traduzir legendas") { showTextEdit = true }
                    moreRow("captions.bubble", "Estilo e opções das legendas") { musicFocus = true }
                    moreRow("rectangle.on.rectangle.angled", "Cartões animados") { showCards = true }
                    moreRow("photo.stack", "B-roll com IA") { showBrollAI = true }
                    moreRow("move.3d", "Posicionar e enquadrar") { showCanvas = true }
                }
                Section("Criar a partir deste vídeo") {
                    moreRow("rectangle.stack", "Carrossel com os melhores momentos") { showCarousel = true }
                    if (studio.tr?.duration ?? 0) > 75 { moreRow("scissors.badge.ellipsis", "Vários Reels (melhores trechos)") { askClips = true } }
                    moreRow("photo.on.rectangle", "Capa") { showCover = true }
                    moreRow("text.quote", "Texto do post") { showPost = true }
                    moreRow("aspectratio", "Outros formatos (4:5, 1:1, 16:9)") { showFormats = true }
                }
                Section("Ver e enviar") {
                    moreRow(guide.isEmpty ? "rectangle.dashed" : "rectangle.inset.filled", guide.isEmpty ? "Mostrar áreas cobertas pelo Instagram" : "Esconder áreas cobertas") { guide = guide.isEmpty ? "instagram" : "" }
                    moreRow("square.and.arrow.up", "Compartilhar") { Task { if let u = await studio.deliverableURL() { shareURL = u } } }
                    moreRow("square.and.arrow.down", studio.savedToPhotos ? "Já salvo nas Fotos" : "Salvar nas Fotos") { Task { await studio.saveToPhotos() } }
                }
            }
            .scrollContentBackground(.hidden).background(IX.bg)
            .navigationTitle("Mais").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { showEditorMore = false } label: { Image(systemName: "xmark") } } }
        }
        .presentationDetents([.medium, .large])
    }
    private func moreRow(_ icon: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button {
            showEditorMore = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { act() }
        } label: { Label(title, systemImage: icon).foregroundStyle(.white) }
    }

    private func result(_ v: VersionInfo, _ player: AVPlayer) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if studio.versions.count > 1 {
                Picker("Versão", selection: Binding(get: { studio.currentId ?? v.id }, set: { studio.select($0) })) {
                    ForEach(studio.versions) { Text($0.id).tag($0.id) }
                }.pickerStyle(.segmented)
            }
            PlayerView(player: showFull ? nil : player)
                .aspectRatio(CGFloat(v.timeline.width) / CGFloat(v.timeline.height), contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 440)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay { if !guide.isEmpty { SafeAreaGuide(platform: guide).allowsHitTesting(false) } }
            editorControls(v, player)
            DisclosureGroup("Decisões do diretor (\(v.decisions.count)) · \(v.id)", isExpanded: $showDecisions) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(v.summary).font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(v.decisions.enumerated()), id: \.offset) { _, d in
                        HStack(alignment: .top, spacing: 6) {
                            Text(Director.fmtTime(d.start)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                            Text(d.reason).font(.caption)
                        }
                    }
                }.padding(.top, 6)
            }
            .font(.footnote).tint(.white.opacity(0.7))
        }
    }
}

// MARK: - opções (mesmos controles do Editto do Windows)
/// player com tela cheia e velocidade (0.5x a 3x; só muda a reprodução)
struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer?
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.speeds = FullScreenPlayer.speeds
        vc.allowsPictureInPicturePlayback = false
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) { if vc.player !== player { vc.player = player } }
}

/// tela cheia de verdade: o player do sistema apresentado por cima de tudo (com velocidade e botão de fechar)
final class ClosingPlayerController: AVPlayerViewController {
    var onClose: (() -> Void)?
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil { onClose?(); onClose = nil }
    }
}

enum FullScreenPlayer {
    static let speeds = [0.5, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0].map { AVPlaybackSpeed(rate: Float($0), localizedName: String(format: "%gx", $0)) }
    @MainActor static func present(_ player: AVPlayer, onClose: @escaping () -> Void) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.first as? UIWindowScene,
              var top = scene.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene.windows.first?.rootViewController else { onClose(); return }
        while let p = top.presentedViewController { top = p }
        let vc = ClosingPlayerController()
        vc.onClose = onClose
        vc.speeds = speeds
        vc.allowsPictureInPicturePlayback = false
        vc.modalPresentationStyle = .fullScreen
        vc.videoGravity = .resizeAspect
        // solta o player da miniatura antes, para o vídeo não ficar preto
        DispatchQueue.main.async {
            vc.player = player
            top.present(vc, animated: true) { player.play() }
        }
    }
}

struct EditorOptions: View {
    @ObservedObject var studio: Studio
    @State private var colorPreview: UIImage?
    @State private var eqPreset = "natural"
    @State private var hookQuery = ""
    @State private var hookMatches: [Studio.HookMatch] = []
    @State private var hookSearched = false
    @State private var showCaptionGallery = false

    private var p: Binding<EditParams> { $studio.params }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Color.clear.frame(height: 0).sheet(isPresented: $showCaptionGallery) { CaptionGallerySheet(studio: studio) }
            if !studio.analysisNote.isEmpty { Text(studio.analysisNote).font(.caption).foregroundStyle(.secondary) }
            group("Predefinições") { PresetsBar(studio: studio) }
            group("Estilo") {
                Picker("Estilo", selection: p.style) {
                    Text("A Cinematográfica").tag("A"); Text("B Dinâmica").tag("B"); Text("C Natural").tag("C")
                }.pickerStyle(.segmented)
                Stepper("Intensidade: \(studio.params.intensity)", value: p.intensity, in: -2...2)
                Stepper("Ritmo de cortes: \(studio.params.cutDensity)", value: p.cutDensity, in: -2...2)
                Button {
                    var q = studio.params
                    q.style = "B"; q.broll = "on"; q.brollLayout = "topo"; q.brollRhythm = "palavra"; q.brollCards = true
                    q.captions = true; q.captionStyle = "minima"; q.sfx = "on"; q.sfxPack = "viral"; q.captionKeywords = true; q.captionEmojis = true
                    if q.hookMode == "off" { q.hookMode = "teaser" }
                    studio.params = q
                } label: { Label("Estilo viral: imagens no topo a cada palavra", systemImage: "sparkles").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                Text("Liga de uma vez: B-roll em faixa no topo com degradê, uma imagem por palavra-chave com cartões de palavra 3D, legenda mínima em minúsculas e efeitos virais. Depois toque em criar a versão.").font(.caption2).foregroundStyle(.secondary)
            }
            group("Formato e duração") {
                Picker("Formato", selection: p.aspect) { ForEach(Aspect.allCases) { Text($0.label).tag($0) } }
                Picker("Duração alvo", selection: Binding(get: { studio.params.targetDuration ?? 0 }, set: { studio.params.targetDuration = $0 == 0 ? nil : $0 })) {
                    Text("Livre").tag(0.0); ForEach([15.0, 30, 45, 60, 90], id: \.self) { Text("\(Int($0)) s").tag($0) }
                }
                Toggle("Pode cortar frases para caber", isOn: p.allowDropForDuration)
            }
            group("Gancho") {
                Picker("Modo", selection: p.hookMode) { Text("Teaser").tag("teaser"); Text("Mover").tag("move"); Text("Sem gancho").tag("off") }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Escolher o gancho digitando").font(.caption.weight(.semibold))
                    HStack {
                        TextField("Digite parte da frase que você falou", text: $hookQuery).textFieldStyle(.roundedBorder).submitLabel(.search)
                            .onSubmit { hookMatches = studio.findHook(hookQuery); hookSearched = true }
                        Button("Buscar") { hookMatches = studio.findHook(hookQuery); hookSearched = true }.disabled(hookQuery.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if hookSearched && hookMatches.isEmpty { Text("Não achei esse trecho na fala. Tente com outras palavras que você disse.").font(.caption2).foregroundStyle(.orange) }
                    ForEach(hookMatches) { m in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\"\(m.text)\"").font(.caption)
                                Text(String(format: "em %@ · %.0f%% parecido", Director.fmtTime(m.start), min(1, m.score) * 100)).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(studio.params.hookRange == [m.first, m.last] ? "✓" : "Usar") { studio.useHookRange(m) }.font(.caption.weight(.semibold))
                        }
                    }
                    if !studio.params.hookRangeText.isEmpty {
                        Text("Gancho escolhido: \"\(studio.params.hookRangeText)\". Só esse trecho abre o vídeo (modo Teaser).").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !studio.hooks.isEmpty {
                    Text("Ranking de ganchos").font(.caption.weight(.semibold))
                    ForEach(studio.hooks, id: \.sid) { h in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\"\(h.text)\"").font(.caption)
                                Text(String(format: "%.2f · ", h.score) + h.reasons.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(studio.params.hookSid == h.sid ? "✓" : "Usar") { studio.useHook(h.sid) }.font(.caption.weight(.semibold))
                        }
                    }
                    if studio.params.hookSid != nil { Button("Voltar ao gancho automático") { studio.params.hookSid = nil; studio.params.hookRange = nil; studio.params.hookRangeText = "" }.font(.caption) }
                }
                Toggle("Texto do gancho na tela", isOn: p.hookTitle)
                if studio.params.hookTitle {
                    Picker("Visual", selection: p.hookTitleStyle) { ForEach(HookTitle.styles, id: \.0) { Text($0.1).tag($0.0) } }
                    HStack {
                        ColorPicker("Cor da caixa (livre)", selection: hexBinding(p.hookTitleBg, fallback: .yellow), supportsOpacity: false)
                        if !studio.params.hookTitleBg.isEmpty { Button("Do visual") { studio.params.hookTitleBg = "" }.font(.caption) }
                    }
                    HStack {
                        ColorPicker("Cor das letras (livre)", selection: hexBinding(p.hookTitleFg, fallback: .black), supportsOpacity: false)
                        if !studio.params.hookTitleFg.isEmpty { Button("Do visual") { studio.params.hookTitleFg = "" }.font(.caption) }
                    }
                    Picker("Duração", selection: p.hookTitleDur) { Text("Durante o gancho").tag("gancho"); Text("3 s").tag("3s"); Text("5 s").tag("5s"); Text("Vídeo todo").tag("video") }
                    TextField("Texto (vazio = gerado da frase do gancho)", text: p.hookTitleText).textFieldStyle(.roundedBorder)
                }
            }
            group("Legendas") {
                Toggle("Legendas", isOn: p.captions)
                if studio.params.captions {
                    Picker("Estilo", selection: p.captionStyle) {
                        Text("Karaokê (padrão)").tag("auto"); Text("Karaokê").tag("karaoke"); Text("Moderna").tag("moderna"); Text("Mínima (minúsculas)").tag("minima"); Text("Diário (pequena)").tag("diario"); Text("Clássica").tag("classica"); Text("Elegante").tag("elegante"); Text("Impacto").tag("impacto"); Text("Caixa").tag("caixa")
                        ForEach(CaptionRenderer.templateOrder, id: \.self) { id in Text(CaptionRenderer.templates[id]?.name ?? id).tag(id) }
                    }
                    Button { showCaptionGallery = true } label: { Label("Ver os estilos de legenda", systemImage: "square.grid.2x2") }
                    Toggle("Legenda no topo durante o gancho", isOn: p.hookCaptionTop)
                    Picker("Fonte", selection: p.captionFont) { Text("Do estilo").tag(""); ForEach(CaptionRenderer.fontNames, id: \.self) { Text($0).tag($0) } }
                    Picker("Destaque", selection: p.captionHighlight) {
                        ForEach(["amarelo", "verde", "rosa", "roxo", "ciano", "laranja", "branco"], id: \.self) { Text($0.capitalized).tag($0) }
                        if studio.params.captionHighlight.hasPrefix("#") { Text("Personalizada").tag(studio.params.captionHighlight) }
                    }
                    ColorPicker("Cor do destaque (livre)", selection: hexBinding(p.captionHighlight, fallback: .yellow), supportsOpacity: false)
                    HStack {
                        ColorPicker("Cor das letras", selection: hexBinding(p.captionColor, fallback: .white), supportsOpacity: false)
                        if !studio.params.captionColor.isEmpty { Button("Padrão") { studio.params.captionColor = "" }.font(.caption) }
                    }
                    if CaptionRenderer.templates[studio.params.captionStyle] != nil {
                        HStack {
                            ColorPicker("Cor do fundo da legenda", selection: hexBinding(p.captionBoxColor, fallback: .black), supportsOpacity: false)
                            if !studio.params.captionBoxColor.isEmpty { Button("Do modelo") { studio.params.captionBoxColor = "" }.font(.caption) }
                        }
                    }
                    Picker("Formato das letras", selection: p.captionCase) { Text("Do estilo").tag("auto"); Text("MAIÚSCULAS").tag("upper"); Text("Normal").tag("normal"); Text("minúsculas").tag("lower") }
                    slider("Tamanho", p.captionScale, 0.6...1.6, fmt: "%.0f%%", mult: 100)
                    slider("Posição (− sobe, + desce)", p.captionOffset, -0.25...0.25, fmt: "%+.2f")
                    Toggle("Emojis que combinam com a fala (💪 💰 ⚠️)", isOn: p.captionEmojis)
                    Toggle("Palavras importantes em outra cor", isOn: p.captionKeywords)
                    if studio.params.captionKeywords {
                        HStack {
                            ColorPicker("Cor das palavras importantes", selection: hexBinding(p.captionKeyColor, fallback: .green), supportsOpacity: false)
                            if !studio.params.captionKeyColor.isEmpty { Button("Automática") { studio.params.captionKeyColor = "" }.font(.caption) }
                        }
                    }
                }
            }
            group("Cortes") {
                Picker("O que cortar", selection: p.cutMode) { Text("Edição completa").tag("auto"); Text("Vídeo inteiro (só silêncios)").tag("inteiro") }.pickerStyle(.segmented)
                if studio.params.cutMode == "inteiro" {
                    Text("Toda a fala fica, na ordem em que você gravou. Saem só os silêncios (e as tentativas erradas, se marcar abaixo).").font(.caption2).foregroundStyle(.secondary)
                    Toggle("Escolher a melhor parte quando eu errar a gravação", isOn: Binding(get: { studio.params.retakesStrict }, set: { studio.params.retakesStrict = $0; if $0 { studio.params.forceKeep = [] } }))
                    Toggle("Pausas bem curtas", isOn: Binding(get: { studio.params.silenceMode == "curto" }, set: { studio.params.silenceMode = $0 ? "curto" : "auto" }))
                } else {
                Toggle("Escolher a melhor parte quando eu errar a gravação", isOn: Binding(get: { studio.params.retakesStrict }, set: { studio.params.retakesStrict = $0; if $0 { studio.params.forceKeep = [] } }))
                Toggle("Remover vícios de linguagem e repetições (ãh, tipo, né, frases refeitas)", isOn: Binding(get: { studio.params.removeFillers == true }, set: { studio.params.removeFillers = $0 ? true : nil }))
                Toggle("Pausas bem curtas", isOn: Binding(get: { studio.params.silenceMode == "curto" }, set: { studio.params.silenceMode = $0 ? "curto" : "auto" }))
                Toggle("Preservar a pausa antes da frase final", isOn: p.keepPauseBeforeFinal)
                Toggle("Destacar a frase final", isOn: p.highlightFinal)
                Text("Com as duas opções desligadas, nenhuma palavra sai: o Editto corta só as pausas. \"Escolher a melhor parte\" tira as regravações; \"Remover vícios\" tira também ãh, hum, tipo, né e frases refeitas.").font(.caption2).foregroundStyle(.secondary)
                }
            }
            group("Imagem e cor") {
                Toggle("Seguir o rosto (recorte, zoom e legenda)", isOn: p.faceTracking)
                Toggle("Correção automática de cor", isOn: p.colorCorrect)
                Picker("Visual", selection: p.grade) { Text("Do estilo").tag("auto"); Text("Cinematográfico").tag("cinematic"); Text("Vivo").tag("vivid"); Text("Neutro").tag("neutral"); Text("Preto e branco").tag("bw") }
                slider("Brilho", p.brightness, -0.2...0.2, fmt: "%+.2f")
                slider("Contraste", p.contrast, 0.7...1.4, fmt: "%.2f")
                slider("Saturação", p.saturation, 0...2, fmt: "%.2f")
                slider("Temperatura (fria ↔ quente)", p.temperature, -1...1, fmt: "%+.2f")
                Button("Prévia da cor (quadro atual, sem renderizar)") { Task { colorPreview = await studio.previewColor() } }.font(.callout)
                if let img = colorPreview { Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 260).clipShape(RoundedRectangle(cornerRadius: 10)) }
            }
            group("Áudio") {
                Picker("Redução de ruído", selection: p.denoise) { Text("Desligada").tag("off"); Text("Leve").tag("leve"); Text("Forte").tag("forte") }
                Picker("Redução de vento", selection: p.wind) { Text("Automática").tag("auto"); Text("Ligada").tag("on"); Text("Desligada").tag("off") }.pickerStyle(.segmented)
                Text("Automática: o Editto liga sozinho quando percebe vento no microfone (gravação na rua, parque, praia).").font(.caption2).foregroundStyle(.secondary)
                slider("Volume da voz", p.voiceGainDb, -6...6, fmt: "%+.1f dB")
                Picker("Equalizador", selection: Binding(get: { eqPreset }, set: { k in eqPreset = k; if let v = AudioEngine.eqPresets.first(where: { $0.0 == k }) { studio.params.eqBands = v.2 } })) {
                    ForEach(AudioEngine.eqPresets, id: \.0) { Text($0.1).tag($0.0) }
                    Text("Personalizado").tag("personalizado")
                }
                Button("▶ Ouvir 6 s com esta equalização") { Task { await studio.previewEQ() } }.font(.callout)
                ForEach(0..<5, id: \.self) { i in
                    slider("\(AudioEngine.eqBands[i].0) \(Int(AudioEngine.eqBands[i].1)) Hz",
                           Binding(get: { studio.params.eqBands[i] }, set: { studio.params.eqBands[i] = $0; eqPreset = "personalizado" }), -12...12, fmt: "%+.0f dB")
                }
            }
            group("B-roll, mídias, logo e trilha") { MediaOptions(studio: studio) }
            group("Fundo, velocidade, ritmo e tela final") { FinishOptions(studio: studio) }
            group("Reagir, barra de progresso, figurinhas e transições") { ExtrasOptions(studio: studio) }
            group("Efeitos sonoros") {
                Picker("Efeitos", selection: p.sfx) { Text("Automático").tag("auto"); Text("Ligados").tag("on"); Text("Desligados").tag("off") }.pickerStyle(.segmented)
                Picker("Pacote", selection: p.sfxPack) { Text("Do estilo").tag("auto"); Text("Suave").tag("suave"); Text("Viral").tag("viral") }.pickerStyle(.segmented)
                Text(SFXPlanner.pack(studio.params) == "viral" ? "Viral: boom de meme nas frases de impacto, caixa registradora quando fala de dinheiro, notificação em perguntas, arranhão de disco no \"mas...\", obturador nas fotos, teclado no texto do gancho, glitch nos cortes." : "Suave: sopros nas transições, pop nos itens de lista, subida antes do final.").font(.caption2).foregroundStyle(.secondary)
                Stepper("Quantidade: \(["menos", "normal", "mais"][studio.params.sfxAmount + 1])", value: p.sfxAmount, in: -1...1)
                Text("Para pôr um efeito num ponto exato: na timeline, mova o cursor e toque em Efeito.").font(.caption2).foregroundStyle(.secondary)
                slider("Volume dos efeitos", p.sfxLevelDb, -30...(-6), fmt: "%.0f dB")
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, fmt: String, mult: Double = 1) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(label).font(.subheadline); Spacer(); Text(String(format: fmt, value.wrappedValue * mult)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            Slider(value: value, in: range)
        }
    }

    private func hexBinding(_ hex: Binding<String>, fallback: Color) -> Binding<Color> {
        Binding(get: {
            if let c = CaptionRenderer.color(hex: hex.wrappedValue) { return Color(c) }
            if let c = CaptionRenderer.highlights[hex.wrappedValue] { return Color(c) }
            return fallback
        }, set: { color in
            let ui = UIColor(color)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            ui.getRed(&r, green: &g, blue: &b, alpha: &a)
            hex.wrappedValue = String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
        })
    }
}

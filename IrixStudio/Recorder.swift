import SwiftUI
import AVFoundation
import PhotosUI

/// câmera frontal + microfone gravando em arquivo
final class RecorderModel: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "irix.camera")
    @Published var ready = false
    @Published var recording = false
    @Published var error: String?
    @Published var elapsed = 0.0
    @Published var finished: URL?
    @Published var front = true
    private var startDate: Date?

    func setup() {
        Task {
            let cam = await AVCaptureDevice.requestAccess(for: .video)
            let mic = await AVCaptureDevice.requestAccess(for: .audio)
            guard cam, mic else { await MainActor.run { self.error = "Sem acesso à câmera ou ao microfone. Libere em Ajustes do iPhone → Apps → IRIX." }; return }
            queue.async { self.configure() }
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .high
        session.inputs.forEach { session.removeInput($0) }
        if let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back), let inp = try? AVCaptureDeviceInput(device: dev), session.canAddInput(inp) {
            session.addInput(inp)
        }
        if let mic = AVCaptureDevice.default(for: .audio), let inp = try? AVCaptureDeviceInput(device: mic), session.canAddInput(inp) { session.addInput(inp) }
        if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
        if let c = output.connection(with: .video) {
            if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
            if c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = .standard }
        }
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        DispatchQueue.main.async { self.ready = true }
    }

    func flip() { front.toggle(); queue.async { self.configure() } }

    func start() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gravacao_\(UUID().uuidString.prefix(6)).mov")
        queue.async {
            guard !self.output.isRecording else { return }
            self.output.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async { self.recording = true; self.startDate = Date(); self.elapsed = 0 }
        }
    }
    func stop() { queue.async { if self.output.isRecording { self.output.stopRecording() } } }
    func tick() { if recording, let s = startDate { elapsed = Date().timeIntervalSince(s) } }
    func shutdown() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    func fileOutput(_ o: AVCaptureFileOutput, didFinishRecordingTo url: URL, from c: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.recording = false
            let ok = (error as NSError?).map { ($0.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false } ?? true
            if ok { self.finished = url } else { self.error = "A gravação falhou: \(error?.localizedDescription ?? "")" }
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class PV: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var pl: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> PV { let v = PV(); v.pl.session = session; v.pl.videoGravity = .resizeAspectFill; return v }
    func updateUIView(_ v: PV, context: Context) {}
}

/// gravar com teleprompter: o texto rola perto da câmera enquanto você fala
struct TeleprompterView: View {
    @ObservedObject var studio: Studio
    @State var script: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var rec = RecorderModel()
    @State private var speed = 40.0          // pontos por segundo
    @State private var fontSize = 30.0
    @State private var offset = 0.0
    @State private var scrolling = false
    @State private var countdown = 0
    @State private var editing = false
    @State private var textHeight = 0.0
    private let timer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if rec.ready { CameraPreview(session: rec.session).ignoresSafeArea() }
            VStack(spacing: 0) {
                // texto perto da câmera (topo), para o olhar ficar na lente
                ZStack(alignment: .top) {
                    Color.black.opacity(0.55)
                    Text(script.isEmpty ? "Toque em ✎ para escrever o que vai falar." : script)
                        .font(.system(size: fontSize, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(.horizontal, 18).padding(.top, 60)
                        .background(GeometryReader { g in Color.clear.onAppear { textHeight = g.size.height }.onChange(of: g.size.height) { _, h in textHeight = h } })
                        .offset(y: -offset)
                    LinearGradient(colors: [.black.opacity(0.9), .clear], startPoint: .top, endPoint: .bottom).frame(height: 40).allowsHitTesting(false)
                }
                .frame(height: UIScreen.main.bounds.height * 0.36)
                .clipped()
                .gesture(DragGesture().onChanged { g in offset = max(0, offset - g.translation.height / 8) })
                Spacer()
                if countdown > 0 { Text("\(countdown)").font(.system(size: 96, weight: .black)).foregroundStyle(.white).shadow(radius: 8) }
                Spacer()
                controls
            }
            if let e = rec.error { Text(e).padding().background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 12)).padding() }
        }
        .onAppear { rec.setup() }
        .onDisappear { rec.shutdown() }
        .onReceive(timer) { _ in
            rec.tick()
            if scrolling { offset = min(max(0, textHeight - 120), offset + speed / 30) }
        }
        .onChange(of: rec.finished) { _, url in
            guard let url else { return }
            dismiss()
            Task { await studio.loadFile(url) }
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                TextEditor(text: $script).padding()
                    .navigationTitle("Roteiro").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { editing = false } } }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "tortoise").foregroundStyle(.white)
                Slider(value: $speed, in: 10...120)
                Image(systemName: "hare").foregroundStyle(.white)
            }
            HStack {
                Image(systemName: "textformat.size.smaller").foregroundStyle(.white)
                Slider(value: $fontSize, in: 20...48)
                Image(systemName: "textformat.size.larger").foregroundStyle(.white)
            }
            HStack(spacing: 22) {
                Button { rec.stop(); dismiss() } label: { Image(systemName: "xmark").font(.title2).frame(width: 50, height: 50).background(.black.opacity(0.5), in: Circle()) }
                Button { editing = true } label: { Image(systemName: "pencil").font(.title2).frame(width: 50, height: 50).background(.black.opacity(0.5), in: Circle()) }.disabled(rec.recording)
                Button { record() } label: {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                        if rec.recording { RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30) } else { Circle().fill(.red).frame(width: 62, height: 62) }
                    }
                }.disabled(!rec.ready || countdown > 0)
                Button { offset = 0; scrolling = false } label: { Image(systemName: "arrow.up.to.line").font(.title2).frame(width: 50, height: 50).background(.black.opacity(0.5), in: Circle()) }
                Button { rec.flip() } label: { Image(systemName: "arrow.triangle.2.circlepath.camera").font(.title2).frame(width: 50, height: 50).background(.black.opacity(0.5), in: Circle()) }.disabled(rec.recording)
            }
            .foregroundStyle(.white)
            Text(rec.recording ? String(format: "● Gravando %d:%02d · toque para parar", Int(rec.elapsed) / 60, Int(rec.elapsed) % 60) : "Toque no botão vermelho: contagem de 3 s e o texto começa a rolar. Arraste o texto para ajustar.")
                .font(.caption).foregroundStyle(.white).multilineTextAlignment(.center)
        }
        .padding()
        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
    }

    private func record() {
        if rec.recording { scrolling = false; rec.stop(); return }
        countdown = 3
        Task {
            for k in stride(from: 3, to: 0, by: -1) { countdown = k; try? await Task.sleep(nanoseconds: 1_000_000_000) }
            countdown = 0
            rec.start()
            scrolling = true
        }
    }
}

/// criar o roteiro com modelos prontos (sem IA)
struct ScriptSheet: View {
    @ObservedObject var studio: Studio
    var onRecord: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var format = "dica"
    @State private var topic = ""
    @State private var audience = ""
    @State private var points = ""
    @State private var cta = 0
    @State private var seed = 0
    @State private var text = ""
    @State private var saved = ScriptBuilder.all()
    var body: some View {
        NavigationStack {
            Form {
                Section("Formato") {
                    Picker("Formato", selection: $format) { ForEach(ScriptBuilder.formats) { Text($0.name).tag($0.id) } }
                    Text(ScriptBuilder.formats.first { $0.id == format }?.hint ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Section("Sobre o quê") {
                    TextField("Tema (ex.: ozonioterapia, treino em jejum)", text: $topic)
                    TextField("Para quem (opcional, ex.: quem treina cedo)", text: $audience)
                    TextField("Seus pontos, um por linha", text: $points, axis: .vertical).lineLimit(3...8)
                    Picker("Final", selection: $cta) { ForEach(ScriptBuilder.ctas.indices, id: \.self) { Text(ScriptBuilder.ctas[$0]).tag($0) } }
                }
                Section {
                    Button("Montar roteiro") { build() }
                    if !text.isEmpty { Button("Outro gancho") { seed += 1; build() } }
                }
                if !text.isEmpty {
                    Section("Roteiro (pode editar)") {
                        TextEditor(text: $text).frame(minHeight: 220)
                        Button { ScriptBuilder.save(.init(id: UUID().uuidString, title: topic.isEmpty ? "Roteiro" : topic, text: text, date: Date())); saved = ScriptBuilder.all() } label: { Label("Guardar", systemImage: "tray.and.arrow.down") }
                        Button { dismiss(); onRecord(text) } label: { Label("Gravar com teleprompter", systemImage: "video.fill") }.bold()
                        Button { UIPasteboard.general.string = text } label: { Label("Copiar", systemImage: "doc.on.doc") }
                    }
                }
                if !saved.isEmpty {
                    Section("Roteiros guardados") {
                        ForEach(saved) { s in
                            Button { text = s.text; topic = s.title } label: { VStack(alignment: .leading) { Text(s.title).font(.subheadline); Text(s.date.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.secondary) } }
                        }
                        .onDelete { idx in for i in idx { ScriptBuilder.delete(saved[i].id) }; saved = ScriptBuilder.all() }
                    }
                }
            }
            .navigationTitle("Roteiro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
    }
    private func build() {
        text = ScriptBuilder.make(format: format, topic: topic, points: points.components(separatedBy: "\n"), audience: audience, cta: cta, seed: seed)
    }
}

/// capa do Reels: escolhe o quadro e o título
struct CoverSheet: View {
    @ObservedObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var options: [UIImage] = []
    @State private var times: [Double] = []
    @State private var sel = 0
    @State private var title = ""
    @State private var loading = true
    @State private var saved = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if loading { ProgressView("Escolhendo os melhores quadros…").padding() }
                    if options.indices.contains(sel) {
                        Image(uiImage: options[sel]).resizable().scaledToFit().frame(maxHeight: 420).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(options.indices, id: \.self) { k in
                            Image(uiImage: options[k]).resizable().scaledToFill().frame(width: 64, height: 114).clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(k == sel ? irixAccent : .clear, lineWidth: 3)).onTapGesture { sel = k }
                        } }
                    }
                    TextField("Título da capa", text: $title, axis: .vertical).textFieldStyle(.roundedBorder)
                    Button("Atualizar título") { Task { await build() } }.font(.callout)
                    HStack {
                        Button { Task { await save() } } label: { Label(saved ? "Salva nas Fotos" : "Salvar nas Fotos", systemImage: saved ? "checkmark" : "square.and.arrow.down").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                        if options.indices.contains(sel) { ShareLink(item: Image(uiImage: options[sel]), preview: SharePreview("Capa", image: Image(uiImage: options[sel]))) { Label("Enviar", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }.buttonStyle(.bordered) }
                    }
                    Text("No Instagram, ao postar o Reels, toque em Editar capa → Adicionar da galeria.").font(.caption2).foregroundStyle(.secondary)
                }.padding()
            }
            .navigationTitle("Capa do Reels").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
            .task { title = studio.coverTitle(); times = studio.coverTimes(); await build() }
        }
    }
    private func build() async {
        loading = true; saved = false
        var imgs: [UIImage] = []
        for t in times { if let i = await studio.coverImage(at: t, title: title) { imgs.append(i) } }
        options = imgs; sel = min(sel, max(0, imgs.count - 1)); loading = false
    }
    private func save() async {
        guard options.indices.contains(sel) else { return }
        let ok = await studio.saveImageToPhotos(options[sel])
        saved = ok
    }
}

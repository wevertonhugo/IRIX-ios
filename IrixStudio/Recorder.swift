import SwiftUI
import AVFoundation
import PhotosUI

struct CameraLayerView: UIViewRepresentable {
    let engine: CameraEngine
    let mirror: Bool
    func makeUIView(context: Context) -> CameraDisplayView { CameraDisplayView(engine.display) }
    func updateUIView(_ v: CameraDisplayView, context: Context) { v.transform = mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity }
}

enum Prompter {
    static let colors: [String] = ["#FFFFFF", "#000000", "#2F5BFF", "#D9D9D9", "#9E9E9E", "#F7D44C", "#EE7A2C", "#C62C22", "#B5245E", "#9B1DF2",
                                   "#B8E84A", "#5AC768", "#55BFA8", "#4FB3D0", "#EE5546", "#B9BBF1", "#5A1E9E", "#4A1259", "#0B1EB0", "#F08A4B"]
    static let gradients: [(String, String)] = [("#6CFFA0", "#6CE6FF"), ("#F7845E", "#F9C38A"), ("#9B4DFF", "#F062B0"), ("#3D8FB0", "#8ED0E8"),
                                                ("#2F5BFF", "#7FE3FF"), ("#F0447C", "#4FA8F0"), ("#F7B32B", "#FFF27A"), ("#F0386B", "#F59A3C")]
    static let fonts: [(String, String)] = [("sistema", "Padrão"), ("arredondada", "Arredondada"), ("serifada", "Serifada"), ("Anton", "Anton"), ("Inter Black", "Inter"), ("mono", "Mono")]
    static let filters: [(String, String)] = [("none", "Nenhum"), ("retro", "Retrô"), ("suave", "Suave"), ("cor", "Cor viva"), ("quente", "Quente"), ("pb", "P&B"),
                                              ("espelho", "Espelho"), ("grade", "Grade"), ("mosaico", "Mosaico"), ("pixel", "Pixel")]
    static func font(_ id: String, _ size: CGFloat) -> Font {
        switch id {
        case "arredondada": return .system(size: size, weight: .semibold, design: .rounded)
        case "serifada": return .system(size: size, weight: .semibold, design: .serif)
        case "mono": return .system(size: size, weight: .medium, design: .monospaced)
        case "sistema": return .system(size: size, weight: .semibold)
        default: return Font(CaptionRenderer.uiFont(id, size: size) as CTFont)
        }
    }
    static func color(_ hex: String) -> Color { Color(CaptionRenderer.color(hex: hex) ?? .white) }
    static func ci(_ hex: String) -> CIColor { CIColor(color: CaptionRenderer.color(hex: hex) ?? .white) }
}

/// gravar com teleprompter: texto (fonte, tamanho, cor, posição), enquadramento, fundo desfocado, cor/imagem de fundo,
/// filtros e rolagem automática ou pela voz. Os efeitos de câmera vão para o vídeo gravado.
struct TeleprompterView: View {
    @ObservedObject var studio: Studio
    @State var script: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var cam = CameraEngine()
    // texto
    @AppStorage("tp_font") private var fontId = "sistema"
    @AppStorage("tp_size") private var fontSize = 34.0
    @AppStorage("tp_color") private var textColor = "#FFFFFF"
    @AppStorage("tp_grad") private var textGrad = -1
    @AppStorage("tp_place") private var place = "direita"
    @AppStorage("tp_back") private var backdrop = 0.0
    @AppStorage("tp_speed") private var speed = 40.0
    @AppStorage("tp_scroll") private var scrollMode = "auto"
    // câmera
    @AppStorage("tp_zoom") private var zoom = 1.0
    @AppStorage("tp_bg") private var bgMode = "none"
    @AppStorage("tp_blur") private var blurAmt = 0.6
    @AppStorage("tp_bgcolor") private var bgColor = "#2F5BFF"
    @AppStorage("tp_bggrad") private var bgGrad = 0
    @AppStorage("tp_filter") private var filter = "none"
    @State private var bgImage: CIImage?
    @State private var bgPick: PhotosPickerItem?

    @State private var offset = 0.0
    @State private var scrolling = false
    @State private var countdown = 0
    @State private var editing = false
    @State private var textHeight = 1.0
    @State private var panel: String? = nil
    @State private var snapshot: [String: Any] = [:]
    @State private var pointer = 0
    @State private var elapsed = 0.0
    @State private var recStart: Date?
    private let timer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    private var tokens: [(String, Int)] {
        var out: [(String, Int)] = []
        var pos = 0
        for w in script.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            let r = script.range(of: w, range: script.index(script.startIndex, offsetBy: min(pos, script.count))..<script.endIndex)
            let at = r.map { script.distance(from: script.startIndex, to: $0.lowerBound) } ?? pos
            out.append((TextUtil.stripAccents(TextUtil.norm(String(w))), at)); pos = at + w.count
        }
        return out
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                if cam.ready { CameraLayerView(engine: cam, mirror: cam.front && filter != "espelho").ignoresSafeArea() }
                textLayer(geo.size)
                // nível do microfone
                VStack { Spacer()
                    Capsule().fill(Color.white.opacity(0.25)).frame(width: 6, height: 120)
                        .overlay(alignment: .bottom) { Capsule().fill(scrollMode == "voz" ? Color.green : Color.white).frame(width: 6, height: 120 * cam.level) }
                    Image(systemName: scrollMode == "voz" ? "mic.fill" : "mic").foregroundStyle(.white).padding(.top, 6)
                    Spacer().frame(height: geo.size.height * 0.32)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
                if countdown > 0 { Text("\(countdown)").font(.system(size: 110, weight: .black)).foregroundStyle(.white).shadow(radius: 10) }
                VStack { Spacer(); bottom }
                if let e = cam.error { VStack { Text(e).padding().background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 12)).padding(); Spacer() } }
            }
        }
        .onAppear { cam.setup(); applyLook() }
        .onDisappear { cam.shutdown() }
        .onReceive(timer) { _ in
            if let s = recStart { elapsed = Date().timeIntervalSince(s) }
            if scrolling && scrollMode == "auto" { offset = min(max(0, textHeight - fontSize * 3), offset + speed / 30) }
        }
        .onChange(of: cam.heard) { _, w in if scrollMode == "voz" { follow(w) } }
        .onChange(of: cam.finished) { _, url in
            guard let url else { return }
            dismiss()
            Task { await studio.loadFile(url) }
        }
        .onChange(of: bgPick) { _, it in
            Task {
                if let d = try? await it?.loadTransferable(type: Data.self), let ci = CIImage(data: d, options: [.applyOrientationProperty: true]) {
                    bgImage = ci; bgMode = "image"; applyLook()
                }
            }
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                TextEditor(text: $script).padding()
                    .navigationTitle("Texto do teleprompter").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { editing = false; pointer = 0; offset = 0 } } }
            }
        }
        .statusBarHidden()
    }

    // MARK: texto
    @ViewBuilder private func textLayer(_ size: CGSize) -> some View {
        let w: CGFloat = place == "topo" || place == "centro" ? size.width - 36 : size.width * 0.5
        let h: CGFloat = place == "topo" ? size.height * 0.36 : size.height * 0.5
        let x: CGFloat = place == "direita" ? size.width - w / 2 - 12 : place == "esquerda" ? w / 2 + 12 : size.width / 2
        let y: CGFloat = place == "centro" ? size.height * 0.45 : place == "topo" ? h / 2 + 50 : h / 2 + 90
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(backdrop))
            styledText
                .multilineTextAlignment(place == "direita" || place == "esquerda" ? .leading : .center)
                .frame(width: w - 16, alignment: place == "direita" || place == "esquerda" ? .leading : .center)
                .padding(.top, h * 0.3).padding(.bottom, h * 0.6)
                .background(GeometryReader { g in Color.clear.onAppear { textHeight = g.size.height }.onChange(of: g.size.height) { _, v in textHeight = v } })
                .offset(y: -offset)
                .frame(width: w, height: h, alignment: .top)
            // linha de leitura
            Rectangle().fill(irixAccent.opacity(0.7)).frame(width: 4, height: fontSize * 1.2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, h * 0.3 - fontSize * 0.1)
        }
        .frame(width: w, height: h)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { if scrollMode == "auto" { scrolling.toggle() } }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.85), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) {
            HStack(spacing: 10) {
                if !cam.recording { Button { editing = true } label: { Label("Editar", systemImage: "pencil") } }
                if scrollMode == "auto" {
                    Button { scrolling.toggle() } label: { Image(systemName: scrolling ? "pause.fill" : "play.fill") }
                    Button { speed = max(10, speed - 8) } label: { Image(systemName: "minus") }
                    Text("\(Int(speed))").monospacedDigit()
                    Button { speed = min(160, speed + 8) } label: { Image(systemName: "plus") }
                }
                Button { offset = 0; pointer = 0 } label: { Image(systemName: "arrow.up.to.line") }
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.55), in: Capsule()).offset(y: 24)
        }
        .position(x: x, y: y)
        .gesture(DragGesture().onChanged { g in offset = max(0, offset - g.translation.height / 10) })
    }

    @ViewBuilder private var styledText: some View {
        let t = Text(script.isEmpty ? "Toque em Editar para escrever o que vai falar." : script).font(Prompter.font(fontId, fontSize)).lineSpacing(fontSize * 0.12)
            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        if textGrad >= 0 && textGrad < Prompter.gradients.count {
            let g = Prompter.gradients[textGrad]
            t.foregroundStyle(LinearGradient(colors: [Prompter.color(g.0), Prompter.color(g.1)], startPoint: .leading, endPoint: .trailing)).shadow(color: .black.opacity(0.6), radius: 2)
        } else {
            t.foregroundStyle(Prompter.color(textColor)).shadow(color: .black.opacity(0.6), radius: 2)
        }
    }

    /// acompanha a fala: acha no roteiro as últimas palavras ditas e rola até elas
    private func follow(_ heard: [String]) {
        let hw = heard.map { TextUtil.stripAccents(TextUtil.norm($0)) }.filter { !$0.isEmpty }
        guard let last = hw.last else { return }
        let tk = tokens
        guard !tk.isEmpty else { return }
        var best: (Int, Int)? = nil
        for k in max(0, pointer - 3)..<min(tk.count, pointer + 40) where tk[k].0 == last {
            var sc = 1
            if hw.count > 1, k > 0, tk[k - 1].0 == hw[hw.count - 2] { sc += 1 }
            if hw.count > 2, k > 1, tk[k - 2].0 == hw[hw.count - 3] { sc += 1 }
            if sc >= 2 || last.count >= 6 { if best == nil || sc > best!.1 { best = (k, sc) } }
        }
        guard let (k, _) = best else { return }
        pointer = k + 1
        let frac = Double(tk[k].1) / Double(max(1, script.count))
        let h = UIScreen.main.bounds.height * (place == "topo" ? 0.36 : 0.5)
        let contentH = max(1, textHeight - h * 0.9)                        // altura só do texto (sem as margens)
        withAnimation(.easeOut(duration: 0.45)) { offset = max(0, frac * contentH - fontSize * 0.2) }
    }

    // MARK: controles
    private var bottom: some View {
        VStack(spacing: 10) {
            if let p = panel { panelView(p) }
            HStack(alignment: .center, spacing: 18) {
                round("xmark") { cam.stop(); dismiss() }
                Spacer()
                Button { record() } label: {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                        if cam.recording { RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30) } else { Circle().fill(.red).frame(width: 62, height: 62) }
                    }
                }.disabled(!cam.ready || countdown > 0)
                Spacer()
                round("arrow.triangle.2.circlepath.camera") { cam.flip() }.disabled(cam.recording)
            }
            if !cam.recording {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        tool("textformat", "Texto", "texto"); tool("arrow.up.left.and.arrow.down.right", "Enquadrar", "zoom")
                        tool("person.and.background.dotted", "Desfoque", "blur"); tool("paintpalette", "Fundo", "fundo")
                        tool("camera.filters", "Filtros", "filtros"); tool("text.line.first.and.arrowtriangle.forward", "Rolagem", "rolagem")
                    }.padding(.horizontal, 6)
                }
            } else {
                Text(String(format: "● Gravando %d:%02d · toque para parar", Int(elapsed) / 60, Int(elapsed) % 60)).font(.caption.weight(.semibold)).foregroundStyle(.white)
            }
        }
        .padding()
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private func round(_ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.title3).foregroundStyle(.white).frame(width: 50, height: 50).background(.black.opacity(0.5), in: Circle()) }
    }
    private func tool(_ icon: String, _ title: String, _ id: String) -> some View {
        Button { openPanel(id) } label: {
            VStack(spacing: 4) { Image(systemName: icon).font(.title3); Text(title).font(.caption2.weight(.semibold)) }
                .foregroundStyle(panel == id ? irixAccent : .white).frame(minWidth: 58)
        }
    }

    private func openPanel(_ id: String) {
        snapshot = ["fontId": fontId, "fontSize": fontSize, "textColor": textColor, "textGrad": textGrad, "place": place, "backdrop": backdrop, "speed": speed, "scrollMode": scrollMode,
                    "zoom": zoom, "bgMode": bgMode, "blurAmt": blurAmt, "bgColor": bgColor, "bgGrad": bgGrad, "filter": filter]
        panel = panel == id ? nil : id
    }
    private func cancelPanel() {
        fontId = snapshot["fontId"] as? String ?? fontId; fontSize = snapshot["fontSize"] as? Double ?? fontSize; textColor = snapshot["textColor"] as? String ?? textColor
        textGrad = snapshot["textGrad"] as? Int ?? textGrad; place = snapshot["place"] as? String ?? place; backdrop = snapshot["backdrop"] as? Double ?? backdrop
        speed = snapshot["speed"] as? Double ?? speed; scrollMode = snapshot["scrollMode"] as? String ?? scrollMode; zoom = snapshot["zoom"] as? Double ?? zoom
        bgMode = snapshot["bgMode"] as? String ?? bgMode; blurAmt = snapshot["blurAmt"] as? Double ?? blurAmt; bgColor = snapshot["bgColor"] as? String ?? bgColor
        bgGrad = snapshot["bgGrad"] as? Int ?? bgGrad; filter = snapshot["filter"] as? String ?? filter
        applyLook(); panel = nil
    }

    @ViewBuilder private func panelView(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { cancelPanel() } label: { Image(systemName: "xmark").frame(width: 40, height: 40).background(Color.white.opacity(0.15), in: Circle()) }
                Spacer()
                Text(["texto": "Texto", "zoom": "Enquadrar", "blur": "Desfoque do fundo", "fundo": "Fundo", "filtros": "Filtros", "rolagem": "Rolagem"][id] ?? "").font(.headline)
                Spacer()
                Button { panel = nil } label: { Image(systemName: "checkmark").frame(width: 40, height: 40).background(irixAccent, in: Circle()) }
            }
            switch id {
            case "texto":
                chips(Prompter.fonts.map { ($0.0, $0.1) }, selected: fontId) { fontId = $0 }
                HStack { Image(systemName: "textformat.size.smaller"); Slider(value: $fontSize, in: 18...60); Image(systemName: "textformat.size.larger") }
                colorRow(Prompter.colors, selected: textGrad < 0 ? textColor : "") { textColor = $0; textGrad = -1 }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(Prompter.gradients.indices, id: \.self) { k in
                        Circle().fill(LinearGradient(colors: [Prompter.color(Prompter.gradients[k].0), Prompter.color(Prompter.gradients[k].1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 34, height: 34).overlay(Circle().stroke(textGrad == k ? Color.white : .clear, lineWidth: 3)).onTapGesture { textGrad = k }
                    } }
                }
                chips([("topo", "Topo"), ("direita", "Direita"), ("esquerda", "Esquerda"), ("centro", "Centro")], selected: place) { place = $0 }
                HStack { Text("Fundo do texto").font(.caption); Slider(value: $backdrop, in: 0...0.8) }
            case "zoom":
                HStack { Text("1x").font(.caption); Slider(value: $zoom, in: 1...2.5) { _ in applyLook() }; Text("2,5x").font(.caption) }
                Button("Voltar ao normal") { zoom = 1; applyLook() }.font(.caption)
            case "blur":
                chips([("none", "Sem efeito"), ("blur", "Desfocar fundo")], selected: bgMode == "blur" ? "blur" : "none") { bgMode = $0; applyLook() }
                HStack { Text("Intensidade").font(.caption); Slider(value: $blurAmt, in: 0...1) { _ in if bgMode != "blur" { bgMode = "blur" }; applyLook() } }
            case "fundo":
                Text("Cor").font(.caption.weight(.semibold))
                colorRow(Prompter.colors, selected: bgMode == "color" ? bgColor : "") { bgColor = $0; bgMode = "color"; applyLook() }
                Text("Degradê").font(.caption.weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(Prompter.gradients.indices, id: \.self) { k in
                        Circle().fill(LinearGradient(colors: [Prompter.color(Prompter.gradients[k].0), Prompter.color(Prompter.gradients[k].1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 34, height: 34).overlay(Circle().stroke(bgMode == "gradient" && bgGrad == k ? Color.white : .clear, lineWidth: 3))
                            .onTapGesture { bgGrad = k; bgMode = "gradient"; applyLook() }
                    } }
                }
                HStack {
                    PhotosPicker(selection: $bgPick, matching: .images) { Label("Foto da galeria", systemImage: "photo") }.buttonStyle(.bordered)
                    Button("Sem fundo") { bgMode = "none"; applyLook() }.buttonStyle(.bordered)
                }
            case "filtros":
                chips(Prompter.filters.map { ($0.0, $0.1) }, selected: filter) { filter = $0; applyLook() }
            default:
                chips([("auto", "Automática"), ("voz", "Pela voz"), ("manual", "Manual")], selected: scrollMode) { m in
                    scrollMode = m
                    if m == "voz" { cam.startVoice() } else { cam.stopVoice() }
                }
                if scrollMode == "auto" { HStack { Image(systemName: "tortoise"); Slider(value: $speed, in: 10...120); Image(systemName: "hare") } }
                Text(scrollMode == "voz" ? "O texto acompanha o que você fala (reconhecimento no próprio iPhone)." : scrollMode == "manual" ? "Arraste o texto com o dedo." : "Rola sozinho na velocidade escolhida quando a gravação começa.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(Color(white: 0.12).opacity(0.95), in: RoundedRectangle(cornerRadius: 22))
    }

    private func chips(_ items: [(String, String)], selected: String, _ pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack { ForEach(items, id: \.0) { it in
                Button(it.1) { pick(it.0) }.font(.callout.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(selected == it.0 ? irixAccent : Color.white.opacity(0.12), in: Capsule()).foregroundStyle(.white)
            } }
        }
    }
    private func colorRow(_ hexes: [String], selected: String, _ pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack { ForEach(hexes, id: \.self) { h in
                Circle().fill(Prompter.color(h)).frame(width: 34, height: 34).overlay(Circle().stroke(selected == h ? irixAccent : Color.white.opacity(0.3), lineWidth: selected == h ? 3 : 1)).onTapGesture { pick(h) }
            } }
        }
    }

    private func applyLook() {
        var l = CameraEngine.Look()
        l.zoom = CGFloat(zoom); l.bg = bgMode; l.blur = blurAmt; l.color = Prompter.ci(bgColor)
        let g = Prompter.gradients[max(0, min(Prompter.gradients.count - 1, bgGrad))]
        l.gradient = (Prompter.ci(g.0), Prompter.ci(g.1))
        l.image = bgImage; if bgMode == "image" && bgImage == nil { l.bg = "none" }
        l.filter = filter
        cam.look = l
        if scrollMode == "voz" { cam.startVoice() }
    }

    private func record() {
        if cam.recording { scrolling = false; recStart = nil; cam.stop(); return }
        panel = nil
        countdown = 3
        Task {
            for k in stride(from: 3, to: 0, by: -1) { countdown = k; try? await Task.sleep(nanoseconds: 1_000_000_000) }
            countdown = 0
            cam.start()
            recStart = Date(); elapsed = 0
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

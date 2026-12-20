import SwiftUI
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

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
    /// a mesma fonte para desenhar e para medir onde cada palavra fica (assim a rolagem pela voz acerta a linha)
    static func uiFont(_ id: String, _ size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .semibold)
        switch id {
        case "arredondada": return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        case "serifada": return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        case "mono": return .monospacedSystemFont(ofSize: size, weight: .medium)
        case "sistema": return base
        default: return CaptionRenderer.uiFont(id, size: size)
        }
    }
    static func font(_ id: String, _ size: CGFloat) -> Font { Font(uiFont(id, size) as CTFont) }

    /// palavras do roteiro (normalizadas) e onde estão no texto
    static func words(_ text: String) -> [(String, NSRange)] {
        let ns = text as NSString
        guard let re = try? NSRegularExpression(pattern: "\\S+") else { return [] }
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let w = norm(ns.substring(with: m.range))
            return w.isEmpty ? nil : (w, m.range)
        }
    }
    static func norm(_ w: String) -> String {
        let n = TextUtil.stripAccents(TextUtil.norm(w)).replacingOccurrences(of: " ", with: "")
        let nums = ["1": "um", "2": "dois", "3": "tres", "4": "quatro", "5": "cinco", "6": "seis", "7": "sete", "8": "oito", "9": "nove", "10": "dez"]
        return nums[n] ?? n
    }
    /// parecidas o bastante (o reconhecimento erra letras, plural, conjugação)
    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if a.count >= 4 && b.count >= 4 && a.prefix(4) == b.prefix(4) && abs(a.count - b.count) <= 3 { return true }
        if a.count >= 5 && b.count >= 5 { return SeqMatch.ratio(a, b) >= 0.8 }
        return false
    }
    /// topo da linha de cada palavra, medido com o mesmo tipo de letra, largura e espaçamento da tela
    static func lineTops(_ text: String, font: UIFont, width: CGFloat, spacing: CGFloat, ranges: [NSRange]) -> [CGFloat] {
        guard width > 10 else { return ranges.map { _ in 0 } }
        let para = NSMutableParagraphStyle(); para.lineSpacing = spacing
        let storage = NSTextStorage(string: text, attributes: [.font: font, .paragraphStyle: para])
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude)); tc.lineFragmentPadding = 0
        lm.addTextContainer(tc); storage.addLayoutManager(lm); lm.ensureLayout(for: tc)
        return ranges.map { r in lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: r.location), effectiveRange: nil).minY }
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
    @AppStorage("tp_place") private var place = "baixo"
    @AppStorage("tp_layout_editto") private var layoutMigrated = false
    @State private var torch = false
    @State private var oldBrightness: CGFloat = -1
    @State private var showTools = false
    @AppStorage("camera_maos360") private var handCamOn = false
    @State private var galleryItem: PhotosPickerItem?
    @AppStorage("tp_back") private var backdrop = 0.0
    @AppStorage("tp_speed") private var speed = 40.0
    @AppStorage("salvar_bruto") private var saveRaw = true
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
    @State private var display = 0.0                 // palavra que está sendo lida (contínuo, para rolar suave)
    @State private var holdUntil = Date.distantPast
    @State private var rate = 2.3                    // palavras por segundo (aprende com a sua fala)
    @State private var lastHit = Date.distantPast
    @State private var topsCache: [CGFloat] = []
    @State private var topsKey = ""
    @State private var elapsed = 0.0
    @State private var recStart: Date?
    private let timer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    @State private var textWidth: CGFloat = 0
    @State private var heardCount = 0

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
                // luz de tela para a câmera frontal
                if torch && cam.front && !cam.dual {
                    Rectangle().strokeBorder(Color.white, lineWidth: 46).ignoresSafeArea().allowsHitTesting(false)
                }
                VStack {
                    HStack(spacing: 10) {
                        Button { cam.stop(); dismiss() } label: { Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle()) }
                        Spacer()
                        Button { zoom = zoom < 1.25 ? 1.5 : zoom < 1.75 ? 2 : 1; applyLook() } label: {
                            Text(String(format: "%gx", zoom)).font(.subheadline.weight(.bold)).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle())
                        }.disabled(cam.recording)
                        Button { toggleTorch() } label: { Image(systemName: torch ? "bolt.fill" : "bolt.slash").font(.headline).foregroundStyle(torch ? IX.gold : .white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle()) }
                        Button { torch = false; cam.setTorch(false); cam.flip() } label: { Image(systemName: "arrow.triangle.2.circlepath").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle()) }
                            .disabled(cam.recording || cam.dual)
                    }.padding(.horizontal, 16).padding(.top, 6)
                    Spacer()
                }
                .opacity(cam.recording ? 0.35 : 1)
                if let e = cam.error { VStack { Text(e).padding().background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 12)).padding(); Spacer() } }
            }
        }
        .onAppear {
            if !layoutMigrated { layoutMigrated = true; place = "baixo"; textColor = "#FFFFFF"; textGrad = -1 }
            cam.setup(); applyLook()
        }
        .onDisappear { cam.setTorch(false); if torch && oldBrightness >= 0 { UIScreen.main.brightness = oldBrightness }; cam.shutdown() }
        .onChange(of: galleryItem) { _, it in
            guard let it else { return }
            cam.stop(); dismiss()
            Task { await studio.load(it) }
        }
        .onReceive(timer) { _ in
            if let s = recStart { elapsed = Date().timeIntervalSince(s) }
            if scrolling && (scrollMode == "auto" || scrollMode == "manual") { offset = min(max(0, textHeight - fontSize * 3), offset + speed / 30) }
            if scrollMode == "voz" { voiceTick() }
        }
        .onChange(of: cam.heard) { _, w in if scrollMode == "voz" { follow(w) } }
        .onChange(of: cam.finished) { _, url in
            guard let url else { return }
            dismiss()
            Task {
                // cópia do vídeo inteiro, sem cortes, nas Fotos (antes de o Editto mexer no arquivo)
                if saveRaw {
                    let copy = FileManager.default.temporaryDirectory.appendingPathComponent("IRIX_bruto_\(Int(Date().timeIntervalSince1970)).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension)")
                    try? FileManager.default.copyItem(at: url, to: copy)
                    Task.detached { await Studio.saveRawToPhotos(copy) }
                }
                await studio.loadFile(url)
            }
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
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { editing = false; pointer = 0; display = 0; offset = 0; topsKey = "" } } }
            }
        }
        .statusBarHidden()
    }

    // MARK: texto
    @ViewBuilder private func textLayer(_ size: CGSize) -> some View {
        let wide = place == "topo" || place == "centro" || place == "baixo"
        let lead = place == "direita" || place == "esquerda" || place == "baixo"
        let w: CGFloat = wide ? size.width - 36 : size.width * 0.5
        let h: CGFloat = place == "topo" ? size.height * 0.36 : place == "baixo" ? size.height * 0.34 : size.height * 0.5
        let x: CGFloat = place == "direita" ? size.width - w / 2 - 12 : place == "esquerda" ? w / 2 + 12 : size.width / 2
        let y: CGFloat = place == "centro" ? size.height * 0.45 : place == "topo" ? h / 2 + 64 : place == "baixo" ? size.height * 0.57 : h / 2 + 100
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(backdrop))
            styledText
                .multilineTextAlignment(lead ? .leading : .center)
                .frame(width: w - 16, alignment: lead ? .leading : .center)
                .padding(.top, h * 0.3).padding(.bottom, h * 0.6)
                .background(GeometryReader { g in Color.clear.onAppear { textHeight = g.size.height; textWidth = w - 16 }.onChange(of: g.size.height) { _, v in textHeight = v; textWidth = w - 16 } })
                .offset(y: -offset)
                .frame(width: w, height: h, alignment: .top)
            // linha de leitura
            Rectangle().fill(irixAccent.opacity(0.7)).frame(width: 4, height: fontSize * 1.2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, h * 0.3 - fontSize * 0.1)
        }
        .frame(width: w, height: h)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { if scrollMode != "voz" { scrolling.toggle() } else { backOneLine() } }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.85), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) {
            HStack(spacing: 10) {
                if !cam.recording { Button { editing = true } label: { Label("Editar", systemImage: "pencil") } }
                if scrollMode != "voz" {
                    Button { scrolling.toggle() } label: { Image(systemName: scrolling ? "pause.fill" : "play.fill") }
                    Button { speed = max(10, speed - 8) } label: { Image(systemName: "minus") }
                    Text("\(Int(speed))").monospacedDigit()
                    Button { speed = min(160, speed + 8) } label: { Image(systemName: "plus") }
                }
                Button { offset = 0; pointer = 0; display = 0; lastHit = .distantPast } label: { Image(systemName: "arrow.up.to.line") }
                if scrollMode == "voz" { let live = Date().timeIntervalSince(cam.lastHeardAt) < 2.5; Text(live ? "ouvindo ✓" : (cam.level > 0.3 ? "reconectando…" : "ouvindo…")).font(.caption).foregroundStyle(live ? .green : .white) }
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.55), in: Capsule()).offset(y: 24)
        }
        .position(x: x, y: y)
        .gesture(DragGesture().onChanged { g in
            offset = max(0, offset - g.translation.height / 10)
            if scrollMode == "voz" { holdUntil = Date().addingTimeInterval(1.5) }
        }.onEnded { _ in if scrollMode == "voz" { anchorToOffset() } })
    }

    @ViewBuilder private var styledText: some View {
        let t = Text(readAttributed).font(Prompter.font(fontId, fontSize)).lineSpacing(fontSize * 0.12)
            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        if textGrad >= 0 && textGrad < Prompter.gradients.count {
            let g = Prompter.gradients[textGrad]
            t.foregroundStyle(LinearGradient(colors: [Prompter.color(g.0), Prompter.color(g.1)], startPoint: .leading, endPoint: .trailing)).shadow(color: .black.opacity(0.6), radius: 2)
        } else {
            t.foregroundStyle(Prompter.color(textColor)).shadow(color: .black.opacity(0.6), radius: 2)
        }
    }

    /// roteiro com o que já foi lido mais apagado (só na rolagem pela voz)
    private var readAttributed: AttributedString {
        let txt = script.isEmpty ? "Toque em Editar para escrever o que vai falar." : script
        var a = AttributedString(txt)
        let read = min(Int(display), pointer + 3)
        guard scrollMode == "voz", read > 0 else { return a }
        let ws = Prompter.words(txt)
        guard read - 1 < ws.count, let r = Swift.Range(NSRange(location: 0, length: NSMaxRange(ws[read - 1].1)), in: txt),
              let ar = Swift.Range<AttributedString.Index>(r, in: a) else { return a }
        a[ar].foregroundColor = .white.opacity(0.4)
        // as próximas palavras em amarelo (onde você está lendo)
        let endK = min(ws.count, read + 5)
        if read < endK, let r2 = Swift.Range(NSRange(location: ws[read].1.location, length: NSMaxRange(ws[endK - 1].1) - ws[read].1.location), in: txt),
           let ar2 = Swift.Range<AttributedString.Index>(r2, in: a) { a[ar2].foregroundColor = Color(red: 1, green: 0.82, blue: 0.25) }
        return a
    }

    /// palavras mais longas do roteiro (sem repetir) para o reconhecimento de fala
    private func voiceHints() -> [String] {
        var seen = Set<String>(), out: [String] = []
        for w in script.split(whereSeparator: { $0.isWhitespace }).map({ $0.trimmingCharacters(in: .punctuationCharacters) }) where w.count >= 4 {
            if seen.insert(w.lowercased()).inserted { out.append(w) }
        }
        return out.sorted { $0.count > $1.count }
    }

    /// topo da linha de cada palavra (calculado uma vez por texto/fonte/largura)
    private func wordTops() -> [CGFloat] {
        let key = "\(script.hashValue)|\(fontId)|\(fontSize)|\(Int(textWidth))"
        if key != topsKey {
            let ws = Prompter.words(script)
            let t = Prompter.lineTops(script, font: Prompter.uiFont(fontId, fontSize), width: textWidth, spacing: fontSize * 0.12, ranges: ws.map(\.1))
            DispatchQueue.main.async { topsCache = t; topsKey = key }
            return t
        }
        return topsCache
    }

    /// na rolagem pela voz: tocar no texto volta uma linha (e o acompanhamento continua dali)
    private func backOneLine() {
        let tops = wordTops()
        guard !tops.isEmpty else { return }
        let i = max(0, min(tops.count - 1, Int(display)))
        let cur = tops[i]
        guard let prevTop = tops[..<i].last(where: { $0 < cur - 1 }) else { pointer = 0; display = 0; return }
        let j = tops.firstIndex(where: { abs($0 - prevTop) < 1 }) ?? 0
        pointer = j; display = Double(j); lastHit = Date(); holdUntil = .distantPast
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    /// depois de arrastar: a palavra que ficou na linha de leitura vira o ponto de partida
    private func anchorToOffset() {
        let tops = wordTops()
        guard let j = tops.firstIndex(where: { $0 >= offset - 2 }) else { return }
        pointer = j; display = Double(j); lastHit = Date()
        holdUntil = Date().addingTimeInterval(0.4)
    }

    /// acompanha a fala: alinha as últimas palavras ouvidas com o roteiro (aceita palavra trocada, pulada ou a mais)
    private func follow(_ heard: [String]) {
        heardCount += 1
        let hw = Array(heard.map { Prompter.norm($0) }.filter { !$0.isEmpty }.suffix(8))
        let ws = Prompter.words(script)
        guard !hw.isEmpty, !ws.isEmpty else { return }
        let lo = max(0, pointer - 12), hi = min(ws.count, pointer + 60)
        guard lo < hi else { return }
        var best: (k: Int, score: Double, sc: Int)? = nil
        for drop in 0...1 where hw.count > drop {
            let h = Array(hw.dropLast(drop))
            guard let last = h.last else { continue }
            for k in lo..<hi where Prompter.same(ws[k].0, last) {
                var i = h.count - 2, j = k - 1, sc = 1, skips = 0
                while i >= 0 && j >= 0 && skips <= 3 {
                    if Prompter.same(ws[j].0, h[i]) { sc += 1; i -= 1; j -= 1 }
                    else if i > 0 && Prompter.same(ws[j].0, h[i - 1]) { i -= 1; skips += 1 }     // palavra a mais na fala
                    else { j -= 1; skips += 1 }                                                    // palavra do roteiro não ouvida
                }
                let dist = k - pointer
                // palavra solta só avança pouco; pulos maiores exigem mais palavras batendo em sequência
                let strong = sc >= 2 && (h.suffix(sc).contains { $0.count >= 5 } || sc >= 3)
                var ok = sc >= 2 || (dist >= -1 && dist <= 3 && last.count >= 5)
                if dist > 8 && !(strong && sc >= 3) { ok = false }
                if dist > 20 && sc < 4 { ok = false }
                guard ok else { continue }
                // voltar atrás só com bastante certeza (você releu um trecho)
                if dist < -2 && sc < 3 { continue }
                let score = Double(sc) - 0.04 * Double(abs(dist)) - Double(drop) * 0.5
                if best == nil || score > best!.score { best = (k, score, sc) }
            }
            if best != nil { break }
        }
        guard let b = best else { return }
        let newP = b.k + 1
        if newP - pointer > 15 && b.sc < 4 { return }      // pulo grande sem certeza: ignora
        let now = Date()
        if newP > pointer {
            let dt = now.timeIntervalSince(lastHit)
            if dt > 0.3 && dt < 6 { rate = max(1.2, min(4.5, 0.7 * rate + 0.3 * Double(newP - pointer) / dt)) }
            pointer = newP
            display = max(display, Double(newP) - 0.5)
        } else if newP < pointer - 2 {
            pointer = newP; display = Double(newP)                                              // recomeçou um trecho
        }
        lastHit = now
    }

    /// 30x por segundo: enquanto você fala, segue no seu ritmo entre um reconhecimento e outro (no máximo 3 palavras à frente)
    private func voiceTick() {
        let speaking = cam.level > 0.3
        let gap = Date().timeIntervalSince(lastHit)
        if speaking && gap < 3 { display = min(display + rate / 30, Double(pointer) + 3) }
        // o reconhecimento ficou mudo mas você continua falando: segue no seu ritmo (até 12 palavras) enquanto ele volta
        else if speaking && pointer > 0 && gap < 8 { display = min(display + rate * 0.6 / 30, Double(pointer) + 4) }
        if holdUntil > Date() { return }                    // você arrastou o texto: ele fica onde você deixou
        let tops = wordTops()
        guard !tops.isEmpty else { return }
        let i = max(0, min(tops.count - 1, Int(display)))
        let target = max(0, tops[i])
        offset += (target - offset) * 0.18
    }

    // MARK: controles
    private var bottom: some View {
        VStack(spacing: 10) {
            if let p = panel { panelView(p) }
            // progresso do roteiro
            GeometryReader { g in
                Capsule().fill(Color.white.opacity(0.2)).frame(height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(LinearGradient(colors: [Color(red: 0.1, green: 0.85, blue: 0.6), Color(red: 0.2, green: 0.5, blue: 1.0)], startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * scriptProgress, height: 4) }
            }.frame(height: 4).padding(.horizontal, 4).padding(.bottom, 6)
            HStack(alignment: .center) {
                PhotosPicker(selection: $galleryItem, matching: .videos, photoLibrary: .shared()) {
                    VStack(spacing: 6) { Image(systemName: "photo.on.rectangle").font(.title2); Text("Galeria").font(.caption.weight(.semibold)) }.foregroundStyle(.white).frame(width: 80)
                }.disabled(cam.recording)
                Spacer()
                VStack(spacing: 6) {
                    Button { record() } label: {
                        ZStack {
                            Circle().stroke(.white, lineWidth: 5).frame(width: 82, height: 82)
                            if cam.recording { RoundedRectangle(cornerRadius: 7).fill(Color(red: 0.92, green: 0.18, blue: 0.22)).frame(width: 32, height: 32) } else { Circle().fill(Color(red: 0.92, green: 0.18, blue: 0.22)).frame(width: 66, height: 66) }
                        }
                    }.disabled(!cam.ready || countdown > 0)
                    if cam.recording || elapsed > 0 { Text(String(format: "%02d:%02d", Int(elapsed) / 60, Int(elapsed) % 60)).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.white) }
                }
                Spacer()
                Button { showTools.toggle(); if !showTools { panel = nil } } label: {
                    VStack(spacing: 6) { Image(systemName: "star.fill").font(.title2); Text("Efeitos").font(.caption.weight(.semibold)) }.foregroundStyle(showTools ? IX.gold : .white).frame(width: 80)
                }.disabled(cam.recording)
            }
            if !cam.recording && showTools {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        if CameraEngine.dualSupported {
                            Button { cam.setDual(!cam.dual) } label: {
                                VStack(spacing: 4) { Image(systemName: cam.dual ? "camera.on.rectangle.fill" : "camera.on.rectangle"); Text(cam.dual ? "2 câmeras" : "1 câmera").font(.caption2.weight(.semibold)) }
                                    .font(.title3).foregroundStyle(cam.dual ? IX.gold : .white).frame(minWidth: 58)
                            }
                        }
                        Button { handCamOn.toggle(); cam.handCam.reset(); applyLook() } label: {
                            VStack(spacing: 4) { Image(systemName: handCamOn ? "hand.raised.fill" : "hand.raised"); Text("Mãos 180°").font(.caption2.weight(.semibold)) }
                                .font(.title3).foregroundStyle(handCamOn ? IX.gold : .white).frame(minWidth: 58)
                        }
                        tool("textformat", "Texto", "texto"); tool("arrow.up.left.and.arrow.down.right", "Enquadrar", "zoom")
                        tool("person.and.background.dotted", "Desfoque", "blur"); tool("paintpalette", "Fundo", "fundo")
                        tool("camera.filters", "Filtros", "filtros"); tool("text.line.first.and.arrowtriangle.forward", "Rolagem", "rolagem")
                    }.padding(.horizontal, 6)
                }
            } else if cam.recording {
                Text(handCamOn ? "● Gravando · Mãos 180° · toque para parar" : "● Gravando · toque para parar").font(.caption.weight(.semibold)).foregroundStyle(.white)
            }
        }
        .padding()
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private var scriptProgress: CGFloat {
        if scrollMode == "voz" { let n = Prompter.words(script).count; return n == 0 ? 0 : CGFloat(min(1, display / Double(n))) }
        return CGFloat(min(1, max(0, offset / max(1, textHeight - fontSize * 3))))
    }
    private func toggleTorch() {
        torch.toggle()
        if cam.front && !cam.dual {
            if torch { oldBrightness = UIScreen.main.brightness; UIScreen.main.brightness = 1 } else if oldBrightness >= 0 { UIScreen.main.brightness = oldBrightness }
        } else if !cam.setTorch(torch) { torch = false }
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
                chips([("baixo", "Embaixo"), ("topo", "Topo"), ("direita", "Direita"), ("esquerda", "Esquerda"), ("centro", "Centro")], selected: place) { place = $0 }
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
                    if m == "voz" { cam.hints = voiceHints(); cam.startVoice(); pointer = 0; display = 0 } else { cam.stopVoice() }
                    if m == "manual" { scrolling = true }
                }
                if scrollMode != "voz" { HStack { Image(systemName: "tortoise"); Slider(value: $speed, in: 10...160); Image(systemName: "hare") } }
                Text(scrollMode == "voz" ? "O texto acompanha o que você fala (reconhecimento no próprio iPhone). Se ele adiantar, toque no texto para voltar uma linha ou arraste até onde você está." : scrollMode == "manual" ? "Rola agora mesmo na velocidade escolhida. Toque no texto para pausar e arraste para ajustar." : "Rola sozinho na velocidade escolhida quando a gravação começa.")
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
        l.handCam = handCamOn
        cam.look = l
        if scrollMode == "voz" { cam.hints = voiceHints(); cam.startVoice() }
    }

    private func record() {
        if cam.recording { scrolling = false; recStart = nil; cam.stop(); return }
        panel = nil
        countdown = 5
        Task {
            for k in stride(from: 5, to: 0, by: -1) { countdown = k; try? await Task.sleep(nanoseconds: 1_000_000_000) }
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
    var initialTopic = ""
    var onRecord: (String) -> Void
    @State private var showHooks = false
    @Environment(\.dismiss) private var dismiss
    @State private var format = "dica"
    @AppStorage("roteiro_tema_rascunho") private var topic = ""
    @FocusState private var topicFocus: Bool
    @State private var audience = ""
    @State private var points = ""
    @State private var cta = 0
    @State private var seed = 0
    @State private var text = ""
    @State private var seconds = 45
    @State private var aiBusy = false
    @State private var aiMsg = ""
    @State private var saved = ScriptBuilder.all()
    @State private var importTxt = false
    @State private var writing = false
    @FocusState private var editing: Bool
    private func generate() {
        topicFocus = false
        if studio.settings.llm != nil { Task { await buildAI(rewrite: false) } } else { build() }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        Image(systemName: "wand.and.stars").font(.system(size: 34)).foregroundStyle(IX.gradDiag).frame(maxWidth: .infinity)
                        Text("Descreve seu vídeo ou escolha um tema:").font(.subheadline).foregroundStyle(.white).frame(maxWidth: .infinity)
                        ZStack(alignment: .bottomTrailing) {
                            TextField("Fale sobre 3 dicas para manter a saúde dos olhos...", text: Binding(get: { topic }, set: { topic = String($0.prefix(200)) }), axis: .vertical)
                                .lineLimit(3...6).padding(14).frame(minHeight: 110, alignment: .topLeading)
                                .focused($topicFocus)
                                .onChange(of: topicFocus) { _, f in
                                    VoiceKeys.shared.extra = f ? ("Gerar roteiro", "sparkles", { generate() }) : nil
                                }
                                .background(IX.card2, in: RoundedRectangle(cornerRadius: 16))
                            Text("\(topic.count)/200").font(.caption2).foregroundStyle(.secondary).padding(10)
                        }
                        Text("Ou escolha um tema:").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach([("Gestão e Liderança", "crown.fill", Color.yellow), ("Saúde e Segurança", "shield.lefthalf.filled", Color.cyan), ("Estética", "face.smiling.inverse", Color.pink), ("Treino e Rotina", "dumbbell.fill", Color.blue), ("Curiosidades", "lightbulb.fill", Color.yellow)], id: \.0) { name, ic, col in
                                Button { topic = name } label: {
                                    HStack(spacing: 10) { Image(systemName: ic).foregroundStyle(col); Text(name).font(.subheadline).foregroundStyle(.white) }
                                        .padding(.horizontal, 14).padding(.vertical, 9)
                                        .background(topic == name ? IX.purple.opacity(0.4) : IX.card2, in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                        Button { generate() } label: {
                            IXButton(title: aiBusy ? "A IA está escrevendo…" : "Gerar Roteiro", icon: "sparkles")
                        }.buttonStyle(.plain).disabled(aiBusy)
                        if !aiMsg.isEmpty { Text(aiMsg).font(.caption).foregroundStyle(.orange) }
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(Color.clear)
                if !text.isEmpty || writing {
                    Section {
                        TextEditor(text: $text).frame(minHeight: 220).focused($editing)
                        if !text.isEmpty {
                            let w = text.split { $0 == " " || $0 == "\n" }.count
                            Text("\(w) palavras · cerca de \(Int((Double(w) / 2.4).rounded())) s de fala").font(.caption).foregroundStyle(.secondary)
                            Button { text = Self.clean(text) } label: { Label("Limpar marcações e espaços", systemImage: "eraser") }
                        }
                        Button { ScriptBuilder.save(.init(id: UUID().uuidString, title: topic.isEmpty ? "Roteiro" : topic, text: text, date: Date())); saved = ScriptBuilder.all() } label: { Label("Guardar", systemImage: "tray.and.arrow.down") }
                        Button { dismiss(); onRecord(text) } label: { Label("Gravar com teleprompter", systemImage: "video.fill") }.bold().disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button { UIPasteboard.general.string = text } label: { Label("Copiar", systemImage: "doc.on.doc") }
                    } header: { Text("Roteiro (pode editar)") }
                }
                Section {
                    PasteButton(payloadType: String.self) { items in
                        if let t = items.first { Task { @MainActor in text = Self.clean(t); writing = true } }
                    }
                    .buttonBorderShape(.capsule)
                    Button { writing = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { editing = true } } label: { Label("Escrever ou colar aqui", systemImage: "square.and.pencil") }
                    Button { importTxt = true } label: { Label("Abrir arquivo de texto (.txt, .rtf)", systemImage: "doc.text") }
                        .fileImporter(isPresented: $importTxt, allowedContentTypes: [.plainText, .text, .utf8PlainText, .rtf, .data]) { r in
                            switch r {
                            case .success(let u):
                                let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                                var t: String? = nil
                                if let d = try? Data(contentsOf: u) {
                                    if u.pathExtension.lowercased() == "rtf", let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) { t = a.string }
                                    else { t = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) }
                                }
                                if let t, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    text = Self.clean(t); writing = true
                                    if topic.isEmpty { topic = u.deletingPathExtension().lastPathComponent }
                                } else { aiMsg = "Não consegui ler esse arquivo. Use um .txt ou copie o texto e toque em Colar." }
                            case .failure(let e): aiMsg = e.localizedDescription
                            }
                        }
                    if !aiMsg.isEmpty && studio.settings.llm == nil { Text(aiMsg).font(.caption).foregroundStyle(.orange) }
                } header: { Text("Já tenho o roteiro") } footer: {
                    Text("Cole um roteiro pronto (do WhatsApp, Notas, ChatGPT…). O Editto tira marcações como **negrito**, # títulos e [cena] e deixa pronto para o teleprompter.")
                }
                Section("Formato") {
                    Picker("Formato", selection: $format) { ForEach(ScriptBuilder.formats) { Text($0.name).tag($0.id) } }
                    Text(ScriptBuilder.formats.first { $0.id == format }?.hint ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Section("Mais detalhes (opcional)") {
                    TextField("Para quem (opcional, ex.: quem treina cedo)", text: $audience)
                    TextField("Seus pontos, um por linha", text: $points, axis: .vertical).lineLimit(3...8)
                    Picker("Final", selection: $cta) { ForEach(ScriptBuilder.ctas.indices, id: \.self) { Text(ScriptBuilder.ctas[$0]).tag($0) } }
                }
                Section {
                    Picker("Duração", selection: $seconds) { Text("30 s").tag(30); Text("45 s").tag(45); Text("60 s").tag(60); Text("90 s").tag(90) }.pickerStyle(.segmented)
                    if studio.settings.llm != nil {
                        Button { Task { await buildAI(rewrite: false) } } label: { Label(aiBusy ? "A IA está escrevendo…" : "Criar com IA", systemImage: "sparkles") }.bold().disabled(aiBusy)
                        if !text.isEmpty { Button { Task { await buildAI(rewrite: true) } } label: { Label("Melhorar este texto com IA", systemImage: "wand.and.stars") }.disabled(aiBusy) }
                        if !aiMsg.isEmpty { Text(aiMsg).font(.caption).foregroundStyle(.orange) }
                    } else {
                        Text("Para criar com IA, coloque a chave grátis do Gemini ou do Groq em Ajustes → IA integrada.").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Montar com modelo (sem IA)") { build() }
                    if !text.isEmpty { Button("Outro gancho") { seed += 1; build() } }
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
            .scrollContentBackground(.hidden)
            .background(IX.bg)
            .navigationTitle("Roteiro com IA").navigationBarTitleDisplayMode(.inline)
            .onAppear { if topic.isEmpty && !initialTopic.isEmpty { topic = initialTopic } }
            .safeAreaInset(edge: .bottom) {
                Button { showHooks = true } label: { Label("Ganchos prontos para começar", systemImage: "quote.opening").frame(maxWidth: .infinity).padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12)) }
                    .padding(.horizontal)
            }
            .sheet(isPresented: $showHooks) { HooksSheet { h in text = h + (text.isEmpty ? "" : "\n" + text) } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("OK") { editing = false } }
            }
        }
    }
    private func buildAI(rewrite: Bool) async {
        guard let llm = studio.settings.llm else { return }
        aiBusy = true; aiMsg = ""
        let fmt = ScriptBuilder.formats.first { $0.id == format }
        let words = Int(Double(seconds) * 2.4)
        let sys = """
        Você escreve roteiros de Reels em português do Brasil para a pessoa ler em voz alta num teleprompter.
        Regras: frases curtas e naturais, como alguém falando (nada de linguagem de texto escrito); primeira frase é um gancho forte que prende nos 3 primeiros segundos;
        uma ideia por parágrafo, parágrafos separados por linha em branco; sem emojis, sem hashtags, sem títulos, sem marcações como [cena] ou (pausa);
        não invente dados, números ou estudos que a pessoa não deu; termine com a chamada para ação pedida.
        Tamanho: cerca de \(words) palavras (\(seconds) segundos de fala).
        Responda {"roteiro": "texto"}.
        """
        var user = "Formato: \(fmt?.name ?? format) (\(fmt?.hint ?? "")).\nTema: \(topic.isEmpty ? "(livre)" : topic)."
        if !audience.isEmpty { user += "\nPúblico: \(audience)." }
        let pts = points.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !pts.isEmpty { user += "\nPontos que devem aparecer:\n- " + pts.joined(separator: "\n- ") }
        user += "\nChamada para ação no final: \(ScriptBuilder.ctas[max(0, min(ScriptBuilder.ctas.count - 1, cta))])"
        if rewrite { user = "Melhore este roteiro mantendo as ideias e o jeito de falar da pessoa, deixando mais claro, fluido e com um gancho mais forte. Mesmas regras.\n\nRoteiro atual:\n\(text)\n\nContexto:\n" + user }
        do {
            let out = try await llm.completeJSON(system: sys, user: user)
            if let r = out["roteiro"] as? String, !r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = r.trimmingCharacters(in: .whitespacesAndNewlines) }
            else { aiMsg = "A IA não devolveu o roteiro. Tente de novo." }
        } catch { aiMsg = error.localizedDescription }
        aiBusy = false
    }

    /// tira marcações de texto escrito (markdown, cenas, emojis de tópico) e junta os espaços
    static func clean(_ raw: String) -> String {
        var t = raw.replacingOccurrences(of: "\r\n", with: "\n")
        for (re, rep) in [(#"\*\*|__|~~|`"#, ""), (#"(?m)^\s*#{1,6}\s*"#, ""), (#"(?m)^\s*[-•*►✅👉]\s+"#, ""), (#"\[[^\]\n]{1,60}\]"#, ""),
                          (#"(?i)\((pausa|corte|cena|b-?roll|transi[cç][aã]o)[^)]*\)"#, ""), (#"(?mi)^\s*(cena|take|gancho|cta|desenvolvimento|introdu[cç][aã]o|conclus[aã]o)\s*\d*\s*[:\-–]\s*$"#, ""),
                          (#"[ \t]+"#, " "), (#"(?m)^ +| +$"#, ""), (#"\n{3,}"#, "\n\n")] {
            t = t.replacingOccurrences(of: re, with: rep, options: .regularExpression)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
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

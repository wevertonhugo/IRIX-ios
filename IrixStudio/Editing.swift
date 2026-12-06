import SwiftUI
import UIKit
import AVKit

/// Timeline estilo CapCut (porte de ui/edit_timeline.py): trilhas Vídeo, Mídia, Legenda e Sons, cursor ligado ao player,
/// zoom, dividir, excluir, aparar, mover mídia e editar legenda. Cada ação é uma edição na tela (aplicada sozinha).
struct TLItem: Identifiable { let id: Int; let a: Double; let b: Double; let label: String }

struct TimelineEditor: View {
    @ObservedObject var studio: Studio
    let v: VersionInfo
    @State private var playhead = 0.0
    @State private var pps: CGFloat = 40              // pontos por segundo
    @State private var splits: [Double] = []
    @State private var selected: (kind: String, i: Int)? = nil
    @State private var editingCaption: Int? = nil
    @State private var capText = ""
    @State private var hint = ""
    @State private var altItem: AltItem? = nil
    struct AltItem: Identifiable { let id = UUID(); let b: BrollItem }
    private let timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var tl: Timeline { studio.liveTl ?? v.timeline }
    var duration: Double { max(0.1, tl.duration) }

    var segments: [(Double, Double)] {
        var cuts = Set([0.0, (duration * 1000).rounded() / 1000])
        for o in tl.clipOutStarts() { cuts.insert((o * 1000).rounded() / 1000) }
        for s in splits { cuts.insert((s * 1000).rounded() / 1000) }
        let pts = cuts.filter { $0 >= 0 && $0 <= duration + 1e-3 }.sorted()
        return zip(pts, pts.dropFirst()).filter { $1 - $0 > 0.04 }.map { ($0, $1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Timeline").font(.headline)
                Spacer()
                Text(String(format: "%.1fs", playhead)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button { pps = max(10, pps / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                Button { pps = min(300, pps * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            ruler
                            track("Vídeo", items: segments.enumerated().map { (i, s) in TLItem(id: i, a: s.0, b: s.1, label: String(format: "%.1fs", s.1 - s.0)) }, kind: "video", color: irixAccent)
                            track("Mídia", items: tl.broll.enumerated().map { TLItem(id: $0, a: $1.outStart, b: $1.outEnd, label: $1.query) }, kind: "media", color: .orange)
                            track("Legenda", items: tl.captions.enumerated().map { TLItem(id: $0, a: $1.outStart, b: $1.outEnd, label: $1.text) }, kind: "cap", color: .purple)
                            track("Sons", items: tl.sfx.enumerated().map { TLItem(id: $0, a: $1.t, b: $1.t + 0.35, label: $1.kind) }, kind: "sfx", color: .green)
                        }
                        Rectangle().fill(Color.red).frame(width: 2, height: 4 * 34 + 22).offset(x: CGFloat(playhead) * pps)
                        Color.clear.frame(width: 1, height: 1).offset(x: CGFloat(playhead) * pps).id("ph")
                    }
                    .frame(width: CGFloat(duration) * pps + 40, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .onChange(of: Int(playhead * 2)) { _, _ in withAnimation(.linear(duration: 0.1)) { proxy.scrollTo("ph", anchor: .center) } }
            }
            .frame(height: 4 * 34 + 26)
            toolbar
            if !hint.isEmpty { Text(hint).font(.caption2).foregroundStyle(.secondary) }
            Text("Toque para selecionar e mover o cursor. Arraste uma mídia para mudar de lugar; num trecho de vídeo selecionado, arraste as alças brancas para aparar. Cada mexida aparece no player na hora (prévia ao vivo); toque em Salvar vídeo quando terminar.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
        .onReceive(timer) { _ in if let p = studio.player { playhead = max(0, p.currentTime().seconds) } }
        .sheet(item: $altItem) { a in BrollAlternativesSheet(studio: studio, item: a.b) }
        .alert("Editar legenda", isPresented: Binding(get: { editingCaption != nil }, set: { if !$0 { editingCaption = nil } })) {
            TextField("Texto", text: $capText)
            Button("Salvar") { if let i = editingCaption { studio.editCaption(tl.captions[i], text: capText) }; editingCaption = nil }
            Button("Remover legenda", role: .destructive) { if let i = editingCaption { studio.editCaption(tl.captions[i], text: "") }; editingCaption = nil }
            Button("Cancelar", role: .cancel) { editingCaption = nil }
        }
        .onChange(of: v.id + "\(v.revision)") { _, _ in splits = []; selected = nil }
    }

    private var ruler: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0...Int(duration), id: \.self) { s in
                if s % max(1, Int(40 / pps * 2)) == 0 {
                    Text("\(s)s").font(.system(size: 9)).foregroundStyle(.secondary).offset(x: CGFloat(s) * pps)
                }
            }
        }
        .frame(width: CGFloat(duration) * pps, height: 14, alignment: .leading)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in seek(Double(g.location.x / pps)) })
    }

    private func track(_ name: String, items: [TLItem], kind: String, color: Color) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.white.opacity(0.04)).frame(width: CGFloat(duration) * pps, height: 30)
                .onTapGesture { loc in seek(Double(loc.x / pps)) }
            ForEach(items) { it in
                let sel = selected?.kind == kind && selected?.i == it.id
                let removed = isGhost(kind, it.id, it.a, it.b)
                RoundedRectangle(cornerRadius: 5)
                    .fill(color.opacity(removed ? 0.15 : (sel ? 0.95 : 0.55)))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(sel ? Color.white : Color.clear, lineWidth: 2))
                    .overlay(alignment: .leading) { Text(it.label).font(.system(size: 9)).lineLimit(1).padding(.horizontal, 3).strikethrough(removed, color: .red) }
                    .frame(width: max(4, CGFloat(it.b - it.a) * pps - 1), height: 28)
                    .offset(x: CGFloat(it.a) * pps, y: 1)
                    .onTapGesture(count: 2) { if kind == "cap" { capText = tl.captions[it.id].text; editingCaption = it.id } }
                    .onTapGesture { selected = (kind, it.id); seek(it.a + 0.01) }
                    .gesture(kind == "media" ? DragGesture(minimumDistance: 12).onEnded { g in
                        let dt = Double(g.translation.width / pps)
                        let b = tl.broll[it.id]
                        studio.moveBroll(b, to: max(0, b.outStart + dt), end: max(0, b.outStart + dt) + (b.outEnd - b.outStart))
                    } : nil)
                if kind == "video" && sel {
                    // alças para aparar arrastando: início (para a direita) e fim (para a esquerda)
                    Capsule().fill(Color.white).frame(width: 8, height: 26).offset(x: CGFloat(it.a) * pps, y: 2)
                        .gesture(DragGesture(minimumDistance: 4).onEnded { g in
                            let t = it.a + Double(g.translation.width / pps)
                            if t > it.a + 0.05 && t < it.b - 0.05 { studio.dropOutRange(it.a, t, String(format: "aparar início %.1fs–%.1fs", it.a, t)) }
                        })
                    Capsule().fill(Color.white).frame(width: 8, height: 26).offset(x: CGFloat(it.b) * pps - 8, y: 2)
                        .gesture(DragGesture(minimumDistance: 4).onEnded { g in
                            let t = it.b + Double(g.translation.width / pps)
                            if t > it.a + 0.05 && t < it.b - 0.05 { studio.dropOutRange(t, it.b, String(format: "aparar fim %.1fs–%.1fs", t, it.b)) }
                        })
                }
            }
            Text(name).font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary).offset(x: 2, y: -1)
        }
        .frame(height: 30)
    }

    private func isGhost(_ kind: String, _ i: Int, _ a: Double, _ b: Double) -> Bool {
        guard let pp = studio.pendingParams, let cur = studio.current?.params else { return false }
        if kind == "video" {
            return pp.dropRanges.count > cur.dropRanges.count && zip(tl.clips, tl.clipOutStarts()).contains { c, o in
                let oa = max(a, o), ob = min(b, o + c.duration)
                guard ob - oa > 0.03 else { return false }
                let sa = c.srcIn + (oa - o), sb = c.srcIn + (ob - o)
                return pp.dropRanges.dropFirst(cur.dropRanges.count).contains { $0[0] <= sa + 0.05 && sb - 0.05 <= $0[1] }
            }
        }
        if kind == "cap" { let wi = tl.captions[i].wi; return pp.captionEdits[String(wi)] == "" && cur.captionEdits[String(wi)] != "" }
        return false
    }

    private func seek(_ t: Double) {
        let tt = max(0, min(duration, t))
        playhead = tt
        studio.player?.pause()
        studio.player?.seek(to: CMTime(seconds: tt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Button { split() } label: { Label("Dividir", systemImage: "scissors") }
            Button { deleteSelected() } label: { Label("Excluir", systemImage: "trash") }.disabled(selected == nil)
            Menu {
                Button("Aparar início até o cursor") { trim(start: true) }
                Button("Aparar fim a partir do cursor") { trim(start: false) }
                if selected?.kind == "media" {
                    Button("Trocar por outra imagem…") { if let sel = selected, tl.broll.indices.contains(sel.i) { altItem = AltItem(b: tl.broll[sel.i]) } }
                    Button("Mover mídia para o cursor") { moveMedia(toCursor: true, delta: 0) }
                    Button("Mídia 0,5 s mais longa") { moveMedia(toCursor: false, delta: 0.5) }
                    Button("Mídia 0,5 s mais curta") { moveMedia(toCursor: false, delta: -0.5) }
                }
                if selected?.kind == "cap" { Button("Editar texto da legenda") { if let s = selected { capText = tl.captions[s.i].text; editingCaption = s.i } } }
            } label: { Label("Mais", systemImage: "ellipsis.circle") }
            .disabled(selected == nil)
            Menu {
                ForEach(SFXPlanner.menu, id: \.self) { k in
                    Button(SFXPlanner.kinds[k] ?? k) { studio.previewSfx(k); studio.addSfx(k, atOut: playhead) }
                }
            } label: { Label("Efeito", systemImage: "speaker.wave.2") }
        }
        .font(.callout)
    }

    private func split() {
        let t = (playhead * 1000).rounded() / 1000
        if segments.contains(where: { abs(t - $0.0) < 0.15 || abs(t - $0.1) < 0.15 }) { hint = "Mova o cursor para dentro de um trecho para dividir."; return }
        splits.append(t)
        if let idx = segments.firstIndex(where: { abs($0.0 - t) < 1e-3 }) { selected = ("video", idx) }
        hint = "Trecho dividido. Selecione a parte e toque em Excluir."
    }

    private func deleteSelected() {
        guard let s = selected else { hint = "Selecione algo na timeline para excluir."; return }
        switch s.kind {
        case "video": let (a, b) = segments[s.i]; studio.dropOutRange(a, b, String(format: "excluir trecho %.1fs–%.1fs", a, b))
        case "media": studio.removeBroll(tl.broll[s.i])
        case "cap": studio.editCaption(tl.captions[s.i], text: "")
        case "sfx": studio.removeSfx(tl.sfx[s.i])
        default: break
        }
        selected = nil
    }

    private func trim(start: Bool) {
        guard let s = selected else { return }
        let t = playhead
        switch s.kind {
        case "video":
            let (a, b) = segments[s.i]
            guard t > a + 0.05 && t < b - 0.05 else { hint = "Coloque o cursor dentro do trecho selecionado."; return }
            if start { studio.dropOutRange(a, t, String(format: "aparar início %.1fs–%.1fs", a, t)) } else { studio.dropOutRange(t, b, String(format: "aparar fim %.1fs–%.1fs", t, b)) }
        case "media":
            let b = tl.broll[s.i]
            if start, t < b.outEnd - 0.5 { studio.moveBroll(b, to: t, end: b.outEnd) } else if !start, t > b.outStart + 0.5 { studio.moveBroll(b, to: b.outStart, end: t) }
        default: hint = "Aparar vale para trechos de vídeo e mídias."
        }
    }

    private func moveMedia(toCursor: Bool, delta: Double) {
        guard let s = selected, s.kind == "media" else { return }
        let b = tl.broll[s.i]
        if toCursor { studio.moveBroll(b, to: playhead, end: playhead + (b.outEnd - b.outStart)) }
        else { studio.moveBroll(b, to: b.outStart, end: max(b.outStart + 0.5, b.outEnd + delta)) }
    }
}

/// Legenda editada na tela (porte de ui/caption_stage.py): texto da legenda atual com ◀ ▶, tamanho, posição,
/// e a aparência de todas as legendas (estilo, fonte, cor das letras, destaque, formato).
/// T Legendas: edição direto no vídeo. Toque no texto para corrigir, arraste para subir ou descer,
/// use as setas para ir de uma legenda para outra. Nada é renderizado até você concluir.
struct CaptionEditor: View {
    @ObservedObject var studio: Studio
    let v: VersionInfo
    @Environment(\.dismiss) private var dismiss
    @State private var i = 0
    @State private var texts: [Int: String] = [:]
    @State private var frame: UIImage?
    @State private var dy = 0.0          // deslocamento arrastado (fração da altura)
    @State private var dragStart: Double?
    @State private var scaleSteps = 0
    @State private var showLook = false
    @State private var showAll = false
    @FocusState private var focused: Bool

    var caps: [CaptionEvent] { tl.captions }
    var tl: Timeline { studio.liveTl ?? v.timeline }

    private func binding(_ k: Int) -> Binding<String> {
        Binding(get: { texts[k] ?? caps[k].text }, set: { texts[k] = $0 })
    }

    var body: some View {
        NavigationStack {
            Group {
                if caps.isEmpty {
                    VStack(spacing: 14) {
                        Spacer()
                        Text("Esta versão saiu sem legendas.").font(.headline)
                        Text("Se o Editto achou que o vídeo já tinha legenda gravada, ele desliga as dele. Toque abaixo para criar uma versão com legendas.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Button("Criar versão com legendas") {
                            dismiss()
                            Task { var p = studio.params; p.captions = true; p.captionsForce = true; studio.params = p; await studio.createVersion(label: "com legendas") }
                        }.buttonStyle(.borderedProminent)
                        Spacer()
                    }.padding()
                } else if showAll {
                    List(caps.indices, id: \.self) { k in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(format: "%.1fs", caps[k].outStart)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            TextField("(apagada)", text: binding(k), axis: .vertical).font(.body)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    VStack(spacing: 10) {
                        canvas
                        controls
                    }
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(caps.isEmpty ? "Legendas" : showAll ? "Todas as legendas" : "Legenda \(i + 1) de \(caps.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { studio.holdAutoApply = false; dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Concluir") { finish() }.bold().disabled(caps.isEmpty) }
                if !caps.isEmpty {
                    ToolbarItem(placement: .principal) {
                        Picker("", selection: $showAll) { Text("Uma a uma").tag(false); Text("Lista").tag(true) }.pickerStyle(.segmented).frame(width: 190)
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if !showAll {
                        Button { go(-1) } label: { Image(systemName: "chevron.left") }.disabled(i == 0)
                        Button { go(1) } label: { Image(systemName: "chevron.right") }.disabled(i >= caps.count - 1)
                    }
                    Spacer()
                    Button("OK") { focused = false; hideKeyboard() }
                }
            }
            .sheet(isPresented: $showLook) { CaptionLookSheet(studio: studio, v: v) }
            .onAppear {
                studio.holdAutoApply = true
                let t = studio.player?.currentTime().seconds ?? 0
                i = caps.firstIndex { $0.outStart <= t && t < $0.outEnd } ?? caps.firstIndex { $0.outStart >= t } ?? 0
            }
            .onDisappear { studio.holdAutoApply = false }
            .task(id: i) { await loadFrame() }
        }
    }

    /// quadro do vídeo com a legenda como vai ficar (toque nela para editar o texto)
    private var canvas: some View {
        GeometryReader { geo in
            let ar = CGFloat(tl.width) / CGFloat(tl.height)
            let h = min(geo.size.height, geo.size.width / ar)
            let w = h * ar
            let lay = CaptionRenderer(tl).layoutFractions
            let scale = (tl.captionPos.scale) * pow(1.1, Double(scaleSteps))
            let fontSize = max(12, CGFloat(lay.size / max(0.01, tl.captionPos.scale) * scale) * h)
            let cy = CGFloat(max(0.08, min(0.95, lay.centerY + dy))) * h
            ZStack {
                if let frame { Image(uiImage: frame).resizable().frame(width: w, height: h) } else { Color(white: 0.1).frame(width: w, height: h) }
                // cobre a legenda já gravada no quadro para mostrar só a que você está editando
                Rectangle().fill(Color.black.opacity(0.6)).frame(width: w, height: fontSize * 2.8).position(x: w / 2, y: CGFloat(lay.centerY) * h)
                Text(caps.indices.contains(i) ? (texts[i] ?? caps[i].text) : "")
                    .font(Font(CaptionRenderer.uiFont(fontName, size: fontSize) as CTFont))
                    .foregroundStyle(.white).shadow(color: .black, radius: 2)
                    .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.5)
                    .frame(width: w * 0.86)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).stroke(Color.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                    .position(x: w / 2, y: cy)
                    .onTapGesture { focused = true }
                Image(systemName: "arrow.up.and.down.circle.fill").font(.largeTitle).foregroundStyle(.yellow)
                    .frame(width: 50, height: 50).contentShape(Rectangle())
                    .position(x: w - 28, y: cy)
                    .gesture(DragGesture().onChanged { g in
                        if dragStart == nil { dragStart = dy }
                        dy = (dragStart ?? 0) + Double(g.translation.height / h)
                    }.onEnded { _ in dragStart = nil })
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .padding(.horizontal, 8)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            TextField("Texto da legenda (vazio apaga)", text: binding(i), axis: .vertical)
                .focused($focused)
                .lineLimit(1...3)
                .font(.title3.weight(.semibold))
                .padding(12)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(focused ? Color.yellow : Color.white.opacity(0.25)))
                .submitLabel(.done)
            HStack(spacing: 14) {
                Button { go(-1) } label: { Image(systemName: "chevron.left.circle.fill").font(.largeTitle) }.disabled(i == 0)
                Text(String(format: "%.1fs", caps[i].outStart)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Button { go(1) } label: { Image(systemName: "chevron.right.circle.fill").font(.largeTitle) }.disabled(i >= caps.count - 1)
            }
            HStack(spacing: 10) {
                Button { scaleSteps -= 1 } label: { Text("A−") }
                Button { scaleSteps += 1 } label: { Text("A+") }
                Button(role: .destructive) { texts[i] = "" } label: { Text("Apagar") }
                Button { showLook = true } label: { Text("Estilo") }
            }
            .buttonStyle(.bordered).font(.callout)
            Text("Escreva o texto no campo acima. Arraste ⇕ para subir ou descer todas as legendas. Ao concluir, o Editto refaz o vídeo com as correções.").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.horizontal).padding(.bottom, 8)
    }

    private var fontName: String {
        let p = v.params
        if !p.captionFont.isEmpty { return p.captionFont }
        return CaptionRenderer(tl).fontName
    }

    private func hideKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }

    private func go(_ d: Int) {
        let n = max(0, min(caps.count - 1, i + d))
        if n != i { i = n }
    }

    private func loadFrame() async {
        guard caps.indices.contains(i) else { return }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: v.url))
        gen.maximumSize = CGSize(width: 720, height: 1280)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        let t = CMTime(seconds: (caps[i].outStart + caps[i].outEnd) / 2, preferredTimescale: 600)
        if let (img, _) = try? await gen.image(at: t) { frame = UIImage(cgImage: img) }
        await studio.player?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func finish() {
        focused = false
        for (k, t) in texts where caps.indices.contains(k) && t.trimmingCharacters(in: .whitespacesAndNewlines) != caps[k].text {
            studio.editCaption(caps[k], text: t.replacingOccurrences(of: "\n", with: " "))
        }
        if abs(dy) > 0.005 {
            let off = ((tl.captionPos.offset + dy) * 1000).rounded() / 1000
            studio.screenEdit("legendas reposicionadas") { $0.captionOffset = off }
            studio.live { $0.captionPos.offset = off }
        }
        if scaleSteps != 0 {
            let sc = max(0.6, min(1.6, (tl.captionPos.scale * pow(1.1, Double(scaleSteps)) * 100).rounded() / 100))
            studio.screenEdit(String(format: "tamanho das legendas %.0f%%", sc * 100)) { $0.captionScale = sc }
            studio.live { $0.captionPos.scale = sc }
        }
        studio.holdAutoApply = false
        dismiss()
        // com mexidas ao vivo, nada é renderizado agora: você confere no player e toca em Salvar vídeo
        if studio.liveTl == nil { Task { await studio.applyScreenEdits() } }
    }
}

/// aparência de todas as legendas (estilo, fonte, cores, formato)
struct CaptionLookSheet: View {
    @ObservedObject var studio: Studio
    let v: VersionInfo
    @Environment(\.dismiss) private var dismiss
    @State private var style = "auto"
    @State private var font = ""
    @State private var color = Color.white
    @State private var hl = Color.yellow
    @State private var textCase = "auto"
    @State private var scale = 1.0
    @State private var offset = 0.0

    var body: some View {
        NavigationStack {
            Form {
                Section("Aparência de todas as legendas") {
                    Picker("Estilo", selection: $style) { Text("Do estilo").tag("auto"); Text("Karaokê").tag("karaoke"); Text("Moderna").tag("moderna"); Text("Mínima").tag("minima"); Text("Clássica").tag("classica"); Text("Elegante").tag("elegante") }
                    Picker("Fonte", selection: $font) { Text("Do estilo").tag(""); ForEach(CaptionRenderer.fontNames, id: \.self) { Text($0).font(Font(CaptionRenderer.uiFont($0, size: 16) as CTFont)).tag($0) } }
                    ColorPicker("A · cor das letras", selection: $color, supportsOpacity: false)
                    ColorPicker("★ · cor do destaque", selection: $hl, supportsOpacity: false)
                    Picker("Formato", selection: $textCase) { Text("Do estilo").tag("auto"); Text("MAIÚSCULAS").tag("upper"); Text("Normal").tag("normal"); Text("minúsculas").tag("lower") }
                    Stepper(String(format: "Tamanho: %.0f%%", scale * 100), value: $scale, in: 0.6...1.6, step: 0.1)
                    Stepper(String(format: "Posição: %+.2f (− sobe, + desce)", offset), value: $offset, in: -0.3...0.2, step: 0.02)
                }
            }
            .navigationTitle("Estilo das legendas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { applyLook(); dismiss() } } }
            .onAppear {
                let p = v.params
                style = p.captionStyle; font = p.captionFont; textCase = p.captionCase; scale = p.captionScale; offset = p.captionOffset
                color = CaptionRenderer.color(hex: p.captionColor).map { Color($0) } ?? .white
                hl = (CaptionRenderer.color(hex: p.captionHighlight) ?? CaptionRenderer.highlights[p.captionHighlight]).map { Color($0) } ?? .yellow
            }
        }
    }

    private func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
    private func applyLook() {
        let p = v.params
        let (st, fo, cs, sc, of) = (style, font, textCase, scale, offset)
        let col = hex(color), hlc = hex(hl)
        let colorChanged = col != (p.captionColor.isEmpty ? "#FFFFFF" : p.captionColor.uppercased())
        let hlOld = (CaptionRenderer.color(hex: p.captionHighlight) ?? CaptionRenderer.highlights[p.captionHighlight]).map { hex(Color($0)) } ?? ""
        guard st != p.captionStyle || fo != p.captionFont || cs != p.captionCase || abs(sc - p.captionScale) > 0.001 || abs(of - p.captionOffset) > 0.001 || colorChanged || hlc != hlOld else { return }
        studio.screenEdit("aparência das legendas") { q in
            q.captionStyle = st; q.captionFont = fo; q.captionCase = cs; q.captionScale = sc; q.captionOffset = of
            if colorChanged { q.captionColor = col }
            if hlc != hlOld { q.captionHighlight = hlc }
        }
        studio.live { t in
            t.captionStyle = st; t.captionPos.font = fo; t.captionPos.textCase = cs; t.captionPos.scale = sc; t.captionPos.offset = of
            if colorChanged { t.captionPos.color = col }
            if hlc != hlOld { t.captionPos.highlight = hlc }
        }
    }
}

/// ✥ Posicionar (porte de ui/canvas_dialog.py): quadro atual com a legenda, a logo e o texto do gancho para arrastar.
/// As áreas dos botões das redes aparecem em vermelho.
struct PositionCanvas: View {
    @ObservedObject var studio: Studio
    let v: VersionInfo
    @Environment(\.dismiss) private var dismiss
    @State private var frame: UIImage?
    @State private var capY = 0.75
    @State private var logoXY: CGPoint? = nil
    @State private var titleY: Double? = nil

    var tl: Timeline { studio.liveTl ?? v.timeline }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let ar = CGFloat(tl.width) / CGFloat(tl.height)
                let h = min(geo.size.height - 20, (geo.size.width - 20) / ar)
                let w = h * ar
                ZStack(alignment: .topLeading) {
                    if let frame { Image(uiImage: frame).resizable().frame(width: w, height: h) } else { Color.black.frame(width: w, height: h) }
                    ForEach(Array((HookTitle.uiZones[v.params.aspect] ?? []).enumerated()), id: \.offset) { _, z in
                        Rectangle().fill(Color.red.opacity(0.22)).frame(width: CGFloat(z.2 - z.0) * w, height: CGFloat(z.3 - z.1) * h).offset(x: CGFloat(z.0) * w, y: CGFloat(z.1) * h)
                    }
                    handle("LEGENDA", color: .yellow, width: w * 0.84, height: h * 0.06)
                        .offset(x: w * 0.08, y: CGFloat(capY) * h - h * 0.03)
                        .gesture(DragGesture(coordinateSpace: .named("canvas")).onChanged { g in capY = max(0.1, min(0.95, Double((g.location.y) / h))) })
                    if let lg = tl.logo, let xy = logoXY {
                        handle("LOGO", color: .cyan, width: CGFloat(lg.w) * w, height: CGFloat(lg.w) * w * 0.6)
                            .offset(x: xy.x * w, y: xy.y * h)
                            .gesture(DragGesture(coordinateSpace: .named("canvas")).onChanged { g in logoXY = CGPoint(x: max(0, min(1 - lg.w, Double(g.location.x / w))), y: max(0, min(0.95, Double(g.location.y / h)))) })
                    }
                    if let t = tl.title, let ty = titleY {
                        handle("TEXTO DO GANCHO", color: .orange, width: w * 0.84, height: CGFloat(t.h) * h)
                            .offset(x: w * 0.08, y: CGFloat(ty) * h)
                            .gesture(DragGesture(coordinateSpace: .named("canvas")).onChanged { g in titleY = max(0.02, min(0.9, Double(g.location.y / h))) })
                    }
                }
                .frame(width: w, height: h)
                .coordinateSpace(name: "canvas")
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .background(Color.black)
            .navigationTitle("✥ Posicionar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Aplicar") { apply(); dismiss() } }
            }
            .task {
                capY = (tl.captionPos.y ?? 0.75) + tl.captionPos.offset
                if let lg = tl.logo { logoXY = CGPoint(x: lg.x, y: lg.y) }
                titleY = tl.title?.y
                let gen = AVAssetImageGenerator(asset: AVURLAsset(url: v.url))
                gen.maximumSize = CGSize(width: 720, height: 1280)
                let t = studio.player?.currentTime() ?? .zero
                if let (img, _) = try? await gen.image(at: t) { frame = UIImage(cgImage: img) }
            }
        }
    }

    private func handle(_ label: String, color: Color, width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4).stroke(color, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
            .background(color.opacity(0.12))
            .overlay(Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(color))
            .frame(width: max(30, width), height: max(18, height))
    }

    private func apply() {
        let base = tl.captionPos.y ?? 0.75
        let newOff = ((capY - base) * 1000).rounded() / 1000
        if abs(newOff - tl.captionPos.offset) > 0.005 { studio.screenEdit("legenda reposicionada") { $0.captionOffset = newOff }; studio.live { $0.captionPos.offset = newOff } }
        if let xy = logoXY, let lg = tl.logo, abs(xy.x - lg.x) > 0.005 || abs(xy.y - lg.y) > 0.005 {
            let pos = String(format: "xy:%.3f,%.3f", xy.x, xy.y)
            studio.screenEdit("logo reposicionada") { $0.logoPos = pos }
            studio.live { $0.logo?.x = xy.x; $0.logo?.y = xy.y }
        }
        if let ty = titleY, let t = tl.title, abs(ty - t.y) > 0.005 { studio.screenEdit("texto do gancho reposicionado") { $0.hookTitleY = ty }; studio.live { $0.title?.y = ty } }
    }
}

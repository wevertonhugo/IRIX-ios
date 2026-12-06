import UIKit
import CoreImage

/// Efeitos dos pacotes Editto v1 e v2: 22 filtros de imagem ("fx_<nome>") e 16 sobreposições PNG ("ov_<arquivo>").
/// Entram como cartões da timeline (início e fim), com entrada e saída suaves.
final class PackFxRenderer {
    struct Filter { let id: String; let name: String; let category: String }
    static let filters: [Filter] =
        EdittoEffect.allCases.map { Filter(id: "fx_" + $0.rawValue, name: $0.title, category: $0.category) }
        + EdittoEffectV2.allCases.map { Filter(id: "fx2_" + $0.rawValue, name: $0.title, category: "Criativo") }
    static let overlays: [(id: String, name: String)] = [
        ("ov_01_cinematic_scanlines", "Linhas de cinema"), ("ov_02_cinematic_lightleak", "Vazamento de luz"), ("ov_03_camera_focus", "Foco de câmera"),
        ("ov_04_film_dust", "Poeira de filme"), ("ov_05_halftone", "Retícula pop"), ("ov_06_speedlines", "Linhas de velocidade"),
        ("ov_07_viewfinder_frame", "Visor de gravação"), ("ov_08_neon_pulse", "Pulso neon"), ("ov_09_lightning_overlay", "Raios elétricos"),
        ("ov_10_confetti", "Confete"), ("ov_11_soft_hearts", "Corações"), ("ov_12_warm_flame_edges", "Chamas nas bordas"),
        ("ov_13_hud_grid", "Grade HUD"), ("ov_14_sunburst", "Raios de sol"), ("ov_15_bokeh", "Bokeh"), ("ov_16_minimal_corner_frame", "Moldura minimalista"),
    ]
    static func isPack(_ kind: String) -> Bool { kind.hasPrefix("fx_") || kind.hasPrefix("fx2_") || kind.hasPrefix("ov_") }
    static func name(_ kind: String) -> String { filters.first { $0.id == kind }?.name ?? overlays.first { $0.id == kind }?.name ?? kind }

    private static var pngCache: [String: CIImage] = [:]
    private static let lock = NSLock()
    static func overlayImage(_ kind: String) -> CIImage? {
        let file = String(kind.dropFirst(3))
        lock.lock(); defer { lock.unlock() }
        if let c = pngCache[file] { return c }
        guard let url = Bundle.main.url(forResource: file, withExtension: "png"), let img = CIImage(contentsOf: url) else { return nil }
        pngCache[file] = img
        return img
    }

    private let cards: [MotionCard]
    init(_ tl: Timeline) { cards = (tl.cards ?? []).filter { Self.isPack($0.kind) } }
    var isEmpty: Bool { cards.isEmpty }
    func active(_ t: Double) -> Bool { cards.contains { t >= $0.start && t < $0.end } }

    func apply(_ img: CIImage, t: Double) -> CIImage {
        var out = img
        for c in cards where t >= c.start && t < c.end {
            let fade = min(1, (t - c.start) / 0.3, (c.end - t) / 0.3)
            let amount = 0.7
            out = Self.render(c.kind, out, t: t - c.start, amount: amount, mix: fade, tint: c.color.flatMap { CaptionRenderer.color(hex: $0) })
        }
        return out
    }

    /// aplica um efeito do pacote a um quadro (também usado nas prévias)
    static func render(_ kind: String, _ src: CIImage, t: Double, amount: Double, mix: Double = 1, tint: UIColor? = nil) -> CIImage {
        let ext = src.extent
        var fx: CIImage
        if kind.hasPrefix("ov_") {
            guard var ov = overlayImage(kind) else { return src }
            // camada tingida na cor escolhida (mantém luz e sombra da original)
            if let tint { ov = ov.applyingFilter("CIColorMonochrome", parameters: [kCIInputColorKey: CIColor(color: tint), kCIInputIntensityKey: 1]).applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.08]) }
            let base = ext.origin == .zero ? src : src.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))
            fx = EdittoOverlayComposer.overlay(ov, on: base, opacity: CGFloat(0.35 + 0.65 * amount))
            if ext.origin != .zero { fx = fx.transformed(by: CGAffineTransform(translationX: ext.minX, y: ext.minY)) }
        } else if kind.hasPrefix("fx2_"), let e = EdittoEffectV2(rawValue: String(kind.dropFirst(4))) {
            fx = EdittoEffectsEngineV2.shared.process(src, time: t, effect: e, amount: amount)
        } else if kind.hasPrefix("fx_"), let e = EdittoEffect(rawValue: String(kind.dropFirst(3))) {
            fx = EdittoEffectsEngine.shared.process(src, time: t, effect: e, amount: amount)
        } else { return src }
        fx = fx.cropped(to: ext)
        if mix >= 0.999 { return fx }
        return fx.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, mix)))]).composited(over: src).cropped(to: ext)
    }

    // MARK: sons do pacote
    static let sounds: [(id: String, name: String)] = [
        ("whoosh_soft", "Whoosh suave"), ("pop_ui", "Pop de interface"), ("impact_soft", "Impacto suave"), ("shimmer", "Brilho"),
        ("riser_sweep", "Subida (riser)"), ("digital_click", "Clique digital"), ("magic_sparkle", "Brilho mágico"), ("bass_drop", "Bass drop"),
    ]
}

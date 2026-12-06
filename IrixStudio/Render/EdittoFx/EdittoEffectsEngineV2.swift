import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Efeitos criativos adicionais. Entrada/saída em CIImage; intensidade entre 0 e 1.
public enum EdittoEffectV2: String, CaseIterable, Codable, Identifiable {
    case edgeGlow, pixelMosaic, comicPoster, thermalMap, vhsTape, radialDream
    case mirrorKaleidoscope, negativeFlash, tealOrange, softVignette, motionEcho, spotlight
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .edgeGlow: return "Contorno luminoso"
        case .pixelMosaic: return "Mosaico digital"
        case .comicPoster: return "Quadrinhos"
        case .thermalMap: return "Visão térmica"
        case .vhsTape: return "VHS retrô"
        case .radialDream: return "Sonho radial"
        case .mirrorKaleidoscope: return "Kaleidoscópio"
        case .negativeFlash: return "Flash negativo"
        case .tealOrange: return "Teal & Orange"
        case .softVignette: return "Vinheta suave"
        case .motionEcho: return "Eco de movimento"
        case .spotlight: return "Foco de luz"
        }
    }
}

public final class EdittoEffectsEngineV2 {
    public static let shared = EdittoEffectsEngineV2()
    private init() {}

    public func process(_ source: CIImage, time: Double,
                        effect: EdittoEffectV2, amount: Double = 0.7) -> CIImage {
        let a = CGFloat(min(1, max(0, amount)))
        switch effect {
        case .edgeGlow:
            let edges = source.clampedToExtent().applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 3 + 7*a])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.6])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0.15*a, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0.75*a, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: a, y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
                ])
            return edges.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: source]).cropped(to: source.extent)
        case .pixelMosaic:
            let scale = 8 + 42*a
            return source.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: scale,
                kCIInputCenterKey: CIVector(x: source.extent.midX, y: source.extent.midY)
            ]).cropped(to: source.extent)
        case .comicPoster:
            let poster = source.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 4 + 8*(1-a)])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.3])
            let lines = source.clampedToExtent().applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2.5 + 4*a])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 2])
                .applyingFilter("CIColorInvert").cropped(to: source.extent)
            return lines.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: poster]).cropped(to: source.extent)
        case .thermalMap:
            let heat = source.applyingFilter("CIThermal")
            return mix(source, heat.cropped(to: source.extent), opacity: 0.35 + 0.65*a)
        case .vhsTape:
            let chroma = source.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.75, kCIInputContrastKey: 1.12
            ])
            let jitter = CGFloat((sin(time*31) > 0.88 ? 3.5 : 0) * Double(a))
            return chroma.transformed(by: CGAffineTransform(translationX: jitter, y: 0))
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.15 + 0.7*a])
                .cropped(to: source.extent)
        case .radialDream:
            let blurred = source.clampedToExtent().applyingFilter("CIZoomBlur", parameters: [
                kCIInputCenterKey: CIVector(x: source.extent.midX, y: source.extent.midY),
                kCIInputAmountKey: 8 + 24*a
            ]).cropped(to: source.extent)
            return mix(source, blurred, opacity: 0.12 + 0.32*a)
        case .mirrorKaleidoscope:
            let k = source.applyingFilter("CIKaleidoscope", parameters: [
                kCIInputCenterKey: CIVector(x: source.extent.midX, y: source.extent.midY),
                "inputCount": 4 + 8*a,
                "inputAngle": time * 0.08
            ])
            return mix(source, k.cropped(to: source.extent), opacity: 0.35 + 0.65*a)
        case .negativeFlash:
            let negative = source.applyingFilter("CIColorInvert")
            let pulse = max(0, sin(time * .pi * 2 * 3))
            return mix(source, negative, opacity: CGFloat(pulse) * a)
        case .tealOrange:
            let color = source.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.12 + 0.35*a,
                kCIInputContrastKey: 1.08 + 0.22*a
            ]).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1.06, y: 0.02, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1.02, z: 0.02, w: 0),
                "inputBVector": CIVector(x: 0.01, y: 0.08, z: 1.08, w: 0)
            ])
            return mix(source, color, opacity: a)
        case .softVignette:
            return source.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: 0.5 + 1.5*a,
                kCIInputRadiusKey: 1.2 + 1.2*a
            ])
        case .motionEcho:
            let ghost = source.transformed(by: CGAffineTransform(translationX: CGFloat(2 + 9*a), y: 0))
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.65])
            return mix(source, ghost.cropped(to: source.extent), opacity: 0.12 + 0.28*a)
        case .spotlight:
            let r = min(source.extent.width, source.extent.height) * (0.45 + 0.25*(1-a))
            return source.applyingFilter("CIVignetteEffect", parameters: [
                kCIInputCenterKey: CIVector(x: source.extent.midX, y: source.extent.midY),
                kCIInputRadiusKey: r, kCIInputIntensityKey: 0.6 + 0.4*a, "inputFalloff": 0.6
            ]).cropped(to: source.extent)
        }
    }

    private func mix(_ base: CIImage, _ effect: CIImage, opacity: CGFloat) -> CIImage {
        let alpha = effect.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)
        ])
        return alpha.composited(over: base).cropped(to: base.extent)
    }
}

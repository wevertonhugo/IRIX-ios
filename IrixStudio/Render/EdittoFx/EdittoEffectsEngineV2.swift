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
            let edges = source.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 3 + 7*a])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 2])
            let neon = edges.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.2, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.7, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0)
            ])
            return mix(source, neon, opacity: 0.25 + 0.65*a)
        case .pixelMosaic:
            let scale = 8 + 42*a
            return source.applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: scale,
                kCIInputCenterKey: CIVector(x: source.extent.midX, y: source.extent.midY)
            ]).cropped(to: source.extent)
        case .comicPoster:
            let poster = source.applyingFilter("CIColorPosterize", parameters: ["inputLevels": 4 + 8*(1-a)])
            let edges = source.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 2.5 + 4*a])
                .applyingFilter("CIColorInvert")
            return mix(poster, edges, opacity: 0.12 + 0.3*a)
        case .thermalMap:
            let gray = source.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            let heat = gray.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 3000 + 1500*a, y: 0)
            ]).applyingFilter("CIColorInvert")
            return mix(source, heat, opacity: 0.35 + 0.65*a)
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
            let center = CIVector(x: source.extent.midX, y: source.extent.midY)
            let mask = CIImage(color: .black).cropped(to: source.extent)
                .applyingFilter("CIRadialGradient", parameters: [
                    "inputCenter": center,
                    "inputRadius0": min(source.extent.width, source.extent.height) * (0.12 + 0.18*a),
                    "inputRadius1": max(source.extent.width, source.extent.height) * 0.72,
                    "inputColor0": CIColor.white,
                    "inputColor1": CIColor.black
                ]).cropped(to: source.extent)
            let dark = source.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.48*a])
            return dark.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: source,
                kCIInputMaskImageKey: mask
            ])
        }
    }

    private func mix(_ base: CIImage, _ effect: CIImage, opacity: CGFloat) -> CIImage {
        let alpha = effect.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)
        ])
        return alpha.composited(over: base).cropped(to: base.extent)
    }
}

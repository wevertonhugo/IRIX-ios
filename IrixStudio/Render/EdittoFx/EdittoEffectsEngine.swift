import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation

/// Efeitos adicionais para o Editto. Renderiza um frame por vez.
/// Aplique `process(_:time:effect:amount:)` antes de compor overlays/títulos.
public enum EdittoEffect: String, CaseIterable, Codable, Identifiable {
    case cinematicGlow
    case vintageFilm
    case chromaticShift
    case noirContrast
    case dreamSoft
    case sharpenPop
    case coolTech
    case warmSunset
    case pulseZoom
    case glitchFlash

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cinematicGlow: return "Brilho cinematográfico"
        case .vintageFilm: return "Filme vintage"
        case .chromaticShift: return "Aberração cromática"
        case .noirContrast: return "Noir dramático"
        case .dreamSoft: return "Sonho suave"
        case .sharpenPop: return "Nitidez pop"
        case .coolTech: return "Azul tecnológico"
        case .warmSunset: return "Pôr do sol"
        case .pulseZoom: return "Zoom pulsante"
        case .glitchFlash: return "Glitch flash"
        }
    }

    public var category: String {
        switch self {
        case .cinematicGlow, .dreamSoft, .warmSunset: return "Cinematográfico"
        case .vintageFilm, .noirContrast: return "Filme"
        case .chromaticShift, .coolTech, .glitchFlash: return "Criativo"
        case .sharpenPop: return "Imagem"
        case .pulseZoom: return "Movimento"
        }
    }
}

public final class EdittoEffectsEngine {
    public static let shared = EdittoEffectsEngine()
    private let context = CIContext(options: [.useSoftwareRenderer: false])
    private init() {}

    /// `amount` deve ficar entre 0 e 1. `time` é o tempo do clipe em segundos.
    public func process(_ input: CIImage, time: Double,
                        effect: EdittoEffect, amount: Double = 0.7) -> CIImage {
        let a = CGFloat(min(1, max(0, amount)))
        switch effect {
        case .cinematicGlow:
            let bloom = CIFilter.bloom()
            bloom.inputImage = input
            bloom.intensity = Float(0.25 + 1.1 * a)
            bloom.radius = Float(8 + 22 * a)
            return blend(bloom.outputImage ?? input, over: input, opacity: 0.75)
        case .vintageFilm:
            let f = CIFilter.sepiaTone()
            f.inputImage = input
            f.intensity = Float(0.18 + 0.62 * a)
            return addGrain(f.outputImage ?? input, time: time, amount: a * 0.12)
        case .chromaticShift:
            let shift = CGFloat(1 + 7 * a)
            let red = input.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ]).transformed(by: CGAffineTransform(translationX: shift, y: 0))
            let blue = input.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ]).transformed(by: CGAffineTransform(translationX: -shift, y: 0))
            return composite([input, red, blue], extent: input.extent)
        case .noirContrast:
            return input.applyingFilter("CIPhotoEffectNoir")
                .applyingFilter("CIColorControls", parameters: [
                    kCIInputContrastKey: 1.0 + 0.65 * a,
                    kCIInputBrightnessKey: -0.04 * a
                ])
        case .dreamSoft:
            let blur = input.clampedToExtent().applyingGaussianBlur(sigma: 3 + 9 * a)
                .cropped(to: input.extent)
            return blend(blur, over: input, opacity: 0.12 + 0.28 * a)
        case .sharpenPop:
            return input.applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: 1.5 + 2.5 * a,
                kCIInputIntensityKey: 0.35 + 1.1 * a
            ])
        case .coolTech:
            return input.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.05 + 0.2 * a,
                kCIInputContrastKey: 1.05 + 0.2 * a
            ]).applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 7800 - 900 * a, y: 0)
            ])
        case .warmSunset:
            return input.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 4800 + 700 * (1-a), y: 0)
            ]).applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.0 + 0.25 * a
            ])
        case .pulseZoom:
            let pulse = 1.0 + 0.025 * a * (0.5 + 0.5 * sin(time * 2 * .pi * 1.2))
            let t = CGAffineTransform(translationX: -input.extent.midX, y: -input.extent.midY)
                .scaledBy(x: pulse, y: pulse)
                .translatedBy(x: input.extent.midX, y: input.extent.midY)
            return input.transformed(by: t).cropped(to: input.extent)
        case .glitchFlash:
            let phase = sin(time * 2 * .pi * 5)
            let offset = CGFloat((phase > 0.82 ? 10 : 0) * a)
            let shifted = input.transformed(by: CGAffineTransform(translationX: offset, y: 0))
            return blend(shifted, over: input, opacity: 0.22 + 0.25 * a)
        }
    }

    private func blend(_ top: CIImage, over bottom: CIImage, opacity: CGFloat) -> CIImage {
        top.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)
        ]).composited(over: bottom)
    }

    private func composite(_ images: [CIImage], extent: CGRect) -> CIImage {
        images.dropFirst().reduce(images.first ?? CIImage.empty()) { acc, image in
            image.composited(over: acc)
        }.cropped(to: extent)
    }

    private func addGrain(_ image: CIImage, time: Double, amount: CGFloat) -> CIImage {
        // Ruído sutil animado; use um seed temporal para evitar padrão estático.
        let random = CIFilter.randomGenerator().outputImage ?? CIImage.empty()
        let noise = random.cropped(to: image.extent)
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0,
                kCIInputContrastKey: 1.8
            ])
        return blend(noise, over: image, opacity: amount * CGFloat(0.85 + 0.15 * sin(time * 13)))
    }
}

/// Helpers para desenhar um overlay PNG sobre o frame no mesmo espaço de coordenadas.
public enum EdittoOverlayComposer {
    public static func overlay(_ image: CIImage, on frame: CIImage,
                               opacity: CGFloat = 1) -> CIImage {
        let fitted = image.transformed(by: CGAffineTransform(
            scaleX: frame.extent.width / image.extent.width,
            y: frame.extent.height / image.extent.height
        )).cropped(to: frame.extent)
        let adjusted = fitted.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)
        ])
        return adjusted.composited(over: frame)
    }
}

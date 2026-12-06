import XCTest
import SwiftUI
import UIKit
import CoreImage
@testable import IrixStudio

/// fotografa as telas novas (mockup Editto) para conferência visual
@MainActor
final class ScreensTests: XCTestCase {
    private func shot<V: View>(_ name: String, _ view: V) async {
        let size = CGSize(width: 393, height: 852)
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { XCTFail("sem cena"); return }
        let win = UIWindow(windowScene: scene)
        win.frame = CGRect(origin: .zero, size: size)
        win.windowLevel = .alert + 1
        win.overrideUserInterfaceStyle = .dark
        let host = UIHostingController(rootView: view.preferredColorScheme(.dark))
        win.rootViewController = host
        win.makeKeyAndVisible()
        try? await Task.sleep(nanoseconds: 1_800_000_000)
        let img = UIGraphicsImageRenderer(size: size).image { _ in win.drawHierarchy(in: win.bounds, afterScreenUpdates: true) }
        print("FRAME_tela_\(name)_BEGIN" + img.jpegData(compressionQuality: 0.6)!.base64EncodedString() + "FRAME_END")
        win.isHidden = true
    }

    func testScreens() async {
        let studio = Studio()
        await shot("abertura", SplashView())
        await shot("inicio", ContentView())
        await shot("stories", StoriesSheet(studio: studio, onRecord: { _ in }))
        await shot("efeitos", EffectsGallerySheet(studio: studio))
        await shot("carrossel", CarouselSheet(studio: studio))
        await shot("mais", ScrollView { MoreTab(studio: studio, openProjects: {}, openTemplates: {}, openSettings: {}, openReport: {}, openProfile: {}).padding() }.background(IX.bg))
        await shot("templates", ScrollView { TemplatesTab(studio: studio, onTool: { _ in }).padding() }.background(IX.bg))
    }

    /// os 38 efeitos dos pacotes v1 e v2 aplicados numa imagem (conferência visual)
    func testPackEffects() {
        let base = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 270, height: 480))
            .applyingFilter("CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 480), "inputPoint1": CIVector(x: 270, y: 0),
                                                          "inputColor0": CIColor(red: 0.45, green: 0.3, blue: 0.9), "inputColor1": CIColor(red: 0.95, green: 0.5, blue: 0.25)])
            .cropped(to: CGRect(x: 0, y: 0, width: 270, height: 480))
        let face = CIImage(color: CIColor(red: 0.95, green: 0.8, blue: 0.7)).cropped(to: CGRect(x: 95, y: 200, width: 80, height: 110))
        let src = face.composited(over: base)
        let ids = PackFxRenderer.filters.map(\.id) + PackFxRenderer.overlays.map(\.id)
        XCTAssertEqual(ids.count, 38)
        let ctx = CIContext()
        var imgs: [UIImage] = []
        for id in ids {
            let out = PackFxRenderer.render(id, src, t: 0.4, amount: 0.75)
            XCTAssertEqual(out.extent.width, 270, accuracy: 1, id)
            if let cg = ctx.createCGImage(out, from: src.extent) { imgs.append(UIImage(cgImage: cg)) }
        }
        XCTAssertEqual(imgs.count, 38)
        let cols = 8, w: CGFloat = 135, h: CGFloat = 240
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: w * CGFloat(cols), height: h * CGFloat((imgs.count + cols - 1) / cols))).image { _ in
            for (i, im) in imgs.enumerated() { im.draw(in: CGRect(x: CGFloat(i % cols) * w, y: CGFloat(i / cols) * h, width: w, height: h)) }
        }
        print("FRAME_pacote_BEGIN" + sheet.jpegData(compressionQuality: 0.6)!.base64EncodedString() + "FRAME_END")
        XCTAssertEqual(AudioEngine.packSound("bass_drop")?.count, 2)
    }

    /// os novos estilos (texto atrás, título misto, recorte, colagem, sol, faixa, nuvem…) numa imagem de exemplo
    func testStyles() {
        let W: CGFloat = 540, H: CGFloat = 960
        let base = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
            .applyingFilter("CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: H), "inputPoint1": CIVector(x: W, y: 0),
                                                          "inputColor0": CIColor(red: 0.25, green: 0.3, blue: 0.4), "inputColor1": CIColor(red: 0.5, green: 0.4, blue: 0.3)])
            .cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        let body = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.12)).cropped(to: CGRect(x: 150, y: 0, width: 240, height: 520))
        let head = CIImage(color: CIColor(red: 0.85, green: 0.65, blue: 0.55)).cropped(to: CGRect(x: 205, y: 520, width: 130, height: 170))
        let src = head.composited(over: body.composited(over: base))
        let ctx = CIContext()
        var imgs: [UIImage] = []
        for it in StyleFxRenderer.items {
            let out = StyleFxRenderer.preview(it.id, src, color: it.id == "st_atras" ? "#2EC4B6" : nil)
            XCTAssertEqual(out.extent.width, W, accuracy: 1, it.id)
            if let cg = ctx.createCGImage(out, from: src.extent) { imgs.append(UIImage(cgImage: cg)) }
        }
        let cap = CaptionGallerySheet.preview("bilhete", "amarelo")
        imgs.append(cap)
        // camada tingida e cartão com cor própria
        if let cg = ctx.createCGImage(PackFxRenderer.render("ov_10_confetti", src, t: 0.4, amount: 0.8, tint: UIColor(red: 0.2, green: 0.8, blue: 1, alpha: 1)), from: src.extent) { imgs.append(UIImage(cgImage: cg)) }
        var tl = Timeline(sourceWidth: Int(W), sourceHeight: Int(H), width: Int(W), height: Int(H), fps: 30, clips: [])
        var card = MotionCard(kind: "titulo", start: 0, end: 5, title: "Cor própria", highlight: "própria"); card.color = "#2EC4B6"
        tl.cards = [card]; tl.cardColor = "#FF7A1A"
        if let ov = CardRenderer(tl).overlay(at: 2), let cg = ctx.createCGImage(ov.composited(over: src), from: src.extent) { imgs.append(UIImage(cgImage: cg)) }
        // legenda Pill com fundo escolhido
        if let pill = CaptionRenderer.templateImage("pill", parts: [("Fundo", .white), ("escolhido", .yellow)], hi: 1, font: .systemFont(ofSize: 40, weight: .black), maxWidth: 500, box: UIColor(red: 0.1, green: 0.2, blue: 0.6, alpha: 1)) {
            imgs.append(UIGraphicsImageRenderer(size: CGSize(width: 540, height: 960)).image { c in UIColor.gray.setFill(); c.fill(CGRect(x: 0, y: 0, width: 540, height: 960)); pill.draw(at: CGPoint(x: 20, y: 440)) })
        }
        // objetos 3D
        let objs = ["esfera", "rosquinha", "cubo", "robo"].compactMap { Fx3D.frames($0, color: .orange, size: 200, frames: 4).first }
        XCTAssertEqual(objs.count, 4)
        imgs.append(UIGraphicsImageRenderer(size: CGSize(width: 540, height: 960)).image { ctx in
            UIColor.darkGray.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 540, height: 960))
            for (i, o) in objs.enumerated() { o.draw(in: CGRect(x: CGFloat(i % 2) * 270 + 35, y: CGFloat(i / 2) * 300 + 150, width: 200, height: 200)) }
        })
        let cols = 5, w: CGFloat = 216, h: CGFloat = 384
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: w * CGFloat(cols), height: h * CGFloat((imgs.count + cols - 1) / cols))).image { _ in
            for (i, im) in imgs.enumerated() { im.draw(in: CGRect(x: CGFloat(i % cols) * w, y: CGFloat(i / cols) * h, width: w, height: h)) }
        }
        print("FRAME_estilos_BEGIN" + sheet.jpegData(compressionQuality: 0.6)!.base64EncodedString() + "FRAME_END")
    }
}

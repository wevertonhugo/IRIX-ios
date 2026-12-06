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
}

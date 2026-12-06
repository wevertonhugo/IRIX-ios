import XCTest
import SwiftUI
import UIKit
@testable import IrixStudio

/// fotografa as telas novas (mockup Editto) para conferência visual
@MainActor
final class ScreensTests: XCTestCase {
    private func shot<V: View>(_ name: String, _ view: V) async {
        let size = CGSize(width: 393, height: 852)
        let win = UIWindow(frame: CGRect(origin: .zero, size: size))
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
}

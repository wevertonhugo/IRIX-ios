import Foundation
import SwiftUI
import UIKit

/// Confere no GitHub se saiu uma compilação mais nova do Editto e oferece instalar pelo SideStore.
struct UpdateInfo: Equatable {
    var run: Int
    var version: String
    var url: URL
    var published: Date?
}

enum Updates {
    static let repo = "wevertonhugo/IRIX-ios"
    /// número da compilação deste app (gravado pelo GitHub Actions no Info.plist)
    static var currentRun: Int {
        if let n = Bundle.main.object(forInfoDictionaryKey: "IrixRun") as? Int { return n }
        if let s = Bundle.main.object(forInfoDictionaryKey: "IrixRun") as? String, let n = Int(s) { return n }
        return 0
    }

    static func latest() async -> UpdateInfo? {
        guard let u = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=10") else { return nil }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        let iso = ISO8601DateFormatter()
        var best: UpdateInfo?
        for rel in arr {
            guard (rel["draft"] as? Bool) != true, (rel["prerelease"] as? Bool) != true,
                  let tag = rel["tag_name"] as? String, tag.hasPrefix("build-"), let n = Int(tag.dropFirst(6)),
                  let assets = rel["assets"] as? [[String: Any]],
                  let a = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".ipa") == true }),
                  let s = a["browser_download_url"] as? String, let url = URL(string: s) else { continue }
            let name = a["name"] as? String ?? ""
            let ver = name.components(separatedBy: "-v").dropFirst().first?.components(separatedBy: "-build").first ?? ""
            if best == nil || n > best!.run {
                best = UpdateInfo(run: n, version: ver, url: url, published: (rel["published_at"] as? String).flatMap { iso.date(from: $0) })
            }
        }
        return best
    }

    /// devolve a atualização se houver uma mais nova que este app (e que você não mandou ignorar)
    static func check() async -> UpdateInfo? {
        let cur = currentRun
        guard cur > 0, let l = await latest(), l.run > cur else { return nil }
        if UserDefaults.standard.integer(forKey: "update_skip") >= l.run { return nil }
        return l
    }

    /// abre direto no SideStore (instala por cima, sem perder nada); se não houver SideStore, baixa pelo Safari
    @MainActor static func install(_ u: UpdateInfo) {
        let enc = u.url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? u.url.absoluteString
        if let side = URL(string: "sidestore://install?url=\(enc)") {
            UIApplication.shared.open(side) { ok in if !ok { UIApplication.shared.open(u.url) } }
        } else {
            UIApplication.shared.open(u.url)
        }
    }
}

/// faixa no topo avisando da versão nova
struct UpdateBanner: View {
    let info: UpdateInfo
    var onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "arrow.down.app.fill").foregroundStyle(.green)
                Text("Nova versão do Editto: v\(info.version) (compilação \(info.run))").font(.callout.weight(.semibold))
                Spacer()
                Button { onClose() } label: { Image(systemName: "xmark").font(.caption) }
            }
            Text("Você está na compilação \(Updates.currentRun). Instalar pelo SideStore mantém os seus projetos. Se for instalar de outro jeito, faça antes o backup em Ajustes.").font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { Updates.install(info) } label: { Label("Instalar pelo SideStore", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity).padding(8).background(Color.green.opacity(0.25), in: RoundedRectangle(cornerRadius: 10)) }
                Button { UIApplication.shared.open(info.url) } label: { Text("Só baixar").padding(8).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10)) }
                Button { UserDefaults.standard.set(info.run, forKey: "update_skip"); onClose() } label: { Text("Pular").padding(8) }
            }.font(.caption.weight(.semibold))
        }
        .padding(12)
        .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }
}

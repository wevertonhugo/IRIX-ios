import Foundation
import Photos
import Vision
import UIKit
import AVFoundation

/// Fotos e vídeos do iPhone como B-roll. O app indexa a galeria (ou um álbum) com a classificação de imagens
/// do Vision, tudo no aparelho: cada item ganha etiquetas em inglês ("beach", "coffee", "dog"...), que são
/// comparadas com as buscas de cada frase, do mesmo jeito que as etiquetas do Pixabay.
struct PhotoLibrarySource: BrollSource {
    var name: String { "Fotos do iPhone" }
    var photos: Bool { false }

    static let enabledKey = "photos_broll"
    static let albumKey = "photos_broll_album"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static var albumId: String? { UserDefaults.standard.string(forKey: albumKey) }

    /// etiquetas genéricas demais (aparecem em quase toda foto e não dizem a cena)
    static let generic: Set<String> = ["people", "adult", "person", "clothing", "indoor", "outdoor", "structure", "material", "textile", "wood_processed",
                                       "screenshot", "document", "text", "selfie", "portrait", "face", "head", "hair", "skin", "arm", "hand", "finger",
                                       "interior_room", "room", "wall", "ceiling", "floor", "sky", "light", "dark", "night", "blue_sky", "shirt", "jacket", "t_shirt"]

    struct Entry: Codable { var labels: [String]; var kind: String; var w: Int; var h: Int; var dur: Double }

    static var indexURL: URL { IrixSettings.dataDir.appendingPathComponent("photo_index.json") }
    static func loadIndex() -> [String: Entry] {
        guard let d = try? Data(contentsOf: indexURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: d)) ?? [:]
    }
    static func saveIndex(_ ix: [String: Entry]) { if let d = try? JSONEncoder().encode(ix) { try? d.write(to: indexURL) } }

    static var authorized: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return s == .authorized || s == .limited
    }
    static func requestAccess() async -> Bool {
        let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return s == .authorized || s == .limited
    }

    static func albums() -> [(id: String, title: String)] {
        var out: [(String, String)] = []
        for type in [PHAssetCollectionType.album, .smartAlbum] {
            let r = PHAssetCollection.fetchAssetCollections(with: type, subtype: .any, options: nil)
            r.enumerateObjects { c, _, _ in
                if PHAsset.fetchAssets(in: c, options: nil).count > 0, let t = c.localizedTitle { out.append((c.localIdentifier, t)) }
            }
        }
        return out.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    /// itens usáveis: vídeos de 2 s a 3 min e fotos (sem capturas de tela), os mais recentes primeiro
    static func assets(limit: Int = 1500) -> [PHAsset] {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.fetchLimit = limit
        let r: PHFetchResult<PHAsset>
        if let id = albumId, let c = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            r = PHAsset.fetchAssets(in: c, options: o)
        } else { r = PHAsset.fetchAssets(with: o) }
        var out: [PHAsset] = []
        r.enumerateObjects { a, _, _ in
            if a.mediaType == .video && a.duration >= 2 && a.duration <= 180 { out.append(a) }
            else if a.mediaType == .image && !a.mediaSubtypes.contains(.photoScreenshot) { out.append(a) }
        }
        return out
    }

    static func thumbnail(_ a: PHAsset) -> CGImage? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.deliveryMode = .fastFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false
        var img: UIImage?
        PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 360, height: 360), contentMode: .aspectFill, options: o) { i, _ in img = i }
        return img?.cgImage
    }

    static func labels(_ cg: CGImage) -> [String] {
        let req = VNClassifyImageRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).filter { $0.confidence >= 0.35 && !generic.contains($0.identifier) }
            .sorted { $0.confidence > $1.confidence }.prefix(10).map(\.identifier)
    }

    /// indexa o que falta (no máximo `budget` itens por vez, para não travar)
    @discardableResult
    static func updateIndex(budget: Int = 400, progress: ((Int, Int) -> Void)? = nil) async -> (indexed: Int, total: Int) {
        guard authorized else { return (0, 0) }
        return await Task.detached(priority: .userInitiated) {
            var ix = loadIndex()
            let all = assets()
            let todo = all.filter { ix[$0.localIdentifier] == nil }.prefix(budget)
            var n = 0
            for a in todo {
                guard let cg = thumbnail(a) else { continue }
                ix[a.localIdentifier] = Entry(labels: labels(cg), kind: a.mediaType == .video ? "video" : "image", w: a.pixelWidth, h: a.pixelHeight, dur: a.duration)
                n += 1
                if n % 25 == 0 { saveIndex(ix); progress?(n, todo.count) }
            }
            let live = Set(all.map(\.localIdentifier))
            saveIndex(ix)
            return (ix.keys.filter { live.contains($0) }.count, all.count)
        }.value
    }

    func search(_ query: String, lang: String) async throws -> [BrollCandidate] {
        let ix = Self.loadIndex()
        let q = Set(BrollConcepts.tagTokens(query).filter { $0.count >= 3 })
        guard !q.isEmpty else { return [] }
        var scored: [(Int, String, Entry)] = []
        for (id, e) in ix {
            let toks = Set(e.labels.flatMap { BrollConcepts.tagTokens($0.replacingOccurrences(of: "_", with: " ")) })
            let hits = toks.filter { t in q.contains { $0 == t || (t.count >= 4 && $0.hasPrefix(t)) || ($0.count >= 4 && t.hasPrefix($0)) } }.count
            if hits > 0 { scored.append((hits, id, e)) }
        }
        return scored.sorted { $0.0 > $1.0 }.prefix(12).map { (_, id, e) in
            BrollCandidate(provider: "Fotos", id: id, url: nil, path: nil, width: e.w, height: e.h, duration: e.kind == "video" ? e.dur : 0,
                           credit: "Sua galeria", page: "Fotos do iPhone", tags: e.labels.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", "),
                           kind: e.kind, popularity: 0.5, extra: id)
        }
    }

    /// copia o item da galeria para o app (baixa do iCloud se preciso)
    func fetch(_ c: BrollCandidate) async throws -> String {
        guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [c.id], options: nil).firstObject else { throw IrixError.export("item não está mais na galeria") }
        let safe = BrollNet.sha(c.id)
        if a.mediaType == .video {
            let dst = IrixSettings.cacheDir.appendingPathComponent("fotos_\(safe).mov")
            if FileManager.default.fileExists(atPath: dst.path) { return dst.path }
            let o = PHVideoRequestOptions(); o.isNetworkAccessAllowed = true; o.deliveryMode = .highQualityFormat; o.version = .current
            let asset: AVAsset? = await withCheckedContinuation { cont in PHImageManager.default().requestAVAsset(forVideo: a, options: o) { av, _, _ in cont.resume(returning: av) } }
            if let u = (asset as? AVURLAsset)?.url {
                try FileManager.default.copyItem(at: u, to: dst)
                return dst.path
            }
            guard let asset, let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { throw IrixError.export("não consegui abrir o vídeo da galeria") }
            ex.outputURL = dst; ex.outputFileType = .mov
            await ex.export()
            guard ex.status == .completed else { throw IrixError.export("não consegui copiar o vídeo da galeria") }
            return dst.path
        } else {
            let dst = IrixSettings.cacheDir.appendingPathComponent("fotos_\(safe).jpg")
            if FileManager.default.fileExists(atPath: dst.path) { return dst.path }
            let o = PHImageRequestOptions(); o.isNetworkAccessAllowed = true; o.deliveryMode = .highQualityFormat; o.version = .current
            let data: Data? = await withCheckedContinuation { cont in PHImageManager.default().requestImageDataAndOrientation(for: a, options: o) { d, _, _, _ in cont.resume(returning: d) } }
            guard let data, let img = UIImage(data: data), let jpg = img.jpegData(compressionQuality: 0.92) else { throw IrixError.export("não consegui abrir a foto da galeria") }
            try jpg.write(to: dst)
            return dst.path
        }
    }
}

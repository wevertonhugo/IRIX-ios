import Foundation
import UIKit
import AVFoundation
import BackgroundTasks
import UserNotifications

// MARK: opções lembradas e predefinições

extension EditParams {
    /// lê opções salvas mesmo de versões antigas do app (campos novos ficam com o valor padrão)
    static func lenient(_ data: Data) -> EditParams? {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defData = try? JSONEncoder().encode(EditParams()),
              var base = try? JSONSerialization.jsonObject(with: defData) as? [String: Any] else { return nil }
        for (k, v) in saved { base[k] = v }
        guard let merged = try? JSONSerialization.data(withJSONObject: base) else { return nil }
        return try? JSONDecoder().decode(EditParams.self, from: merged)
    }

    /// logo e trilha ficam na pasta do app; numa instalação nova (ou backup restaurado) o caminho absoluto muda
    var relocated: EditParams {
        var p = self
        func fix(_ path: String?) -> String? {
            guard let path else { return nil }
            if FileManager.default.fileExists(atPath: path) { return path }
            let alt = IrixSettings.mediaDir.appendingPathComponent((path as NSString).lastPathComponent).path
            return FileManager.default.fileExists(atPath: alt) ? alt : path
        }
        p.logoPath = fix(p.logoPath); p.musicPath = fix(p.musicPath); p.bgImage = fix(p.bgImage)
        return p
    }

    /// só as escolhas de estilo (tira o que é de um vídeo específico)
    var styleOnly: EditParams {
        var p = self.relocated
        p.hookSid = nil; p.hookRange = nil; p.hookRangeText = ""; p.captionEdits = [:]; p.textFixes = [:]; p.dropRanges = []; p.cutGaps = []
        p.forceDrop = []; p.forceKeep = []; p.manualBroll = []; p.brollSkip = []; p.extraMedia = []; p.sfxSkip = []; p.sfxManual = []; p.cardsManual = nil
        p.preservePhrases = []; p.targetDuration = nil; p.qaGamma = 1; p.captionShift = 0; p.brollSeed = 0
        if let m = p.musicPath, !FileManager.default.fileExists(atPath: m) { p.musicPath = nil; p.musicCredit = "" }
        if let l = p.logoPath, !FileManager.default.fileExists(atPath: l) { p.logoPath = nil }
        return p
    }
}

struct Preset: Codable, Identifiable {
    var id: String { name }
    var name: String
    var params: Data
}

enum Presets {
    static var url: URL { IrixSettings.dataDir.appendingPathComponent("predefinicoes.json") }
    static var lastURL: URL { IrixSettings.dataDir.appendingPathComponent("ultimas_opcoes.json") }
    static func all() -> [Preset] { (try? JSONDecoder().decode([Preset].self, from: Data(contentsOf: url))) ?? [] }
    static func save(_ name: String, _ p: EditParams) {
        var list = all().filter { $0.name != name }
        if let d = try? JSONEncoder().encode(p.styleOnly) { list.append(Preset(name: name, params: d)) }
        if let d = try? JSONEncoder().encode(list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { try? d.write(to: url) }
    }
    static func delete(_ name: String) {
        if activeProfile == name { activeProfile = "" }
        if let d = try? JSONEncoder().encode(all().filter { $0.name != name }) { try? d.write(to: url) }
    }
    static func params(_ name: String) -> EditParams? { all().first { $0.name == name }.flatMap { EditParams.lenient($0.params)?.relocated } }
    static func remember(_ p: EditParams) { if let d = try? JSONEncoder().encode(p.styleOnly) { try? d.write(to: lastURL) } }
    static func last() -> EditParams? { (try? Data(contentsOf: lastURL)).flatMap { EditParams.lenient($0)?.relocated } }

    /// perfil escolhido para os vídeos novos (uma predefinição, ex.: "Gestão" ou "Pessoal"); vazio = últimas escolhas
    static var activeProfile: String {
        get { UserDefaults.standard.string(forKey: "perfil_ativo") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "perfil_ativo") }
    }
    /// opções com que um vídeo novo começa
    static func startParams() -> EditParams? {
        if !activeProfile.isEmpty, let p = params(activeProfile) { return p }
        return last()
    }
}

// MARK: projetos guardados ("Meus vídeos")

struct SavedVersion: Codable {
    var id: String
    var label: String
    var file: String
    var summary: String
    var decisions: [Decision]
    var timeline: Timeline
    var params: Data
    var duration: Double
    var notes: [String]
    var autoFixes: [String]
    var qa: [QACheck]
}

/// edição em andamento, gravada antes de começar: se o app for fechado no meio, dá para retomar
struct PendingRender: Codable, Equatable {
    var projectId: String
    var label: String
    var params: Data
    var inPlace: String?
    var chatLabel: String
    var started: Date
    var reason: String
}

struct SavedProject: Codable {
    var id: String
    var created: Date
    var updated: Date
    var title: String
    var sourceFile: String
    var sourceDuration: Double
    var transcript: Transcript
    var analysis: Analysis
    var vision: VisionData?
    var burnedText: Bool
    var analysisNote: String
    var params: Data
    var versions: [SavedVersion]
    var currentId: String?
}

struct ProjectSummary: Identifiable {
    var id: String
    var title: String
    var updated: Date
    var versions: Int
    var duration: Double
    var thumb: URL
}

enum ProjectStore {
    static var root: URL {
        let u = IrixSettings.dataDir.appendingPathComponent("projetos", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func dir(_ id: String) -> URL {
        let u = root.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func save(_ p: SavedProject) {
        let enc = JSONEncoder()
        if let d = try? enc.encode(p) { try? d.write(to: dir(p.id).appendingPathComponent("projeto.json"), options: .atomic) }
    }
    static func load(_ id: String) -> SavedProject? {
        guard let d = try? Data(contentsOf: dir(id).appendingPathComponent("projeto.json")) else { return nil }
        return try? JSONDecoder().decode(SavedProject.self, from: d)
    }
    static func delete(_ id: String) { try? FileManager.default.removeItem(at: root.appendingPathComponent(id)) }

    /// lista leve (sem ler a análise toda): lê só o necessário do JSON
    static func list() -> [ProjectSummary] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        var out: [ProjectSummary] = []
        for id in ids {
            let f = root.appendingPathComponent(id).appendingPathComponent("projeto.json")
            guard let d = try? Data(contentsOf: f), let js = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            let upd = (js["updated"] as? Double).map { Date(timeIntervalSinceReferenceDate: $0) } ?? Date.distantPast
            out.append(ProjectSummary(id: id, title: js["title"] as? String ?? "Vídeo", updated: upd, versions: (js["versions"] as? [Any])?.count ?? 0,
                                      duration: js["sourceDuration"] as? Double ?? 0, thumb: root.appendingPathComponent(id).appendingPathComponent("capa.jpg")))
        }
        return out.sorted { $0.updated > $1.updated }
    }

    static func makeThumb(_ video: URL, to dst: URL, at t: Double = 1) async {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 240, height: 426)
        if let (cg, _) = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) {
            try? UIImage(cgImage: cg).jpegData(compressionQuality: 0.7)?.write(to: dst)
        }
    }
}

// MARK: continuar em segundo plano e avisar quando terminar

final class BackgroundWork: @unchecked Sendable {
    static let shared = BackgroundWork()
    private var legacy: UIBackgroundTaskIdentifier = .invalid
    private var task: AnyObject?
    private var lastPct: Int64 = -1

    @MainActor func begin(_ title: String) {
        end(success: true)
        legacy = UIApplication.shared.beginBackgroundTask(withName: "irix") { [weak self] in self?.endLegacy() }
        if #available(iOS 26.0, *), let id = Self.taskIdentifier() {
            let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: DispatchQueue.main) { [weak self] t in
                guard let ct = t as? BGContinuedProcessingTask else { t.setTaskCompleted(success: false); return }
                ct.progress.totalUnitCount = 100
                ct.expirationHandler = { [weak self] in self?.task = nil }
                self?.task = ct
            }
            if ok {
                let req = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: "Editto editando o seu vídeo")
                req.strategy = .fail
                try? BGTaskScheduler.shared.submit(req)
            }
        }
    }

    /// o iOS só aceita tarefa de segundo plano com identificador que comece pelo identificador do app e caiba num
    /// padrão liberado no Info.plist. O SideStore troca o identificador do app (acrescenta o seu time, ex.:
    /// com.weverton.irixstudio.ABC123); o padrão "com.weverton.irixstudio.*" cobre esse caso. Se nada casar, a tarefa
    /// não é registrada (registrar fora da lista fecha o app) e fica valendo o tempo extra comum + a retomada.
    static func taskIdentifier() -> String? {
        guard let bundle = Bundle.main.bundleIdentifier,
              let allowed = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] else { return nil }
        let id = bundle + ".render." + String(UUID().uuidString.prefix(8))
        for pattern in allowed {
            if pattern == id { return id }
            if pattern.hasSuffix(".*"), id.hasPrefix(String(pattern.dropLast(1))) { return id }
        }
        return nil
    }

    @MainActor func update(_ p: Double, _ s: String) {
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask {
            let pct = Int64(max(0, min(1, p)) * 100)
            if pct != lastPct { lastPct = pct; t.progress.completedUnitCount = pct; t.updateTitle(t.title, subtitle: s) }
        }
    }

    @MainActor func end(success: Bool) {
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask { t.setTaskCompleted(success: success) }
        task = nil; lastPct = -1
        endLegacy()
    }

    private func endLegacy() {
        if legacy != .invalid { UIApplication.shared.endBackgroundTask(legacy); legacy = .invalid }
    }

    static func askNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// avisa só se você saiu do app
    @MainActor static func notify(_ title: String, _ body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

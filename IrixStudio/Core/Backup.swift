import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Backup de tudo o que o Editto guarda (projetos, vídeos editados, predefinições e ajustes) numa pasta que você
/// salva em Arquivos ou no iCloud Drive. Os projetos usam caminhos relativos, então voltam inteiros em outra instalação.
enum Backup {
    static let settingsFile = "ajustes_backup.plist"
    
    /// prepara a pasta para exportar (os ajustes vão junto num arquivo)
    static func prepare() throws -> URL {
        let dir = IrixSettings.dataDir
        if let id = Bundle.main.bundleIdentifier, let dom = UserDefaults.standard.persistentDomain(forName: id) {
            let clean = dom.filter { PropertyListSerialization.propertyList($0.value, isValidFor: .binary) }
            let data = try PropertyListSerialization.data(fromPropertyList: clean, format: .binary, options: 0)
            try data.write(to: dir.appendingPathComponent(settingsFile), options: .atomic)
        }
        return dir
    }

    /// tamanho do que vai no backup
    static func size() -> Int64 {
        let dir = IrixSettings.dataDir
        var total: Int64 = 0
        if let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let u as URL in en { total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        }
        return total
    }

    struct Result { var projects: Int; var skipped: Int; var settings: Bool }

    /// traz de volta uma pasta de backup; projetos que já existem aqui não são substituídos
    static func restore(from src: URL) throws -> Result {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var root = src
        // aceita tanto a pasta do backup quanto a pasta "projetos" dentro dela
        if src.lastPathComponent == "projetos" { root = src.deletingLastPathComponent() }
        let projSrc = root.appendingPathComponent("projetos", isDirectory: true)
        guard fm.fileExists(atPath: projSrc.path) || fm.fileExists(atPath: root.appendingPathComponent(settingsFile).path) else {
            throw IrixError.export("essa pasta não parece um backup do Editto (não tem a pasta \"projetos\")")
        }
        var n = 0, skipped = 0
        for id in (try? fm.contentsOfDirectory(atPath: projSrc.path)) ?? [] {
            let from = projSrc.appendingPathComponent(id, isDirectory: true)
            guard fm.fileExists(atPath: from.appendingPathComponent("projeto.json").path) else { continue }
            let to = ProjectStore.root.appendingPathComponent(id, isDirectory: true)
            if fm.fileExists(atPath: to.appendingPathComponent("projeto.json").path) { skipped += 1; continue }
            try? fm.removeItem(at: to)
            try fm.copyItem(at: from, to: to)
            n += 1
        }
        // predefinições e outros arquivos soltos (sem apagar os daqui)
        for f in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where f.hasSuffix(".json") {
            let to = IrixSettings.dataDir.appendingPathComponent(f)
            if !fm.fileExists(atPath: to.path) { try? fm.copyItem(at: root.appendingPathComponent(f), to: to) }
        }
        var settings = false
        if let d = try? Data(contentsOf: root.appendingPathComponent(settingsFile)),
           let dict = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] {
            for (k, v) in dict { UserDefaults.standard.set(v, forKey: k) }
            settings = true
        }
        return Result(projects: n, skipped: skipped, settings: settings)
    }
}

/// tela de escolher onde salvar a pasta (Arquivos / iCloud Drive)
struct FolderExporter: UIViewControllerRepresentable {
    let url: URL
    var done: (Bool) -> Void
    func makeCoordinator() -> Coord { Coord(done) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coord: NSObject, UIDocumentPickerDelegate {
        let done: (Bool) -> Void
        init(_ d: @escaping (Bool) -> Void) { done = d }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(true) }
        func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { done(false) }
    }
}

/// tela de escolher a pasta de backup para restaurar
struct FolderPicker: UIViewControllerRepresentable {
    var picked: (URL?) -> Void
    func makeCoordinator() -> Coord { Coord(picked) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coord: NSObject, UIDocumentPickerDelegate {
        let picked: (URL?) -> Void
        init(_ p: @escaping (URL?) -> Void) { picked = p }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { picked(urls.first) }
        func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { picked(nil) }
    }
}

/// seção de backup nos Ajustes
struct BackupSection: View {
    var onRestore: () -> Void = {}
    @State private var exportURL: URL?
    @State private var picking = false
    @State private var working = false
    @State private var msg: String?
    @State private var size: Int64 = 0

    var body: some View {
        Section {
            Button { makeBackup() } label: { Label(working ? "Preparando…" : "Fazer backup (Arquivos ou iCloud Drive)", systemImage: "externaldrive.badge.icloud") }.disabled(working)
            Button { picking = true } label: { Label("Restaurar de um backup", systemImage: "arrow.clockwise.icloud") }
            if let msg { Text(msg).font(.caption) }
        } header: { Text("Backup dos projetos") } footer: {
            Text("Salva todos os projetos, versões editadas, predefinições e ajustes (inclusive as chaves de IA) numa pasta \"IrixStudio\" no lugar que você escolher. Faça antes de reinstalar o Editto: uma instalação nova começa vazia. Tamanho atual: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)). Na restauração, projetos que já existem no app não são substituídos.")
        }
        .onAppear { size = Backup.size() }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let u = exportURL {
                FolderExporter(url: u) { ok in
                    exportURL = nil
                    msg = ok ? "Backup salvo ✓" : "Backup cancelado."
                    if ok { UserDefaults.standard.set(Date(), forKey: "last_backup") }
                }
            }
        }
        .sheet(isPresented: $picking) {
            FolderPicker { url in
                picking = false
                guard let url else { return }
                do {
                    let r = try Backup.restore(from: url)
                    onRestore()
                    msg = "Restaurado: \(r.projects) projeto(s)" + (r.skipped > 0 ? ", \(r.skipped) já existia(m)" : "") + (r.settings ? ". Ajustes recuperados: feche e abra o Editto para valerem." : ".")
                } catch { msg = "Não consegui restaurar: \(error.localizedDescription)" }
            }
        }
    }

    private func makeBackup() {
        working = true; msg = nil
        Task.detached {
            let r = Result { try Backup.prepare() }
            await MainActor.run {
                working = false
                switch r {
                case .success(let u): exportURL = u
                case .failure(let e): msg = "Não consegui preparar o backup: \(e.localizedDescription)"
                }
            }
        }
    }
}

/// dicionário de correções (aprende quando você corrige uma legenda)
struct VocabularyView: View {
    @State private var list = Vocabulary.all()
    @State private var from = ""
    @State private var to = ""
    var body: some View {
        List {
            Section {
                TextField("Como o app escreve (ex.: Cassie)", text: $from)
                TextField("Como deve ficar (ex.: Cassi)", text: $to)
                Button("Adicionar") { Vocabulary.add(from, to); from = ""; to = ""; list = Vocabulary.all() }
                    .disabled(from.trimmingCharacters(in: .whitespaces).isEmpty || to.trimmingCharacters(in: .whitespaces).isEmpty)
            } footer: { Text("Quando você corrige uma palavra na legenda (na tela ou pedindo no chat), ela entra aqui sozinha e já sai certa nos próximos vídeos.") }
            Section("Correções guardadas (\(list.count))") {
                if list.isEmpty { Text("Nenhuma ainda.").foregroundStyle(.secondary) }
                ForEach(list) { e in
                    HStack {
                        Text(e.from).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.caption)
                        Text(e.to).fontWeight(.semibold)
                        Spacer()
                        if e.hits > 0 { Text("\(e.hits)×").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .onDelete { idx in for i in idx { Vocabulary.remove(list[i].from) }; list = Vocabulary.all() }
            }
        }
        .navigationTitle("Dicionário")
    }
}

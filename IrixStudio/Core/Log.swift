import Foundation
import UIKit

/// Registro do que o app fez (etapas, erros, versões), para o relatório de problemas.
/// Fica só no iPhone; nada é enviado sozinho.
enum IrixLog {
    private static let q = DispatchQueue(label: "irix.log")
    static var url: URL { IrixSettings.dataDir.appendingPathComponent("registro.txt") }
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "dd/MM HH:mm:ss"; return f }()

    static func add(_ msg: String) {
        let line = "[\(fmt.string(from: Date()))] \(msg)\n"
        q.async {
            let u = url
            if let h = try? FileHandle(forWritingTo: u) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? Data(line.utf8).write(to: u)
            }
            // guarda só o final (até ~300 KB)
            if let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int), size > 400_000,
               let d = try? Data(contentsOf: u) {
                try? d.suffix(300_000).write(to: u, options: .atomic)
            }
        }
    }

    static func tail(_ lines: Int = 400) -> String {
        q.sync {
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { return "(sem registro)" }
            return s.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
        }
    }

    /// erros de Objective-C que fechariam o app: anota antes
    static func installCrashNote() {
        // erros do Swift (fatalError, índice fora, etc.) chegam como sinal: anota a pilha antes de fechar
        for sig in [SIGABRT, SIGTRAP, SIGSEGV, SIGBUS, SIGILL, SIGFPE] {
            signal(sig) { s in
                let line = "[FECHOU] sinal \(s)\n" + Thread.callStackSymbols.prefix(40).joined(separator: "\n") + "\n"
                if let h = try? FileHandle(forWritingTo: IrixLog.url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
                signal(s, SIG_DFL); raise(s)
            }
        }
        NSSetUncaughtExceptionHandler { e in
            let line = "[FECHOU] \(e.name.rawValue): \(e.reason ?? "")\n\(e.callStackSymbols.prefix(12).joined(separator: "\n"))\n"
            if let h = try? FileHandle(forWritingTo: IrixLog.url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        }
    }

    static var deviceModel: String {
        var sys = utsname(); uname(&sys)
        return withUnsafeBytes(of: &sys.machine) { b in String(decoding: b.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// relatório para mandar no chat: versão, aparelho, ajustes (sem chaves), opções do vídeo atual e o registro
    @MainActor static func report(studio: Studio?, note: String) -> URL? {
        let b = Bundle.main
        let ver = (b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") + " (" + (b.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?") + ")"
        let s = IrixSettings.shared
        var txt = "RELATÓRIO EDITTO\n"
        txt += "Quando: \(Date().formatted(date: .abbreviated, time: .standard))\n"
        txt += "Versão: \(ver) · compilação \(Updates.currentRun) · id \(b.bundleIdentifier ?? "?")\n"
        txt += "Aparelho: \(deviceModel) · iOS \(UIDevice.current.systemVersion) · memória livre do disco: \(freeDisk())\n"
        txt += "IA: \(s.llmProvider) · Gemini \(s.geminiKey.isEmpty ? "não" : "sim") · Groq \(s.groqKey.isEmpty ? "não" : "sim") · iPhone \(LLMClient.appleStatus)\n"
        txt += "Revisão completa: \(s.qaAuto ? "sim" : "não")\n"
        if !note.isEmpty { txt += "\nO QUE ACONTECEU (você):\n\(note)\n" }
        txt += "\nERRO NA TELA: \(studio?.errorMessage ?? "nenhum")\n"
        txt += "Etapa: \(studio?.stage ?? "-") · ocupado: \(studio?.busy ?? false)\n"
        if let v = studio?.current {
            txt += "\nVERSÃO ATUAL: \(v.id) · \(v.label) · \(String(format: "%.1f s", v.duration)) · \(v.timeline.clips.count) trechos · \(v.timeline.captions.count) legendas · \(v.timeline.broll.count) imagens\n"
            txt += "Revisor: " + v.qa.map { ($0.passed ? "ok " : "FALHOU ") + $0.name + " (" + $0.measured + ")" }.joined(separator: "; ") + "\n"
            if let d = try? JSONEncoder().encode(v.params), let js = String(data: d, encoding: .utf8) { txt += "Opções: \(js)\n" }
        }
        if let t = studio?.tr { txt += "Vídeo original: \(String(format: "%.1f s", t.duration)) · \(t.words.count) palavras\n" }
        txt += "\nREGISTRO (últimas linhas):\n" + tail()
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("IRIX_relatorio_\(Int(Date().timeIntervalSince1970)).txt")
        do { try txt.write(to: out, atomically: true, encoding: .utf8); return out } catch { return nil }
    }

    private static func freeDisk() -> String {
        let v = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        return ByteCountFormatter.string(fromByteCount: v, countStyle: .file)
    }
}

import Foundation
import AVFoundation
import UIKit
import UserNotifications

/// Narração com a voz do próprio iPhone: o texto vira áudio e um vídeo de base, que segue o caminho normal
/// (transcrição, legendas, B-roll em todas as frases, trilha e efeitos).
enum Narration {
    static var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("pt") }
            .sorted { ($0.quality.rawValue, $0.language == "pt-BR" ? 1 : 0, $0.name) > ($1.quality.rawValue, $1.language == "pt-BR" ? 1 : 0, $1.name) }
    }

    static func utterance(_ text: String, voice: String?, rate: Float) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.voice = voice.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? AVSpeechSynthesisVoice(language: "pt-BR")
        u.rate = AVSpeechUtteranceDefaultSpeechRate * rate
        u.postUtteranceDelay = 0.3
        return u
    }

    private final class Box: @unchecked Sendable { let synth = AVSpeechSynthesizer(); var file: AVAudioFile?; var done = false }

    /// grava a fala num arquivo de áudio
    static func speak(_ text: String, voice: String?, rate: Float = 1) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("narracao_\(UUID().uuidString.prefix(6)).caf")
        let box = Box()
        let u = utterance(text, voice: voice, rate: rate)
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            box.synth.write(u) { buffer in
                guard !box.done else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    box.done = true
                    box.file == nil ? c.resume(throwing: IrixError.export("a voz do iPhone não gerou áudio")) : c.resume()
                    return
                }
                do {
                    if box.file == nil { box.file = try AVAudioFile(forWriting: url, settings: pcm.format.settings, commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved) }
                    try box.file?.write(from: pcm)
                } catch { box.done = true; c.resume(throwing: error) }
            }
        }
        box.file = nil
        return url
    }

    /// vídeo vertical com fundo em degradê e o áudio da narração
    static func makeVideo(audio: URL, colors: (UIColor, UIColor) = (UIColor(red: 0.06, green: 0.09, blue: 0.2, alpha: 1), UIColor(red: 0.18, green: 0.1, blue: 0.35, alpha: 1))) async throws -> URL {
        let aAsset = AVURLAsset(url: audio)
        let dur = try await aAsset.load(.duration).seconds
        guard dur > 0.5 else { throw IrixError.export("narração vazia") }
        let W = 720, H = 1280
        let vURL = FileManager.default.temporaryDirectory.appendingPathComponent("narr_v_\(UUID().uuidString.prefix(6)).mov")
        let writer = try AVAssetWriter(outputURL: vURL, fileType: .mov)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H])
        vIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
        writer.add(vIn)
        writer.startWriting(); writer.startSession(atSourceTime: .zero)
        // um quadro de fundo, repetido
        let img = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; return f }()).image { ctx in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [colors.0.cgColor, colors.1.cgColor] as CFArray, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: W, y: H), options: [])
        }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &pb)
        guard let buf = pb, let cg = img.cgImage else { throw IrixError.export("não consegui criar o fundo") }
        CVPixelBufferLockBaseAddress(buf, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        }
        CVPixelBufferUnlockBaseAddress(buf, [])
        let frames = Int((dur + 0.2) * 30)
        var f = 0, spins = 0
        while f < frames {
            if !vIn.isReadyForMoreMediaData { spins += 1; if spins > 60000 { break }; try await Task.sleep(nanoseconds: 2_000_000); continue }
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
            f += 1
        }
        vIn.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw IrixError.export(writer.error?.localizedDescription ?? "falha ao gravar o fundo") }
        // junta fundo + voz
        let comp = AVMutableComposition()
        let va = AVURLAsset(url: vURL)
        guard let vt = try await va.loadTracks(withMediaType: .video).first, let at = try await aAsset.loadTracks(withMediaType: .audio).first else { throw IrixError.export("faixas da narração") }
        let vd = try await va.load(.duration)
        let ad = try await aAsset.load(.duration)
        let total = CMTimeMinimum(vd, ad)
        try comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(CMTimeRange(start: .zero, duration: total), of: vt, at: .zero)
        try comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(CMTimeRange(start: .zero, duration: total), of: at, at: .zero)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("narracao_\(UUID().uuidString.prefix(6)).mov")
        guard let exp = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw IrixError.export("exportador indisponível") }
        exp.outputURL = out; exp.outputFileType = .mov
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in exp.exportAsynchronously { c.resume() } }
        guard exp.status == .completed else { throw IrixError.export(exp.error?.localizedDescription ?? "falha ao juntar a narração") }
        try? FileManager.default.removeItem(at: vURL)
        return out
    }
}

/// banco de ideias de vídeo
struct Idea: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var text: String
    var created = Date()
    var profile = ""
    var image: String? = nil
    var used = false
}

enum Ideas {
    static var url: URL { IrixSettings.dataDir.appendingPathComponent("ideias.json") }
    static func all() -> [Idea] { ((try? JSONDecoder().decode([Idea].self, from: Data(contentsOf: url))) ?? []).sorted { $0.created > $1.created } }
    static func save(_ list: [Idea]) { if let d = try? JSONEncoder().encode(list) { try? d.write(to: url, options: .atomic) } }
    static func upsert(_ i: Idea) { var l = all().filter { $0.id != i.id }; l.append(i); save(l) }
    static func delete(_ id: String) { save(all().filter { $0.id != id }) }
}

/// calendário de posts com lembrete no horário
struct PlannedPost: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var date: Date
    var profile: String
    var title: String
    var done = false
}

enum Agenda {
    static var url: URL { IrixSettings.dataDir.appendingPathComponent("agenda.json") }
    static func all() -> [PlannedPost] { ((try? JSONDecoder().decode([PlannedPost].self, from: Data(contentsOf: url))) ?? []).sorted { $0.date < $1.date } }
    static func save(_ list: [PlannedPost]) { if let d = try? JSONEncoder().encode(list) { try? d.write(to: url, options: .atomic) } }
    static func upsert(_ p: PlannedPost) {
        var l = all().filter { $0.id != p.id }; l.append(p); save(l)
        remind(p)
    }
    static func delete(_ id: String) {
        save(all().filter { $0.id != id })
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["post_" + id])
    }
    static func remind(_ p: PlannedPost) {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: ["post_" + p.id])
        guard !p.done, p.date > Date() else { return }
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let n = UNMutableNotificationContent()
        n.title = "Hora de postar" + (p.profile.isEmpty ? "" : " · \(p.profile)")
        n.body = p.title.isEmpty ? "Você planejou um post para agora." : p.title
        n.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: p.date)
        c.add(UNNotificationRequest(identifier: "post_" + p.id, content: n, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }
}

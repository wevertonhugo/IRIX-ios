import Foundation
import Speech
import AVFoundation

enum Transcriber {
    static func authorize() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    /// Transcreve e devolve as palavras com início e fim (tempo do vídeo original), já ajustadas pela energia da voz.
    static func transcribe(_ audio: AudioAnalysis, progress: @escaping (Double) -> Void) async throws -> [Word] {
        guard await authorize() else { throw IrixError.speechDenied }
        var words: [Word] = []
        if #available(iOS 26.0, *), let w = try? await transcribeLongForm(audio, progress: progress), !w.isEmpty {
            words = w
        } else {
            words = try await transcribeChunks(audio, progress: progress)
        }
        return audio.refine(words)
    }

    /// iOS 26+: SpeechAnalyzer/SpeechTranscriber, feito para áudio longo, com tempo de cada palavra
    @available(iOS 26.0, *)
    static func transcribeLongForm(_ audio: AudioAnalysis, progress: @escaping (Double) -> Void) async throws -> [Word] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "pt-BR")) else { return [] }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            progress(0.02)
            try await req.downloadAndInstall()
        }
        let url = try audio.writeChunk(Segment(start: 0, end: audio.duration))
        defer { try? FileManager.default.removeItem(at: url) }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let total = max(audio.duration, 0.1)
        let collector = Task { () -> [Word] in
            var out: [Word] = []
            for try await result in transcriber.results {
                for run in result.text.runs {
                    guard let tr = run.audioTimeRange else { continue }
                    let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let toks = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
                    guard !toks.isEmpty else { continue }
                    let a = tr.start.seconds, b = max(tr.end.seconds, a + 0.05)
                    let chars = Double(toks.reduce(0) { $0 + $1.count })
                    // vários tokens no mesmo trecho: a divisão proporcional é só um chute; cada fronteira
                    // vai para o ponto mais silencioso por perto (senão o corte cai no meio da palavra)
                    var cuts: [Double] = [a]
                    var acc = 0.0
                    for tok in toks.dropLast() {
                        acc += Double(tok.count)
                        let guess = a + (b - a) * acc / max(chars, 1)
                        let lo = max(cuts.last! + 0.06, guess - 0.15), hi = min(b - 0.06, guess + 0.15)
                        cuts.append(hi > lo ? audio.quietestPoint(lo, hi) : guess)
                    }
                    cuts.append(b)
                    for (k, tok) in toks.enumerated() { out.append(Word(text: tok, start: cuts[k], end: max(cuts[k + 1], cuts[k] + 0.05))) }
                    progress(min(0.99, b / total))
                }
            }
            return out
        }
        let file = try AVAudioFile(forReading: url)
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let words = try await collector.value
        // pontuação solta vira parte da palavra anterior
        var merged: [Word] = []
        for w in words.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, w.text.allSatisfy({ ".,!?…;:".contains($0) }) {
                merged[merged.count - 1].text = last.text + w.text
            } else { merged.append(w) }
        }
        return merged
    }

    /// iOS 17 a 25: reconhecimento clássico em blocos curtos cortados nas pausas
    static func transcribeChunks(_ audio: AudioAnalysis, progress: @escaping (Double) -> Void) async throws -> [Word] {
        guard await authorize() else { throw IrixError.speechDenied }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR")), recognizer.isAvailable else {
            throw IrixError.speechUnavailable
        }
        let chunks = audio.chunks(maxLength: 20, minLength: 8)
        var words: [Word] = []
        for (i, chunk) in chunks.enumerated() {
            defer { progress(Double(i + 1) / Double(chunks.count)) }
            guard audio.hasVoice(from: chunk.start, to: chunk.end) else { continue }
            let url = try audio.writeChunk(chunk)
            defer { try? FileManager.default.removeItem(at: url) }
            let segments = try await recognize(url, with: recognizer)
            for s in segments {
                let text = s.substring.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                let start = chunk.start + s.timestamp
                let end = start + max(s.duration, 0.08)
                words.append(Word(text: text, start: start, end: min(end, chunk.end)))
            }
        }
        return words
    }

    private static func recognize(_ url: URL, with recognizer: SFSpeechRecognizer) async throws -> [SFTranscriptionSegment] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        return try await withCheckedThrowingContinuation { cont in
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                if finished { return }
                if let result, result.isFinal {
                    finished = true
                    cont.resume(returning: result.bestTranscription.segments)
                } else if let error {
                    finished = true
                    let ns = error as NSError
                    // 1110 = nenhuma fala detectada no trecho
                    if ns.code == 1110 || ns.code == 203 || ns.code == 301 {
                        cont.resume(returning: [])
                    } else {
                        cont.resume(throwing: error)
                    }
                }
            }
        }
    }
}

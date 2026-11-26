import Foundation
import Speech

enum Transcriber {
    static func authorize() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    /// Transcreve o áudio em blocos e devolve as palavras com início e fim (tempo do vídeo original).
    static func transcribe(_ audio: AudioAnalysis, progress: @escaping (Double) -> Void) async throws -> [Word] {
        guard await authorize() else { throw IrixError.speechDenied }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR")), recognizer.isAvailable else {
            throw IrixError.speechUnavailable
        }
        let chunks = audio.chunks()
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

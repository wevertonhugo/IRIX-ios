import SwiftUI
import PhotosUI
import AVKit
import Photos
import UniformTypeIdentifiers

struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent("original_\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dst)
            return PickedMovie(url: dst)
        }
    }
}

@MainActor
final class Studio: ObservableObject {
    @Published var sourceURL: URL?
    @Published var sourcePlayer: AVPlayer?
    @Published var loadingSource = false
    @Published var busy = false
    @Published var stage = ""
    @Published var progress = 0.0
    @Published var resultURL: URL?
    @Published var resultPlayer: AVPlayer?
    @Published var report: EditReport?
    @Published var errorMessage: String?
    @Published var savedToPhotos = false
    @Published var options = EditOptions()

    // reaproveitados para refazer com outras opções sem transcrever de novo
    private var audio: AudioAnalysis?
    private var words: [Word]?

    func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        loadingSource = true
        errorMessage = nil
        defer { loadingSource = false }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                errorMessage = "Não consegui abrir esse vídeo."
                return
            }
            reset()
            sourceURL = movie.url
            sourcePlayer = AVPlayer(url: movie.url)
        } catch {
            errorMessage = "Não consegui abrir esse vídeo: \(error.localizedDescription)"
        }
    }

    func reset() {
        resultURL = nil; resultPlayer = nil; report = nil; savedToPhotos = false
        audio = nil; words = nil
    }

    func backToOptions() {
        resultPlayer?.pause()
        resultURL = nil; resultPlayer = nil; savedToPhotos = false
    }

    func run() async {
        guard let src = sourceURL else { return }
        busy = true
        errorMessage = nil
        sourcePlayer?.pause()
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = false; UIApplication.shared.isIdleTimerDisabled = false }
        do {
            if audio == nil {
                stage = "Lendo o áudio…"; progress = 0
                audio = try await AudioAnalysis.load(from: src)
            }
            if words == nil, let audio {
                stage = "Transcrevendo a sua fala…"
                words = try await Transcriber.transcribe(audio) { p in
                    Task { @MainActor in self.progress = p }
                }
            }
            guard let audio, let words else { return }
            stage = "Planejando os cortes…"; progress = 0
            let plan = Editor.plan(words: words, audio: audio, options: options)
            stage = "Montando o vídeo…"
            let url = try await Composer.render(source: src, segments: plan.segments, words: plan.kept, options: options) { p in
                Task { @MainActor in self.progress = p }
            }
            report = plan.report
            resultURL = url
            resultPlayer = AVPlayer(url: url)
            resultPlayer?.play()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveToPhotos() async {
        guard let url = resultURL else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            errorMessage = IrixError.photosDenied.localizedDescription
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            savedToPhotos = true
        } catch {
            errorMessage = "Não consegui salvar: \(error.localizedDescription)"
        }
    }
}

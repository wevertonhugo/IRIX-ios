import SwiftUI
import PhotosUI
import AVKit

@main
struct IrixApp: App {
    var body: some Scene {
        WindowGroup { ContentView().preferredColorScheme(.dark) }
    }
}

private let accent = Color(red: 0.18, green: 0.48, blue: 1.0)

struct ContentView: View {
    @StateObject private var studio = Studio()
    @State private var pick: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    if let player = studio.resultPlayer {
                        resultView(player)
                    } else if studio.busy {
                        processingView
                    } else {
                        pickerView
                        if studio.sourceURL != nil { optionsView }
                    }
                    if let msg = studio.errorMessage {
                        Text(msg)
                            .font(.callout)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding()
            }
            .background(Color(red: 0.04, green: 0.06, blue: 0.13).ignoresSafeArea())
        }
        .tint(accent)
        .onChange(of: pick) { _, item in
            Task { await studio.load(item) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "camera.aperture").font(.title).foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 0) {
                Text("IRIX STUDIO AI").font(.title2.weight(.black))
                Text("edição automática no seu iPhone").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var pickerView: some View {
        VStack(spacing: 12) {
            if let player = studio.sourcePlayer {
                VideoPlayer(player: player)
                    .frame(height: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            PhotosPicker(selection: $pick, matching: .videos, photoLibrary: .shared()) {
                Label(studio.sourceURL == nil ? "Escolher vídeo" : "Trocar vídeo", systemImage: "video.badge.plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(studio.sourceURL == nil ? accent : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
            }
            if studio.loadingSource { ProgressView("Abrindo o vídeo…") }
        }
    }

    private var optionsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edição").font(.headline)
            Picker("Pausas", selection: $studio.options.pauses) {
                ForEach(PauseStyle.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Tirar regravações (fica a última tentativa)", isOn: $studio.options.removeRetakes)
            Toggle("Formato Reels 9:16", isOn: $studio.options.vertical)
            Toggle("Legenda karaokê", isOn: $studio.options.captions)
            if studio.options.captions {
                Picker("Cor do destaque", selection: $studio.options.highlight) {
                    ForEach(HighlightColor.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Text("Tudo o que você falou fica no vídeo. Só saem regravações, \"ãh\"/\"hum\" e pausas longas.")
                .font(.caption).foregroundStyle(.secondary)
            Button {
                Task { await studio.run() }
            } label: {
                Label("Editar vídeo", systemImage: "wand.and.stars")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(accent, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
            }
        }
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private var processingView: some View {
        VStack(spacing: 14) {
            ProgressView(value: studio.progress).tint(accent)
            Text(studio.stage).font(.headline)
            Text("Deixe o IRIX aberto até terminar.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 40)
    }

    private func resultView(_ player: AVPlayer) -> some View {
        VStack(spacing: 14) {
            VideoPlayer(player: player)
                .aspectRatio(studio.options.vertical ? 9.0 / 16.0 : 16.0 / 9.0, contentMode: .fit)
                .frame(maxHeight: 520)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            if let r = studio.report { reportView(r) }
            Button {
                Task { await studio.saveToPhotos() }
            } label: {
                Label(studio.savedToPhotos ? "Salvo nas Fotos" : "Salvar nas Fotos",
                      systemImage: studio.savedToPhotos ? "checkmark.circle.fill" : "square.and.arrow.down")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(studio.savedToPhotos ? Color.green.opacity(0.7) : accent, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
            }
            .disabled(studio.savedToPhotos)
            if let url = studio.resultURL {
                ShareLink(item: url) {
                    Label("Compartilhar", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
            }
            Button("Mudar opções e refazer") { studio.backToOptions() }
                .padding(.top, 4)
        }
    }

    private func reportView(_ r: EditReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: "Duração: %.1f s → %.1f s", r.originalDuration, r.finalDuration)).font(.subheadline.weight(.semibold))
            Text("Palavras: \(r.wordCount) · Pausas encurtadas: \(r.pausesShortened) · Hesitações: \(r.hesitationsRemoved)")
                .font(.caption).foregroundStyle(.secondary)
            if !r.retakesRemoved.isEmpty {
                Text("Regravações removidas:").font(.caption.weight(.semibold))
                ForEach(r.retakesRemoved, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
}

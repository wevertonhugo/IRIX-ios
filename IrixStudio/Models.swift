import Foundation
import UIKit

struct Word: Hashable {
    var text: String
    var start: Double
    var end: Double
}

struct Sentence {
    var words: [Word]
    var start: Double { words.first?.start ?? 0 }
    var end: Double { words.last?.end ?? 0 }
    var text: String { words.map(\.text).joined(separator: " ") }
}

/// Trecho do vídeo original (em segundos) que fica no vídeo final.
struct Segment {
    var start: Double
    var end: Double
    var duration: Double { end - start }
}

enum HighlightColor: String, CaseIterable, Identifiable {
    case amarelo = "Amarelo", verde = "Verde", rosa = "Rosa", ciano = "Ciano", laranja = "Laranja"
    var id: String { rawValue }
    var uiColor: UIColor {
        switch self {
        case .amarelo: return UIColor(red: 1.0, green: 0.86, blue: 0.0, alpha: 1)
        case .verde: return UIColor(red: 0.2, green: 0.95, blue: 0.35, alpha: 1)
        case .rosa: return UIColor(red: 1.0, green: 0.3, blue: 0.7, alpha: 1)
        case .ciano: return UIColor(red: 0.1, green: 0.9, blue: 1.0, alpha: 1)
        case .laranja: return UIColor(red: 1.0, green: 0.55, blue: 0.1, alpha: 1)
        }
    }
}

enum PauseStyle: String, CaseIterable, Identifiable {
    case dinamica = "Dinâmica", natural = "Natural", cinematografica = "Cinematográfica", original = "Manter pausas"
    var id: String { rawValue }
    /// Pausa máxima entre falas, em segundos.
    var maxPause: Double {
        switch self {
        case .dinamica: return 0.10
        case .natural: return 0.22
        case .cinematografica: return 0.40
        case .original: return 60
        }
    }
}

struct EditOptions {
    var pauses: PauseStyle = .natural
    var removeRetakes = true
    var captions = true
    var highlight: HighlightColor = .amarelo
    var vertical = true
}

struct EditReport {
    var originalDuration: Double = 0
    var finalDuration: Double = 0
    var retakesRemoved: [String] = []
    var hesitationsRemoved = 0
    var pausesShortened = 0
    var wordCount = 0
}

enum IrixError: LocalizedError {
    case noAudio, noVideo, audioRead, speechDenied, speechUnavailable, export(String), photosDenied
    var errorDescription: String? {
        switch self {
        case .noAudio: return "O vídeo não tem áudio para transcrever."
        case .noVideo: return "Não encontrei imagem neste arquivo."
        case .audioRead: return "Não consegui ler o áudio do vídeo."
        case .speechDenied: return "Permita o Reconhecimento de Fala em Ajustes → IRIX."
        case .speechUnavailable: return "O reconhecimento de fala em português não está disponível agora. Confira a internet e tente de novo."
        case .export(let m): return "Falha ao gerar o vídeo: \(m)"
        case .photosDenied: return "Permita o acesso às Fotos em Ajustes → IRIX para salvar."
        }
    }
}

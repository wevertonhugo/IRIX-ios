import Foundation

struct Segment {
    var start: Double
    var end: Double
    var duration: Double { end - start }
}

enum IrixError: LocalizedError {
    case noAudio, noVideo, audioRead, speechDenied, speechUnavailable, noSpeech, export(String), photosDenied
    var errorDescription: String? {
        switch self {
        case .noAudio: return "O vídeo não tem áudio: a edição automática depende da fala."
        case .noVideo: return "Não encontrei imagem neste arquivo."
        case .audioRead: return "Não consegui ler o áudio do vídeo."
        case .speechDenied: return "Permita o Reconhecimento de Fala em Ajustes → Editto."
        case .speechUnavailable: return "O reconhecimento de fala em português não está disponível agora. Confira a internet e tente de novo."
        case .noSpeech: return "Nenhuma fala reconhecida no vídeo."
        case .export(let m): return "Falha ao gerar o vídeo: \(m)"
        case .photosDenied: return "Permita o acesso às Fotos em Ajustes → Editto para salvar."
        }
    }
}

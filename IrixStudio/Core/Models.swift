import Foundation

// Porte de nexora/models.py. Tempos em segundos no relógio do vídeo ORIGINAL, salvo "out*" (vídeo editado).

struct Word: Codable, Hashable {
    var text: String
    var start: Double
    var end: Double
}

struct Transcript: Codable {
    var words: [Word]
    var duration: Double
    var text: String { words.map(\.text).joined(separator: " ") }
}

struct Pause: Codable {
    var start: Double
    var end: Double
    var kind: String   // silence | dramatic | breath
    var duration: Double { end - start }
}

struct Sentence: Codable {
    var id: Int
    var text: String
    var start: Double
    var end: Double
    var wordIdx: [Int]
    var score: Double = 0
    var tags: [String] = []
    var fillerWordIdx: [Int] = []
    func has(_ tag: String) -> Bool { tags.contains(tag) }
}

struct VisualInfo: Codable {
    var width: Int = 0
    var height: Int = 0
    var fps: Double = 30
    var lumaAvg: Double = 0
    var satAvg: Double = 0
    var contrast: Double = 0
    var sceneChanges: [Double] = []
}

struct HookCandidate: Codable {
    var sid: Int
    var text: String
    var start: Double
    var end: Double
    var score: Double
    var reasons: [String]
}

struct Analysis: Codable {
    var sentences: [Sentence]
    var pauses: [Pause]
    var visual: VisualInfo
    var topic: String = ""
    var mainMessage: String = ""
    var keywords: [String] = []
    var hooks: [HookCandidate] = []
    var voiced: [[Double]] = []   // [a, b, rel_dB]
}

enum Aspect: String, CaseIterable, Codable, Identifiable {
    case vertical = "9:16", horizontal = "16:9", portrait = "4:5", square = "1:1"
    var id: String { rawValue }
    var size: (w: Int, h: Int) {
        switch self {
        case .vertical: return (1080, 1920)
        case .horizontal: return (1920, 1080)
        case .portrait: return (1080, 1350)
        case .square: return (1080, 1080)
        }
    }
    var label: String {
        switch self {
        case .vertical: return "9:16 Reels"
        case .horizontal: return "16:9 YouTube"
        case .portrait: return "4:5 Feed"
        case .square: return "1:1 Quadrado"
        }
    }
}

/// Tudo que você controla (painel ou chat). Mesmos nomes e padrões do Editto do Windows.
struct EditParams: Codable {
    var style: String = "C"                 // A | B | C
    var aspect: Aspect = .vertical
    var targetDuration: Double? = nil
    var silenceMode: String = "auto"        // auto | curto
    var cutGaps: [[Double]] = []
    var allowDropForDuration = false
    var intensity = 0
    var cutDensity = 0
    var captions = true
    var captionStyle = "auto"               // auto | moderna | elegante | classica | karaoke
    var colorCorrect = true
    var grade = "auto"                      // auto | cinematic | vivid | neutral | bw
    var removeFillers: Bool? = nil
    var retakesStrict = false
    var preserveSpeech = false
    var keepPauseBeforeFinal = false
    var highlightFinal = false
    var preservePhrases: [String] = []
    var forceKeep: [Int] = []
    var keepMarksV2: Bool? = nil            // forceKeep só tem o que você mandou manter (sem as marcas automáticas antigas)
    var forceDrop: [Int] = []
    var textFixes: [String: String] = [:]
    var sfx = "auto"                        // auto | off | on
    var sfxAmount = 0
    var sfxLevelDb: Double = -16
    var sfxSkip: [Double] = []
    var faceTracking = true
    var captionEdits: [String: String] = [:]
    var captionScale: Double = 1.0
    var captionOffset: Double = 0.0
    var dropRanges: [[Double]] = []
    var eqBands: [Double] = [0, 0, 0, 0, 0]
    var voiceGainDb: Double = 0
    var denoise = "leve"                    // off | leve | forte
    var brightness: Double = 0
    var contrast: Double = 1
    var saturation: Double = 1
    var temperature: Double = 0
    var coldOpen = "auto"
    var hookMode = "teaser"                 // teaser | move | off
    var hookSid: Int? = nil
    var hookRange: [Int]? = nil             // [primeira, última] palavra do gancho digitado (só esse trecho abre o vídeo)
    var hookRangeText = ""                  // texto do trecho escolhido
    var cutMode = "auto"                    // auto | inteiro (mantém toda a fala; só tira silêncios)
    var hookTitleBg = ""                    // cor livre da caixa do texto do gancho (#RRGGBB)
    var hookTitleFg = ""                    // cor livre das letras do texto do gancho
    var sfxPack = "auto"                    // auto | suave | viral
    var sfxManual: [ManualSfx] = []         // efeitos colocados por você (tempo no original)
    var musicCredit = ""                    // crédito da trilha baixada (Openverse)
    var captionHighlight = "amarelo"
    var hookTitle = false
    var hookTitleText = ""
    var hookTitleStyle = "amarelo"          // amarelo | branco | contorno | roxo
    var hookTitleDur = "gancho"             // gancho | 3s | 5s | video
    var hookTitleY: Double? = nil
    var captionFont = ""
    var captionColor = ""
    var captionCase = "auto"                // auto | upper | normal | lower
    var cropX: Double = 0.5
    var loudnessLufs: Double = -14
    var notes: [String] = []
    // trilha
    var music = false
    var musicPath: String? = nil
    var musicLevelDb: Double = -16
    // legendas mesmo se o vídeo já tiver
    var captionsForce = false
    // B-roll e mídias
    var broll = "auto"                      // auto | on | off
    var brollAmount = 0                     // -1 menos | 0 | +1 mais
    var brollLayout = "full"                // full (tela toda) | topo (faixa em cima com degradê; você continua aparecendo)
    var brollRhythm = "frase"               // frase (uma cena por frase) | palavra (uma imagem por palavra-chave, troca rápida)
    var brollCards = false                  // cartões com a palavra em letras 3D antes da imagem
    var brollVersus = true                  // "X ou Y" vira comparação lado a lado
    var captionEmojis = false               // emoji que combina com a fala, em cima da legenda
    var captionKeywords = false             // palavras importantes em outra cor
    var captionKeyColor = ""                // cor das palavras importantes (#RRGGBB; vazio = automática)
    var captionBoxColor = ""                // fundo dos modelos de legenda (#RRGGBB; vazio = cor do modelo)
    var wind = "auto"                       // redução de vento: auto | on | off
    var bgMode = ""                         // fundo atrás de você: "" (original) | blur | color | image
    var bgColor = "#1F6BFF"                 // cor do fundo (bgMode = color)
    var bgImage: String? = nil              // foto do fundo (bgMode = image)
    var speed = 1.0                         // velocidade do vídeo final (voz sem ficar fina)
    var beatSync = false                    // imagens, zooms e efeitos caem na batida da trilha
    var endCard = ""                        // chamada no fim ("Comenta aqui 👇"); vazio = sem
    var progressBar = false                 // barra fina no topo mostrando quanto falta
    var retouch = 0.0                       // retoque da pele no rosto (0 a 1)
    var faceLight = false                   // luz suave no rosto
    var cards = true                        // cartões animados no topo (estilo motion), criados pela fala
    var cardColor = "#FF7A1A"
    var fx = true                           // efeitos especiais com profundidade (holofote, documentário, vidro, órbita)
    var styles = true                       // a IA escolhe 2 a 4 estilos de edição (texto atrás, título misto, sol…)
    var hookCaptionTop = false              // legenda no topo só durante o gancho
    var liveUI = false                      // estilo editor ao vivo: janela, painéis e barra no topo
    var cardsManual: [MotionCard]? = nil    // cartões que você editou (substituem os da IA)
    var illustrations = false               // ilustrações animadas em tela cheia nas palavras certas (luz, sol, horário, treino…) e desfoque em "visão borrada"
    var seriesTag = ""                      // selo no canto: "" sem | "auto" tirado da fala | "3º DIA|PÓS-CIRURGIA"
    var ctaPill = false                     // chamada final em pílula: 💬 Comenta sua dúvida | 🔖 Salva
    var stickers = false                    // figurinhas animadas (✅ ❌ 📌 💡 ⚠️) no momento da fala
    var transitions = "off"                 // off | auto | flash | zoom | glitch | zoomblur | anel | pb
    var transitionColor: String? = nil
    var reactPath: String? = nil            // vídeo ou foto que você comenta (reagir)
    var reactKind = "video"                 // video | image
    var reactLayout = "pip"                 // pip (você num quadro pequeno) | split (tela dividida)
    var brollSeed = 0                       // troca as imagens escolhidas
    var manualBroll: [ManualBroll] = []     // inseridos por você
    var brollSkip: [Int] = []               // frases cujo B-roll automático você removeu
    var extraMedia: [String] = []           // várias mídias de uma vez (o Editto escolhe onde entram)
    // logo (só no vídeo atual)
    var logoPath: String? = nil
    var logoPos = "auto"                    // auto | tl | tc | tr | ml | bl | br | xy:x,y
    var logoScale: Double = 1.0
    var logoOpacity: Double = 1.0
    // correções automáticas do revisor (depois do render)
    var qaGamma: Double = 1.0
    var captionShift: Double = 0
}

struct ManualBroll: Codable, Equatable {
    var file: String? = nil
    var query: String? = nil
    var srcT: Double
    var dur: Double = 3
    var kind: String? = nil
    var srcIn: Double = 0
}

struct BrollItem: Codable {
    var file: String
    var srcIn: Double = 0
    var kind = "video"                      // video | image | word (cartão com a palavra) | versus (A ou B)
    var text: String? = nil                 // palavra do cartão; no versus "A|B"
    var file2: String? = nil                // segunda imagem do versus
    var push: Double? = nil                 // faixa no topo: quanto o vídeo desce (fração da altura) para o rosto ficar livre
    var candKey: String? = nil
    var outStart: Double
    var outEnd: Double
    var query: String
    var concept: String? = nil
    var sentenceId: Int? = nil
    var provider: String
    var credit: String
    var page: String
    var relevance: Double = 0
    var score: Double = 0
    var tags = ""
    var react: String? = nil                // reagir: pip | split (o conteúdo ocupa a tela e você aparece junto)
    var manual = false
    var reason = ""
    var srcT: Double? = nil
}

struct LogoPlacement: Codable {
    var file: String
    var x: Double
    var y: Double
    var w: Double
    var opacity: Double = 1
    var pos: String
    var reason: String
    var faceOverlap: Double = 0
    var uiOverlap: Double = 0
    var captionOverlap: Double = 0
}

struct Decision: Codable {
    var action: String
    var start: Double
    var end: Double
    var reason: String
    var ref: Int? = nil
    var wordIndex: Int? = nil
}

struct EditPlan {
    var params: EditParams
    var decisions: [Decision]
    var keptSentenceIds: [Int]
    var order: [Int]
    var hookId: Int?
    var highlightIds: [Int]
    var structure: [String: [Int]]
    var summary: String
    var style: StylePreset
    var teaserSid: Int?
    var estimatedDuration: Double
}

struct Clip: Codable {
    var srcIn: Double
    var srcOut: Double
    var sentenceId: Int?
    var zoomStart: Double = 1
    var zoomEnd: Double = 1
    var transitionIn = "cut"      // cut | dissolve
    var transitionDur: Double = 0
    var sfx: String? = nil
    var label = ""
    var focusX: Double? = nil
    var focusY: Double? = nil
    var duration: Double { srcOut - srcIn }
}

struct CaptionWord: Codable {
    var text: String
    var outStart: Double
    var outEnd: Double
    var key = false                         // palavra-chave colorida
}

struct CaptionEvent: Codable {
    var outStart: Double
    var outEnd: Double
    var text: String
    var words: [CaptionWord]
    var emphasis = false
    var wi = -1
    var emoji: String? = nil
}

struct CropRect: Codable { var w: Double; var h: Double; var x: Double; var y: Double }

struct Grade: Codable {
    var gamma: Double = 1
    var saturation: Double = 1
    var contrast: Double = 1
    var look: String = "none"
    var userBrightness: Double = 0
    var userContrast: Double = 1
    var userSaturation: Double = 1
    var userTemperature: Double = 0
}

struct CaptionPos: Codable {
    var y: Double? = nil
    var align = "bottom"
    var offset: Double = 0
    var scale: Double = 1
    var highlight = "amarelo"
    var font = ""
    var color = ""
    var textCase = "auto"
    var keyColor = ""
    var boxColor = ""                       // fundo dos modelos de legenda (#hex; vazio = cor do modelo)
}

struct ManualSfx: Codable, Equatable { var srcT: Double; var kind: String }

struct SfxEvent: Codable {
    var t: Double
    var kind: String
    var gainDb: Double
    var reason: String
}

struct StickerEvent: Codable {
    var text: String
    var start: Double
    var end: Double
    var x: Double                       // centro (fração da largura)
    var y: Double                       // topo (fração da altura)
}

struct TitleOverlay: Codable {
    var bg: String = ""
    var fg: String = ""
    var text: String
    var start: Double
    var end: Double
    var y: Double
    var h: Double
    var style: String
    var hideLogoUntil: Double? = nil
}

struct AudioSettings: Codable {
    var lufs: Double = -14
    var truePeak: Double = -1.5
    var voiceGain: Double = 0
    var eq: [Double] = [0, 0, 0, 0, 0]
    var denoise = "leve"
    var music: String? = nil          // arquivo ou "auto:A|B|C"
    var musicDb: Double = -16
    var wind = false                  // redução de vento
}

struct Timeline: Codable {
    var sourceWidth: Int
    var sourceHeight: Int
    var width: Int
    var height: Int
    var fps: Double
    var clips: [Clip]
    var captions: [CaptionEvent] = []
    var captionStyle = "karaoke"
    var brollLayout = "full"
    var brollBand = 0.42                    // altura da faixa de B-roll no topo (fração da altura)
    var faceY = 0.42                        // altura do rosto no quadro quando há zoom
    var grade = Grade()
    var crop = CropRect(w: 0, h: 0, x: 0, y: 0)
    var audio = AudioSettings()
    var version = "v1"
    var captionPos = CaptionPos()
    var sfx: [SfxEvent] = []
    var title: TitleOverlay? = nil
    var cta: TitleOverlay? = nil            // tela final com chamada
    var progressBar: String? = nil          // cor da barra de progresso (#hex)
    var retouch: Double? = nil              // retoque da pele (0 a 1)
    var faceLight: Bool? = nil              // luz no rosto
    var stickers: [StickerEvent]? = nil     // figurinhas animadas
    var cards: [MotionCard]? = nil          // cartões animados no topo
    var cardColor: String? = nil
    var transitionColor: String? = nil       // cor das transições (anel, cor)
    var liveHud: Bool? = nil
    var hookTopUntil: Double? = nil         // legenda no topo até este tempo (gancho)                // barra "editando ao vivo" no topo
    var bg: String? = nil                   // fundo trocado atrás da pessoa: blur | color:#hex | image:caminho
    var broll: [BrollItem] = []
    var logo: LogoPlacement? = nil

    /// tempo do vídeo editado → tempo do original
    func outToSrc(_ t: Double) -> Double? {
        for (c, o) in zip(clips, clipOutStarts()) where o - 1e-6 <= t && t <= o + c.duration + 1e-6 { return c.srcIn + (t - o) }
        return nil
    }

    var duration: Double {
        var total = 0.0
        for (i, c) in clips.enumerated() {
            total += c.duration
            if i > 0 && c.transitionIn == "dissolve" { total -= c.transitionDur }
        }
        return total
    }

    func clipOutStarts() -> [Double] {
        var out: [Double] = []
        var t = 0.0
        for (i, c) in clips.enumerated() {
            if i > 0 && c.transitionIn == "dissolve" { t -= c.transitionDur }
            out.append(t)
            t += c.duration
        }
        return out
    }

    func mapTime(_ src: Double) -> Double? {
        for (c, o) in zip(clips, clipOutStarts()) where c.srcIn - 1e-6 <= src && src <= c.srcOut + 1e-6 {
            return o + (src - c.srcIn)
        }
        return nil
    }
}


// leitura tolerante: projetos salvos antes de existir um campo continuam abrindo
extension CaptionWord {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text); outStart = try c.decode(Double.self, forKey: .outStart); outEnd = try c.decode(Double.self, forKey: .outEnd)
        key = try c.decodeIfPresent(Bool.self, forKey: .key) ?? false
    }
}
extension CaptionEvent {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        outStart = try c.decode(Double.self, forKey: .outStart); outEnd = try c.decode(Double.self, forKey: .outEnd)
        text = try c.decode(String.self, forKey: .text); words = try c.decode([CaptionWord].self, forKey: .words)
        emphasis = try c.decodeIfPresent(Bool.self, forKey: .emphasis) ?? false
        wi = try c.decodeIfPresent(Int.self, forKey: .wi) ?? -1
        emoji = try c.decodeIfPresent(String.self, forKey: .emoji)
    }
}
extension AudioSettings {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        lufs = try c.decodeIfPresent(Double.self, forKey: .lufs) ?? -14
        truePeak = try c.decodeIfPresent(Double.self, forKey: .truePeak) ?? -1.5
        voiceGain = try c.decodeIfPresent(Double.self, forKey: .voiceGain) ?? 0
        eq = try c.decodeIfPresent([Double].self, forKey: .eq) ?? [0, 0, 0, 0, 0]
        denoise = try c.decodeIfPresent(String.self, forKey: .denoise) ?? "leve"
        music = try c.decodeIfPresent(String.self, forKey: .music)
        musicDb = try c.decodeIfPresent(Double.self, forKey: .musicDb) ?? -16
        wind = try c.decodeIfPresent(Bool.self, forKey: .wind) ?? false
    }
}
extension CaptionPos {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        y = try c.decodeIfPresent(Double.self, forKey: .y)
        align = try c.decodeIfPresent(String.self, forKey: .align) ?? "bottom"
        offset = try c.decodeIfPresent(Double.self, forKey: .offset) ?? 0
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        highlight = try c.decodeIfPresent(String.self, forKey: .highlight) ?? "amarelo"
        font = try c.decodeIfPresent(String.self, forKey: .font) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        textCase = try c.decodeIfPresent(String.self, forKey: .textCase) ?? "auto"
        keyColor = try c.decodeIfPresent(String.self, forKey: .keyColor) ?? ""
        boxColor = try c.decodeIfPresent(String.self, forKey: .boxColor) ?? ""
    }
}

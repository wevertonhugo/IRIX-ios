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

/// Tudo que você controla (painel ou chat). Mesmos nomes e padrões do IRIX do Windows.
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
}

struct CaptionEvent: Codable {
    var outStart: Double
    var outEnd: Double
    var text: String
    var words: [CaptionWord]
    var emphasis = false
    var wi = -1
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
}

struct SfxEvent: Codable {
    var t: Double
    var kind: String
    var gainDb: Double
    var reason: String
}

struct TitleOverlay: Codable {
    var text: String
    var start: Double
    var end: Double
    var y: Double
    var h: Double
    var style: String
}

struct AudioSettings: Codable {
    var lufs: Double = -14
    var truePeak: Double = -1.5
    var voiceGain: Double = 0
    var eq: [Double] = [0, 0, 0, 0, 0]
    var denoise = "leve"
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
    var grade = Grade()
    var crop = CropRect(w: 0, h: 0, x: 0, y: 0)
    var audio = AudioSettings()
    var version = "v1"
    var captionPos = CaptionPos()
    var sfx: [SfxEvent] = []
    var title: TitleOverlay? = nil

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

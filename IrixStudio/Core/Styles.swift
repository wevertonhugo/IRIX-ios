import Foundation

/// Porte de nexora/styles.py
struct StylePreset: Codable {
    var name: String
    var gap: Double
    var dramaticMax: Double
    var padPre: Double
    var padPost: Double
    var removeFillers: Bool
    var zoomMode: String       // push | punch | subtle
    var zoomAmount: Double
    var maxStatic: Double
    var transitions: String    // dissolve_sections | cut
    var grade: String
    var captions: String
    var sfx: Bool
    var coldOpen: Bool
}

enum Styles {
    static let all: [String: StylePreset] = [
        "A": StylePreset(name: "Cinematográfica e elegante", gap: 0.32, dramaticMax: 1.10, padPre: 0.10, padPost: 0.20,
                         removeFillers: false, zoomMode: "push", zoomAmount: 0.05, maxStatic: 9.0,
                         transitions: "dissolve_sections", grade: "cinematic", captions: "karaoke", sfx: false, coldOpen: false),
        "B": StylePreset(name: "Dinâmica e impactante", gap: 0.07, dramaticMax: 0.60, padPre: 0.08, padPost: 0.12,
                         removeFillers: true, zoomMode: "punch", zoomAmount: 0.14, maxStatic: 4.0,
                         transitions: "cut", grade: "vivid", captions: "karaoke", sfx: true, coldOpen: true),
        "C": StylePreset(name: "Natural e profissional", gap: 0.18, dramaticMax: 0.80, padPre: 0.10, padPost: 0.15,
                         removeFillers: true, zoomMode: "subtle", zoomAmount: 0.06, maxStatic: 7.0,
                         transitions: "cut", grade: "neutral", captions: "karaoke", sfx: false, coldOpen: false),
    ]

    static func resolve(_ p: EditParams) -> StylePreset {
        var st = all[p.style] ?? all["C"]!
        let k = Double(max(-2, min(2, p.intensity)))
        let d = Double(max(-2, min(2, p.cutDensity)))
        st.gap = (max(0.03, st.gap * (1 - 0.22 * k)) * 1000).rounded() / 1000
        st.dramaticMax = (max(0.35, st.dramaticMax * (1 - 0.12 * k)) * 1000).rounded() / 1000
        st.zoomAmount = (max(0, st.zoomAmount + 0.03 * k) * 1000).rounded() / 1000
        st.maxStatic = (max(2.5, st.maxStatic - 1.2 * d - 0.6 * k) * 100).rounded() / 100
        if d <= -1 && st.zoomMode == "punch" { st.zoomMode = "subtle" }
        if d <= -2 { st.maxStatic = max(st.maxStatic, 12) }
        if p.captionStyle != "auto" { st.captions = p.captionStyle }
        if p.grade != "auto" { st.grade = p.grade }
        if p.sfx != "auto" { st.sfx = p.sfx == "on" }
        if p.coldOpen != "auto" { st.coldOpen = p.coldOpen == "on" }
        if let rf = p.removeFillers { st.removeFillers = rf }
        if p.preserveSpeech && p.removeFillers != true { st.removeFillers = false }
        if k >= 1 && st.grade == "neutral" { st.grade = "vivid" }
        return st
    }
}

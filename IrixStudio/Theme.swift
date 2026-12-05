import SwiftUI

/// visual do protótipo: fundo quase preto, cartões grafite, degradê roxo → laranja
enum IX {
    static let bg = Color(red: 0.035, green: 0.03, blue: 0.06)
    static let card = Color(red: 0.09, green: 0.085, blue: 0.12)
    static let card2 = Color(red: 0.13, green: 0.12, blue: 0.17)
    static let stroke = Color.white.opacity(0.08)
    static let purple = Color(red: 0.55, green: 0.33, blue: 1.0)
    static let violet = Color(red: 0.72, green: 0.3, blue: 0.95)
    static let orange = Color(red: 1.0, green: 0.52, blue: 0.22)
    static let yellow = Color(red: 1.0, green: 0.8, blue: 0.2)
    static let grad = LinearGradient(colors: [purple, violet, orange], startPoint: .leading, endPoint: .trailing)
    static let gradDiag = LinearGradient(colors: [purple, orange], startPoint: .topLeading, endPoint: .bottomTrailing)
    static var version: String { "v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["IrixRun"] as? String ?? Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))" }
}

/// logo: "play" em degradê + IRIX / STUDIO AI
struct IXLogo: View {
    var size: CGFloat = 30
    var body: some View {
        HStack(spacing: size * 0.25) {
            IXPlayMark().frame(width: size * 1.05, height: size * 1.1)
            VStack(alignment: .leading, spacing: -size * 0.12) {
                Text("IRIX").font(.system(size: size, weight: .black)).foregroundStyle(.white)
                Text("STUDIO AI").font(.system(size: size * 0.36, weight: .semibold)).tracking(size * 0.06).foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

struct IXPlayMark: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: w * 0.08, y: h * 0.06))
                    p.addLine(to: CGPoint(x: w * 0.95, y: h * 0.5))
                    p.addLine(to: CGPoint(x: w * 0.08, y: h * 0.94))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [IX.purple, IX.violet, IX.orange], startPoint: .top, endPoint: .bottom))
                Path { p in
                    p.move(to: CGPoint(x: w * 0.3, y: h * 0.33))
                    p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.5))
                    p.addLine(to: CGPoint(x: w * 0.3, y: h * 0.67))
                    p.closeSubpath()
                }
                .fill(IX.bg)
            }
            .shadow(color: IX.violet.opacity(0.6), radius: w * 0.15)
        }
    }
}

/// botão principal em degradê com seta
struct IXButton: View {
    let title: String
    var icon: String? = "arrow.right"
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.headline)
            if let icon { Image(systemName: icon).font(.subheadline.weight(.bold)) }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity).padding(.vertical, 16)
        .background(IX.grad, in: Capsule())
        .shadow(color: IX.violet.opacity(0.35), radius: 12, y: 4)
    }
}

/// ferramenta da tela inicial (ícone em quadrado + nome)
struct IXTool: View {
    let icon: String
    let title: String
    var badge: String? = nil
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                .foregroundStyle(IX.gradDiag)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, minHeight: 92)
        .padding(.vertical, 6)
        .background(IX.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(IX.stroke))
        .overlay(alignment: .topTrailing) {
            if let badge { Text(badge).font(.system(size: 9, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 3).background(IX.violet, in: Capsule()).foregroundStyle(.white).padding(5) }
        }
    }
}

/// opção em pílula/cartão com ícone (chips do protótipo)
struct IXChip: View {
    let icon: String?
    let title: String
    var selected = false
    var body: some View {
        HStack(spacing: 8) {
            if let icon { Image(systemName: icon).font(.subheadline) }
            Text(title).font(.subheadline.weight(.medium))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? IX.purple.opacity(0.35) : IX.card2, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? IX.violet : IX.stroke, lineWidth: selected ? 1.5 : 1))
    }
}

/// barra de topo das telas internas: voltar · título · ação
struct IXTopBar<Trailing: View>: View {
    let title: String
    var back: () -> Void
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        ZStack {
            Text(title).font(.headline).foregroundStyle(.white)
            HStack {
                Button(action: back) { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).foregroundStyle(.white).frame(width: 36, height: 36) }
                Spacer()
                trailing()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

/// tela de abertura
struct SplashView: View {
    @State private var progress = 0.0
    var body: some View {
        ZStack {
            IX.bg.ignoresSafeArea()
            // ondas de luz roxas e laranja
            GeometryReader { g in
                ZStack {
                    ForEach(0..<5, id: \.self) { k in
                        Path { p in
                            let h = g.size.height, w = g.size.width
                            p.move(to: CGPoint(x: -20, y: h * (0.08 + 0.03 * Double(k))))
                            p.addCurve(to: CGPoint(x: w + 20, y: h * (0.3 + 0.02 * Double(k))), control1: CGPoint(x: w * 0.35, y: h * (0.02 + 0.04 * Double(k))), control2: CGPoint(x: w * 0.6, y: h * (0.4 - 0.03 * Double(k))))
                        }
                        .stroke(LinearGradient(colors: [IX.purple.opacity(0.8), IX.orange.opacity(0.9)], startPoint: .leading, endPoint: .trailing), lineWidth: 1.5 + Double(k) * 0.6)
                        .blur(radius: Double(k) * 0.8)
                    }
                    ForEach(0..<5, id: \.self) { k in
                        Path { p in
                            let h = g.size.height, w = g.size.width
                            p.move(to: CGPoint(x: -20, y: h * (0.82 + 0.025 * Double(k))))
                            p.addCurve(to: CGPoint(x: w + 20, y: h * (0.7 + 0.03 * Double(k))), control1: CGPoint(x: w * 0.3, y: h * (0.95 - 0.02 * Double(k))), control2: CGPoint(x: w * 0.7, y: h * (0.62 + 0.03 * Double(k))))
                        }
                        .stroke(LinearGradient(colors: [IX.violet.opacity(0.8), IX.purple.opacity(0.6)], startPoint: .leading, endPoint: .trailing), lineWidth: 1.2 + Double(k) * 0.5)
                        .blur(radius: Double(k) * 0.7)
                    }
                }
            }
            .ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                IXLogo(size: 54)
                Spacer().frame(height: 50)
                Text("Crie. Edite. Publique.").font(.title3.weight(.bold)).foregroundStyle(.white)
                Text("Seu estúdio de vídeos\ncom Inteligência Artificial.").font(.subheadline).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                Spacer()
                Capsule().fill(Color.white.opacity(0.12)).frame(width: 170, height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(IX.grad).frame(width: 170 * progress, height: 4) }
                Text(IX.version).font(.caption2).foregroundStyle(.white.opacity(0.5)).padding(.bottom, 20)
            }
        }
        .onAppear { withAnimation(.easeInOut(duration: 1.3)) { progress = 1 } }
    }
}

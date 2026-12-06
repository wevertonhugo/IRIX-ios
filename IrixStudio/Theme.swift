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
    static let gold = Color(red: 0.96, green: 0.72, blue: 0.27)
    static let pink = Color(red: 0.95, green: 0.4, blue: 0.62)
    static let blue = Color(red: 0.42, green: 0.36, blue: 1.0)
    static let grad = LinearGradient(colors: [blue, violet, pink, orange], startPoint: .leading, endPoint: .trailing)
    static let gradDiag = LinearGradient(colors: [purple, orange], startPoint: .topLeading, endPoint: .bottomTrailing)
    static var version: String { "v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["IrixRun"] as? String ?? Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))" }
}

/// logo do Editto: o "play" em degradê com um E dentro + nome em itálico
struct IXLogo: View {
    var size: CGFloat = 30
    var body: some View {
        HStack(spacing: size * 0.28) {
            IXPlayMark().frame(width: size * 1.0, height: size * 1.05)
            Text("Editto").font(.system(size: size, weight: .heavy)).italic().foregroundStyle(.white)
        }
    }
}

/// marca do Editto: triângulo de play vazado com o braço do meio, formando um E
struct IXPlayMark: View {
    static let colors = [Color(red: 1.0, green: 0.82, blue: 0.25), Color(red: 1.0, green: 0.5, blue: 0.2), Color(red: 0.93, green: 0.24, blue: 0.55), Color(red: 0.55, green: 0.33, blue: 1.0)]
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let lw = w * 0.16
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: w * 0.14, y: h * 0.1))
                    p.addLine(to: CGPoint(x: w * 0.9, y: h * 0.5))
                    p.addLine(to: CGPoint(x: w * 0.14, y: h * 0.9))
                    p.closeSubpath()
                }
                .strokedPath(StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                .fill(LinearGradient(colors: Self.colors, startPoint: .top, endPoint: .bottom))
                Path { p in
                    p.move(to: CGPoint(x: w * 0.14, y: h * 0.5))
                    p.addLine(to: CGPoint(x: w * 0.47, y: h * 0.5))
                }
                .strokedPath(StrokeStyle(lineWidth: lw * 0.9, lineCap: .round))
                .fill(LinearGradient(colors: [Self.colors[1], Self.colors[2]], startPoint: .leading, endPoint: .trailing))
            }
            .shadow(color: Self.colors[2].opacity(0.45), radius: w * 0.12)
        }
    }
}

/// ícone do app (quadrado escuro com a marca), usado na abertura
struct IXAppIcon: View {
    var size: CGFloat = 120
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24)
            .fill(LinearGradient(colors: [Color(red: 0.1, green: 0.11, blue: 0.2), Color(red: 0.04, green: 0.05, blue: 0.1)], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24).stroke(LinearGradient(colors: [Color.white.opacity(0.35), IX.purple.opacity(0.5), Color.white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5))
            .overlay(IXPlayMark().frame(width: size * 0.56, height: size * 0.6))
            .frame(width: size, height: size)
            .shadow(color: IX.purple.opacity(0.45), radius: size * 0.18)
    }
}

/// botão dourado (Exportar, Aplicar)
struct IXGold: View {
    let title: String
    var full = true
    var body: some View {
        Text(title).font(full ? .headline : .subheadline.weight(.semibold)).foregroundStyle(Color(red: 0.12, green: 0.09, blue: 0.04))
            .frame(maxWidth: full ? .infinity : nil).padding(.horizontal, full ? 0 : 16).padding(.vertical, full ? 15 : 8)
            .background(IX.gold, in: Capsule())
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

/// tela de abertura (mockup): brilho azul e roxo, ícone, nome e frase
struct SplashView: View {
    @State private var show = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.08, blue: 0.2), Color(red: 0.02, green: 0.03, blue: 0.08), Color(red: 0.03, green: 0.03, blue: 0.06)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            // luzes de fundo
            GeometryReader { g in
                ZStack {
                    Ellipse().fill(Color(red: 0.2, green: 0.35, blue: 0.95).opacity(0.35)).frame(width: g.size.width * 1.2, height: g.size.height * 0.45).blur(radius: 70).offset(x: -g.size.width * 0.3, y: -g.size.height * 0.35)
                    Ellipse().fill(IX.orange.opacity(0.35)).frame(width: g.size.width * 0.9, height: g.size.height * 0.12).blur(radius: 40).rotationEffect(.degrees(-28)).offset(x: g.size.width * 0.25, y: g.size.height * 0.33)
                    Capsule().fill(LinearGradient(colors: [.clear, IX.orange, Color.white, IX.orange, .clear], startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * 1.1, height: 3).blur(radius: 1.5).rotationEffect(.degrees(-28)).offset(x: g.size.width * 0.15, y: g.size.height * 0.31)
                    Capsule().fill(LinearGradient(colors: [.clear, IX.blue, IX.purple, .clear], startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * 1.1, height: 2).blur(radius: 2).rotationEffect(.degrees(-28)).offset(x: g.size.width * 0.1, y: g.size.height * 0.36)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
            .ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer().frame(height: 90)
                IXAppIcon(size: 124).scaleEffect(show ? 1 : 0.85).opacity(show ? 1 : 0)
                Text("Editto").font(.system(size: 64, weight: .heavy)).italic().foregroundStyle(.white).padding(.top, 26)
                (Text("Crie. ").foregroundColor(IX.gold) + Text("Edite. ").foregroundColor(IX.orange) + Text("Publique.").foregroundColor(Color(red: 0.55, green: 0.55, blue: 1.0)))
                    .font(.title2.weight(.bold)).italic().padding(.top, 10)
                (Text("Vídeos incríveis\ncom ") + Text("inteligência").foregroundColor(IX.orange) + Text(",\nem segundos."))
                    .font(.title3).foregroundStyle(.white.opacity(0.9)).multilineTextAlignment(.center).padding(.top, 28)
                Spacer()
                Text(IX.version).font(.subheadline).foregroundStyle(.white.opacity(0.6)).padding(.bottom, 24)
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.6)) { show = true } }
    }
}

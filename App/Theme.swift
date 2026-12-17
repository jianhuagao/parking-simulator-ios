import SwiftUI
import UIKit

// MARK: - Palette

enum Theme {
    static let asphalt = Color(red: 0.13, green: 0.14, blue: 0.16)
    static let asphaltDeep = Color(red: 0.07, green: 0.08, blue: 0.10)
    static let paint = Color(red: 0.93, green: 0.94, blue: 0.95)
    static let paintDim = Color(red: 0.93, green: 0.94, blue: 0.95).opacity(0.62)
    static let accent = Color(red: 1.0, green: 0.84, blue: 0.31) // parking-line yellow
    static let go = Color(red: 0.40, green: 0.73, blue: 0.42)
    static let danger = Color(red: 0.96, green: 0.26, blue: 0.21)
    static let card = Color.white.opacity(0.07)
    static let cardStroke = Color.white.opacity(0.14)

    /// Parse "#rrggbb" or "rgba(r,g,b,a)" (level/scenery colour formats).
    static func color(hex: String?) -> Color? {
        guard let hex else { return nil }
        if hex.hasPrefix("rgba("), hex.hasSuffix(")") {
            let parts = hex.dropFirst(5).dropLast()
                .split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 4, let r = parts[0], let g = parts[1],
                  let b = parts[2], let a = parts[3] else { return nil }
            return Color(red: r / 255, green: g / 255, blue: b / 255).opacity(a)
        }
        guard hex.count == 7, hex.hasPrefix("#"),
              let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }

    /// Web render.js shade(): amt < 0 darkens towards black, amt > 0 lightens to white.
    static func shade(hex: String?, _ amt: Double, fallback: Color) -> Color {
        guard let hex, hex.count == 7, hex.hasPrefix("#"),
              let value = UInt32(hex.dropFirst(), radix: 16) else { return fallback }
        func f(_ c: UInt32) -> Double {
            let v = Double(c)
            return (amt < 0 ? v * (1 + amt) : v + (255 - v) * amt) / 255
        }
        return Color(red: f((value >> 16) & 0xFF), green: f((value >> 8) & 0xFF), blue: f(value & 0xFF))
    }
}

// MARK: - Liquid Glass (iOS 26 deployment target; iOS 27 tint enhancement)

struct GlassPanel: ViewModifier {
    var cornerRadius: CGFloat = 20
    var interactive: Bool = false
    var tint: Color? = nil

    func body(content: Content) -> some View {
        if #available(iOS 27, *) {
            content.glassEffect(glass(tinted: true), in: .rect(cornerRadius: cornerRadius))
        } else {
            content.glassEffect(glass(tinted: false), in: .rect(cornerRadius: cornerRadius))
        }
    }

    private func glass(tinted: Bool) -> Glass {
        var g = Glass.regular
        if interactive { g = g.interactive() }
        if tinted, let tint { g = g.tint(tint.opacity(0.35)) }
        return g
    }
}

extension View {
    func glassPanel(cornerRadius: CGFloat = 20, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(GlassPanel(cornerRadius: cornerRadius, interactive: interactive, tint: tint))
    }
}

// MARK: - Asphalt backdrop with painted parking lines

struct AsphaltBackground: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(
                            Gradient(colors: [Theme.asphalt, Theme.asphaltDeep]),
                            startPoint: .zero,
                            endPoint: CGPoint(x: size.width * 0.3, y: size.height)))
            // Deterministic aggregate speckle.
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func rnd() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double((seed >> 33) % 10000) / 10000
            }
            for _ in 0..<420 {
                let x = rnd() * size.width, y = rnd() * size.height
                let r = 0.6 + rnd() * 1.4
                let light = rnd() > 0.5
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)),
                             with: .color(.white.opacity(light ? 0.05 : 0.0)))
                if !light {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)),
                                 with: .color(.black.opacity(0.18)))
                }
            }
            // Faded bay lines sweeping across the lower third.
            var lines = Path()
            let baseY = size.height * 0.78
            lines.move(to: CGPoint(x: -20, y: baseY))
            lines.addLine(to: CGPoint(x: size.width + 20, y: baseY - size.height * 0.06))
            for i in 0...6 {
                let x = size.width * CGFloat(i) / 6
                lines.move(to: CGPoint(x: x, y: baseY - size.height * 0.06 * CGFloat(i) / 6))
                lines.addLine(to: CGPoint(x: x - size.width * 0.10, y: size.height + 20))
            }
            context.stroke(lines, with: .color(Theme.paint.opacity(0.10)),
                           style: StrokeStyle(lineWidth: 5, lineCap: .round))
            var dashes = Path()
            let midY = size.height * 0.30
            var x: CGFloat = -10
            while x < size.width + 10 {
                dashes.move(to: CGPoint(x: x, y: midY))
                dashes.addLine(to: CGPoint(x: x + 34, y: midY - 4))
                x += 62
            }
            context.stroke(dashes, with: .color(Theme.accent.opacity(0.13)),
                           style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Shared bits

struct StarsView: View {
    var stars: Int
    var size: CGFloat = 15

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: i < stars ? "star.fill" : "star")
                    .font(.system(size: size))
                    .foregroundStyle(i < stars ? Theme.accent : Theme.paint.opacity(0.30))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: String(localized: "a11y.stars"), stars))
    }
}

struct MenuButton: View {
    var titleKey: LocalizedStringKey
    var subtitleKey: LocalizedStringKey? = nil
    var systemImage: String
    var prominent: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title2.weight(.semibold))
                    .frame(width: 34)
                    .foregroundStyle(prominent ? Theme.asphaltDeep : Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(titleKey)
                        .font(.title3.weight(.bold))
                    if let subtitleKey {
                        Text(subtitleKey)
                            .font(.subheadline)
                            .opacity(0.75)
                    }
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.headline.weight(.semibold))
                    .opacity(0.55)
            }
            .foregroundStyle(prominent ? Theme.asphaltDeep : Theme.paint)
            .padding(.horizontal, 18)
            .frame(minHeight: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background {
            if prominent {
                RoundedRectangle(cornerRadius: 20).fill(Theme.accent)
            }
        }
        .glassPanel(cornerRadius: 20, interactive: true, tint: prominent ? Theme.accent : nil)
    }
}

/// Car sprite from the asset catalog ("car-<vehicleId>"), with a vector-ish
/// placeholder when the asset is missing so layout never collapses.
struct CarSpriteView: View {
    var vehicleId: String

    var body: some View {
        if UIImage(named: "car-\(vehicleId)") != nil {
            Image("car-\(vehicleId)")
                .resizable()
                .scaledToFit()
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 18).fill(Theme.card)
                Image(systemName: "car.fill")
                    .font(.largeTitle)
                    .foregroundStyle(Theme.paintDim)
            }
        }
    }
}

enum Format {
    static func time(_ seconds: Double) -> String {
        let total = max(0, seconds)
        let m = Int(total) / 60
        let s = total - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }

    static func metres(_ value: Double) -> String {
        String(format: "%.2f m", value)
    }
}

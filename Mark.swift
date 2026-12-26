import SwiftUI

let blue = Color(red: 0.09, green: 0.34, blue: 0.83)

/// A white arch links the two banks. The same drawing is used for the Finder icon.
struct BridgeMark: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 100, y: size.height / 100)
            let box = Path(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                           cornerRadius: 23, style: .continuous)
            ctx.clip(to: box)
            ctx.fill(box, with: .linearGradient(Gradient(colors: [
                Color(red: 0.21, green: 0.73, blue: 0.99), blue, Color(red: 0.08, green: 0.17, blue: 0.51)
            ]), startPoint: CGPoint(x: 14, y: 0), endPoint: CGPoint(x: 90, y: 97)))
            ctx.fill(Path(ellipseIn: CGRect(x: 58, y: 15, width: 20, height: 20)), with: .color(Color(red: 1, green: 0.83, blue: 0.38)))
            for n in 0..<3 {
                var wave = Path()
                let y = CGFloat(68 + n * 11)
                wave.move(to: CGPoint(x: -5, y: y))
                wave.addCurve(to: CGPoint(x: 105, y: y - 8),
                              control1: CGPoint(x: 32, y: y - 26), control2: CGPoint(x: 56, y: y + 24))
                wave.addLine(to: CGPoint(x: 105, y: 105))
                wave.addLine(to: CGPoint(x: -5, y: 105))
                wave.closeSubpath()
                ctx.fill(wave, with: .color([Color.cyan.opacity(0.48), blue, Color.indigo.opacity(0.6)][n]))
            }
            var arch = Path()
            arch.move(to: CGPoint(x: 13, y: 68))
            arch.addCurve(to: CGPoint(x: 87, y: 68),
                          control1: CGPoint(x: 27, y: 30), control2: CGPoint(x: 73, y: 30))
            for x in [26.0, 74.0] {
                arch.move(to: CGPoint(x: x, y: 49))
                arch.addLine(to: CGPoint(x: x, y: 63))
            }
            ctx.stroke(arch, with: .color(.white), style: StrokeStyle(lineWidth: 8, lineCap: .round))
            var rail = Path()
            rail.move(to: CGPoint(x: 11, y: 32))
            rail.addQuadCurve(to: CGPoint(x: 89, y: 32), control: CGPoint(x: 50, y: 49))
            for x in [24.0, 76.0] {
                rail.move(to: CGPoint(x: x, y: 28))
                rail.addLine(to: CGPoint(x: x, y: 50))
            }
            ctx.stroke(rail, with: .color(.white), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            ctx.stroke(box, with: .color(.white.opacity(0.28)), lineWidth: 2)
        }.aspectRatio(1, contentMode: .fit)
    }
}

struct TransferArt: View {
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Image(systemName: "doc.fill").resizable().scaledToFit().foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
                Text("ZIP").font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(blue).offset(y: 6)
            }.frame(width: 44, height: 54).rotationEffect(.degrees(-10))
            Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold)).foregroundStyle(.secondary)
            BridgeMark().frame(width: 60, height: 60)
                .shadow(color: blue.opacity(0.23), radius: 6, y: 4).rotationEffect(.degrees(7))
        }.accessibilityHidden(true)
    }
}

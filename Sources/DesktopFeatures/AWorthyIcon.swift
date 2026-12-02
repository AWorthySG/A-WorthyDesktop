import SwiftUI

/// Search and settings icons in the A-Worthy sticker style: chunky ink outlines, pastel fills, and the
/// Baby A-Worthling's happy face and "+" mark. Drawn as vectors so they stay crisp from 16 to 40 points.
struct AWorthyIcon: View {
    enum Kind { case search, settings }

    let kind: Kind
    /// On a dark background the sticker gets a light rim, as a die-cut sticker would, so the dark
    /// outline still reads.
    var dark = false

    private let ink = Color(red: 0.16, green: 0.15, blue: 0.20)
    private let rim = Color(red: 0.96, green: 0.94, blue: 0.90)

    static let lens = Color(red: 0.80, green: 0.91, blue: 1.00)
    static let handle = Color(red: 0.89, green: 0.36, blue: 0.31)
    static let gear = Color(red: 0.78, green: 0.71, blue: 0.93)
    static let face = Color(red: 1.00, green: 0.97, blue: 0.91)
    static let blush = Color(red: 0.96, green: 0.61, blue: 0.69)
    static let sparkle = Color(red: 0.98, green: 0.76, blue: 0.20)

    var body: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / 24
            let line = max(1.1, unit * 1.35)
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: (x - r) * unit, y: (y - r) * unit, width: 2 * r * unit, height: 2 * r * unit))
            }
            func sticker(_ path: Path, fill: Color) {
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
            }
            /// Several shapes drawn as one: stroking all then filling all hides the outlines where they overlap.
            func merged(_ paths: [Path], fill: Color) {
                for path in paths {
                    context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: line * 2, lineCap: .round, lineJoin: .round))
                }
                for path in paths { context.fill(path, with: .color(fill)) }
            }
            func halo(_ paths: [Path], width: CGFloat) {
                guard dark else { return }
                for path in paths {
                    context.stroke(path, with: .color(rim), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                }
            }
            /// The mascot's face: two eyes, rosy cheeks and a smile, centred on (x, y).
            func face(_ x: CGFloat, _ y: CGFloat, scale s: CGFloat) {
                context.fill(circle(x - 2.6 * s, y + 1.2 * s, 0.9 * s), with: .color(Self.blush))
                context.fill(circle(x + 2.6 * s, y + 1.2 * s, 0.9 * s), with: .color(Self.blush))
                context.fill(circle(x - 1.5 * s, y - 0.4 * s, 0.75 * s), with: .color(ink))
                context.fill(circle(x + 1.5 * s, y - 0.4 * s, 0.75 * s), with: .color(ink))
                var smile = Path()
                smile.move(to: p(x - 1.4 * s, y + 1.2 * s))
                smile.addQuadCurve(to: p(x + 1.4 * s, y + 1.2 * s), control: p(x, y + 3 * s))
                context.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.8, lineCap: .round))
            }
            func plus(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                var mark = Path()
                mark.move(to: p(x - r, y)); mark.addLine(to: p(x + r, y))
                mark.move(to: p(x, y - r)); mark.addLine(to: p(x, y + r))
                context.stroke(mark, with: .color(ink), style: StrokeStyle(lineWidth: line * 0.8, lineCap: .round))
            }
            func star(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                var shape = Path()
                shape.move(to: p(x, y - r))
                shape.addQuadCurve(to: p(x + r, y), control: p(x + r * 0.18, y - r * 0.18))
                shape.addQuadCurve(to: p(x, y + r), control: p(x + r * 0.18, y + r * 0.18))
                shape.addQuadCurve(to: p(x - r, y), control: p(x - r * 0.18, y + r * 0.18))
                shape.addQuadCurve(to: p(x, y - r), control: p(x - r * 0.18, y - r * 0.18))
                context.fill(shape, with: .color(Self.sparkle))
            }

            switch kind {
            case .search:
                // Handle first, so the lens rim sits over its end.
                var handle = Path()
                handle.move(to: p(14.2, 14.2)); handle.addLine(to: p(20.6, 20.6))
                halo([handle], width: unit * 4.6 + 2 * line)
                halo([circle(10, 10, 7.2)], width: 3 * line)
                context.stroke(handle, with: .color(ink), style: StrokeStyle(lineWidth: unit * 4.6, lineCap: .round))
                context.stroke(handle, with: .color(Self.handle), style: StrokeStyle(lineWidth: unit * 4.6 - 2 * line, lineCap: .round))
                sticker(circle(10, 10, 7.2), fill: Self.lens)
                face(10, 10.2, scale: 1)
                plus(10, 5.4, 1.1)
                star(20.3, 4.2, 2.6)
            case .settings:
                var teeth = Path()
                for index in 0..<8 {
                    let angle = CGFloat(index) * .pi / 4
                    let tooth = CGRect(x: -2.4 * unit, y: -10.4 * unit, width: 4.8 * unit, height: 5.0 * unit)
                    let transform = CGAffineTransform(translationX: 12 * unit, y: 12 * unit).rotated(by: angle)
                    teeth.addPath(Path(roundedRect: tooth, cornerRadius: 1.4 * unit), transform: transform)
                }
                halo([teeth, circle(12, 12, 7.4)], width: 4 * line)
                merged([teeth, circle(12, 12, 7.4)], fill: Self.gear)
                sticker(circle(12, 12, 4.6), fill: Self.face)
                face(12, 12.4, scale: 0.82)
                plus(12, 9.2, 0.8)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

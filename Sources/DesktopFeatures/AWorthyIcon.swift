import AppKit
import SwiftUI

/// The top bar and launcher icons in the A-Worthy sticker style: chunky ink outlines, pastel fills,
/// glossy highlights and sparkles. Drawn as vectors so they stay
/// crisp from 16 to 96 points.
struct AWorthyIcon: View {
    enum Kind: Equatable {
        case search, settings, school
        case wifi(connected: Bool)
        /// Battery level from 0 to 1.
        case battery(level: Double, charging: Bool)
        /// Teaching mode: a whiteboard on an easel, with a live light while teaching.
        case teach(live: Bool)
        case screenshots, inbox, more, code, branch, whiteboard
    }

    let kind: Kind
    /// On a dark background the sticker gets a light rim, as a die-cut sticker would.
    var dark = false

    var body: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / 24
            // On a dark background, one light die-cut rim around the whole sticker: the icon drawn in the
            // rim colour, nudged around a small circle, underneath the real one.
            if dark {
                var tint = ColorMatrix()
                tint.r1 = 0; tint.g2 = 0; tint.b3 = 0
                tint.r5 = 0.96; tint.g5 = 0.94; tint.b5 = 0.90
                let reach = max(1.2, unit * 1.5)
                for step in 0..<12 {
                    let angle = Double(step) * .pi / 6
                    context.drawLayer { layer in
                        layer.addFilter(.colorMatrix(tint))
                        layer.translateBy(x: reach * cos(angle), y: reach * sin(angle))
                        Pen(context: layer, unit: unit).draw(kind)
                    }
                }
            }
            Pen(context: context, unit: unit).draw(kind)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

extension AWorthyIcon {
    private static var rendered: [String: NSImage] = [:]

    /// The sticker as an image, for places that take one, such as the dock.
    @MainActor
    static func image(_ kind: Kind, dark: Bool = false, side: CGFloat = 256) -> NSImage {
        let key = "\(kind)-\(dark)-\(side)"
        if let done = rendered[key] { return done }
        let renderer = ImageRenderer(content: AWorthyIcon(kind: kind, dark: dark).frame(width: side, height: side))
        renderer.scale = 1
        let image = renderer.nsImage ?? NSImage()
        rendered[key] = image
        return image
    }
}

/// Colours of the sticker set.
enum StickerPalette {
    static let ink = Color(red: 0.16, green: 0.15, blue: 0.20)
    static let rim = Color(red: 0.96, green: 0.94, blue: 0.90)
    static let shine = Color.white.opacity(0.85)
    static let lens = Color(red: 0.78, green: 0.90, blue: 1.00)
    static let coral = Color(red: 0.94, green: 0.42, blue: 0.38)
    static let lavender = Color(red: 0.79, green: 0.71, blue: 0.95)
    static let cream = Color(red: 1.00, green: 0.97, blue: 0.90)
    static let gold = Color(red: 0.99, green: 0.77, blue: 0.22)
    static let mint = Color(red: 0.55, green: 0.86, blue: 0.67)
    static let mist = Color(red: 0.80, green: 0.80, blue: 0.84)
    static let navy = Color(red: 0.27, green: 0.33, blue: 0.55)

}

/// Drawing helpers on a 24-unit grid.
private struct Pen {
    var context: GraphicsContext
    let unit: CGFloat
    var line: CGFloat { max(1.1, unit * 1.35) }
    typealias Icon = StickerPalette

    func draw(_ kind: AWorthyIcon.Kind) {
        switch kind {
        case .search: search()
        case .settings: settings()
        case .school: school()
        case .wifi(let connected): wifi(connected: connected)
        case .battery(let level, let charging): battery(level: level, charging: charging)
        case .teach(let live): teach(live: live)
        case .screenshots: screenshots()
        case .inbox: inbox()
        case .code, .branch, .whiteboard: workspace(kind)
        case .more:
            sticker([box(2.0, 4.6, 20, 15, 5)], fill: Icon.lavender)
            for x in [6.8, 12.0, 17.2] as [CGFloat] {
                context.fill(circle(x, 12, 1.6), with: .color(Icon.ink))
            }
            sparkle(20.3, 3.4, 2.4)
        }
    }

    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }

    func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: (x - r) * unit, y: (y - r) * unit, width: 2 * r * unit, height: 2 * r * unit))
    }


    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x * unit, y: y * unit, width: w * unit, height: h * unit), cornerRadius: r * unit)
    }

    func stroke(_ path: Path, _ color: Color, _ width: CGFloat, cap: CGLineCap = .round) {
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: cap, lineJoin: .round))
    }

    /// Shapes drawn as one sticker: one ink outline around the union, then the fill.
    func sticker(_ paths: [Path], fill: Color) {
        for path in paths { stroke(path, Icon.ink, line * 2) }
        for path in paths { context.fill(path, with: .color(fill)) }
    }

    /// A thick line drawn as a sticker: ink, then colour.
    func band(_ path: Path, _ color: Color, width: CGFloat) {
        stroke(path, Icon.ink, width + line * 2)
        stroke(path, color, width)
    }

    /// A glossy highlight arc, top left of a round shape.
    func gloss(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        var arc = Path()
        arc.addArc(center: p(x, y), radius: r * unit, startAngle: .degrees(200), endAngle: .degrees(250), clockwise: false)
        stroke(arc, Icon.shine, line * 1.1)
    }




    func sparkle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color = Icon.gold) {
        var shape = Path()
        shape.move(to: p(x, y - r))
        shape.addQuadCurve(to: p(x + r, y), control: p(x + r * 0.16, y - r * 0.16))
        shape.addQuadCurve(to: p(x, y + r), control: p(x + r * 0.16, y + r * 0.16))
        shape.addQuadCurve(to: p(x - r, y), control: p(x - r * 0.16, y + r * 0.16))
        shape.addQuadCurve(to: p(x, y - r), control: p(x - r * 0.16, y - r * 0.16))
        context.fill(shape, with: .color(color))
    }

    func heart(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        var shape = Path()
        shape.move(to: p(x, y + r))
        shape.addCurve(to: p(x - r, y - r * 0.2), control1: p(x - r * 0.4, y + r * 0.7), control2: p(x - r, y + r * 0.3))
        shape.addArc(center: p(x - r * 0.5, y - r * 0.35), radius: r * 0.52 * unit, startAngle: .degrees(170),
                     endAngle: .degrees(350), clockwise: false)
        shape.addArc(center: p(x + r * 0.5, y - r * 0.35), radius: r * 0.52 * unit, startAngle: .degrees(190),
                     endAngle: .degrees(10), clockwise: false)
        shape.addCurve(to: p(x, y + r), control1: p(x + r, y + r * 0.3), control2: p(x + r * 0.4, y + r * 0.7))
        shape.closeSubpath()
        return shape
    }



    func search() {
        // A blue lens with a glossy shine on a striped coral handle, with sparkles.
        var handle = Path()
        handle.move(to: p(14.6, 14.6)); handle.addLine(to: p(20.6, 20.6))
        band(handle, Icon.coral, width: unit * 3.8)
        var stripe = Path()
        stripe.move(to: p(16.8, 17.4)); stripe.addLine(to: p(18.4, 19.0))
        stroke(stripe, Icon.shine, line * 0.9)
        sticker([circle(10, 10, 7.2)], fill: Icon.lens)
        gloss(10, 10, 5.0)
        sparkle(10.6, 10.6, 1.9, Icon.shine)
        sparkle(20.6, 3.8, 2.6)
        sparkle(22.6, 8.2, 1.1)
    }

    func settings() {
        // A lavender gear with rounded teeth, a cream hub and a glossy shine.
        var teeth: [Path] = []
        for index in 0..<8 {
            let tooth = CGRect(x: -2.5 * unit, y: -10.6 * unit, width: 5.0 * unit, height: 5.2 * unit)
            let turn = CGAffineTransform(translationX: 12 * unit, y: 12.6 * unit).rotated(by: CGFloat(index) * .pi / 4)
            teeth.append(Path(roundedRect: tooth, cornerRadius: 1.5 * unit).applying(turn))
        }
        sticker(teeth + [circle(12, 12.6, 7.6)], fill: Icon.lavender)
        gloss(12, 12.6, 6.0)
        sticker([circle(12, 12.6, 3.0)], fill: Icon.cream)
        sparkle(21.8, 2.6, 2.2)
    }

    func school() {
        // A navy graduation cap with a gold tassel.
        sticker([box(6.6, 9.6, 10.8, 6.4, 2.6)], fill: Icon.navy)
        var board = Path()
        board.move(to: p(12, 3.4)); board.addLine(to: p(22.6, 8.6))
        board.addLine(to: p(12, 13.8)); board.addLine(to: p(1.4, 8.6)); board.closeSubpath()
        sticker([board], fill: Icon.navy)
        gloss(9.2, 8.6, 3.2)
        var tassel = Path()
        tassel.move(to: p(12, 8.6)); tassel.addLine(to: p(19.4, 11.2)); tassel.addLine(to: p(19.4, 16.4))
        stroke(tassel, Icon.ink, line * 1.9)
        stroke(tassel, Icon.gold, line * 0.9)
        sticker([circle(19.4, 17.6, 1.5)], fill: Icon.gold)
        sparkle(3.4, 18.4, 1.8)
    }

    func teach(live: Bool) {
        // A cream whiteboard on navy easel legs, with a coral "A", navy lines of writing and a gold sparkle.
        for (top, bottom) in [((8.0, 15.0), (5.0, 22.4)), ((16.0, 15.0), (19.0, 22.4))] {
            var leg = Path()
            leg.move(to: p(CGFloat(top.0), CGFloat(top.1))); leg.addLine(to: p(CGFloat(bottom.0), CGFloat(bottom.1)))
            band(leg, Icon.navy, width: unit * 1.8)
        }
        sticker([box(1.8, 3.4, 20.4, 13.4, 2.4)], fill: Icon.cream)
        sticker([box(9.4, 1.4, 5.2, 2.8, 1.2)], fill: Icon.navy)
        var letter = Path()
        letter.move(to: p(4.8, 13.6)); letter.addLine(to: p(7.7, 6.4)); letter.addLine(to: p(10.6, 13.6))
        letter.move(to: p(5.9, 11.0)); letter.addLine(to: p(9.5, 11.0))
        stroke(letter, Icon.coral, line * 1.15)
        var writing = Path()
        writing.move(to: p(13.0, 7.6)); writing.addLine(to: p(19.2, 7.6))
        writing.move(to: p(13.0, 10.6)); writing.addLine(to: p(17.4, 10.6))
        stroke(writing, Icon.navy, line * 0.85)
        if live {
            sticker([circle(18.6, 13.4, 1.9)], fill: Icon.coral)
            sparkle(18.1, 12.9, 0.7, Icon.shine)
            sparkle(2.4, 20.2, 1.6)
        }
        sparkle(22.2, 1.8, 1.8)
    }

    func face() {
        sticker([box(5.9, 2.2, 12.2, 16, 6.1)], fill: Icon.cream)
        var face = Path()
        face.move(to: p(12, 4.1)); face.addLine(to: p(12, 6.5))
        face.move(to: p(10.8, 5.3)); face.addLine(to: p(13.2, 5.3))
        for x in [9.2, 14.8] as [CGFloat] {
            face.move(to: p(x - 0.95, 9.4))
            face.addQuadCurve(to: p(x + 0.95, 9.4), control: p(x, 7.5))
            context.fill(circle(x - (x < 12 ? 0.65 : -0.65), 10.8, 0.88), with: .color(Icon.coral))
        }
        face.move(to: p(10.9, 10.6))
        face.addQuadCurve(to: p(13.1, 10.6), control: p(12, 12.4))
        stroke(face, Icon.ink, line * 0.72)
    }

    func workspace(_ kind: AWorthyIcon.Kind) {
        face()
        sticker([box(2, 12.9, 20, 9, 2.2)], fill: kind == .code ? Icon.navy : kind == .branch ? Icon.lavender : Icon.cream)
        var mark = Path()
        if kind == .whiteboard {
            mark.move(to: p(5.1, 19.2))
            mark.addCurve(to: p(14.2, 16.1), control1: p(10, 10.7), control2: p(10.7, 23.8))
            stroke(mark, Icon.coral, line)
            var marker = Path()
            marker.move(to: p(16.2, 18.2)); marker.addLine(to: p(21.5, 11.2))
            band(marker, Icon.lens, width: unit * 1.8)
        } else if kind == .code {
            for x in [8.7, 15.3] as [CGFloat] {
                mark.move(to: p(x, 15.3)); mark.addLine(to: p(x < 12 ? 6 : 18, 17.4)); mark.addLine(to: p(x, 19.5))
            }
            mark.move(to: p(12.9, 15)); mark.addLine(to: p(11.1, 19.8))
            stroke(mark, Icon.mint, line)
        } else {
            mark.move(to: p(8.5, 15.6)); mark.addLine(to: p(8.5, 19.4))
            mark.addQuadCurve(to: p(15.5, 15.6), control: p(15.5, 19.4))
            stroke(mark, Icon.ink, line)
            for (x, y) in [(8.5, 15.4), (8.5, 19.5), (15.5, 15.4)] as [(CGFloat, CGFloat)] {
                context.fill(circle(x, y, 1.65), with: .color(Icon.ink))
                context.fill(circle(x, y, 0.7), with: .color(Icon.cream))
            }
        }
        sticker([circle(3, 14.4, 1.35), circle(21, 14.4, 1.35)], fill: Icon.cream)
        sparkle(20.9, 5.2, 2.5)
        sparkle(2.5, 9.5, 1.6)
    }

    func inbox() {
        face()
        sticker([box(2, 14.5, 20, 6.8, 2)], fill: Icon.mint)
        sticker([circle(6.4, 14.1, 1.65), circle(17.6, 14.1, 1.65)], fill: Icon.cream)
        context.fill(box(8.7, 17.5, 6.6, 1.3, 0.65), with: .color(Icon.ink))
        sparkle(20.9, 5.2, 2.5)
        sparkle(2.5, 9.5, 1.6)
    }

    func screenshots() {
        // A lavender camera with a blue glossy lens, a gold flash and a sparkle.
        sticker([box(7.4, 4.6, 9.2, 4.4, 1.6), box(1.8, 7.0, 20.4, 13.6, 3.6)], fill: Icon.lavender)
        sticker([circle(12, 13.8, 4.8)], fill: Icon.lens)
        gloss(12, 13.8, 3.2)
        sparkle(12.6, 14.4, 1.3, Icon.shine)
        sticker([circle(18.4, 10.2, 1.1)], fill: Icon.gold)
        sparkle(21.6, 2.8, 2.0)
    }

    func wifi(connected: Bool) {
        let color = connected ? Icon.mint : Icon.mist
        for radius in [9.2, 5.4] as [CGFloat] {
            var arc = Path()
            arc.addArc(center: p(12, 18.6), radius: radius * unit, startAngle: .degrees(-140), endAngle: .degrees(-40),
                       clockwise: false)
            band(arc, color, width: unit * 2.6)
        }
        sticker([heart(12, 17.6, 2.4)], fill: connected ? Icon.coral : Icon.mist)
        if connected { sparkle(21.2, 4.4, 1.8) }
    }

    func battery(level: Double, charging: Bool) {
        sticker([box(1.6, 6.2, 18.4, 11.6, 3.6), box(19.4, 9.8, 3.0, 4.4, 1.3)], fill: Icon.cream)
        let clamped = CGFloat(min(1, max(0, level)))
        if clamped > 0 {
            let fill = clamped < 0.2 ? Icon.coral : Icon.mint
            context.fill(box(3.4, 8.0, 14.8 * clamped, 8.0, 2.2), with: .color(fill))
        }
        gloss(6.6, 11.4, 3.2)
        if charging {
            var bolt = Path()
            for (index, vertex) in [(19.8, 0.6), (16.6, 6.6), (19.0, 6.6), (17.2, 11.6), (22.8, 4.8), (20.4, 4.8)].enumerated() {
                let point = p(CGFloat(vertex.0), CGFloat(vertex.1))
                if index == 0 { bolt.move(to: point) } else { bolt.addLine(to: point) }
            }
            bolt.closeSubpath()
            sticker([bolt], fill: Icon.gold)
        }
    }
}

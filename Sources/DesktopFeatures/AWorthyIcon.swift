import SwiftUI

/// The top bar and launcher icons in the A-Worthy sticker style: chunky ink outlines, pastel fills,
/// glossy highlights and the Baby A-Worthling's face and "+" mark. Drawn as vectors so they stay
/// crisp from 16 to 96 points.
struct AWorthyIcon: View {
    enum Kind: Equatable {
        case search, settings, school
        case wifi(connected: Bool)
        /// Battery level from 0 to 1.
        case battery(level: Double, charging: Bool)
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

/// Colours of the sticker set.
enum StickerPalette {
    static let ink = Color(red: 0.16, green: 0.15, blue: 0.20)
    static let rim = Color(red: 0.96, green: 0.94, blue: 0.90)
    static let shine = Color.white.opacity(0.85)
    static let lens = Color(red: 0.78, green: 0.90, blue: 1.00)
    static let coral = Color(red: 0.94, green: 0.42, blue: 0.38)
    static let lavender = Color(red: 0.79, green: 0.71, blue: 0.95)
    static let cream = Color(red: 1.00, green: 0.97, blue: 0.90)
    static let blush = Color(red: 0.98, green: 0.52, blue: 0.64)
    static let gold = Color(red: 0.99, green: 0.77, blue: 0.22)
    static let mint = Color(red: 0.55, green: 0.86, blue: 0.67)
    static let mist = Color(red: 0.80, green: 0.80, blue: 0.84)
    static let body = Color(red: 1.00, green: 0.99, blue: 0.95)
    static let shade = Color(red: 0.90, green: 0.88, blue: 0.84)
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
        }
    }

    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }

    func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: (x - r) * unit, y: (y - r) * unit, width: 2 * r * unit, height: 2 * r * unit))
    }

    func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: (x - rx) * unit, y: (y - ry) * unit, width: 2 * rx * unit, height: 2 * ry * unit))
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

    /// Baby A-Worthling's face: happy "^ ^" eyes, big pink cheeks and an open smile with a little tongue,
    /// centred on (x, y).
    func face(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {
        context.fill(oval(x - 3.0 * s, y + 1.1 * s, 1.35 * s, 0.95 * s), with: .color(Icon.blush))
        context.fill(oval(x + 3.0 * s, y + 1.1 * s, 1.35 * s, 0.95 * s), with: .color(Icon.blush))
        for side in [-1.0, 1.0] as [CGFloat] {
            var eye = Path()
            eye.move(to: p(x + side * 1.75 * s - 0.95 * s, y - 0.1 * s))
            eye.addQuadCurve(to: p(x + side * 1.75 * s + 0.95 * s, y - 0.1 * s), control: p(x + side * 1.75 * s, y - 1.9 * s))
            stroke(eye, Icon.ink, line * 0.9)
        }
        var mouth = Path()
        mouth.move(to: p(x - 1.75 * s, y + 0.7 * s))
        mouth.addLine(to: p(x + 1.75 * s, y + 0.7 * s))
        mouth.addQuadCurve(to: p(x - 1.75 * s, y + 0.7 * s), control: p(x, y + 4.4 * s))
        mouth.closeSubpath()
        context.fill(mouth, with: .color(Icon.ink))
        context.fill(oval(x, y + 2.25 * s, 0.95 * s, 0.55 * s), with: .color(Icon.blush))
    }

    /// An egg-shaped body, a little wider at the bottom, filling the box.
    func egg(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
        let cx = x + w / 2
        var shape = Path()
        shape.move(to: p(cx, y))
        shape.addCurve(to: p(x + w, y + h * 0.6), control1: p(cx + w * 0.38, y), control2: p(x + w, y + h * 0.26))
        shape.addCurve(to: p(cx, y + h), control1: p(x + w, y + h * 0.88), control2: p(cx + w * 0.3, y + h))
        shape.addCurve(to: p(x, y + h * 0.6), control1: p(cx - w * 0.3, y + h), control2: p(x, y + h * 0.88))
        shape.addCurve(to: p(cx, y), control1: p(x, y + h * 0.26), control2: p(cx - w * 0.38, y))
        shape.closeSubpath()
        return shape
    }

    func plus(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        var mark = Path()
        mark.move(to: p(x - r, y)); mark.addLine(to: p(x + r, y))
        mark.move(to: p(x, y - r)); mark.addLine(to: p(x, y + r))
        stroke(mark, Icon.ink, line * 0.85)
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

    /// Baby A-Worthling: a cream egg-shaped body with a "+" on its forehead, soft shading down one side,
    /// little arms and a happy face.
    func mascot(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, faceY: CGFloat, scale: CGFloat,
                arms: Bool = true) {
        let bodyShape = egg(x, y, width, height)
        if arms {
            let armY = faceY + 3.2 * scale
            sticker([oval(x + 0.2, armY, 1.3 * scale, 1.0 * scale), oval(x + width - 0.2, armY, 1.3 * scale, 1.0 * scale)],
                    fill: Icon.body)
        }
        sticker([bodyShape], fill: Icon.body)
        var shaded = context
        shaded.clip(to: bodyShape)
        shaded.fill(oval(x + width * 1.02, y + height * 0.62, width * 0.36, height * 0.62), with: .color(Icon.shade))
        gloss(x + width * 0.42, y + height * 0.3, width * 0.32)
        plus(x + width / 2, y + 2.5 * scale, 1.05 * scale)
        face(x + width / 2, faceY, scale)
    }

    /// A small round hand, holding on to something.
    func hand(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat = 1.6) {
        sticker([circle(x, y, r)], fill: Icon.body)
    }

    func search() {
        // Baby A-Worthling holding up a magnifying glass.
        mascot(x: 0.6, y: 2.0, width: 13.2, height: 20, faceY: 11.6, scale: 1.15, arms: false)
        var handle = Path()
        handle.move(to: p(19.8, 18.2)); handle.addLine(to: p(22.4, 21.8))
        band(handle, Icon.coral, width: unit * 3.0)
        sticker([circle(16.4, 14.6, 5.0)], fill: Icon.lens)
        gloss(16.4, 14.6, 3.6)
        sparkle(16.4, 14.6, 1.3, Icon.shine)
        hand(12.4, 17.4, 1.5)
        sparkle(20.8, 3.6, 2.4)
        sparkle(22.6, 7.6, 1.0)
    }

    func settings() {
        // Baby A-Worthling peeking over a lavender gear, hands on its rim, as on the System Settings sticker.
        mascot(x: 5.6, y: 0.4, width: 12.8, height: 15, faceY: 6.9, scale: 1.0, arms: false)
        var bumps: [Path] = []
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4 + .pi / 8
            bumps.append(circle(12 + 5.0 * cos(angle), 19.0 + 5.0 * sin(angle), 1.5))
        }
        sticker(bumps + [circle(12, 19.0, 4.8)], fill: Icon.lavender)
        gloss(12, 19.0, 3.8)
        sticker([circle(12, 19.0, 1.6)], fill: Icon.body)
        hand(8.2, 14.4, 1.4)
        hand(15.8, 14.4, 1.4)
        sparkle(21.4, 3.0, 2.0)
        sparkle(3.0, 5.6, 1.1)
    }

    func school() {
        // Baby A-Worthling in a graduation cap with a gold tassel.
        mascot(x: 5.2, y: 6.0, width: 13.6, height: 17.4, faceY: 15.2, scale: 1.1)
        var board = Path()
        board.move(to: p(12, 1.8)); board.addLine(to: p(22.4, 6.4))
        board.addLine(to: p(12, 11.0)); board.addLine(to: p(1.6, 6.4)); board.closeSubpath()
        sticker([board], fill: Icon.navy)
        var tassel = Path()
        tassel.move(to: p(12, 6.4)); tassel.addLine(to: p(19, 8.6)); tassel.addLine(to: p(19, 12.4))
        stroke(tassel, Icon.ink, line * 1.9)
        stroke(tassel, Icon.gold, line * 0.9)
        context.fill(circle(19, 13.2, 1.3), with: .color(Icon.gold))
        sparkle(3.0, 15.6, 1.6)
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
        face(10.8, 12.6, 0.72)
        plus(10.8, 9.2, 0.7)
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

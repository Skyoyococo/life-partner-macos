import AppKit
import BuddyCore
import SwiftUI

/// The ornament is a single transparent layer. A new frame is not painted
/// when the snake blinks, the timer ticks, or another panel moves.
@MainActor enum QingWardrobe {
    /// Crop the transparent sprite bounds in the picker only. The desktop
    /// layer always uses the full registration rectangle.
    static func swatch(_ look: PetLook) -> CGImage? {
        guard let art = ornament(look) else { return nil }
        let region: CGRect
        switch look {
        case .flower: region = CGRect(x: 58, y: 0, width: 44, height: 39)
        case .hat: region = CGRect(x: 17, y: 0, width: 74, height: 36)
        case .book: region = CGRect(x: 30, y: 80, width: 66, height: 50)
        case .star: region = CGRect(x: 49, y: 55, width: 52, height: 45)
        case .satchel: region = CGRect(x: 77, y: 50, width: 57, height: 63)
        case .blanket: region = CGRect(x: 8, y: 78, width: 122, height: 58)
        default: return nil
        }
        return art.cropping(to: region.applying(CGAffineTransform(scaleX: 2, y: 2)))
    }
    static func ornament(_ look: PetLook) -> CGImage? {
        guard look != .plain && look != .automatic, let c = ImageOps.context(312, 276) else { return nil }
        c.scaleBy(x: 2, y: -2)
        c.translateBy(x: 0, y: -138)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        func color(_ hex: Int) -> CGColor { ImageOps.color(hex) }
        let ink = 0x26433D
        func ellipse(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ fill: Int, _ line: Double = 2) {
            c.setFillColor(color(fill))
            c.setStrokeColor(color(ink))
            c.setLineWidth(line)
            c.addEllipse(in: CGRect(x: x, y: y, width: w, height: h))
            c.drawPath(using: line == 0 ? .fill : .fillStroke)
        }
        func box(
            _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ radius: Double, _ fill: Int, _ line: Double = 2
        ) {
            c.setFillColor(color(fill))
            c.setStrokeColor(color(ink))
            c.setLineWidth(line)
            c.addPath(
                CGPath(
                    roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: radius,
                    cornerHeight: radius, transform: nil))
            c.drawPath(using: line == 0 ? .fill : .fillStroke)
        }
        func path(_ points: [(Double, Double)], _ fill: Int?, _ stroke: Int, _ thickness: Double = 2) {
            c.setStrokeColor(color(stroke))
            c.setLineWidth(thickness)
            c.beginPath()
            if let first = points.first { c.move(to: CGPoint(x: first.0, y: first.1)) }
            for p in points.dropFirst() { c.addLine(to: CGPoint(x: p.0, y: p.1)) }
            if let fill {
                c.closePath()
                c.setFillColor(color(fill))
                c.drawPath(using: .fillStroke)
            } else {
                c.strokePath()
            }
        }
        func star(_ x: Double, _ y: Double, _ r: Double, _ size: Double) {
            var points = [(Double, Double)]()
            for i in 0..<10 {
                let a = Double(i) * Double.pi / 5 - Double.pi / 2
                let d = i % 2 == 0 ? r : r * 0.55
                points.append((x + cos(a) * d, y + sin(a) * d))
            }
            path(points, 0xFFDC66, ink, size)
        }
        switch look {
        case .flower:
            ellipse(80, 14, 17, 8, 0x71CF95)
            ellipse(72, 3, 8, 17, 0xB8E979)
            for i in 0..<5 {
                let a = Double(i) * Double.pi * 0.4
                ellipse(69 + cos(a) * 7, 15 + sin(a) * 7, 12, 12, 0xFFA6AF, 1.6)
            }
            ellipse(70, 16, 10, 10, 0xFFE181, 1.5)
            ellipse(72, 18, 3, 3, 0xFFF6CF, 0)
        case .hat:
            c.translateBy(x: 54, y: 16)
            c.rotate(by: 0.08)
            box(-20, -14, 41, 21, 9, 0xFFCD5E)
            box(-20, -3, 41, 7, 2, 0xF2875B, 1.6)
            ellipse(-32, 1, 64, 10, 0xFFE28B)
            ellipse(-13, -10, 13, 3, 0xFFF0C0, 0)
            ellipse(10, -5, 8, 8, 0xFFFFFF, 1)
        case .book:
            path([(34, 91), (62, 98), (91, 91), (90, 118), (63, 125), (35, 118)], 0x6AA1D7, ink)
            path(
                [
                    (37, 85), (54, 88), (63, 93), (71, 88), (88, 85), (88, 113), (70, 117), (63, 121), (54, 117),
                    (37, 113),
                ], 0xFFF5DE, ink)
            path([(63, 93), (63, 121)], nil, ink, 1.5)
            for i in 0...2 {
                let dy = Double(i) * 5
                path([(43, 94 + dy), (56, 97 + dy)], nil, 0x779CA5, 1.5)
                path([(70, 97 + dy), (82, 94 + dy)], nil, 0x779CA5, 1.5)
            }
            path([(73, 114), (79, 112), (79, 125), (76, 122), (73, 126)], 0xF47969, ink, 1.3)
        case .star:
            path([(54, 63), (69, 74), (94, 60)], nil, ink, 2)
            star(70, 79, 15, 2)
            ellipse(66, 75, 3, 4, 0xFFFCE0, 0)
            star(103, 21, 7, 1.5)
            star(117, 35, 4, 1)
        case .satchel:
            c.translateBy(x: 106, y: 80)
            c.rotate(by: -0.20)
            box(-4, -21, 13, 10, 4, 0xFFDA80)
            box(-14, -15, 33, 39, 8, 0xE98C54)
            box(-20, -15, 34, 38, 8, 0xFFBE68)
            box(-20, -14, 34, 15, 7, 0xFFE18B, 1.5)
            box(-15, 7, 24, 12, 3, 0xCC7049, 1.6)
            box(-6, -4, 6, 10, 2, 0xFFF3B6, 1.4)
        case .blanket:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 16, y: 105))
            p.addCurve(
                to: CGPoint(x: 114, y: 86), control1: CGPoint(x: 48, y: 91), control2: CGPoint(x: 87, y: 103))
            p.addQuadCurve(to: CGPoint(x: 119, y: 116), control: CGPoint(x: 125, y: 88))
            p.addCurve(
                to: CGPoint(x: 16, y: 105), control1: CGPoint(x: 82, y: 142), control2: CGPoint(x: 6, y: 132))
            c.saveGState()
            c.addPath(p)
            c.clip()
            c.setFillColor(color(0x9991DA))
            c.fill(CGRect(x: 0, y: 80, width: 140, height: 60))
            for i in 0...7 {
                let x = Double(i) * 20
                path([(x, 78), (x + 14, 150)], nil, 0xBEB6F0, 7)
            }
            path([(15, 115), (70, 120), (126, 104)], nil, 0xCCC7F5, 4)
            path([(12, 109), (50, 102), (93, 101), (119, 90)], nil, 0xFFF3DC, 7)
            c.restoreGState()
            c.setLineWidth(2)
            c.setStrokeColor(color(ink))
            c.addPath(p)
            c.strokePath()
            star(101, 31, 7, 1.3)
            star(114, 16, 4, 1)
        default: return nil
        }
        return c.makeImage()
    }
}

struct DressedQing: View {
    let look: PetLook
    var body: some View {
        ZStack {
            Image(nsImage: QingBrand.portrait).resizable().scaledToFit()
            if let art = QingWardrobe.ornament(look) { Image(decorative: art, scale: 2).resizable().scaledToFit() }
        }.aspectRatio(156 / 138.0, contentMode: .fit)
    }
}

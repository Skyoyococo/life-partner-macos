// Regenerate the bundled example from original vector artwork. Run from the project root.
import AppKit

let sheet = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 1152, pixelsHigh: 1536, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let graphics = NSGraphicsContext(bitmapImageRep: sheet)!
NSGraphicsContext.current = graphics
let c = graphics.cgContext
c.clear(CGRect(x: 0, y: 0, width: 1152, height: 1536))
c.translateBy(x: 0, y: 1536)
c.scaleBy(x: 2, y: -2)
func paint(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255,
        alpha: alpha)
}
let ink = paint(0x403134)
let cream = paint(0xFFFDF1)
func fill(_ path: CGPath, _ color: CGColor, _ line: CGFloat = 0) {
    c.setFillColor(color)
    c.addPath(path)
    c.fillPath()
    if line > 0 {
        c.setStrokeColor(ink)
        c.setLineWidth(line)
        c.addPath(path)
        c.strokePath()
    }
}
func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor, _ line: CGFloat = 0) {
    fill(CGPath(ellipseIn: CGRect(x: x, y: y, width: w, height: h), transform: nil), color, line)
}
func rect(
    _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: CGColor, _ line: CGFloat = 0
) {
    fill(
        CGPath(
            roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil),
        color, line)
}
func stroke(_ values: [CGFloat], _ width: CGFloat, _ color: CGColor = ink) {
    c.beginPath()
    c.move(to: CGPoint(x: values[0], y: values[1]))
    for j in stride(from: 2, to: values.count, by: 2) {
        c.addLine(to: CGPoint(x: values[j], y: values[j + 1]))
    }
    c.setLineWidth(width)
    c.setStrokeColor(color)
    c.strokePath()
}
c.setLineCap(.round)
c.setLineJoin(.round)
for i in 0..<12 {
    c.saveGState()
    defer { c.restoreGState() }
    c.translateBy(x: CGFloat(i % 4) * 144, y: CGFloat(i / 4) * 256)
    c.clip(to: CGRect(x: 0, y: 0, width: 144, height: 256))
    if i < 4 {
        // Filter, little feet, arm poses and faces. Everything above y=178 burns away.
        for (n, x) in [CGFloat(60), 84].enumerated() {
            let lift: CGFloat = i == 1 && n == 0 ? 6 : 0
            stroke([x, 227, x, 239 - lift], 4)
            oval(x - 8, 235 - lift, 16, 9, cream, 3)
        }
        for side: CGFloat in [-1, 1] {
            let tip: CGFloat = i == 1 || (i == 3 && side > 0) ? 187 : i == 2 ? 197 : 216
            stroke([72 + side * 19, 202, 72 + side * 27, 205, 72 + side * 33, tip], 3.6)
            oval(72 + side * 33 - 5, tip - 6, 10, 12, cream, 2.6)
        }
        rect(51, 56, 42, 176, 7, paint(0xF3AE58), 3.8)
        rect(54, 61, 7, 165, 3, paint(0xFFD486))
        rect(84, 61, 7, 167, 3, paint(0xC77939, 0.66))
        for j in 0..<27 {
            let x = CGFloat(55 + (j * 13) % 33)
            let y = CGFloat(188 + (j * 47) % 40)
            if y < 196 || y > 218 { oval(x, y, 2.5, 2, paint(j % 2 == 0 ? 0xFFDF92 : 0xCE8039, 0.8)) }
        }
        rect(53, 56, 38, 122, 0, cream)
        rect(83, 56, 8, 122, 0, paint(0xD4D5D7))
        rect(78, 56, 5, 122, 0, paint(0xEEEDEA))
        for y in stride(from: 72, through: 168, by: 12) {
            stroke([55, CGFloat(y), 89, CGFloat(y - 4)], 1, paint(0x90857B, 0.14))
        }
        stroke([52, 177, 92, 177], 2.7)
        stroke([54, 183, 90, 183], 2, paint(0xFFEBAC))
        for side: CGFloat in [-1, 1] {
            let x = 72 + side * 10
            oval(x + side * 3 - 4, 208, 8, 4.8, paint(0xF37864))
            if i == 1 {
                stroke([x - 3, 205, x, 202, x + 3, 205], 2.8)
            } else {
                oval(x - 2.4, 200, 4.8, 7, ink)
                oval(x - 1.2, 201, 1.7, 1.8, .white)
            }
        }
        if i == 2 || i == 3 {
            oval(69, 207, 6, 7, ink)
        } else {
            stroke([68.5, 208, 70, 210.5, 73, 211, 75.5, 208], 2.3)
        }
        if i == 3 {
            oval(103, 158, 26, 26, cream, 2.5)
            stroke([116, 164, 116, 173], 3.8, paint(0xDF6745))
            oval(114, 176, 4, 4, paint(0xDF6745))
        }
    } else {
        let phase = CGFloat(i - 4) * .pi / 4
        // Each overlay has its ember at the same row as the initial clipping edge.
        for j in 0..<2 {
            let path = CGMutablePath()
            let cx = CGFloat(69 + j * 8)
            let wobble = sin(phase + CGFloat(j) * 2) * 6
            path.move(to: CGPoint(x: cx, y: 51))
            path.addCurve(
                to: CGPoint(x: cx + wobble - 6, y: 24), control1: CGPoint(x: cx + 15 + wobble, y: 40),
                control2: CGPoint(x: cx - 13 + wobble, y: 33))
            path.addQuadCurve(
                to: CGPoint(x: cx + 5 + wobble, y: 7 + CGFloat(j) * 4),
                control: CGPoint(x: cx + 10 + wobble, y: 16))
            for (width, color) in [
                (CGFloat(7 - j * 3), paint(0x647080, 0.27)), (CGFloat(4 - j * 2), paint(0xF5F9FC, 0.8)),
            ] {
                c.addPath(path)
                c.setLineWidth(width)
                c.setStrokeColor(color)
                c.strokePath()
            }
        }
        let ash = CGFloat((i - 4) % 4) * 1.5
        rect(51, 51 - ash, 42, 18 + ash, 6, paint(0x575055), 3.6)
        rect(53, 52 - ash, 36, 8 + ash, 3, paint(0xB3ACAA))
        stroke([56, 54 - ash, 61, 58 - ash, 65, 55 - ash, 69, 57 - ash], 2.2, paint(0xE9E1D8))
        stroke([78, 57 - ash, 80, 54 - ash, 86, 57 - ash], 2, paint(0x726869))
        stroke([54, 63, 59, 66, 66, 62, 70, 65, 77, 63, 84, 66, 90, 63], 5, paint(0xF15329))
        stroke([61, 65, 66, 62, 69, 64], 2.6, paint(0xFFDE77, 0.75 + 0.25 * sin(phase)))
        oval(79, 63, 4, 4, paint(0xFFF09A, 0.7 + 0.3 * cos(phase)))
        let spark = CGFloat((i - 4) % 4)
        oval(99 + spark * 2, 55 - spark * 6, 3, 4, paint(0xFA8539, 1 - spark * 0.2))
        oval(44 - spark * 2, 47 - spark * 4, 2.5, 3.5, paint(0xFFE076, 1 - spark * 0.22))
    }
}
NSGraphicsContext.current = nil
try sheet.representation(using: .png, properties: [:])!.write(
    to: URL(fileURLWithPath: "Resources/Pets/Ember/pet.png"))

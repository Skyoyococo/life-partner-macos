import AppKit
import BuddyCore

struct BriefPage: Identifiable {
    let id = UUID()
    let png: Data
    var notes: [PictureNote]
}

/// One compact source per step. Never retain a stack of uncompressed bitmaps or export the original.
@MainActor enum BriefExport {
    static let cap = 20 * 1_048_576
    static let maxSteps = 24
    static func render(_ image: CGImage, _ notes: [PictureNote], start: Int = 1) throws -> CGImage {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        guard let ctx = ImageOps.context(image.width, image.height) else { throw CocoaError(.fileWriteUnknown) }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let radius = max(4, min(min(w, h) / 4, min(29, max(12, max(w, h) / 57))))
        for (i, n) in notes.enumerated() {
            let r = n.rect
            let box = CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h)
            let ink = NSColor(0xd8412a)
            if box.width > 4 && box.height > 4 {
                let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
                ink.setStroke()
                path.lineWidth = max(2, radius / 5)
                path.stroke()
            }
            let x = min(w - radius, max(radius, box.minX))
            let y = min(h - radius, max(radius, box.maxY))
            let badge = NSBezierPath(
                ovalIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            ink.setFill()
            badge.fill()
            NSColor.white.setStroke()
            badge.lineWidth = 1.5
            badge.stroke()
            let label = NSAttributedString(
                string: String(i + start),
                attributes: [
                    .font: NSFont.systemFont(ofSize: radius, weight: .bold), .foregroundColor: NSColor.white,
                ])
            label.draw(at: NSPoint(x: x - label.size().width / 2, y: y - label.size().height / 2))
        }
        guard let result = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }
    static func list(_ pages: [BriefPage], tutorial: Bool, markdown: Bool) -> String {
        var lines = [String]()
        for (i, page) in pages.enumerated() {
            if markdown { lines += ["![编号图 \(i+1)](step-\(i+1).png)", ""] }
            for (j, n) in page.notes.enumerated() {
                var item = n
                if markdown { item.text = BriefCopy.markdown(n.text) }
                lines.append((markdown ? "- " : "") + BriefCopy.line(tutorial ? i : j, item, tutorial: tutorial))
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
    static func write(_ pages: [BriefPage], name: String, tutorial: Bool, to parent: URL) throws -> URL {
        guard !pages.isEmpty, pages.count <= maxSteps,
            pages.allSatisfy({ !$0.notes.isEmpty && $0.notes.allSatisfy(\.ready) })
        else { throw CocoaError(.fileWriteUnknown) }
        let fm = FileManager.default
        let temp = parent.appendingPathComponent(".lp-" + UUID().uuidString, isDirectory: true)
        let goal = parent.appendingPathComponent(
            (tutorial ? "图文教程-" : "需求单-") + String(UUID().uuidString.prefix(8)), isDirectory: true)
        try fm.createDirectory(
            at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var complete = false
        defer { if !complete { try? fm.removeItem(at: temp) } }
        let escape = BriefCopy.escape
        let heading = String(name.prefix(60))
        var html = """
            <!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>\(escape(heading))</title>
            <style>body{font:16px/1.6 -apple-system,sans-serif;max-width:880px;padding:24px;margin:auto;color:#183b32}img{max-width:100%;border-radius:12px}p{overflow-wrap:anywhere;white-space:pre-wrap}section{margin:24px 0;break-inside:avoid}</style><body><h1>\(escape(heading))</h1>
            """
        var media = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let pdf = CGContext(temp.appendingPathComponent("Guide.pdf") as CFURL, mediaBox: &media, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try makePDF(
            pdf, media: media, heading: heading, pages: pages, tutorial: tutorial, folder: temp, html: &html)
        try (html + "</body></html>").write(
            to: temp.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        let md = "# " + BriefCopy.markdown(heading) + "\n\n" + list(pages, tutorial: tutorial, markdown: true)
        try md.write(to: temp.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try fm.moveItem(at: temp, to: goal)
        complete = true
        return goal
    }
    private static func makePDF(
        _ pdf: CGContext, media: CGRect, heading: String, pages: [BriefPage], tutorial: Bool, folder: URL,
        html: inout String
    ) throws {
        defer { pdf.closePDF() }
        for (i, page) in pages.enumerated() {
            try autoreleasepool {
                guard let raw = ImageOps.decoded(page.png) else { throw CocoaError(.fileReadCorruptFile) }
                let marked = try render(raw, page.notes, start: tutorial ? i + 1 : 1)
                guard let data = ImageOps.data(marked) else { throw CocoaError(.fileWriteUnknown) }
                let file = "step-\(i+1).png"
                try data.write(to: folder.appendingPathComponent(file), options: .atomic)
                html += "<section><img alt=\"编号图 \(i+1)\" src=\"\(file)\">"
                func pageStart() {
                    pdf.beginPDFPage(nil)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: false)
                    (heading as NSString).draw(
                        in: CGRect(x: 32, y: 754, width: 531, height: 57),
                        withAttributes: [
                            .font: NSFont.systemFont(ofSize: 16, weight: .bold), .foregroundColor: NSColor.black,
                        ])
                }
                func pageEnd() {
                    NSGraphicsContext.restoreGraphicsState()
                    pdf.endPDFPage()
                }
                pageStart()
                let w = CGFloat(marked.width)
                let h = CGFloat(marked.height)
                let scale = min(531 / w, 496 / h)
                var y = 750 - scale * h
                pdf.draw(
                    marked, in: CGRect(x: (media.width - w * scale) / 2, y: y, width: w * scale, height: h * scale)
                )
                y -= 16
                for (j, note) in page.notes.enumerated() {
                    let line = BriefCopy.line(tutorial ? i : j, note, tutorial: tutorial)
                    html += "<p>" + BriefCopy.escape(line) + "</p>"
                    let p = NSMutableParagraphStyle()
                    p.lineBreakMode = .byCharWrapping
                    let text = NSAttributedString(
                        string: line,
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 13), .paragraphStyle: p,
                            .foregroundColor: NSColor.black,
                        ])
                    let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
                    let height =
                        ceil(text.boundingRect(with: CGSize(width: 531, height: 1000), options: options).height)
                        + 5
                    if y - height < 32 {
                        pageEnd()
                        pageStart()
                        y = 750
                    }
                    y -= height
                    text.draw(with: CGRect(x: 32, y: y, width: 531, height: height), options: options)
                    y -= 6
                }
                pageEnd()
                html += "</section>"
            }
        }
    }
}

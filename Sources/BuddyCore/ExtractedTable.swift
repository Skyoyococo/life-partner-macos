import Foundation

/// Vision gives text in normalized, bottom-up coordinates. Locate row bands first,
/// then infer aligned columns without collapsing an empty cell in a later row.
public enum ExtractedTable {
    private struct Cell {
        var rect: CGRect
        var text: String
        func distance(_ other: Cell) -> Double {
            min(
                abs(rect.minX - other.rect.minX), abs(rect.maxX - other.rect.maxX),
                abs(rect.midX - other.rect.midX))
        }
    }
    public static func rows(lines: [String], boxes: [CGRect]) -> [[String]] {
        let cells = zip(lines, boxes).prefix(1800).compactMap { t, r -> Cell? in
            let value = t.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(
                separator: " ")
            return !r.isEmpty && !value.isEmpty ? Cell(rect: r, text: value) : nil
        }.sorted { $0.rect.midY > $1.rect.midY }
        var bands = [[Cell]]()
        for cell in cells {
            if let first = bands.last?.first,
                abs(first.rect.midY - cell.rect.midY) < max(first.rect.height, cell.rect.height) * 0.58
            {
                bands[bands.count - 1].append(cell)
            } else {
                bands.append([cell])
            }
        }
        let ordered = bands.map { $0.sorted { $0.rect.minX < $1.rect.minX } }
        guard var columns = ordered.max(by: { $0.count < $1.count }) else { return [] }
        if columns.count > 80 { return ordered.map { $0.map(\.text) } }
        for row in ordered where row.count < columns.count && columns.count < 80 {
            for cell in row {
                if !columns.contains(where: { c in
                    let overlap = min(cell.rect.maxX, c.rect.maxX) - max(cell.rect.minX, c.rect.minX)
                    return overlap > 0 || cell.distance(c) < 0.027
                }) {
                    columns.append(cell)
                }
            }
        }
        columns.sort { $0.rect.minX < $1.rect.minX }
        return ordered.map { row in
            if row.count == columns.count { return row.map(\.text) }
            var values = Array(repeating: "", count: columns.count)
            var start = 0
            for (i, cell) in row.enumerated() {
                let end = columns.count - (row.count - i)
                let j = (start...end).min { cell.distance(columns[$0]) < cell.distance(columns[$1]) }!
                values[j] = cell.text
                start = j + 1
            }
            return values
        }
    }
    public static func text(_ rows: [[String]]) -> String {
        rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
    }
    public static func safeValue(_ value: String) -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = clean.first, "=+-@＝＋－＠".contains(first) else { return value }
        if let number = Double(clean), number.isFinite { return value }
        return "'" + value
    }
    public static func export(_ raw: String, csv: Bool = false) -> String {
        raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").map { line in
                line.components(separatedBy: "\t").map { cell in
                    let value = safeValue(cell)
                    return csv ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
                }.joined(separator: csv ? "," : "\t")
            }.joined(separator: csv ? "\r\n" : "\n")
    }
}

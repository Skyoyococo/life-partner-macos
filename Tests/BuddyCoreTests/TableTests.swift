import Foundation
import Testing

@testable import BuddyCore

@Test func tablePreservesEmptyCellsAndDoesNotPasteFormulae() {
    let boxes = [(0.1, 0.7), (0.5, 0.71), (0.85, 0.7), (0.1, 0.52), (0.86, 0.51)].map { x, y in
        CGRect(x: x, y: y, width: 0.08, height: 0.07)
    }
    let rows = ExtractedTable.rows(lines: ["名称", "说明", "备注", "小青", "=1+1"], boxes: boxes)
    #expect(rows == [["名称", "说明", "备注"], ["小青", "", "=1+1"]])
    #expect(ExtractedTable.export(ExtractedTable.text(rows)) == "名称\t说明\t备注\n小青\t\t'=1+1")
    #expect(
        ExtractedTable.export(" -12\t Bob,\"hi\"\n@raw", csv: true) == "\" -12\",\" Bob,\"\"hi\"\"\"\r\n\"'@raw\"")
    #expect(ExtractedTable.rows(lines: [], boxes: []) == [])
}

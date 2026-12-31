import Foundation

public enum RecordTime {
    /// A local wall time, separate from NSDatePicker's date segments. Never roll invalid times forward.
    public static func resolve(
        _ input: String, on day: Date, original: Date? = nil,
        now: Date = Date(), calendar: Calendar = .current
    ) throws -> Date {
        let raw =
            input.trimmingCharacters(in: .whitespacesAndNewlines)
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? ""
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        let digits = parts.joined()
        let valid = (parts.count == 2 && parts[1].count == 2) || parts.count == 1
        guard valid, (3...4).contains(digits.count), digits.utf8.allSatisfy({ (48...57).contains($0) }),
            let h = Int(digits.dropLast(2)), let m = Int(digits.suffix(2)), h < 24, m < 60
        else {
            throw LedgerError("请按 24 小时制输入时间，例如 09:00 或 0900")
        }
        let result: Date
        if let original, calendar.isDate(original, inSameDayAs: day),
            calendar.component(.hour, from: original) == h, calendar.component(.minute, from: original) == m
        {
            result = original  // Preserve seconds and order if only a note or price changed.
        } else {
            var parts = calendar.dateComponents([.era, .year, .month, .day], from: day)
            parts.hour = h
            parts.minute = m
            guard let date = calendar.date(from: parts), calendar.isDate(date, inSameDayAs: day),
                calendar.component(.hour, from: date) == h, calendar.component(.minute, from: date) == m
            else {
                throw LedgerError("当天没有这个本地时间，请重新输入")
            }
            result = date
        }
        guard result <= now else { throw LedgerError("记录时间不能晚于现在") }
        return result
    }
}

extension Entry {
    public func retimed(to time: Date) -> Entry {
        Entry(id: id, kind: kind, date: time, cents: cents, category: category, note: note, pack: pack)
    }
}

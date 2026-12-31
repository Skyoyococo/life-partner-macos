import Foundation
import Testing

@testable import BuddyCore

@Test func aWeekOfEverydayMoments() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 28800)!
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 10))!
    var progress = PetProgress()
    func week(_ kind: Kind) -> [Day] {
        (0...6).map { i in
            let date = calendar.date(byAdding: .day, value: i - 6, to: now)!
            var day = Day(date)
            day.add(kind, at: date, cents: 0, packPrice: 0, sticks: 20)
            return day
        }
    }
    progress.log(week(.smoking), now: now, calendar: calendar)
    #expect(progress.streak == 0 && !progress.unlocked(.hat))
    progress.log(week(.water), now: now, calendar: calendar)
    #expect(progress.streak == 7 && progress.unlocked(.hat))
    #expect(progress.look(at: now, calendar: calendar) == .flower)
    progress.review(at: now, calendar: calendar)
    #expect(progress.look(at: now, calendar: calendar) == .book)
    progress.achieve(at: now, calendar: calendar)
    #expect(progress.look(at: now, calendar: calendar) == .star)
    let evening = calendar.date(byAdding: .hour, value: 8, to: now)!
    #expect(progress.nextChange(after: now, calendar: calendar) == evening)
    #expect(progress.look(at: evening, calendar: calendar) == .satchel)
    #expect(progress.look(at: now.addingTimeInterval(13 * 3600), calendar: calendar) == .blanket)
    progress.log([], now: now, calendar: calendar)
    #expect(progress.unlocked(.hat) && progress.streak == 0)
    progress.choice = .book
    #expect(progress.look(at: evening, calendar: calendar) == .book)
    #expect(progress.nextChange(after: now, calendar: calendar) == nil)
    #expect(try JSONDecoder().decode(PetProgress.self, from: JSONEncoder().encode(progress)) == progress)
}

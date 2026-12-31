import BuddyCore
import Foundation
import WidgetKit

@MainActor
final class WidgetSync {
    private let file: URL
    private var last: TodaySnapshot?

    init(folder: URL) {
        file = folder.appendingPathComponent(TodaySnapshot.filename)
        if let data = try? Data(contentsOf: file) {
            last = try? JSONDecoder().decode(TodaySnapshot.self, from: data)
        }
    }

    func publishTools(_ snapshot: ToolboxSnapshot) {
        let url = file.deletingLastPathComponent().appendingPathComponent(ToolboxSnapshot.filename)
        do {
            if let data = try? Data(contentsOf: url),
                (try? JSONDecoder().decode(ToolboxSnapshot.self, from: data)) == snapshot
            {
                return
            }
            try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
            WidgetCenter.shared.reloadTimelines(ofKind: ToolboxSnapshot.widgetKind)
        } catch {
            NSLog("Life Partner 无法同步工具箱小组件 (%ld)", (error as NSError).code)
        }
    }

    func publish(_ ledger: Ledger) {
        do {
            let today = try ledger.days(ending: Date(), count: 1)[0]
            let summary = TodaySnapshot(
                date: today.date, water: today[.water], pee: today[.pee], poop: today[.poop],
                smoking: today[.smoking], expense: today[.expense])
            guard last != summary else { return }
            try JSONEncoder().encode(summary).write(to: file, options: .atomic)
            last = summary
            WidgetCenter.shared.reloadTimelines(ofKind: TodaySnapshot.widgetKind)
        } catch {
            // A widget refresh failure must never block a ledger write.
            NSLog("Life Partner 无法同步今日小组件 (%ld)", (error as NSError).code)
        }
    }
}

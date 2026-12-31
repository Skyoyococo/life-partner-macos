#if DEBUG
    import AppKit
    import BuddyCore

    /// Test the real quick panel against the debug session's private preferences and ledger.
    @MainActor func testMacStatus(_ app: AppDelegate, snapshot: (NSView, String) -> Void) async {
        precondition(app.workbench.defaults == nil && app.quick == nil)
        let modules = app.modules!
        let original = app.quickLayout
        let startingPreset = WorkspacePreset.matching(modules.policy)
        modules.filter = "内存压力"
        precondition(modules.matches().contains(.macStatus))
        modules.filter = ""
        precondition(modules.use(.light, replaceTiles: true) { _ in true })
        let layout = app.quickLayout
        func open() -> QuickView {
            app.toggleMenu()
            // Don't let a click in another application invalidate these synthetic test events.
            app.popover?.behavior = .applicationDefined
            return app.quick!
        }
        func waitUntil(_ ready: () -> Bool) async {
            for _ in 0..<70 {
                if ready() { return }
                try! await Task.sleep(for: .milliseconds(40))
            }
            precondition(ready())
        }
        // The status item's placeholder window can be visible before the menu bar has
        // finished laying out a newly launched app. Let that first placement finish.
        try! await Task.sleep(for: .milliseconds(680))
        await waitUntil {
            guard let button = app.statusItem.button else { return false }
            return button.window?.isVisible == true && !button.bounds.isEmpty
        }
        let quick = open()
        let meter = quick.statusButton!
        let home = quick.frame.size
        let values = quick.cards.map(\.value)
        precondition(home.height == 488)
        precondition(app.popover?.isShown == true, "The status item did not present its popover")
        precondition(meter.sampling && modules.running(.macStatus) != nil)
        precondition(meter.frame.maxY < quick.tools.frame.minY)
        await waitUntil { meter.data.cpu != nil }
        precondition(meter.data.latest?.memory == nil && meter.data.latest?.counts == nil)
        // Both halves of the strip must open the same page, even next to the scroll view.
        for x: CGFloat in [26, 244, 317] {
            let point = meter.convert(NSPoint(x: x, y: meter.bounds.midY), to: quick.superview)
            precondition(quick.hitTest(point) === meter)
        }
        snapshot(quick, "MacSummary")
        meter.performClick(nil)
        weak var page = quick.statusPage
        precondition(page != nil && meter.isHidden && meter.sampling)
        await waitUntil { meter.data.latest?.memory != nil }
        precondition(
            meter.data.points.count >= 2
                && meter.data.latest?.memory?.physical == ProcessInfo.processInfo.physicalMemory)
        precondition(meter.data.latest?.counts?.threads ?? 0 > 0)
        quick.record(.water)
        precondition(quick.cards.map(\.value) == values)
        await waitUntil { meter.data.points.count >= 3 }
        page!.displayIfNeeded()
        precondition(page!.layer?.contents != nil && page!.window === quick.window)
        print("PASS initial status readings, hit targets and live detail layer")
        let long = ProcessInfo.processInfo.environment["LP_WELCOME"] == "macStatus"
        if long {
            let first = meter.data.points.first!.time
            try! await Task.sleep(for: .seconds(65))
            let points = meter.data.points
            precondition(points.count <= 64 && points.first!.time > first)
            precondition(points.last!.time - points.first!.time <= MacActivity.span)
        }
        precondition(app.quick === quick)
        let backPoint = page!.back.convert(.init(x: 17, y: 17), to: quick.superview)
        precondition(quick.hitTest(backPoint) === page!.back)
        snapshot(quick, "MacDetail")
        let latest = meter.data.latest!
        print(
            "System status", meter.data.points.count, "samples, busy", meter.data.cpu?.busy ?? -1,
            "pressure", latest.pressure?.title ?? "—", latest.pressureFraction ?? -1,
            "tasks", latest.counts?.processes ?? -1, "threads", latest.counts?.threads ?? -1)
        page!.back.performClick(nil)
        await waitUntil { page == nil && meter.data.latest?.memory == nil }
        precondition(meter.sampling && meter.data.points.count >= 3 && quick.frame.size == home)
        quick.tools.performClick(nil)
        precondition(!meter.sampling && meter.data.points.isEmpty)
        quick.toolboxView!.back.performClick(nil)
        precondition(meter.sampling && quick.frame.size == home)
        quick.customize.performClick(nil)
        precondition(!meter.sampling && meter.data.points.isEmpty)
        quick.layoutEditor!.cancel.performClick(nil)
        quick.cards[Kind.expense.rawValue].performClick(nil)
        precondition(!meter.sampling)
        quick.editor!.onCancel()
        precondition(meter.sampling)
        meter.performClick(nil)
        page = quick.statusPage
        app.popover?.performClose(nil)
        await waitUntil { app.quick == nil }
        precondition(!meter.sampling && meter.data.points.isEmpty && modules.running(.macStatus) == nil)
        modules.set(.macStatus, enabled: false)
        let disabled = open()
        precondition(disabled.statusButton == nil && disabled.frame.height == home.height - 46)
        precondition(app.quickLayout == layout)
        modules.set(.macStatus, enabled: true)
        await waitUntil { app.quick == nil }
        weak var reopened: QuickView?
        weak var otherMeter: MacStatusButton?
        reopened = open()
        otherMeter = reopened?.statusButton
        precondition(otherMeter?.sampling == true && reopened?.frame.size == home)
        otherMeter?.performClick(nil)
        weak var otherPage: MacStatusPage?
        otherPage = reopened?.statusPage
        precondition(otherPage != nil)
        modules.set(.macStatus, enabled: false)
        await waitUntil { app.quick == nil && reopened == nil && otherPage == nil && otherMeter == nil }
        precondition(!meter.sampling && meter.data.points.isEmpty && app.quickLayout == layout)
        modules.set(.macStatus, enabled: true)
        if let startingPreset {
            precondition(modules.use(startingPreset, replaceTiles: false) { _ in true })
        }
        app.saveQuickLayout(original)
        print("PASS Mac status summary, host metrics, details, return, editors, module toggle and cleanup")
    }
#endif

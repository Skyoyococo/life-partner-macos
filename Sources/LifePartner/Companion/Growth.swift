import AppKit
import BuddyCore
import SwiftUI

@MainActor final class Growth: NSObject, ObservableObject, CompanionSession {
    static let key = "pet.progress.v1"
    unowned let work: Workbench
    @Published private(set) var state = PetProgress()
    @Published private(set) var look: PetLook = .plain
    @Published private(set) var newItem: PetLook?
    private var next: Timer?
    private var lastDay = ""
    var activity: String? { work.app.pet?.view?.costume != nil && look != .plain ? "已换装 · " + look.rawValue : nil }
    init(_ work: Workbench) {
        self.work = work
        super.init()
        if let bytes = work.defaults?.data(forKey: Self.key), bytes.count < 4096,
            let stored = try? JSONDecoder().decode(PetProgress.self, from: bytes), stored.valid
        {
            state = stored
        }
    }
    func show() {
        refresh()
        work.windows.present("growth", "小青养成", 630, 552) { GrowthPanel(model: self) }
    }
    func start() {
        refresh()
        if work.app.modules.allows(.earnings), let profile = try? work.earnings.load() { goals(profile) }
    }
    func refresh(force: Bool = false) {
        let now = Date()
        if force || lastDay != ActivityLog.dayKey(now) {
            if let days = try? work.app.ledger.days(ending: now, count: 8) {
                lastDay = ActivityLog.dayKey(now)
                change { $0.log(days, now: now) }
                return
            }
        }
        apply()
    }
    func review() { change { $0.review() } }
    func goals(_ settings: PaySettings) {
        if settings.goals.contains(where: { $0.valid && $0.remaining == 0 }) { change { $0.achieve() } }
    }
    func change(_ edit: (inout PetProgress) -> Void) {
        var updated = state
        edit(&updated)
        guard updated.valid, updated.unlocked(updated.choice) else { return }
        if updated != state {
            let unlocked = PetLook.allCases.first { !state.unlocked($0) && updated.unlocked($0) }
            state = updated
            work.defaults?.set(try? JSONEncoder().encode(updated), forKey: Self.key)
            if let unlocked {
                newItem = unlocked
                if state.celebrate, work.app.pet.settings.character == "qing",
                    work.app.pet.panel?.isVisible == true, !work.app.deskGuard.active, !work.app.pet.capturing,
                    !work.rest.sleeping
                {
                    work.app.pet.view?.react("receive")
                    if work.windows["growth"] == nil {
                        work.plus.notify("小青解锁了「" + unlocked.rawValue + "」", from: .growth)
                    }
                }
            }
        }
        apply()
    }
    private func apply() {
        let value = state.look()
        if look != value { look = value }
        attach()
    }
    func attach() {
        let pet = work.app.pet
        guard let pet, let view = pet.view, pet.settings.character == "qing", pet.panel?.isVisible == true else {
            work.plus.dismissNotice(from: .growth)
            next?.invalidate()
            next = nil
            return
        }
        if view.costume != look { view.costume = look }
        let boundary = state.nextChange(after: Date())
        if let next, next.isValid, next.fireDate == boundary { return }
        next?.invalidate()
        next = nil
        if let boundary {
            let timer = Timer(
                fireAt: boundary, interval: 0, target: self, selector: #selector(clockChange), userInfo: nil,
                repeats: false)
            timer.tolerance = 30
            RunLoop.main.add(timer, forMode: .common)
            next = timer
        }
    }
    @objc private func clockChange() { refresh() }
    func stop() {
        next?.invalidate()
        next = nil
        work.app.pet?.view?.costume = nil
        newItem = nil
    }
}

private struct GrowthPanel: View {
    @ObservedObject var model: Growth
    private var state: PetProgress { model.state }
    private func binding<T>(_ path: WritableKeyPath<PetProgress, T>) -> Binding<T> {
        Binding(get: { model.state[keyPath: path] }, set: { v in model.change { $0[keyPath: path] = v } })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            DeskTitle("小青养成", "leaf.circle", "每次解锁都会留在衣橱里。偶尔忘记记录，也不会收回装扮。")
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    DressedQing(look: model.look).frame(height: 133)
                    Text(model.look.rawValue).font(.headline)
                    Divider()
                    HStack(spacing: 5) {
                        ForEach(0..<7, id: \.self) { i in
                            Circle().fill(i < state.streak ? Color.lpGreen : Color.lpMint).frame(
                                width: 15, height: 15)
                        }
                    }
                    Text("连续记录 \(state.streak) / 7 天").font(.callout)
                    if let reward = model.newItem {
                        Text("新装扮 · " + reward.rawValue).font(.caption).foregroundStyle(Color.lpGreen)
                    }
                    if model.work.app.pet.settings.character != "qing" || !model.work.app.pet.settings.enabled {
                        Text("在桌宠菜单启用内置小青后，就能在桌面看到装扮。").font(.caption).foregroundStyle(Color.lpMuted)
                    }
                    Spacer(minLength: 2)
                    Toggle("解锁时庆祝", isOn: binding(\.celebrate)).controlSize(.small)
                }.frame(width: 174).sheetCard()
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(PetLook.allCases) { item in
                            let unlocked = state.unlocked(item)
                            Button {
                                model.change { $0.choice = item }
                            } label: {
                                HStack(spacing: 10) {
                                    if let art = QingWardrobe.swatch(item) {
                                        Image(decorative: art, scale: 2).resizable().scaledToFit().frame(
                                            width: 48, height: 39)
                                    } else {
                                        Image(systemName: item == .automatic ? "wand.and.stars" : "leaf").frame(
                                            width: 48, height: 39)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.rawValue).fontWeight(.medium)
                                        Text(item.hint).font(.caption).foregroundStyle(Color.lpMuted)
                                    }
                                    Spacer()
                                    if !unlocked {
                                        Image(systemName: "lock.fill").foregroundStyle(Color.lpMuted)
                                    } else if state.choice == item {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.lpGreen)
                                    }
                                }.padding(.horizontal, 8).padding(.vertical, 3).background(
                                    state.choice == item ? Color.lpMint : Color.white,
                                    in: RoundedRectangle(cornerRadius: 11)
                                )
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!unlocked)
                        }
                    }
                }
            }
            HStack {
                Toggle("跟随作息", isOn: binding(\.followClock))
                Spacer()
                Stepper("下班 \(state.afterWork) 点", value: binding(\.afterWork), in: 0...max(0, state.bedtime - 1))
                    .fixedSize()
                Stepper("晚安 \(state.bedtime) 点", value: binding(\.bedtime), in: min(23, state.afterWork + 1)...23)
                    .fixedSize()
            }.sheetCard(9).disabled(state.choice != .automatic)
            Text("手动换装会优先显示所选饰品。吸烟不计入成长，值班动作期间装扮会暂时收起。").font(.caption).foregroundStyle(Color.lpMuted)
        }.padding(17)
    }
}

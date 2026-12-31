import AppKit
import BuddyCore
import SwiftUI

extension MagicPlacement {
    var symbol: String {
        switch self {
        case .fill: "arrow.up.left.and.arrow.down.right"
        case .restore: "arrow.uturn.backward"
        case .center: "rectangle.center.inset.filled"
        case .left: "rectangle.lefthalf.filled"
        case .right: "rectangle.righthalf.filled"
        case .top: "rectangle.tophalf.filled"
        case .bottom: "rectangle.bottomhalf.filled"
        case .topLeft: "arrow.up.left"
        case .topRight: "arrow.up.right"
        case .bottomLeft: "arrow.down.left"
        case .bottomRight: "arrow.down.right"
        case .pair: "rectangle.split.2x1"
        case .wideLeft, .narrowLeft: "rectangle.leadinghalf.inset.filled"
        case .wideRight, .narrowRight: "rectangle.trailinghalf.inset.filled"
        }
    }
}

@MainActor final class WindowMagic: ObservableObject {
    private unowned let app: AppDelegate
    private let defaults: UserDefaults?
    private static let key = "window.magic.v1"
    private var work: Workbench { app.workbench }
    private var lookup: Task<DeskWindows.Target?, Never>?
    private var move: Task<Void, Never>?
    @Published private(set) var layout: MagicLayout
    @Published private(set) var message = ""
    @Published private(set) var authorized = false
    @Published private(set) var shortcut = ""
    private(set) var targetLabel = ""
    private(set) var previewing = false
    private var originPID: pid_t?
    var active: Bool { lookup != nil || move != nil || previewing }
    init(_ app: AppDelegate, defaults: UserDefaults?) {
        self.app = app
        self.defaults = defaults
        let stored = defaults?.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(MagicLayout.self, from: $0)
        }
        layout = stored.flatMap { $0.valid ? $0 : nil } ?? MagicLayout()
    }

    func connect() {
        app.modules.register(
            .windowMagic, state: { [weak self] in self?.active == true ? "使用中" : nil },
            change: { [weak self] enabled in
                guard let self else { return }
                app.pet?.updateHint()
                if !enabled { stop() }
            })
    }

    func modify(_ body: (inout MagicLayout) -> Void) {
        var copy = layout
        body(&copy)
        guard copy.valid else { return }
        work.ring.cancel()
        layout = copy
        defaults?.set(try? JSONEncoder().encode(copy), forKey: Self.key)
        app.pet.updateHint()
    }
    func check(_ prompt: Bool = false) {
        authorized =
            defaults == nil
            || (prompt
                ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                : AXIsProcessTrusted())
    }
    func settings(_ notice: String = "") {
        guard app.modules.allows(.windowMagic), !app.deskGuard.active else { return }
        message = notice
        shortcut = app.toolbox.title("windowMagic")
        check()
        work.windows.present("magicSettings", "小青窗口魔法", 526, authorized ? 502 : 566) {
            MagicPreferences(model: self)
        }
    }
    func setShortcut() {
        guard let tool = app.toolbox.activeItems.first(where: { $0.id == "windowMagic" }) else { return }
        app.toolbox.configure(tool)
        shortcut = app.toolbox.title(tool.id)
    }
    func start(preview: Bool) -> Bool {
        guard app.modules.allows(.windowMagic), move == nil else { return false }
        cancelSelection()
        if preview || defaults == nil {
            previewing = true
            targetLabel = "预览"
            return true
        }
        check()
        guard authorized else {
            settings("请允许辅助功能，再切回要整理的窗口。")
            return false
        }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let apps = DeskProcess.visible()
        let target = pid == getpid() ? apps.first : apps.first(where: { $0.pid == pid })
        guard let target else {
            app.pet.handFeedback("请先点一下要整理的窗口。", heading: "窗口魔法")
            return false
        }
        originPID = pid
        targetLabel = target.label
        let service = work.desk.service
        lookup = Task { await service.focused(target) }
        return true
    }
    func cancelSelection() {
        lookup?.cancel()
        lookup = nil
        previewing = false
        originPID = nil
        targetLabel = ""
    }
    func cancel() {
        cancelSelection()
        move?.cancel()
        move = nil
    }
    func stop() {
        cancel()
        let service = work.desk.service
        Task { await service.clearMagic() }
        message = ""
    }
    func commit(_ index: Int) {
        guard layout.slots.indices.contains(index), app.modules.allows(.windowMagic) else { return }
        let action = layout.slots[index]
        if previewing {
            message = "预览 · " + action.title + "，未移动窗口。"
            return
        }
        guard let request = lookup, let pid = originPID else { return }
        lookup = nil
        let plan = layout
        move = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { move = nil } }
            let selection = await request.value
            guard !Task.isCancelled, app.modules.allows(.windowMagic), !app.deskGuard.active,
                !app.pet.capturing, NSApp.modalWindow == nil,
                NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            else { return }
            guard let selection else {
                app.pet.handFeedback("请选可调整的普通窗口，退出全屏后再试。", heading: "窗口魔法")
                return
            }
            let failure = await work.desk.service.position(
                action, target: selection, screens: DeskShelf.screens, visible: DeskProcess.visible(), layout: plan
            )
            if !Task.isCancelled, let failure { app.pet.handFeedback(failure, heading: "窗口魔法") }
        }
    }
}

/// The settings sheet normally draws eight selected items, not 128 SwiftUI labels and pickers.
private struct DirectionMenu: NSViewRepresentable {
    @ObservedObject var model: WindowMagic
    let index: Int
    let label: String
    func makeNSView(context: Context) -> MagicChoiceButton {
        MagicChoiceButton(model: model, index: index, label: label)
    }
    func updateNSView(_ view: MagicChoiceButton, context: Context) { view.showChoice(model.layout.slots[index]) }
    static func dismantleNSView(_ view: MagicChoiceButton, coordinator: ()) {
        NotificationCenter.default.removeObserver(view, name: NSPopUpButton.willPopUpNotification, object: view)
    }
}

@MainActor final class MagicChoiceButton: NSPopUpButton {
    weak var model: WindowMagic?
    let slot: Int
    init(model: WindowMagic, index: Int, label: String) {
        self.model = model
        slot = index
        super.init(frame: .zero, pullsDown: false)
        setAccessibilityLabel("窗口魔法 · " + label)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        target = self
        action = #selector(chosen)
        NotificationCenter.default.addObserver(
            self, selector: #selector(expand), name: NSPopUpButton.willPopUpNotification, object: self)
    }
    required init?(coder: NSCoder) { fatalError() }
    func showChoice(_ item: MagicPlacement) {
        guard item.title != title || numberOfItems == 0 else { return }
        removeAllItems()
        addChoice(item)
        selectItem(at: 0)
    }
    private func addChoice(_ item: MagicPlacement) {
        addItem(withTitle: item.title)
        lastItem?.representedObject = item.rawValue
        lastItem?.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
    }
    @objc private func expand() {
        guard let model else { return }
        let choice = model.layout.slots[slot]
        if numberOfItems != MagicPlacement.allCases.count {
            removeAllItems()
            for item in MagicPlacement.allCases { addChoice(item) }
        }
        selectItem(withTitle: choice.title)
    }
    @objc private func chosen() {
        guard let value = selectedItem?.representedObject as? String,
            let selected = MagicPlacement(rawValue: value)
        else { return }
        model?.modify { $0.slots[slot] = selected }
    }
}

private struct MagicPreferences: View {
    @ObservedObject var model: WindowMagic
    let names = ["上", "右上", "右", "右下", "下", "左下", "左", "左上"]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskTitle("小青窗口魔法", "macwindow", "长按后滑向目标位置，松手调整。回到圆心松手取消。")
                Button("试试轮盘") { model.preview() }.buttonStyle(.borderedProminent).help("只预览，不移动窗口")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !model.authorized {
                        HStack {
                            Image(systemName: "lock.shield")
                            Text("移动其他应用的窗口需要辅助功能。").font(.callout)
                            Spacer()
                            Button("允许…") { model.check(true) }
                            Button("复查") { model.check() }
                        }.sheetCard()
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Toggle(
                            "普通长按小青时打开窗口魔法",
                            isOn: Binding(
                                get: { model.layout.preferMagic },
                                set: { v in model.modify { $0.preferMagic = v } }))
                        Text(model.layout.preferMagic ? "按住 ⌥ 长按小青可切回原快捷轮盘。" : "默认用 ⌥ 长按小青打开，保留普通长按的原有操作。").font(
                            .callout
                        ).foregroundStyle(Color.lpMuted)
                        Divider()
                        HStack {
                            Text("独立快捷键").fontWeight(.medium)
                            Text(model.shortcut).foregroundStyle(Color.lpMuted)
                            Spacer()
                            Button("设置快捷键…") { model.setShortcut() }
                        }
                        Text("轻按后点击方向，或按住快捷键滑向目标，松键执行。").font(.caption).foregroundStyle(Color.lpMuted)
                    }.sheetCard()
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("八个方向").font(.headline)
                            Spacer()
                            Picker(
                                "留白",
                                selection: Binding(
                                    get: { model.layout.gap }, set: { v in model.modify { $0.gap = v } })
                            ) {
                                ForEach([0, 4, 8, 12, 16, 24], id: \.self) { n in
                                    Text(n == 0 ? "无" : "\(n) 点").tag(n)
                                }
                            }.frame(width: 126)
                        }
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            ForEach(names.indices, id: \.self) { i in
                                HStack {
                                    Text(names[i]).font(.callout).frame(width: 30, alignment: .leading)
                                    DirectionMenu(model: model, index: i, label: names[i])
                                        .frame(maxWidth: .infinity).frame(height: 23)
                                }
                            }
                        }
                        Divider()
                        HStack {
                            Text("双窗 2∶1").fontWeight(.medium)
                            Text(model.layout.partnerLabel.isEmpty ? "未选右侧搭档" : model.layout.partnerLabel)
                                .lineLimit(1).foregroundStyle(Color.lpMuted)
                            Spacer()
                            if !model.layout.partner.isEmpty {
                                Button("清除") {
                                    model.modify {
                                        $0.partner = ""
                                        $0.partnerLabel = ""
                                    }
                                }
                            }
                            AppPicker(label: "选搭档") { id, name in
                                model.modify {
                                    $0.partner = id
                                    $0.partnerLabel = name
                                }
                            }
                        }
                        Text("把某个方向设为「双窗 2∶1」，让当前窗口占左边，已打开的搭档占右边。选「还原」可恢复布局。").font(.caption).foregroundStyle(
                            Color.lpMuted
                        ).fixedSize(horizontal: false, vertical: true)
                    }.sheetCard()
                }.padding(1)
            }
            HStack {
                Text(model.message.isEmpty ? "只调整当前可见的普通窗口，系统全屏和最小化窗口会跳过。" : model.message)
                    .font(.caption).foregroundStyle(Color.lpMuted).lineLimit(2)
                Spacer()
                Button("恢复方向") { model.modify { $0.slots = MagicLayout().slots } }
            }
        }.padding(16)
    }
}
extension WindowMagic {
    func preview() { work.ring.toggleMagic(preview: true) }
}

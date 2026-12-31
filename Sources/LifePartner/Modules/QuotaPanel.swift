import BuddyCore
import SwiftUI

private func percent(_ number: Double) -> String {
    if number > 0 && number < 0.1 { return "<0.1%" }
    return number.formatted(.number.precision(.fractionLength(0...1))) + "%"
}

private struct QuotaBar: View {
    let reading: QuotaReading
    let threshold: Int
    let now: Date
    let stale: Bool
    private var color: Color {
        if stale || reading.expired(at: now) { return .lpMuted }
        if reading.left <= Double(threshold) { return Color(nsColor: NSColor(0xB0542F)) }
        return .lpGreen
    }
    private var timeLeft: String {
        guard let stamp = reading.reset else { return "重置时间未知" }
        guard stamp > now else { return "已到重置时间 · 待更新" }
        let left = Int(ceil(stamp.timeIntervalSince(now) / 60))
        if left % 1440 == 0 { return "\(left/1440) 天后重置" }
        if left >= 1440 {
            let hours = left % 1440 / 60
            return "\(left/1440) 天" + (hours > 0 ? " \(hours) 小时" : "") + "后重置"
        }
        if left % 60 == 0 { return "\(left/60) 小时后重置" }
        if left >= 60 { return "\(left/60) 小时 \(left%60) 分后重置" }
        return "\(max(left,1)) 分钟后重置"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(reading.period).font(.system(size: 13, weight: .medium))
                if !reading.bucket.isEmpty && reading.bucket != "codex" {
                    Text(reading.bucket).font(.caption).lineLimit(1).truncationMode(.middle)
                }
                Text(reading.expired(at: now) ? "上次剩余" : "剩余").foregroundStyle(Color.lpMuted).font(.caption)
                Text(percent(reading.left)).font(.system(size: 19, weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(color)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    if let reset = reading.reset, reset > now {
                        let clock = reset.formatted(
                            date: Calendar.current.isDateInToday(reset) ? .omitted : .abbreviated, time: .shortened
                        )
                        Text(clock + " · " + timeLeft).fixedSize()
                    }
                    Text(timeLeft)
                }.font(.system(size: 12)).foregroundStyle(Color.lpMuted).lineLimit(1)
                    .help(reading.reset?.formatted(date: .abbreviated, time: .shortened) ?? "服务未返回重置时间")
            }
            GeometryReader { space in
                Capsule().fill(color.opacity(0.12)).overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: max(0, space.size.width * reading.left / 100))
                }
            }.frame(height: 6).accessibilityHidden(true)
        }.accessibilityElement(children: .combine)
    }
}

struct QuotaPanel: View {
    @ObservedObject var center: QuotaCenter
    @ShotState var tab = 0
    @ShotState private var clear = false
    private var enabledStatus: String {
        var labels = [String]()
        if center.automatic {
            if let date = center.nextCheck {
                labels.append("Codex 下次查询 " + date.formatted(date: .omitted, time: .shortened))
            } else {
                labels.append("Codex 每 \(center.minutes) 分钟")
            }
        }
        if center.listening { labels.append("Claude 本机接收中") }
        return labels.isEmpty ? "手动查询 · 没有后台刷新" : labels.joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                DeskTitle("AI 额度管家", "gauge.with.dots.needle.50percent", enabledStatus)
                Button {
                    tab = 0
                    center.fetch()
                } label: {
                    HStack(spacing: 6) {
                        if center.busy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(center.busy ? "正在查询" : "读取 Codex")
                    }
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(center.busy)
                    .help("运行这台 Mac 上的 Codex CLI，联网查询当前登录账户的额度")
            }
            Picker("额度页面", selection: $tab) {
                Text("额度概览").tag(0)
                Text("每日记录").tag(1)
                Text("设置与接入").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if tab == 0 {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            VStack(spacing: 12) {
                                service(.codex, now: context.date)
                                service(.claude, now: context.date)
                            }
                        }
                    } else if tab == 1 {
                        records
                    } else {
                        settings
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(1)
            }
            if !center.storageError.isEmpty || tab == 2 && !center.message.isEmpty {
                Text(center.storageError.isEmpty ? center.message : center.storageError).font(.callout)
                    .foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            } else if tab == 0 {
                Label("按各自周期显示余量，到达重置时间后需要新的读数确认。", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(Color.lpMuted)
            }
        }.padding(18)
    }
    private func service(_ id: QuotaService, now: Date) -> some View {
        let rows = center.readings.filter { $0.service == id }
        let isCodex = id == .codex
        let stale = isCodex && !center.failure.isEmpty
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: isCodex ? "terminal.fill" : "asterisk")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(
                        isCodex ? Color.lpGreen : Color(nsColor: NSColor(0xA95031)))
                Text(id.rawValue).font(.system(size: 15, weight: .semibold))
                Spacer()
                if let sampled = rows.first?.sampled {
                    Text(
                        (stale ? "上次成功 " : "更新于 ")
                            + sampled.formatted(
                                date: Calendar.current.isDateInToday(sampled) ? .omitted : .abbreviated,
                                time: .shortened)
                    )
                    .font(.caption).foregroundStyle(Color.lpMuted)
                } else {
                    Button(isCodex ? "查询设置" : center.listening ? "管理接入" : "接入状态栏") { tab = 2 }
                        .buttonStyle(.link)
                }
            }
            if stale {
                Label(center.failure, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(
                    Color(nsColor: NSColor(0x9B4729)))
            }
            if rows.isEmpty && !stale {
                let codex = center.busy ? "正在通过 Codex 读取当前账户的额度…" : "点右上角「读取 Codex」，由本机 Codex 命令行联网查询已登录账户。"
                let claude =
                    center.listening
                    ? "等待状态栏更新。需要 Claude Code 2.1.80 或更新版本，支持的账户收到回复后才会发送额度。"
                    : "可接入 Claude Code 2.1.80 及以上版本的状态栏，查看 5 小时和 7 天的余量。"
                Text(isCodex ? codex : claude).font(.callout).foregroundStyle(Color.lpMuted).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(rows) { row in QuotaBar(reading: row, threshold: center.threshold, now: now, stale: stale)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).sheetCard(15)
    }
    private var records: some View {
        let grouped = Dictionary(grouping: center.history, by: \.date)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近 30 天").font(.headline)
                Spacer()
                Button("清空记录…") { clear = true }.disabled(center.history.isEmpty)
                    .alert("清空本机的额度记录？", isPresented: $clear) {
                        Button("取消", role: .cancel) {}
                        Button("清空", role: .destructive) { center.clearDays() }
                    } message: {
                        Text("只清除每日汇总，保留设置和当前读数。")
                    }
            }
            Text("按天累计同一额度周期内观察到的下降，单位为百分点。查询间隔内的变化可能遗漏，首条读数只作为起点。")
                .font(.callout).foregroundStyle(Color.lpMuted).fixedSize(horizontal: false, vertical: true)
            if grouped.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "chart.bar").font(.title2).foregroundStyle(Color.lpGreen)
                    Text(center.logDays ? "收到第一条额度后，这里会显示今日记录。" : "每日记录已关闭，可在设置中开启。")
                        .foregroundStyle(Color.lpMuted)
                }.frame(maxWidth: .infinity).padding(.vertical, 45).sheetCard()
            }
            LazyVStack(spacing: 10) {
                ForEach(grouped.keys.sorted(by: >), id: \.self) { date in
                    VStack(spacing: 9) {
                        HStack {
                            Text(
                                Calendar.current.isDateInToday(date)
                                    ? "今天" : date.formatted(.dateTime.month().day().weekday())
                            ).font(.headline)
                            Spacer()
                            Text("最低余量").frame(width: 75)
                            Text("观察到的下降").frame(width: 85)
                            Text("采样").frame(width: 42)
                        }.font(.caption).foregroundStyle(Color.lpMuted)
                        ForEach(grouped[date] ?? []) { day in
                            HStack {
                                Text(day.label).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(percent(day.low)).frame(width: 75)
                                Text(
                                    day.updates < 2
                                        ? "—" : day.observed.formatted(.number.precision(.fractionLength(0...1)))
                                ).frame(width: 85)
                                Text("\(day.updates) 次").frame(width: 42)
                            }.monospacedDigit()
                        }
                    }.sheetCard()
                }
            }
        }
    }
    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Toggle("余量低或回升时提醒我", isOn: $center.notices)
                    Spacer()
                    Picker("阈值", selection: $center.threshold) {
                        ForEach(QuotaCenter.thresholds, id: \.self) { level in Text("\(level)%").tag(level) }
                    }.fixedSize().disabled(!center.notices)
                }
                Toggle("在本机保留最近 30 天的每日汇总", isOn: $center.logDays)
                Text("达到阈值提醒一次。仅当新的读数超过阈值，才通知已回升。")
                    .font(.caption).foregroundStyle(Color.lpMuted)
            }.sheetCard()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Toggle("自动查询 Codex", isOn: Binding(get: { center.automatic }, set: center.setAutomatic))
                    Spacer()
                    Picker("每", selection: $center.minutes) {
                        ForEach(QuotaCenter.intervals, id: \.self) { n in Text("\(n) 分钟").tag(n) }
                    }.fixedSize()
                }
                Text("自动查询会立即联网，此后按间隔和重置时间刷新。每次读取后退出命令行。")
                    .font(.callout).foregroundStyle(Color.lpMuted)
                HStack {
                    let file = center.detected?.path ?? "未找到 codex"
                    Text(file).lineLimit(1).truncationMode(.middle).font(.caption).help(file).textSelection(
                        .enabled)
                    Spacer(minLength: 4)
                    Button("选择程序…") { center.choosePath() }.disabled(center.busy)
                    if !center.overridePath.isEmpty {
                        Button("自动查找") { center.choosePath(reset: true) }.disabled(center.busy)
                    }
                }
            }.sheetCard()
            VStack(alignment: .leading, spacing: 9) {
                Toggle(
                    "接收 Claude Code 本机状态栏数据", isOn: Binding(get: { center.listening }, set: center.setListening))
                Text("需要 Claude Code 2.1.80 及以上版本和支持的订阅。接入后开启新会话，等到第一条回复。已有第三方状态栏会保留。").font(.callout)
                    .foregroundStyle(
                        Color.lpMuted
                    ).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("接入状态栏…") { center.configure(install: true) }
                    Button("复制配置片段") { center.configure(install: true, copy: true) }
                    Spacer()
                    Button("移除接入…") { center.configure(install: false) }
                }
            }.sheetCard()
        }.toggleStyle(.checkbox)
    }
}

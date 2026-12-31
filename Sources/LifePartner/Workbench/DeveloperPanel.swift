import AppKit
import BuddyCore
import SwiftUI

/// Run user supplied expressions in a bounded helper, so a pathological pattern cannot freeze the UI.
enum LocalProcess {
    static func run(_ path: URL, _ arguments: [String], input: Data? = nil, timeout: Double = 3) throws -> Data {
        let process = Process()
        let out = Pipe()
        let pipe = Pipe()
        process.executableURL = path
        process.arguments = arguments
        process.standardInput = input == nil ? FileHandle.nullDevice : pipe
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        defer {
            timer.cancel()
            if process.isRunning { process.terminate() }
        }
        if let input {
            let h = pipe.fileHandleForWriting
            _ = fcntl(h.fileDescriptor, F_SETNOSIGPIPE, 1)
            try h.write(contentsOf: input)
            try h.close()
        }
        let data = try out.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationReason == .exit else { throw DevError("运行超时，请缩小输入或简化正则表达式。") }
        guard
            process.terminationStatus == 0 || (path.lastPathComponent == "lsof" && process.terminationStatus == 1)
        else { throw DevError("工具运行失败。") }
        return data
    }
    static func regexWorker() throws {
        let data = try FileHandle.standardInput.readToEnd() ?? Data()
        let input = try JSONDecoder().decode([String].self, from: data)
        guard input.count == 2 else { throw DevError("无法读取正则输入") }
        let result: [String]
        do { result = ["ok", try DevTool.regexMatches(pattern: input[0], text: input[1])] } catch {
            result = ["error", error.localizedDescription]
        }
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(result))
    }
    static func transform(_ tool: DevTool, _ input: String, _ extra: String, _ mode: Int) throws -> String {
        if tool == .regex {
            let payload = try JSONEncoder().encode([extra, input])
            guard payload.count <= 600_000, let exe = Bundle.main.executableURL else { throw DevError("测试文本过长。") }
            let response = try JSONDecoder().decode(
                [String].self, from: run(exe, ["--test-regex"], input: payload, timeout: 2))
            guard response.count == 2, response[0] == "ok" else { throw DevError(response.last ?? "无法运行正则。") }
            return response[1]
        }
        if tool == .ports {
            guard let number = UInt16(input.trimmingCharacters(in: .whitespacesAndNewlines)), number > 0 else {
                throw DevError("请输入 1 到 65535 的本机端口号。")
            }
            let lsof = URL(fileURLWithPath: "/usr/sbin/lsof")
            let list = try run(lsof, ["-nP", "-iTCP:\(number)", "-sTCP:LISTEN"])
            let udp = try run(lsof, ["-nP", "-iUDP:\(number)"])
            let lines = [list, udp].flatMap {
                String(decoding: $0, as: UTF8.self).split(separator: "\n").dropFirst()
            }
            let local = lines.filter { line in
                let endpoint = line.split(separator: " ").first(where: {
                    $0.contains(":") && $0.contains(":\(number)")
                })
                return endpoint?.components(separatedBy: "->").first?.hasSuffix(":\(number)") == true
            }
            return local.isEmpty ? "当前用户未发现占用该端口的进程。" : local.map(String.init).joined(separator: "\n")
        }
        return try tool.convert(input, extra: extra, mode: mode)
    }
}

private struct JSONBranch: View {
    let name: String
    let item: Any
    let depth: Int
    let query: String
    @ShotState private var expanded = false
    private var children: [(String, Any)]? {
        if let dict = item as? [String: Any] { return dict.keys.sorted().map { ($0, dict[$0]!) } }
        if let a = item as? [Any] { return a.enumerated().map { ("[\($0.offset)]", $0.element) } }
        return nil
    }
    private var heading: some View {
        Text(name).fontWeight(.semibold).foregroundStyle(Color.lpGreen)
    }
    var body: some View {
        if let nodes = children {
            DisclosureGroup(isExpanded: Binding(get: { expanded }, set: { expanded = $0 })) {
                if depth < 64 {
                    ForEach(nodes.indices, id: \.self) { i in
                        AnyView(JSONBranch(name: nodes[i].0, item: nodes[i].1, depth: depth + 1, query: query))
                    }
                } else {
                    Text("层级较深，请查看文本模式。")
                }
            } label: {
                HStack {
                    heading
                    Text("\(item is [Any] ? "数组":"对象") · \(nodes.count)").foregroundStyle(Color.lpMuted)
                }
            }.onAppear { if depth == 0 { expanded = true } }
        } else {
            HStack(alignment: .top, spacing: 8) {
                heading
                Text(String(describing: item is NSNull ? "null" : item)).textSelection(.enabled).foregroundStyle(
                    Color.lpInk)
            }
        }
    }
}

struct DeveloperPanel: View {
    @ShotState var tool: DevTool
    @ShotState var input: String
    @ShotState private var other = ""
    @ShotState private var mode = 0
    @ShotState private var output = ""
    @ShotState private var issue = ""
    @ShotState private var busy = false
    @ShotState private var query = ""
    @ShotState private var outline = false
    @ShotState private var key = UUID()
    @ShotState private var resultID = UUID()
    @ShotState private var copied = false
    @ShotState private var tree: Any?
    let board: NSPasteboard
    let copy: (String) -> Void

    private var modes: [String] {
        switch tool {
        case .json: ["格式化", "压缩"]
        case .base64, .url: ["编码", "解码"]
        case .naming: DevTool.nameStyles
        default: []
        }
    }
    private var description: String {
        switch tool {
        case .ports: "查看当前用户可见的 TCP 监听与 UDP 占用"
        case .network: "仅列出本机启用的 IPv4 接口"
        case .clock: "秒、毫秒、日期时间或 ISO 8601"
        case .regex: "使用 ICU 正则语法，位置以 UTF-16 计"
        case .diff: "逐行比较左侧原文和右侧新文本"
        case .uuid: "可一次生成 1 到 100 个 UUID"
        case .url: "对单个 URL 参数进行百分号编码"
        default: "本机处理 · 结果可直接复制"
        }
    }
    private func run() {
        let id = UUID()
        key = id
        busy = true
        copied = false
        issue = ""
        output = ""
        tree = nil
        let tool = tool
        let input = input
        let extra = other
        let option = mode
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try LocalProcess.transform(tool, input, extra, option)
                }.value
                guard key == id else { return }
                output = result
                if tool == .json, result.utf8.count < 100_000 {
                    tree = try? JSONSerialization.jsonObject(with: Data(result.utf8))
                }
                resultID = UUID()
            } catch { if key == id { issue = error.localizedDescription } }
            if key == id { busy = false }
        }
    }
    private func editor(_ value: Binding<String>) -> some View {
        TextEditor(text: value).font(.system(size: 13, design: .monospaced)).scrollContentBackground(.hidden)
            .sheetCard(9)
    }
    @ViewBuilder private var fields: some View {
        if tool == .regex {
            TextField("表达式", text: $other).font(.system(.body, design: .monospaced)).textFieldStyle(.roundedBorder)
        }
        if tool == .ports || tool == .uuid || tool == .clock || tool == .color {
            HStack {
                TextField(tool.example, text: $input).textFieldStyle(.roundedBorder).font(
                    .system(size: 14, design: .monospaced)
                ).onSubmit(run)
                if tool == .clock {
                    Button("现在") {
                        input = String(Int64(Date().timeIntervalSince1970 * 1000))
                        run()
                    }
                }
                if tool == .color, let pixel = PixelColor(input) {
                    RoundedRectangle(cornerRadius: 7).fill(
                        Color(
                            .sRGB, red: Double(pixel.r) / 255, green: Double(pixel.g) / 255,
                            blue: Double(pixel.b) / 255, opacity: Double(pixel.a) / 255)
                    ).frame(width: 48, height: 28)
                }
            }
        } else if tool != .network {
            HStack {
                editor($input)
                if tool == .diff { editor($other) }
            }.frame(minHeight: 96, maxHeight: 170)
        }
        HStack {
            if !modes.isEmpty {
                Picker("", selection: $mode) {
                    ForEach(modes.indices, id: \.self) { i in Text(modes[i]).tag(i) }
                }.labelsHidden().frame(maxWidth: 148).onChange(of: mode) { run() }
            }
            if tool != .network && tool != .uuid {
                Button("粘贴") {
                    if let s = board.string(forType: .string) {
                        input = s
                        run()
                    }
                }
            }
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            Button(tool == .uuid ? "生成" : tool == .ports || tool == .network ? "查询" : "运行", action: run)
                .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent).disabled(busy)
        }
    }

    @ViewBuilder private var result: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if tree != nil { Button(outline ? "文本" : "折叠树") { outline.toggle() } }
                TextField("搜索结果行", text: $query).textFieldStyle(.roundedBorder)
                Button(copied ? "已复制" : "复制结果") {
                    copy(output)
                    copied = true
                }.disabled(output.isEmpty)
            }
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 5) {
                    if !issue.isEmpty {
                        Text(issue).foregroundStyle(.red).frame(maxWidth: 380, alignment: .leading)
                    } else if q.isEmpty, outline, let tree {
                        JSONBranch(name: "根", item: tree, depth: 0, query: "").id(resultID)
                    } else if tool == .diff || !q.isEmpty {
                        let lines = output.components(separatedBy: "\n").filter {
                            q.isEmpty || $0.localizedCaseInsensitiveContains(q)
                        }
                        if lines.isEmpty { Text("没有匹配的行").foregroundStyle(Color.lpMuted) }
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(lines.indices, id: \.self) { i in
                                let s = lines[i]
                                Text(s).foregroundStyle(
                                    tool != .diff
                                        ? Color.lpInk
                                        : s.hasPrefix("+ ")
                                            ? Color.lpGreen : s.hasPrefix("− ") ? Color.red : Color.lpMuted)
                            }
                        }
                    } else {
                        Text(output)
                    }
                }.font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.sheetCard(12)
    }

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("开发工具").font(.title3.bold()).padding(.bottom, 5)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(DevTool.allCases) { item in
                            Button {
                                if tool != item {
                                    tool = item
                                    mode = 0
                                    input = item.example
                                    query = ""
                                    outline = false
                                    other =
                                        item == .regex
                                        ? #"\d+\.\d+\.\d+"# : item == .diff ? "Life Partner\n2.0.0" : ""
                                    run()
                                }
                            } label: {
                                HStack {
                                    Image(systemName: item.icon).frame(width: 20)
                                    Text(item.rawValue)
                                    Spacer()
                                }
                                .padding(8).foregroundStyle(item == tool ? Color.lpGreen : Color.lpInk)
                                .background(
                                    item == tool ? Color.lpMint : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 9))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.frame(width: 152)
            VStack(alignment: .leading, spacing: 12) {
                DeskTitle(tool.rawValue, tool.icon, description)
                fields
                result
            }
        }.padding(18).onAppear {
            if tool == .diff { other = "Life Partner\n2.0.0" }
            if tool == .regex { other = #"\d+\.\d+\.\d+"# }
            if tool == .url && input.contains("%") { mode = 1 }
            run()
        }
    }
}

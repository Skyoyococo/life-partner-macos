import AppKit
import BuddyCore
import SwiftUI
import UniformTypeIdentifiers

/// Query only while picking. Keep bundle identifiers, never paths, titles or a running-app feed.
struct AppPicker: View {
    var label = "添加应用"
    var accept: (String, String) -> Void
    private var running: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }
    var body: some View {
        Menu {
            Button("从应用程序中选择…") {
                let picker = NSOpenPanel()
                picker.allowedContentTypes = [.applicationBundle]
                picker.directoryURL = URL(fileURLWithPath: "/Applications")
                picker.allowsMultipleSelection = false
                if picker.runModal() == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier,
                    id != Bundle.main.bundleIdentifier
                {
                    accept(id, url.deletingPathExtension().lastPathComponent)
                }
            }
            Divider()
            ForEach(running, id: \.processIdentifier) { app in
                if let id = app.bundleIdentifier {
                    Button(app.localizedName ?? id) { accept(id, app.localizedName ?? id) }
                }
            }
        } label: {
            Label(label, systemImage: "plus")
        }.fixedSize()
    }
}

struct ModuleToggle: View {
    @ObservedObject var manager: ModuleManager
    let module: PartnerModule
    let title: String
    init(_ manager: ModuleManager, _ module: PartnerModule, _ title: String? = nil) {
        self.manager = manager
        self.module = module
        self.title = title ?? module.title
    }
    var body: some View {
        let required = manager.policy.requiredBy(module)
        Toggle(
            title + (required.map { "（需开启" + $0.title + "）" } ?? ""),
            isOn: Binding(
                get: { manager.allows(module) }, set: { manager.request(module, enabled: $0) }
            )
        ).disabled(required != nil)
    }
}

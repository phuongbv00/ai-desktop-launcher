// AI Desktop Launcher — menu bar app quản lý nhiều profile Claude Desktop & Codex/ChatGPT Desktop.
// Tương thích dữ liệu với claude-mac-profile (~/.claude-<tên>) và codex-mac-profile (~/.codex-<tên>).
// Yêu cầu macOS 13+.

import SwiftUI
import AppKit
import ServiceManagement

// MARK: - Model

enum Tool: String, CaseIterable, Identifiable {
    case claude, codex

    var id: String { rawValue }
    var title: String { self == .claude ? "Claude" : "Codex" }
    var prefix: String { self == .claude ? ".claude-" : ".codex-" }
    var marker: String { self == .claude ? ".claude-mac-profile" : ".codex-mac-profile" }

    /// Dấu hiệu nhận ra thư mục là profile thật (tránh nhầm thư mục khác cùng tiền tố)
    var signals: [String] {
        self == .claude
            ? [marker, "Preferences", "Local Storage"]
            : [marker, "auth.json", "electron-user-data"]
    }

    var defaultDir: String {
        let h = NSHomeDirectory()
        return self == .claude ? h + "/Library/Application Support/Claude" : h + "/.codex"
    }

    var appURL: URL? {
        let h = NSHomeDirectory()
        let candidates = self == .claude
            ? ["/Applications/Claude.app", h + "/Applications/Claude.app"]
            : ["/Applications/Codex.app", "/Applications/ChatGPT.app",
               h + "/Applications/Codex.app", h + "/Applications/ChatGPT.app"]
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}

struct Profile: Identifiable, Hashable {
    let tool: Tool
    let name: String
    /// Claude: thư mục --user-data-dir. Codex: CODEX_HOME.
    let dir: String

    var id: String { tool.rawValue + ":" + name }
    var isDefault: Bool { name == "default" }

    /// Thư mục Electron truyền qua --user-data-dir (nil = dùng mặc định của app)
    var userDataDir: String? {
        if isDefault { return nil }
        return tool == .claude ? dir : dir + "/electron-user-data"
    }

    var launcherURL: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Applications/\(tool.title) (\(name)).app")
    }

    var cliCommand: String { "CODEX_HOME=\"\(dir)\" codex" }
}

func isValidName(_ s: String) -> Bool {
    !s.isEmpty && s.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
}

func shQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

// MARK: - Store

@MainActor
final class ProfileStore: ObservableObject {
    @Published var profiles: [Tool: [Profile]] = [:]
    @Published var running: Set<String> = []
    @Published var launchAtLogin = false

    private var timer: Timer?
    private let fm = FileManager.default

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: Quét

    func refresh() {
        var result: [Tool: [Profile]] = [:]
        for tool in Tool.allCases { result[tool] = scan(tool) }
        profiles = result

        let cmds = runningCommands()
        var r: Set<String> = []
        for list in result.values {
            for p in list where isRunning(p, cmds: cmds) { r.insert(p.id) }
        }
        running = r
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func scan(_ tool: Tool) -> [Profile] {
        let home = NSHomeDirectory()
        var out = [Profile(tool: tool, name: "default", dir: tool.defaultDir)]
        let items = (try? fm.contentsOfDirectory(atPath: home)) ?? []
        for item in items.sorted() where item.hasPrefix(tool.prefix) {
            let name = String(item.dropFirst(tool.prefix.count))
            guard isValidName(name), name != "default" else { continue }
            let dir = home + "/" + item
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            guard tool.signals.contains(where: { fm.fileExists(atPath: dir + "/" + $0) }) else { continue }
            out.append(Profile(tool: tool, name: name, dir: dir))
        }
        return out
    }

    private func runningCommands() -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "command="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    private func isRunning(_ p: Profile, cmds: [String]) -> Bool {
        guard let app = p.tool.appURL else { return false }
        // Chỉ xét tiến trình chính (Contents/MacOS), bỏ qua các Helper
        let exe = app.path + "/Contents/MacOS/"
        let mains = cmds.filter { $0.hasPrefix(exe) }
        if let ud = p.userDataDir {
            return mains.contains { $0.contains("--user-data-dir=\(ud)") }
        }
        return mains.contains { !$0.contains("--user-data-dir=") }
    }

    func isRunning(_ p: Profile) -> Bool { running.contains(p.id) }

    // MARK: Hành động

    func launch(_ p: Profile) {
        guard let app = p.tool.appURL else {
            info("Chưa cài \(p.tool.title)", "Không tìm thấy app \(p.tool.title) trong /Applications.")
            return
        }
        prepare(p)
        var args = ["-n", "-a", app.path]
        if p.tool == .codex { args += ["--env", "CODEX_HOME=\(p.dir)"] }
        if let ud = p.userDataDir { args += ["--args", "--user-data-dir=\(ud)"] }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "CODEX_ACCESS_TOKEN")
        proc.environment = env
        let err = Pipe()
        proc.standardError = err
        do {
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus != 0 {
                let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                info("Không mở được \(p.tool.title) (\(p.name))", msg)
            }
        } catch {
            info("Không mở được \(p.tool.title) (\(p.name))", error.localizedDescription)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self?.refresh()
        }
    }

    private func prepare(_ p: Profile) {
        if p.isDefault {
            if p.tool == .codex { try? fm.createDirectory(atPath: p.dir, withIntermediateDirectories: true) }
            return
        }
        if let ud = p.userDataDir { try? fm.createDirectory(atPath: ud, withIntermediateDirectories: true) }
        fm.createFile(atPath: p.dir + "/" + p.tool.marker, contents: nil)
    }

    func addProfile(_ tool: Tool) {
        guard let name = promptName(tool: tool) else { return }
        guard isValidName(name), name != "default" else {
            info("Tên không hợp lệ", "Chỉ dùng chữ, số, '-' và '_' (không dùng \"default\").")
            return
        }
        let dir = NSHomeDirectory() + "/" + tool.prefix + name
        if fm.fileExists(atPath: dir), profiles[tool]?.contains(where: { $0.name == name }) == true {
            info("Đã có profile \"\(name)\"", "Mở profile đó từ menu.")
            return
        }
        let p = Profile(tool: tool, name: name, dir: dir)
        prepare(p)
        refresh()
        launch(p)
    }

    func createLauncher(_ p: Profile) {
        guard let app = p.tool.appURL else {
            info("Chưa cài \(p.tool.title)", "Không tìm thấy app \(p.tool.title).")
            return
        }
        let bundle = p.launcherURL
        let macos = bundle.appendingPathComponent("Contents/MacOS")
        let res = bundle.appendingPathComponent("Contents/Resources")
        do {
            try fm.createDirectory(at: macos, withIntermediateDirectories: true)
            try fm.createDirectory(at: res, withIntermediateDirectories: true)

            var script = "#!/bin/bash\n"
            if let ud = p.userDataDir {
                script += "mkdir -p \(shQuote(ud))\n"
                script += "touch \(shQuote(p.dir + "/" + p.tool.marker))\n"
            }
            var cmd = "env -u CODEX_ACCESS_TOKEN /usr/bin/open -n -a \(shQuote(app.path))"
            if p.tool == .codex { cmd += " --env \(shQuote("CODEX_HOME=" + p.dir))" }
            if let ud = p.userDataDir { cmd += " --args \(shQuote("--user-data-dir=" + ud))" }
            script += cmd + "\n"

            let exe = macos.appendingPathComponent("launch")
            try script.write(to: exe, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)

            // Dùng lại icon của app gốc
            if let iconName = Bundle(url: app)?.infoDictionary?["CFBundleIconFile"] as? String {
                let file = iconName.hasSuffix(".icns") ? iconName : iconName + ".icns"
                let src = app.appendingPathComponent("Contents/Resources/" + file)
                let dst = res.appendingPathComponent("app.icns")
                try? fm.removeItem(at: dst)
                try? fm.copyItem(at: src, to: dst)
            }

            let plist: [String: Any] = [
                "CFBundleName": "\(p.tool.title) (\(p.name))",
                "CFBundleDisplayName": "\(p.tool.title) (\(p.name))",
                "CFBundleIdentifier": "local.ai-desktop-launcher.\(p.tool.rawValue).\(p.name)",
                "CFBundleExecutable": "launch",
                "CFBundleIconFile": "app.icns",
                "CFBundlePackageType": "APPL",
                "CFBundleVersion": "1.0",
                "LSUIElement": true,
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: bundle.path)

            NSWorkspace.shared.activateFileViewerSelecting([bundle])
        } catch {
            info("Không tạo được launcher", error.localizedDescription)
        }
    }

    func revealData(_ p: Profile) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p.dir)])
    }

    func copyCLI(_ p: Profile) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(p.cliCommand, forType: .string)
    }

    func delete(_ p: Profile) {
        guard !p.isDefault else { return }
        if isRunning(p) {
            info("Profile đang chạy", "Thoát \(p.tool.title) (\(p.name)) trước khi xoá.")
            return
        }
        guard confirm("Xoá profile \(p.tool.title) \"\(p.name)\"?",
                      "Thư mục \(p.dir) và launcher (nếu có) sẽ được chuyển vào Thùng rác.") else { return }
        do {
            try fm.trashItem(at: URL(fileURLWithPath: p.dir), resultingItemURL: nil)
            if fm.fileExists(atPath: p.launcherURL.path) {
                try? fm.trashItem(at: p.launcherURL, resultingItemURL: nil)
            }
        } catch {
            info("Không xoá được", error.localizedDescription)
        }
        refresh()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            info("Không đổi được cài đặt", error.localizedDescription)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Hộp thoại

    private func promptName(tool: Tool) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Profile \(tool.title) mới"
        a.informativeText = "Đặt tên (chữ, số, '-' và '_'). App sẽ mở ngay để bạn đăng nhập.\nMẹo: tắt các cửa sổ \(tool.title) khác trước khi đăng nhập."
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.placeholderString = "vd: work"
        a.accessoryView = tf
        a.addButton(withTitle: "Tạo & mở")
        a.addButton(withTitle: "Huỷ")
        a.window.initialFirstResponder = tf
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func info(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    private func confirm(_ title: String, _ text: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "Xoá")
        a.addButton(withTitle: "Huỷ")
        return a.runModal() == .alertFirstButtonReturn
    }
}

// MARK: - UI

struct MenuContent: View {
    @ObservedObject var store: ProfileStore

    var body: some View {
        ForEach(Tool.allCases) { tool in
            Section(tool.appURL == nil ? "\(tool.title) — chưa cài" : tool.title) {
                ForEach(store.profiles[tool] ?? []) { p in
                    Button(label(p)) { store.launch(p) }
                        .disabled(tool.appURL == nil)
                }
                Menu("Quản lý \(tool.title)") {
                    ForEach(store.profiles[tool] ?? []) { p in
                        Menu(p.name) {
                            Button("Mở") { store.launch(p) }
                            Button("Tạo launcher cho Dock") { store.createLauncher(p) }
                            Button("Hiện thư mục dữ liệu") { store.revealData(p) }
                            if tool == .codex {
                                Button("Copy lệnh Codex CLI") { store.copyCLI(p) }
                            }
                            if !p.isDefault {
                                Divider()
                                Button("Xoá profile…") { store.delete(p) }
                            }
                        }
                    }
                    Divider()
                    Button("Thêm profile \(tool.title)…") { store.addProfile(tool) }
                }
            }
        }
        Divider()
        Toggle("Mở cùng macOS", isOn: Binding(
            get: { store.launchAtLogin },
            set: { store.setLaunchAtLogin($0) }
        ))
        Button("Làm mới") { store.refresh() }.keyboardShortcut("r")
        Button("Thoát AI Desktop Launcher") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func label(_ p: Profile) -> String {
        (store.isRunning(p) ? "●  " : "○  ") + p.name
    }
}

/// Icon menu bar (template image: macOS tự đổi màu theo nền sáng/tối)
func menuBarImage() -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let img = NSImage(size: size)
    for name in ["MenuBarIcon", "MenuBarIcon@2x"] {
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let rep = NSImageRep(contentsOf: url) {
            rep.size = size
            img.addRepresentation(rep)
        }
    }
    if img.representations.isEmpty {
        return NSImage(systemSymbolName: "person.2.circle", accessibilityDescription: nil) ?? img
    }
    img.isTemplate = true
    return img
}

@main
struct AIDesktopLauncherApp: App {
    @StateObject private var store = ProfileStore()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: store)
        } label: {
            Image(nsImage: menuBarImage())
        }
        .menuBarExtraStyle(.menu)
    }
}

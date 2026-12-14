// AI Desktop Launcher — menu bar app for managing multiple Claude Desktop & Codex/ChatGPT Desktop profiles.
// Data-compatible with claude-mac-profile (~/.claude-<name>) and codex-mac-profile (~/.codex-<name>).
// Requires macOS 13+.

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

    /// Signals that a folder is a real profile (avoids picking up unrelated folders with the same prefix)
    var signals: [String] {
        self == .claude
            ? [marker, "Preferences", "Local Storage"]
            : [marker, "auth.json", "electron-user-data"]
    }

    /// URL schemes the app handles that can carry a sign-in callback (magic link, SSO).
    var schemes: [String] {
        self == .claude ? ["claude", "msauth.com.anthropic.claudefordesktop"] : ["codex"]
    }

    var defaultDir: String {
        let h = NSHomeDirectory()
        return self == .claude ? h + "/Library/Application Support/Claude" : h + "/.codex"
    }

    /// The installed app's own icon (cached), or a generic app icon.
    var icon: NSImage {
        if let cached = Tool.iconCache[self] { return cached }
        let img = appURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
        Tool.iconCache[self] = img
        return img
    }
    private static var iconCache: [Tool: NSImage] = [:]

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
    /// Claude: the --user-data-dir folder. Codex: CODEX_HOME.
    let dir: String

    var id: String { tool.rawValue + ":" + name }
    var isDefault: Bool { name == "default" }

    /// Electron folder passed via --user-data-dir (nil = use the app's default)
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
    /// Profile id → PID of its main app process, for profiles that are running.
    @Published var running: [String: pid_t] = [:]
    @Published var launchAtLogin = false
    /// Become the handler for the apps' URL schemes and send each link (e.g. a magic-link
    /// sign-in callback) to the right profile instead of whichever instance macOS picks.
    @Published var routeLinks: Bool {
        didSet {
            UserDefaults.standard.set(routeLinks, forKey: "routeLinks")
            if routeLinks { claimSchemes(force: true) } else { releaseSchemes() }
        }
    }

    static let shared = ProfileStore()

    private var timer: Timer?
    private let fm = FileManager.default
    /// Last profile opened from this app, per tool: the likely target of a sign-in link.
    private var lastLaunched: [Tool: (id: String, at: Date)] = [:]
    /// Schemes we could not claim (e.g. the user declined): not retried until the setting is toggled.
    private var claimFailed: Set<String> = []

    private init() {
        routeLinks = UserDefaults.standard.object(forKey: "routeLinks") as? Bool ?? true
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: Scan

    func refresh() {
        var result: [Tool: [Profile]] = [:]
        for tool in Tool.allCases { result[tool] = scan(tool) }
        profiles = result

        let procs = runningProcesses()
        var r: [String: pid_t] = [:]
        for list in result.values {
            for p in list { if let pid = mainPID(p, procs: procs) { r[p.id] = pid } }
        }
        running = r
        launchAtLogin = SMAppService.mainApp.status == .enabled
        // The apps re-register themselves as the scheme handler when they start: take it back.
        claimSchemes(force: false)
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

    private struct Proc { let pid: pid_t; let command: String }

    private func runningProcesses() -> [Proc] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "pid=,command="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let t = line.drop { $0 == " " }
            guard let sp = t.firstIndex(of: " "), let pid = pid_t(t[..<sp]) else { return nil }
            return Proc(pid: pid, command: String(t[t.index(after: sp)...]))
        }
    }

    /// PID of the profile's main process (Contents/MacOS, not a Helper), if it is running.
    private func mainPID(_ p: Profile, procs: [Proc]) -> pid_t? {
        guard let app = p.tool.appURL else { return nil }
        let exe = app.path + "/Contents/MacOS/"
        let mains = procs.filter { $0.command.hasPrefix(exe) }
        if let ud = p.userDataDir {
            // Exact match, so "~/.claude-work" does not also match "~/.claude-work2"
            let flag = "--user-data-dir=\(ud)"
            return mains.first { $0.command.hasSuffix(flag) || $0.command.contains(flag + " ") }?.pid
        }
        return mains.first { !$0.command.contains("--user-data-dir=") }?.pid
    }

    func isRunning(_ p: Profile) -> Bool { running[p.id] != nil }

    // MARK: Actions

    func launch(_ p: Profile) {
        guard let app = p.tool.appURL else {
            info("\(p.tool.title) is not installed", "Could not find \(p.tool.title) in /Applications.")
            return
        }
        // Already running: bring that instance to the front instead of starting another one
        if let pid = mainPID(p, procs: runningProcesses()),
           let instance = NSRunningApplication(processIdentifier: pid) {
            bringToFront(instance)
            return
        }
        prepare(p)
        lastLaunched[p.tool] = (p.id, Date())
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
                info("Could not open \(p.tool.title) (\(p.name))", msg)
            }
        } catch {
            info("Could not open \(p.tool.title) (\(p.name))", error.localizedDescription)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self?.refresh()
        }
    }

    /// Brings a running instance and its windows to the front. Runs after a short delay so the
    /// menu bar panel has finished closing; otherwise macOS hands focus back to the app that was
    /// frontmost before the panel opened.
    private func bringToFront(_ instance: NSRunningApplication) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            instance.unhide()
            if #available(macOS 14.0, *) {
                instance.activate(options: [.activateAllWindows])
            } else {
                instance.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            }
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

    // MARK: Link routing
    //
    // Every instance of an app shares one bundle id, so macOS delivers a `claude://` link to
    // whichever instance it likes (in practice the default profile). This app registers as the
    // scheme handler instead and forwards the link, as a GetURL Apple Event, to one process.

    private var ownBundle: URL { Bundle.main.bundleURL.standardizedFileURL }

    private func claimSchemes(force: Bool) {
        guard routeLinks else { return }
        if force { claimFailed.removeAll() }
        for tool in Tool.allCases where tool.appURL != nil {
            for scheme in tool.schemes where !claimFailed.contains(scheme) {
                guard let probe = URL(string: scheme + "://"),
                      NSWorkspace.shared.urlForApplication(toOpen: probe)?.standardizedFileURL != ownBundle
                else { continue }
                NSWorkspace.shared.setDefaultApplication(at: ownBundle, toOpenURLsWithScheme: scheme) { [weak self] error in
                    guard error != nil else { return }
                    Task { @MainActor [weak self] in self?.claimFailed.insert(scheme) }
                }
            }
        }
    }

    private func releaseSchemes() {
        for tool in Tool.allCases {
            guard let app = tool.appURL else { continue }
            for scheme in tool.schemes {
                guard let probe = URL(string: scheme + "://"),
                      NSWorkspace.shared.urlForApplication(toOpen: probe)?.standardizedFileURL == ownBundle
                else { continue }
                NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme) { _ in }
            }
        }
    }

    /// Sends a link to the profile it belongs to. One running instance: that one. Several: ask,
    /// with the profile opened most recently (the one signing in) as the default choice.
    func route(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(),
              let tool = Tool.allCases.first(where: { $0.schemes.contains(scheme) }),
              let app = tool.appURL else { return }

        let procs = runningProcesses()
        var live: [(profile: Profile, pid: pid_t)] = scan(tool).compactMap { p in
            mainPID(p, procs: procs).map { (p, $0) }
        }
        // Most likely target first: the profile opened last from here, then the newest process
        let recent = lastLaunched[tool].flatMap { Date().timeIntervalSince($0.at) < 30 * 60 ? $0.id : nil }
        live.sort { a, b in
            if (a.profile.id == recent) != (b.profile.id == recent) { return a.profile.id == recent }
            return a.pid > b.pid
        }

        switch live.count {
        case 0:
            // Nothing running: let the app start (its default profile) and handle the link itself
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        case 1:
            deliver(url, to: live[0].pid, label: "\(tool.title) (\(live[0].profile.name))")
        default:
            guard let i = chooseProfile(tool: tool, names: live.map(\.profile.name)) else { return }
            deliver(url, to: live[i].pid, label: "\(tool.title) (\(live[i].profile.name))")
        }
    }

    private func deliver(_ url: URL, to pid: pid_t, label: String) {
        let link = url.absoluteString
        Task.detached {
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kInternetEventClass),
                eventID: AEEventID(kAEGetURL),
                targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                returnID: AEReturnID(kAutoGenerateReturnID),
                transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(NSAppleEventDescriptor(string: link), forKeyword: AEKeyword(keyDirectObject))
            do {
                _ = try event.sendEvent(options: [.waitForReply], timeout: 30)
                await MainActor.run { [weak self] in
                    if let instance = NSRunningApplication(processIdentifier: pid) { self?.bringToFront(instance) }
                }
            } catch {
                let code = (error as NSError).code
                let hint = code == -1743
                    ? "Allow AI Desktop Launcher to control \(label) in System Settings → Privacy & Security → Automation."
                    : error.localizedDescription
                await MainActor.run { [weak self] in self?.info("Could not send the link to \(label)", hint) }
            }
        }
    }

    private func chooseProfile(tool: Tool, names: [String]) -> Int? {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Open this \(tool.title) link in which profile?"
        a.informativeText = "Several \(tool.title) profiles are running. Sign-in links finish in the profile you pick."
        let shown = Array(names.prefix(6))
        for n in shown { a.addButton(withTitle: n) }
        a.addButton(withTitle: "Cancel")
        let r = a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return r >= 0 && r < shown.count ? r : nil
    }

    func addProfile(_ tool: Tool) {
        guard let name = promptName(tool: tool) else { return }
        guard isValidName(name), name != "default" else {
            info("Invalid name", "Use only letters, digits, '-' and '_' (not \"default\").")
            return
        }
        let dir = NSHomeDirectory() + "/" + tool.prefix + name
        if fm.fileExists(atPath: dir), profiles[tool]?.contains(where: { $0.name == name }) == true {
            info("Profile \"\(name)\" already exists", "Open it from the menu.")
            return
        }
        let p = Profile(tool: tool, name: name, dir: dir)
        prepare(p)
        refresh()
        launch(p)
    }

    func createLauncher(_ p: Profile) {
        guard let app = p.tool.appURL else {
            info("\(p.tool.title) is not installed", "Could not find \(p.tool.title).")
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

            // Reuse the original app's icon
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
                "CFBundleVersion": "0.1.0",
                "LSUIElement": true,
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: bundle.path)

            NSWorkspace.shared.activateFileViewerSelecting([bundle])
        } catch {
            info("Could not create launcher", error.localizedDescription)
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
            info("Profile is running", "Quit \(p.tool.title) (\(p.name)) before deleting it.")
            return
        }
        guard confirm("Delete \(p.tool.title) profile \"\(p.name)\"?",
                      "The folder \(p.dir) and its launcher (if any) will be moved to the Trash.") else { return }
        do {
            try fm.trashItem(at: URL(fileURLWithPath: p.dir), resultingItemURL: nil)
            if fm.fileExists(atPath: p.launcherURL.path) {
                try? fm.trashItem(at: p.launcherURL, resultingItemURL: nil)
            }
        } catch {
            info("Could not delete", error.localizedDescription)
        }
        refresh()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            info("Could not change setting", error.localizedDescription)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Dialogs

    private func promptName(tool: Tool) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "New \(tool.title) profile"
        a.informativeText = "Choose a name (letters, digits, '-' and '_'). The app opens right away so you can sign in.\nTip: close other \(tool.title) windows before signing in."
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        tf.placeholderString = "e.g. work"
        let box = NSView(frame: tf.frame)
        box.addSubview(tf)
        a.accessoryView = box
        a.addButton(withTitle: "Create & Open")
        a.addButton(withTitle: "Cancel")
        // Line the field up with the (system-sized) buttons so everything has the same width
        a.layout()
        let button = a.buttons[0].convert(a.buttons[0].bounds, to: nil)
        let container = box.convert(box.bounds, to: nil)
        tf.frame = NSRect(x: button.minX - container.minX, y: 0, width: button.width, height: tf.frame.height)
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
        a.addButton(withTitle: "Delete")
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }
}

// MARK: - UI
//
// Menu bar panel = the main interaction: launch a profile or add one.
// Settings window = everything else: open at login and per-profile management.
// The panel window itself is the Liquid Glass layer (macOS 26+); its content stays plain and
// menu-like, following Apple's guidance not to stack glass on glass.

struct MenuContent: View {
    @ObservedObject var store: ProfileStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Tool.allCases) { tool in
                ToolSection(store: store, tool: tool)
                    .padding(.bottom, 8)
            }
            Divider()
                .padding(.bottom, 8)
            footer
        }
        .padding(12)
        .frame(width: 220)
        // ⌘R refreshes without a visible button (the list also refreshes on open and every 5s)
        .background(Button("") { store.refresh() }.keyboardShortcut("r").hidden())
        .onAppear { store.refresh() }
    }

    private var footer: some View {
        HStack {
            FooterButton(title: "Quit", systemImage: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .help("Quit AI Desktop Launcher (⌘Q)")
            Spacer()
            SettingsButton {
                FooterLabel(title: "Settings", systemImage: "gearshape")
            }
            .buttonStyle(FooterButtonStyle())
            .help("Settings… (⌘,)")
        }
    }
}

/// Small capsule button with a resting fill, so it reads as clickable without hovering.
struct FooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FooterButtonBody(configuration: configuration)
    }

    private struct FooterButtonBody: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    Capsule().fill(Color.primary.opacity(
                        configuration.isPressed ? 0.16 : (hovering ? 0.11 : 0.06)))
                )
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

struct FooterLabel: View {
    let title: String
    let systemImage: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage).font(.system(size: 11, weight: .medium))
            Text(title).font(.system(size: 12))
        }
        .foregroundStyle(.primary.opacity(0.8))
    }
}

struct FooterButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { FooterLabel(title: title, systemImage: systemImage) }
            .buttonStyle(FooterButtonStyle())
    }
}

/// Opens the Settings window and brings it to the front (the app has no Dock icon).
struct SettingsButton<Label: View>: View {
    @ViewBuilder var label: Label

    var body: some View {
        if #available(macOS 14.0, *) {
            Modern(label: label)
        } else {
            Button {
                // Close the menu bar panel first; otherwise it stays open over the Settings window
                NSApp.keyWindow?.orderOut(nil)
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: { label }
            .keyboardShortcut(",")
        }
    }

    @available(macOS 14.0, *)
    private struct Modern: View {
        let label: Label
        @Environment(\.openSettings) private var openSettings
        var body: some View {
            Button {
                // Close the menu bar panel first; otherwise it stays open over the Settings window
                NSApp.keyWindow?.orderOut(nil)
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            } label: { label }
            .keyboardShortcut(",")
        }
    }
}

struct StatusDot: View {
    let running: Bool
    var body: some View {
        Circle()
            .fill(running ? Color.green : Color.clear)
            .overlay(Circle().strokeBorder(running ? Color.clear : Color.secondary.opacity(0.5), lineWidth: 1))
            .frame(width: 7, height: 7)
            .help(running ? "Running" : "Not running")
    }
}

struct ToolSection: View {
    @ObservedObject var store: ProfileStore
    let tool: Tool

    private var installed: Bool { tool.appURL != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(tool.title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                if !installed {
                    Text("· not installed")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button { store.addProfile(tool) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(!installed)
                .help("Add \(tool.title) Profile…")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            VStack(spacing: 0) {
                ForEach(store.profiles[tool] ?? []) { p in
                    ProfileRow(tool: tool, name: p.name, running: store.isRunning(p), enabled: installed) {
                        // Close the panel first so it doesn't pull focus back after the switch
                        NSApp.keyWindow?.orderOut(nil)
                        store.launch(p)
                    }
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .opacity(installed ? 1 : 0.45)
        }
    }
}

/// Large launch row: app icon (with a green dot when running), profile name, chevron on hover.
struct ProfileRow: View {
    let tool: Tool
    let name: String
    let running: Bool
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: tool.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 26, height: 26)
                .overlay(alignment: .bottomTrailing) {
                    if running {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                            .offset(x: 2, y: 2)
                    }
                }
            Text(name)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .opacity(hovering && enabled ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hovering && enabled ? Color.primary.opacity(0.08) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if enabled { action() } }
        .help(running ? "Switch to \(tool.title) (\(name))" : "Open \(tool.title) (\(name))")
    }
}

// MARK: - Settings window

struct SettingsView: View {
    @ObservedObject var store: ProfileStore

    var body: some View {
        TabView {
            GeneralSettings(store: store)
                .tabItem { Label("General", systemImage: "gearshape") }
            ProfilesSettings(store: store)
                .tabItem { Label("Profiles", systemImage: "person.2") }
        }
        .frame(width: 520, height: 420)
        .onAppear { store.refresh() }
    }
}

struct GeneralSettings: View {
    @ObservedObject var store: ProfileStore

    var body: some View {
        Form {
            Section {
                Toggle("Open at Login", isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                ))
            }
            Section {
                Toggle("Send sign-in links to the right profile", isOn: $store.routeLinks)
            } footer: {
                Text("Handles claude:// and codex:// links (such as magic-link sign-in) and opens each in the profile that is signing in, instead of always the default one.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Version",
                               value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                Link("GitHub repository",
                     destination: URL(string: "https://github.com/phuongbv00/ai-desktop-launcher")!)
            }
        }
        .formStyle(.grouped)
    }
}

struct ProfilesSettings: View {
    @ObservedObject var store: ProfileStore

    var body: some View {
        Form {
            ForEach(Tool.allCases) { tool in
                Section {
                    ForEach(store.profiles[tool] ?? []) { p in
                        HStack(spacing: 10) {
                            StatusDot(running: store.isRunning(p))
                            Text(p.name)
                            Spacer()
                            Button { store.createLauncher(p) } label: { Image(systemName: "dock.rectangle") }
                                .help("Create Dock Launcher")
                            Button { store.revealData(p) } label: { Image(systemName: "folder") }
                                .help("Show Data Folder")
                            if tool == .codex {
                                Button { store.copyCLI(p) } label: { Image(systemName: "terminal") }
                                    .help("Copy Codex CLI Command")
                            }
                            Button(role: .destructive) { store.delete(p) } label: { Image(systemName: "trash") }
                                .help(p.isDefault ? "The default profile cannot be deleted" : "Delete Profile…")
                                .disabled(p.isDefault)
                        }
                        .buttonStyle(.borderless)
                        .disabled(tool.appURL == nil)
                    }
                } header: {
                    HStack {
                        Text(tool.appURL == nil ? "\(tool.title) — not installed" : tool.title)
                        Spacer()
                        Button("Add Profile…") { store.addProfile(tool) }
                            .disabled(tool.appURL == nil)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Menu bar icon (template image: macOS tints it for light/dark menu bars)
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

/// Receives the URLs this app handles (see Info.plist) and routes them to a profile.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls { ProfileStore.shared.route(url) }
        }
    }
}

@main
struct AIDesktopLauncherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var store = ProfileStore.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: store)
        } label: {
            Image(nsImage: menuBarImage())
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: store)
        }
    }
}

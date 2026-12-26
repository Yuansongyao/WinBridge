import AppKit
import UniformTypeIdentifiers

/// Build next to the running app. The only operation on the current bundle is a final atomic swap.
struct SourceUpdate {
    let app: URL
    let installed: InstalledLauncher
    let package: SourcePackage
    let entry: Entry

    init(app: URL, archive: URL, version: GitHub.SourceVersion?, library: Library = .local, template: Bundle = .main) throws {
        let old = try InstalledLauncher(app, library: library)
        guard old.kind != "EXE", old.identifier.hasPrefix("local.winbridge.app.\(old.job.id)"),
              (try? files.destinationOfSymbolicLink(atPath: app.path)) == nil else {
            throw BridgeError("这个应用需要原发布者的更新包。")
        }
        try old.validateStart(app)
        let package = SourcePackage()
        let report = try package.read(archive, library: library, template: template)
        if let version {
            guard let hint = report.github, hint.revision == version.revision,
                  version.repository.lowercased().hasSuffix("/" + hint.name.lowercased()) else {
                throw BridgeError("源码 ZIP 的仓库名或提交编号不匹配。")
            }
            package.repository = version.repository
            package.origin = GitHubHint(name: hint.name, revision: hint.revision, ref: version.ref)
        }
        let chosen: Entry?
        if let path = Bundle(url: app)?.object(forInfoDictionaryKey: "WinBridgePairedEntry") as? String {
            guard report.blocker == nil, let prior = report.entries.first(where: { $0.projectPath == path && $0.reason.isEmpty }) else {
                throw BridgeError("新版缺少原先配对的启动文件，或该文件已无法适配。请重新配对，原应用已保留。")
            }
            chosen = prior
        } else { chosen = report.automatic }
        guard let candidate = chosen, !candidate.windows, candidate.kind == old.kind else {
            throw BridgeError("无法确认新版使用相同类型的唯一入口。\(report.explanation)")
        }
        guard candidate.gui == (Bundle(url: app)?.object(forInfoDictionaryKey: "WinBridgeWindow") as? String == "application") else {
            throw BridgeError("新版的窗口类型不同。请用小桥单独导入，原应用已保留。")
        }
        self.app = app
        self.installed = old
        self.package = package
        self.entry = candidate
    }

    func install(template: Bundle = .main) throws -> URL {
        let folder = app.deletingLastPathComponent().appendingPathComponent("旧版本-" + UUID().uuidString.prefix(8))
        let library = Library(root: installed.job.library.root, output: folder)
        let next = Workspace(library)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { _ = rmdir(folder.path) }
        let built = try next.buildSource(package, entry: entry, name: app.baseName, template: template)
        let launcher = try InstalledLauncher(built, library: library)
        try launcher.validateStart(built)
        guard launcher.job.id == next.id, launcher.kind == installed.kind, built.lastPathComponent == app.lastPathComponent else {
            throw BridgeError("新版入口不匹配，没有切换版本。")
        }
        // Carry over only the app's own profile. A new program must be granted external folders again.
        for local in [false, true] {
            let current = try installed.job.dataFolder(local, windows: false)
            let target = try next.dataFolder(local, windows: false)
            for item in try files.contentsOfDirectory(at: current, includingPropertiesForKeys: nil) {
                guard item.inside(current), (try? files.destinationOfSymbolicLink(atPath: item.path)) == nil else {
                    throw BridgeError("配置目录含有外部链接，已保留当前版本。")
                }
                try files.copyItem(at: item, to: target.appendingPathComponent(item.lastPathComponent))
            }
        }
        try installed.validateStart(app)
        guard renamex_np(app.path, built.path, UInt32(RENAME_SWAP)) == 0 else {
            throw BridgeError("当前磁盘不支持安全切换，或应用不可写。原版本未替换。")
        }
        return built
    }
}

@MainActor
final class SourceUpdateMenu: NSObject {
    private let hint: GitHubHint?
    private let prefs = UserDefaults.standard
    private var timer: Timer?
    private var busy = false
    private var switched = false
    private(set) var installing = false
    private let toggle = NSMenuItem(title: "自动检查 GitHub 源码更新", action: nil, keyEquivalent: "")
    private let check = NSMenuItem(title: "检查 GitHub 源码更新…", action: nil, keyEquivalent: "")
    private let local = NSMenuItem(title: "从新版源码 ZIP 更新…", action: nil, keyEquivalent: "")

    init(menu: NSMenu, event: String) {
        let info = Bundle.main.infoDictionary ?? [:]
        if let name = info["WinBridgeSourceName"] as? String, let ref = info["WinBridgeSourceRef"] as? String,
           let revision = info["WinBridgeSourceRevision"] as? String {
            hint = GitHubHint(name: name, revision: revision, ref: ref)
        } else { hint = nil }
        super.init()
        local.target = self
        local.action = #selector(choose)
        menu.addItem(local)
        guard hint != nil else { return }
        check.target = self
        check.action = #selector(manual)
        toggle.target = self
        toggle.action = #selector(changeAutomatic)
        menu.addItem(check)
        menu.addItem(toggle)
        toggle.state = prefs.bool(forKey: "sourceAutoCheck") ? .on : .off
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(background(_:)), name: Notification.Name(event), object: nil)
        schedule()
    }

    private func prompt(_ title: String, _ detail: String, action: String? = nil) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action == nil ? "知道了" : "取消")
        if let action { alert.addButton(withTitle: action) }
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func schedule() {
        timer?.invalidate()
        guard toggle.state == .on else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 86400, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.run(automatic: true) }
        }
        run(automatic: true)
    }

    @objc private func changeAutomatic() {
        guard !busy else { return }
        if toggle.state == .off && !prompt("在打开时检查源码更新？", "每天最多一次，向 GitHub 发送公开项目名和提交编号。下载和构建前需要你确认。", action: "开启") { return }
        toggle.state = toggle.state == .on ? .off : .on
        prefs.set(toggle.state == .on, forKey: "sourceAutoCheck")
        schedule()
    }

    @objc private func background(_ sender: Notification) { run(automatic: true) }
    @objc private func manual() { run(automatic: false) }
    @objc private func choose() {
        guard !busy else { return }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.message = "选择这款应用新版本的源码 ZIP。请先保存当前工作。"
        if panel.runModal() == .OK, let url = panel.url { run(automatic: false, archive: url) }
    }

    private func run(automatic: Bool, archive: URL? = nil) {
        guard !busy else { return }
        if switched {
            if !automatic { _ = prompt("已切换到新版", "请先退出并重新打开应用。") }
            return
        }
        if automatic {
            guard toggle.state == .on, Date().timeIntervalSince(prefs.object(forKey: "lastSourceCheck") as? Date ?? .distantPast) >= 86400 else { return }
        }
        busy = true
        local.title = "正在检查新版源码…"
        Task {
            defer { busy = false; installing = false; local.title = "从新版源码 ZIP 更新…" }
            var reportFailure = !automatic
            do {
                let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try files.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                defer { try? files.removeItem(at: temp) }
                let url: URL
                var version: GitHub.SourceVersion?
                if let archive { url = archive }
                else if let hint {
                    let known = Bundle.main.object(forInfoDictionaryKey: "WinBridgeRepository") as? String
                    if known == nil && !automatic && !prompt("在 GitHub 查询这个项目？", "只发送 \(hint.name) 和提交编号。不会上传本机文件。", action: "查询") { return }
                    prefs.set(Date(), forKey: "lastSourceCheck")
                    let repo: String
                    if let known { repo = known }
                    else { repo = try await GitHub.repository(hint) }
                    guard let latest = try await GitHub.newerSource(hint, repository: repo) else {
                        if !automatic { _ = prompt("没有找到更新的源码", repo) }
                        return
                    }
                    guard prompt("找到新版本，下载源码？", "\(repo)\n\(latest.ref) · \(latest.revision.prefix(12))\n请核对发布者。只下载源码，不下载 Windows 安装包。", action: "下载并检查") else { return }
                    reportFailure = true
                    version = latest
                    url = try await latest.download(to: temp)
                } else { return }
                let app = Bundle.main.bundleURL
                let selected = version
                let update = try await Task.detached { try SourceUpdate(app: app, archive: url, version: selected) }.value
                let entry = update.entry
                guard prompt("信任新版并替换本机应用？", "\(url.lastPathComponent)\n入口 \(entry.path)\n\(entry.clientDetails ?? "")\n请先保存工作。构建会运行项目代码。保留旧版和独立配置副本，外部目录须重新授权。", action: "构建并更新") else { return }
                local.title = "正在构建新版，暂勿退出…"
                installing = true
                let old = try await Task.detached { try update.install() }.value
                switched = true
                timer?.invalidate()
                if toggle.state == .on, version != nil,
                   let next = try? InstalledLauncher(app), let newPrefs = UserDefaults(suiteName: next.identifier) {
                    newPrefs.set(true, forKey: "sourceAutoCheck")
                    newPrefs.set(Date(), forKey: "lastSourceCheck")
                }
                _ = prompt("已经切换到新版", "请退出并重新打开应用。若新版有问题，旧版仍可从这里启动。\n\(old.path)")
            } catch {
                if reportFailure { _ = prompt("未更新，原应用保留", error.localizedDescription) }
            }
        }
    }
}

import AppKit
import Sparkle

@MainActor
final class MacUpdates: NSObject, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController?
    private var sourceMenu: SourceUpdateMenu?
    var installing: Bool { sourceMenu?.installing == true }
    let event = "local.winbridge.update." + UUID().uuidString

    func add(to menu: NSMenu) {
        if Bundle.main.object(forInfoDictionaryKey: "WinBridgeID") != nil,
           Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") == nil {
            sourceMenu = SourceUpdateMenu(menu: menu, event: event)
            return
        }
        let item = menu.addItem(withTitle: "检查 Mac 更新…", action: #selector(check), keyEquivalent: "")
        item.target = self
        if controller == nil, let info = Bundle.main.infoDictionary,
           let url = info["SUFeedURL"] as? String, let key = info["SUPublicEDKey"] as? String,
           MacUpdate.valid(feed: url, key: key) {
            controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(backgroundCheck),
                                                                name: Notification.Name(event), object: nil)
        }
        if let updater = controller?.updater {
            let toggle = menu.addItem(withTitle: "自动检查 Mac 更新", action: #selector(toggleUpdates), keyEquivalent: "")
            toggle.target = self
            toggle.state = updater.automaticallyChecksForUpdates ? .on : .off
        }
    }

    @objc private func backgroundCheck(_ note: Notification) {
        guard let updater = controller?.updater, updater.automaticallyChecksForUpdates,
              !updater.sessionInProgress else { return }
        updater.checkForUpdatesInBackground()
    }

    @objc private func check() {
        if let controller { controller.checkForUpdates(nil); return }
        let alert = NSAlert()
        alert.messageText = "尚未配置 Mac 更新源"
        alert.informativeText = "发布者需要提供 Mac 版的更新清单和签名公钥。小桥不会从 Windows 安装包更新这个应用。"
        alert.runModal()
    }

    @objc private func toggleUpdates(_ sender: NSMenuItem) {
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates.toggle()
        sender.state = updater.automaticallyChecksForUpdates ? .on : .off
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate updateItem: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        guard updateItem.signingValidationStatus == .succeeded else {
            throw BridgeError("Mac 更新清单签名未通过，已停止。")
        }
        guard updateItem.isMacOsUpdate, let url = updateItem.fileURL, MacUpdate.accepts(url) else {
            throw BridgeError("更新文件不符合 Mac 包要求，已停止。")
        }
    }
}

/// Handles only the application the user opened. The menu never accepts commands from web content.
@MainActor
final class MacClient: NSObject {
    let job: Workspace
    let name: String
    let background: String?
    private var item: NSStatusItem?
    private var config: URL?
    private var scoped = false
    private var worker: Process?
    private var scheduler: NSBackgroundActivityScheduler?
    private var restart = false
    private var lastStatus = "后台未启动"
    private let key: String

    init(_ job: Workspace, name: String, background: String?) {
        self.job = job
        self.name = name
        self.background = background
        key = "configFolder-" + job.id.uuidString
    }

    func start(updates: MacUpdates) {
        if let data = UserDefaults.standard.data(forKey: key) {
            do {
                var stale = false
                let dir = try URL(resolvingBookmarkData: data, options: [.withoutUI, .withSecurityScope],
                                  relativeTo: nil, bookmarkDataIsStale: &stale)
                try access(dir, renew: stale)
            } catch {
                let alert = NSAlert()
                alert.messageText = "原配置目录不可用"
                alert.informativeText = "请重新授权，或改回本应用的独立配置目录。"
                alert.addButton(withTitle: "重新选择")
                alert.addButton(withTitle: "恢复独立目录")
                if alert.runModal() == .alertSecondButtonReturn { reset() } else { choose() }
            }
        }
        let icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        icon.button?.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: name)
        icon.button?.toolTip = name
        let menu = NSMenu()
        menu.addItem(withTitle: name, action: nil, keyEquivalent: "")
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add("选择配置文件夹…", #selector(choose))
        add("打开配置文件夹", #selector(reveal))
        add("复制配置路径", #selector(copyPath))
        add("恢复独立配置目录", #selector(reset))
        if background != nil {
            menu.addItem(.separator())
            add("查看后台状态", #selector(report))
            add("启动或重启后台", #selector(relaunch))
            add("停止后台", #selector(stopWorker))
            add("在打开期间定期运行", #selector(toggleSchedule))
        }
        menu.addItem(.separator())
        updates.add(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 " + name, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        icon.menu = menu
        item = icon
    }

    func selectedConfig() throws -> URL? {
        if config == nil && UserDefaults.standard.data(forKey: key) != nil {
            throw BridgeError("配置目录需要重新授权。请在菜单栏中选择可用的文件夹。")
        }
        return config
    }

    private func access(_ dir: URL, renew: Bool) throws {
        let active = dir.startAccessingSecurityScopedResource()
        do {
            let target = try job.checkShare(dir)
            guard files.isReadableFile(atPath: target.path), files.isWritableFile(atPath: target.path) else {
                throw BridgeError("macOS 未允许读写此目录，或目录为只读。")
            }
            if renew {
                let data = try dir.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
                UserDefaults.standard.set(data, forKey: key)
            }
            if scoped { config?.stopAccessingSecurityScopedResource() }
            config = dir
            scoped = active
        } catch {
            if active { dir.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    @objc private func choose() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.directoryURL = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "允许读写"
        panel.message = "「\(name)」将使用此文件夹读写配置。请仅选择具体应用的数据目录。原文件可能被修改，请先备份。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try access(url, renew: true)
            show("目录已保存", "请重新打开应用，让主程序使用所选目录。")
        } catch { show("未更换目录", error.localizedDescription) }
    }

    private func folder() throws -> URL {
        if let config = try selectedConfig() { return config }
        return try job.dataFolder(false, windows: false)
    }

    @objc private func reveal() {
        do { _ = NSWorkspace.shared.open(try folder()) }
        catch { show("无法打开", error.localizedDescription) }
    }

    @objc private func copyPath() {
        do {
            let path = try folder().path
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        } catch { show("无法复制", error.localizedDescription) }
    }

    @objc private func reset() {
        UserDefaults.standard.removeObject(forKey: key)
        if scoped { config?.stopAccessingSecurityScopedResource() }
        config = nil
        scoped = false
        show("已取消配置目录映射", "原文件保留。请退出并重新打开程序。")
    }

    private func confirmWorker() -> Bool {
        guard let background else { return false }
        let alert = NSAlert()
        alert.messageText = "运行这个应用的后台脚本？"
        alert.informativeText = "\(background)\n\n脚本将以当前用户身份运行，可以访问文件与网络。请确认你信任项目。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "运行")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc private func report() {
        let status = worker?.isRunning == true ? "运行中 · 进程 \(worker!.processIdentifier)" : lastStatus
        show(status, "后台文件 \(background ?? "")\n输出保存在应用数据目录的「后台记录.txt」。")
    }

    @objc private func relaunch() {
        guard confirmWorker() else { return }
        if let worker, worker.isRunning { restart = true; worker.terminate() }
        else { runWorker() }
    }

    @objc private func stopWorker() {
        restart = false
        if let worker, worker.isRunning { worker.terminate() }
    }

    private func runWorker() {
        guard let background, worker?.isRunning != true else { return }
        do {
            let kind = background.hasSuffix(".py") ? "Python" : "Shell"
            let process = try job.script(kind: kind, path: background, config: selectedConfig(), nativeClient: true)
            let fd = open(job.home.appendingPathComponent("后台记录.txt").path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw BridgeError("无法写入后台记录。") }
            let log = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = log
            process.standardError = log
            process.terminationHandler = { [weak self] ended in
                Task { @MainActor in
                    guard let self, self.worker === ended else { return }
                    self.worker = nil
                    self.lastStatus = "后台已退出 · 状态 \(ended.terminationStatus)"
                    if self.restart { self.restart = false; self.runWorker() }
                }
            }
            try process.run()
            worker = process
        } catch { show("无法启动后台", error.localizedDescription) }
    }

    @objc private func toggleSchedule(_ sender: NSMenuItem) {
        if let scheduler {
            scheduler.invalidate()
            self.scheduler = nil
            sender.state = .off
        } else if confirmWorker() {
            let schedule = NSBackgroundActivityScheduler(identifier: "local.winbridge.\(job.id).background")
            schedule.interval = 900
            schedule.repeats = true
            schedule.schedule { [weak self] finished in
                Task { @MainActor in self?.runWorker(); finished(.finished) }
            }
            scheduler = schedule
            sender.state = .on
            show("已启用后台任务", "约每 15 分钟执行一次。macOS 决定实际时间。退出本应用后停止。")
        }
    }

    func stop() {
        scheduler?.invalidate()
        stopWorker()
        if scoped { config?.stopAccessingSecurityScopedResource() }
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }

    private func show(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

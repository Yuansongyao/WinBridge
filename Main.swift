import SwiftUI
import AppKit
import Combine

@main
@MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = BridgeModel()
    private var window: NSWindow?
    private var console: Console?
    private var clientStatus: AnyCancellable?
    private var macClient: MacClient?
    private let updates = MacUpdates()
    private let info = Bundle.main.infoDictionary ?? [:]

    static func main() {
        let app = NSApplication.shared
        let delegate = Application()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let key = info["WinBridgeID"] as? String {
            guard let id = UUID(uuidString: key), let path = info["WinBridgeProgram"] as? String else {
                errorPanel("启动器信息损坏。请重新生成应用。", workspace: nil)
                return
            }
            let job = Workspace(id: id)
            let kind = info["WinBridgeKind"] as? String ?? "EXE"
            if kind == "EXE" { run(job, path: path) }
            else {
                if kind == "Python" {
                    do { try job.restorePython(from: .main) }
                    catch { errorPanel(error.localizedDescription, workspace: job); return }
                }
                let client = MacClient(job, name: info["CFBundleName"] as? String ?? kind,
                                       background: info["WinBridgeBackground"] as? String)
                macClient = client
                client.start(updates: updates)
                openSource(job, path: path, kind: kind)
            }
            return
        }
        configureMenu()
        let view = NSHostingController(rootView: BridgeWindow(model: model))
        let main = NSWindow(contentViewController: view)
        main.title = "Win小桥"
        main.styleMask = [.titled, .closable, .miniaturizable]
        main.isReleasedWhenClosed = false
        main.delegate = self
        main.center()
        main.makeKeyAndOrderFront(nil)
        self.window = main
        NSApp.activate(ignoringOtherApps: true)
        model.restore()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard info["WinBridgeID"] == nil else { return }
        model.receive(urls)
        window?.makeKeyAndOrderFront(nil)
    }

    private func openSource(_ job: Workspace, path: String, kind: String) {
        do {
            configureMenu()
            let main = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 550),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                backing: .buffered, defer: false)
            if kind == "HTML" {
                main.contentView = try job.displayHTML(path)
            } else {
                let process = try job.script(kind: kind, path: path, config: macClient?.selectedConfig(),
                                             nativeClient: info["WinBridgeMacClient"] as? String == "1")
                if info["SUFeedURL"] != nil || info["WinBridgeSourceRevision"] != nil {
                    process.environment?["WINBRIDGE_UPDATE_EVENT"] = updates.event
                }
                let session = try Console(process)
                console = session
                main.contentView = NSHostingView(rootView: ConsoleView(session: session))
            }
            main.title = info["CFBundleName"] as? String ?? kind
            main.isReleasedWhenClosed = false
            window = main
            main.center()
            if info["WinBridgeWindow"] as? String == "application", let console {
                clientStatus = console.$status.compactMap { $0 }.receive(on: RunLoop.main).sink { [weak self] code in
                    if code == 0 { NSApp.terminate(nil) } else { self?.showOutput() }
                }
            } else { showOutput() }
        } catch { errorPanel(error.localizedDescription, workspace: job) }
    }

    @objc private func showOutput() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        macClient?.stop()
        console?.stop()
    }

    private func run(_ workspace: Workspace, path: String) {
        let browser = info["WinBridgeWebView2"] as? String
        Task {
            do {
                let exitCode = try await Task.detached { try workspace.launch(relative: path, browser: browser) }.value
                if exitCode != 0 {
                    errorPanel("程序返回错误码 \(exitCode)。可能缺少配套文件或不兼容。请查看运行记录。", workspace: workspace)
                } else { NSApp.terminate(nil) }
            } catch { errorPanel(error.localizedDescription, workspace: workspace) }
        }
    }

    private func errorPanel(_ detail: String, workspace: Workspace?) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        let name = info["CFBundleName"] as? String ?? "应用"
        alert.messageText = "「\(name)」未正常运行"
        alert.informativeText = detail
        alert.addButton(withTitle: "关闭")
        if let space = workspace, FileManager.default.fileExists(atPath: space.home.path) {
            alert.addButton(withTitle: "查看软件目录")
        }
        if alert.runModal() == .alertSecondButtonReturn, let space = workspace {
            NSWorkspace.shared.open(space.home)
        }
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { window != nil }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if updates.installing { return .terminateCancel }
        if window != nil && !model.acceptsFile {
            let panel = NSAlert()
            panel.messageText = "放弃这次生成？"
            panel.informativeText = "退出后需要重新开始。已经写入的软件数据会保留，安装程序可能继续运行。"
            panel.addButton(withTitle: "继续生成")
            panel.addButton(withTitle: "退出")
            return panel.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
        }
        return .terminateNow
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }

    private func configureMenu() {
        let menu = NSMenu()
        let app = NSMenu()
        let name = info["CFBundleName"] as? String ?? "Win小桥"
        app.addItem(withTitle: "关于 " + name, action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        if macClient == nil { updates.add(to: app) }
        app.addItem(.separator())
        app.addItem(withTitle: "退出 " + name, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "文件")
        if info["WinBridgeID"] == nil {
            file.addItem(withTitle: "选择软件…", action: #selector(pickFile), keyEquivalent: "o").target = self
        } else if info["WinBridgeWindow"] as? String == "application" {
            file.addItem(withTitle: "显示运行信息", action: #selector(showOutput), keyEquivalent: "i").target = self
        }
        file.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenu(title: "编辑")
        for (name, selector, key) in [("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        for contents in [app, file, edit] {
            let item = NSMenuItem()
            item.submenu = contents
            menu.addItem(item)
        }
        NSApp.mainMenu = menu
    }

    @objc private func pickFile() { model.selectFile() }
}

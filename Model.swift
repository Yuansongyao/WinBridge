import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class BridgeModel: ObservableObject {
    enum Stage {
        case empty, batch([BatchItem]), project(SourceReport), checked(SourceReport), release(SourceReport, WindowsRelease)
        case waiting(URL), paired(PairReview, checkOnly: Bool)
        case review(WindowsFile), working(String), installing, choose, done(URL), manage(URL, InstalledLauncher), failure(String)
    }
    @Published var stage: Stage = .empty
    @Published var installMode = false
    @Published var inspectOnly = false
    @Published var searchGitHub = UserDefaults.standard.bool(forKey: "searchPublicGitHub") {
        didSet { UserDefaults.standard.set(searchGitHub, forKey: "searchPublicGitHub") }
    }
    @Published var asset: ReleaseFile?
    @Published var lookupNote = ""
    @Published var includeFolder = false
    @Published var title = ""
    @Published var choices = [URL]()
    @Published var picked: URL?
    @Published var installerStatus: Int32?
    @Published var notice: String?
    @Published var workspace = Workspace()
    @Published var ready = Library.local.ready
    @Published var selected: Entry?
    @Published var installedFrom = ""
    @Published var previousEntry: String?
    @Published var windowsApp = false
    @Published var acceptedPair = false
    @Published var usePairIcon = false
    @Published var pairReport: URL?
    private var package: SourcePackage?
    private var pending: [[URL]] = []
    private var existing: Set<URL> = []

    var acceptsFile: Bool {
        switch stage {
        case .empty, .waiting, .batch, .project, .checked, .paired, .release, .review, .done, .manage, .failure: return true
        default: return false
        }
    }

    func restore() {
        guard !ready else { return }
        stage = .working("正在准备兼容组件")
        Task {
            do {
                try await Task.detached { try Library.local.prepareRuntime() }.value
                ready = true
                stage = .empty
                for group in pending { receive(group) }
                pending.removeAll()
            } catch { stage = .failure(error.localizedDescription) }
        }
    }

    func selectFile() {
        guard acceptsFile else { return }
        let panel = NSOpenPanel()
        if case .waiting(let first) = stage {
            let wanted = first.pathExtension.lowercased() == "zip" ? "exe" : "zip"
            panel.message = "请为「\(first.lastPathComponent)」选择同一版本的" + (wanted == "exe" ? " EXE 主程序。" : "源码 ZIP。")
            panel.allowedContentTypes = [UTType(filenameExtension: wanted)!]
            panel.allowsMultipleSelection = false
        } else {
            panel.message = "可以分两次选择同款软件的 EXE 和源码 ZIP，也可以一次选中两个文件。"
            panel.allowedContentTypes = (inspectOnly ? ["zip", "exe"] : ["zip", "exe", "msi"]).compactMap { UTType(filenameExtension: $0) }
            panel.allowsMultipleSelection = true
        }
        if panel.runModal() == .OK { receive(panel.urls) }
    }

    func chooseLauncher() {
        guard acceptsFile, !inspectOnly else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = Library.local.output
        panel.message = "选择小桥生成的应用。可以修复 Windows 主程序，或设置 Mac 共享文件夹。"
        panel.allowedContentTypes = [.applicationBundle]
        if panel.runModal() == .OK, let app = panel.url { receive([app]) }
    }

    func drop(_ providers: [NSItemProvider]) -> Bool {
        guard (acceptsFile || !ready), !providers.isEmpty else { return false }
        Task {
            var urls: [URL] = []
            for provider in providers {
                let data: Data? = await withCheckedContinuation { continuation in
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                        continuation.resume(returning: data)
                    }
                }
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                    notice = "没有读到本地文件。请点「选择文件」从访达导入。"
                    return
                }
                urls.append(url)
            }
            receive(urls)
        }
        return true
    }

    func receive(_ urls: [URL]) {
        if !ready { pending.append(urls); return }
        guard acceptsFile else { notice = "请先完成当前操作。"; return }
        lookupNote = ""
        if case .waiting(let first) = stage {
            guard let pair = PairReview.filesForPair([first] + urls) else {
                let wanted = first.pathExtension.lowercased() == "zip" ? "EXE 主程序" : "源码 ZIP"
                notice = "已保留「\(first.lastPathComponent)」。请再拖入一个对应的 \(wanted)。如需换掉第一个文件，请点「重新选择」。"
                return
            }
            inspectPair(archive: pair.archive, exe: pair.exe, first: first)
            return
        }
        if let pair = PairReview.filesForPair(urls) {
            inspectPair(archive: pair.archive, exe: pair.exe)
            return
        }
        if urls.count == 1, let file = urls.first, file.isFileURL,
           ["zip", "exe"].contains(file.pathExtension.lowercased()) {
            reset()
            stage = .waiting(file)
            return
        }
        if inspectOnly && urls.contains(where: { $0.pathExtension.lowercased() != "zip" }) {
            notice = "只检查模式支持多个 ZIP，或一个 EXE 加一个源码 ZIP。未安装文件。"
            return
        }
        if urls.count > 1 && urls.allSatisfy({ $0.isFileURL && $0.pathExtension.lowercased() == "zip" }) {
            package = nil
            installBatch(urls)
            return
        }
        guard urls.count == 1, let url = urls.first, url.isFileURL else {
            notice = "请拖入一个 EXE 和一个源码 ZIP，或一批 ZIP。单独的 Windows 软件请逐个处理。"
            return
        }
        processSingle(url)
    }

    func processSingle(_ url: URL) {
        guard acceptsFile, url.isFileURL, !inspectOnly || url.pathExtension.lowercased() == "zip" else { return }
        installedFrom = ""
        pairReport = nil
        previousEntry = nil
        windowsApp = false
        existing = []
        installerStatus = nil
        package = nil
        if url.pathExtension.lowercased() == "app" {
            do {
                let launcher = try InstalledLauncher(url)
                workspace = launcher.job
                previousEntry = launcher.original
                windowsApp = launcher.kind == "EXE"
                installedFrom = launcher.kind + " · " + launcher.original
                stage = .manage(url, launcher)
            } catch { notice = error.localizedDescription }
            return
        }
        if url.pathExtension.lowercased() == "zip" {
            inspectZip(url)
            return
        }
        do {
            let file = try WindowsFile(url)
            installMode = file.looksLikeSetup
            includeFolder = false
            title = file.url.baseName
            stage = .review(file)
        } catch { notice = error.localizedDescription }
    }

    private func inspectPair(archive: URL, exe: URL, first: URL? = nil) {
        let zip = SourcePackage()
        let checking = inspectOnly
        package = nil
        acceptedPair = false
        usePairIcon = false
        pairReport = nil
        previousEntry = nil
        windowsApp = false
        stage = .working("正在本机核对 EXE 和源码，未运行程序")
        Task {
            do {
                let pair = try await Task.detached { try zip.reviewPair(archive: archive, exe: exe) }.value
                if !checking { package = zip }
                selected = pair.recommended
                title = pair.metadata.sourceName
                usePairIcon = pair.matched && pair.icon != nil
                stage = .paired(pair, checkOnly: checking)
            } catch {
                stage = first.map(Stage.waiting) ?? .empty
                notice = error.localizedDescription
            }
        }
    }

    func sourceOnly() {
        guard case .paired(let pair, false) = stage, !inspectOnly, pair.source.blocker == nil,
              !pair.candidates.isEmpty, package != nil else { return }
        let report = SourceReport(name: pair.source.name, summary: pair.source.summary,
                                  entries: pair.candidates, blocker: nil, github: pair.source.github)
        selected = report.automatic ?? report.entries.first
        title = report.name
        stage = .project(report)
    }

    private func installBatch(_ urls: [URL]) {
        let checking = inspectOnly
        let online = searchGitHub && !checking
        stage = .working("准备处理 \(urls.count) 个 ZIP")
        Task {
            var items: [BatchItem] = []
            for (index, url) in urls.enumerated() {
                stage = .working("正在处理 \(index + 1) / \(urls.count) · \(url.lastPathComponent)")
                let item = await Task.detached { await BatchItem.process(url, inspectOnly: checking, github: online) }.value
                items.append(item)
            }
            stage = .batch(items)
        }
    }

    private func inspectZip(_ url: URL, downloaded: Bool = false) {
        let zip = SourcePackage()
        stage = .working("正在识别 ZIP 中的软件")
        Task {
            do {
                let contents = try await Task.detached { try zip.read(url) }.value
                let report = downloaded ? contents.windowsFiles : contents
                if inspectOnly || report.blocker != nil {
                    stage = .checked(report)
                    return
                }
                package = zip
                if !downloaded, searchGitHub, report.automatic?.nativeClient != true, let hint = report.github {
                    stage = .working("正在核对 GitHub 仓库和 Windows 版本")
                    do {
                        let release = try await GitHub.lookup(hint)
                        asset = release.assets.first
                        stage = .release(report, release)
                        return
                    } catch { lookupNote = error.localizedDescription }
                }
                useLocal(report)
            } catch {
                stage = .empty
                notice = error.localizedDescription
            }
        }
    }

    func useLocal(_ report: SourceReport) {
        selected = report.entries.first
        title = report.name
        if report.entries.allSatisfy({ !$0.reason.isEmpty }) {
            package = nil
            stage = .checked(report)
        } else if let automatic = report.automatic, !automatic.needsApproval {
            installEntry(automatic)
        } else {
            stage = .project(report)
        }
    }

    func download(_ report: SourceReport, _ release: WindowsRelease) {
        guard let asset, let package, !inspectOnly else { return }
        stage = .working("正在下载并核对 Windows 发布文件")
        Task {
            do {
                let url = try await release.download(asset, to: package.folder)
                if url.pathExtension.lowercased() == "zip" {
                    inspectZip(url, downloaded: true)
                } else {
                    let file = try WindowsFile(url)
                    installMode = file.looksLikeSetup
                    includeFolder = false
                    title = report.name
                    stage = .review(file)
                }
            } catch {
                stage = .release(report, release)
                notice = error.localizedDescription
            }
        }
    }

    func installEntry(_ entry: Entry) {
        guard !inspectOnly, let zip = package, entry.reason.isEmpty else { return }
        var review: PairReview?
        if case .paired(let pair, let checking) = stage {
            guard !checking, pair.blocker == nil, pair.candidates.contains(entry), !entry.windows,
                  pair.matched || acceptedPair else { return }
            review = pair
        }
        if entry.windows {
            do {
                let file = try WindowsFile(zip.source.appendingPathComponent(entry.path))
                installMode = file.looksLikeSetup
                includeFolder = !installMode
                if installMode { stage = .review(file) }
                else { begin(file) }
            } catch { notice = error.localizedDescription; stage = .empty }
            return
        }
        let job = Workspace()
        workspace = job
        let name = title
        let confirmed = review
        let copyIcon = confirmed != nil && usePairIcon
        installedFrom = entry.kind + (entry.webview ? " · WKWebView" : "") + " · " + (entry.path as NSString).lastPathComponent
        stage = .working("正在准备 \(entry.kind) 项目并安装应用")
        Task {
            do {
                let app = try await Task.detached {
                    try job.buildSource(zip, entry: entry, name: name, pair: confirmed, useIcon: copyIcon)
                }.value
                pairReport = confirmed == nil ? nil : job.home.appendingPathComponent("配对检查.txt")
                stage = .done(app)
            } catch { stage = .failure(error.localizedDescription) }
            package = nil
        }
    }

    func begin(_ file: WindowsFile) {
        guard !inspectOnly else { return }
        if file.isHelper { notice = "这是辅助或卸载程序，请选择完整安装包或主程序。"; return }
        let installation = installMode || file.looksLikeSetup
        let copyFolder = includeFolder
        let archiveRoot = package?.source
        let appName = title
        let job = Workspace()
        workspace = job
        windowsApp = true
        installerStatus = nil
        stage = .working(installation ? "正在准备安装环境" : "正在生成 Mac 应用")
        Task {
            do {
                try await Task.detached {
                    try job.library.prepareRuntime()
                    try job.prepare()
                }.value
                ready = true
                if installation {
                    existing = await Task.detached { Set(job.programs()) }.value
                    stage = .installing
                    let code = try await Task.detached { try job.install(file) }.value
                    guard workspace.id == job.id else { return }
                    installerStatus = code
                    if case .installing = stage { refresh() }
                } else {
                    let program = try await Task.detached {
                        try job.portable(file, folder: copyFolder, archiveRoot: archiveRoot)
                    }.value
                    choices = [program]
                    picked = program
                    title = appName
                    finish()
                }
            } catch {
                guard workspace.id == job.id else { return }
                stage = .failure(error.localizedDescription)
            }
        }
    }

    func refresh() {
        let job = workspace
        let ignore = existing
        stage = .working("正在查找安装好的程序")
        Task {
            choices = await Task.detached { job.programs().filter { !ignore.contains($0) } }.value
            let candidates = choices
            picked = await Task.detached { job.recommendedProgram(candidates) }.value
            title = picked?.baseName ?? ""
            stage = .choose
        }
    }

    func locate() {
        let panel = NSOpenPanel()
        panel.directoryURL = workspace.drive
        panel.message = "在本次安装的 C 盘里选择 .exe 主程序"
        panel.allowedContentTypes = [UTType(filenameExtension: "exe")!]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.inside(workspace.drive), !existing.contains(url) else {
            notice = "请选择本次安装的 C 盘里的主程序。"
            return
        }
        do { try WindowsFile(url).requireProgram() }
        catch { notice = error.localizedDescription; return }
        if !choices.contains(url) { choices.insert(url, at: 0) }
        picked = url
        title = url.baseName
    }

    func finish() {
        guard let program = picked, !inspectOnly, choices.contains(program), !existing.contains(program) else { return }
        let job = workspace
        let repairing = previousEntry != nil
        let appName = repairing ? title + "（已修复）" : title
        stage = .working("正在生成 Mac 应用")
        Task {
            do {
                let result = try await Task.detached {
                    try job.makeApp(program: program, name: appName, repairing: repairing)
                }.value
                installedFrom = "Windows · " + program.pathComponents.dropFirst(job.drive.pathComponents.count).joined(separator: "/")
                stage = .done(result)
            } catch {
                stage = .choose
                notice = error.localizedDescription
            }
        }
    }

    func reset() {
        lookupNote = ""
        asset = nil
        workspace = Workspace()
        package = nil
        selected = nil
        choices = []
        previousEntry = nil
        windowsApp = false
        pairReport = nil
        installedFrom = ""
        picked = nil
        stage = .empty
        if !ready { restore() }
    }

    func showApps() {
        do {
            try FileManager.default.createDirectory(at: Library.local.output, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Library.local.output)
        } catch { notice = error.localizedDescription }
    }

    func showData() {
        let url = FileManager.default.fileExists(atPath: workspace.home.path) ? workspace.home : Library.local.root
        NSWorkspace.shared.open(url)
    }

    func showFiles(local: Bool? = nil) {
        do {
            let url = try local.map { try workspace.dataFolder($0, windows: windowsApp) } ?? workspace.exchangeFolder()
            NSWorkspace.shared.open(url)
        } catch { notice = error.localizedDescription }
    }

    func selectRuntime() {
        guard case .choose = stage, windowsApp else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "复制到此应用"
        panel.message = "选择微软固定版本 WebView2 的解压目录，内含 msedgewebview2.exe。请只用可信文件。应用可能运行其中的代码，Wine 兼容性仍需实测。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let job = workspace
        stage = .working("正在复制 WebView2 运行时")
        Task {
            do {
                try await Task.detached { try job.addRuntime(url) }.value
                notice = "已为此应用准备 WebView2。请再点安装或另存按钮，打开后核对界面和功能。"
            } catch { notice = error.localizedDescription }
            stage = .choose
        }
    }

    func changeShare() {
        do {
            if workspace.sharedPath != nil {
                try workspace.disconnect(windows: windowsApp)
                notice = "已断开映射，文件会保留。请退出并重新打开原软件，关闭其正在使用的文件。"
            } else {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.message = "选择一个只放工作文件的文件夹。请勿共享含有密码或密钥的目录。"
                guard panel.runModal() == .OK, let folder = panel.url else { return }
                let target = try workspace.checkShare(folder)
                let alert = NSAlert()
                alert.messageText = "允许这款应用读写所选文件夹？"
                alert.informativeText = "\(target.path)\n\n程序可以修改或删除里面的文件。映射会持续到你手动断开。请只为可信软件开启。"
                alert.addButton(withTitle: "取消")
                alert.addButton(withTitle: "允许读写")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                try workspace.connect(target, windows: windowsApp)
                notice = windowsApp ? "重新打开软件后，可通过 W 盘读写所选文件夹。" :
                    "重新打开应用后，程序可通过环境变量 WINBRIDGE_SHARED 读取所选路径。需要程序本身支持这个变量。"
            }
        } catch { notice = error.localizedDescription }
    }

    func help() {
        let panel = NSAlert()
        panel.messageText = "把软件安装到这台 Mac"
        panel.informativeText = """
        拖入一个 ZIP 或 EXE 后，小桥会等你添加另一个文件。没有时间限制。只有一个文件时，点「单独处理」继续。勾选「只检查」可在本机检查 ZIP 或配对文件，不安装依赖或运行包内程序。

        同款软件的 EXE 和源码 ZIP 可以一起拖入，也可以分两次拖入，顺序不限。配对时只从源码构建，不启动 EXE。检查不能证明文件安全。

        无需会员或密钥。安装依赖可能联网。只有具备可移植源码的项目才能适配 Mac。单独的 EXE、MSI 使用 Wine。

        GitHub 查询默认关闭。开启后，符合条件的源码 ZIP 会用仓库名和提交编号查公开发布记录。小桥不上传 ZIP，不使用账号。文件校验只能核对下载内容，不能证明软件安全。

        安装完成后请选主程序。旧应用反复进入安装向导时，点「管理应用」选择它，再点「修复启动」。小桥会保留原应用和数据，另建启动器。

        原生源码应用打开后，从 Mac 菜单栏选择配置文件夹、复制路径或检查更新。更新需要发布者提供签名和 Mac 更新源。

        Windows 应用可在「应用文件」中打开互传目录，或将所选文件夹映射为 W 盘。

        每个应用单独保存数据，共用运行组件。生成的 .app 可以移到本机其他位置。请保留原来的软件数据目录。

        Wine 无法隔离恶意程序。只运行可信软件。依赖驱动、反作弊或特殊硬件的软件可能无法使用。
        """
        panel.addButton(withTitle: "知道了")
        panel.addButton(withTitle: "查看数据目录")
        if panel.runModal() == .alertSecondButtonReturn { showData() }
    }
}

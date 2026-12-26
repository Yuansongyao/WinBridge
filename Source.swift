import Foundation

struct Entry: Decodable, Hashable {
    let path: String
    let kind: String
    let reason: String
    let requirements: String?
    let packages: [String]?
    let npm: Bool?
    let gui: Bool?
    let rank: Int
    var features: [String]? = nil
    var projectPath: String? = nil
    var webview: Bool { features?.contains("webview") == true }
    var tray: Bool { features?.contains("tray") == true }
    var macBackend: Bool { features?.contains(where: { ["macBackend", "nativeFiles", "macAPI", "macUpdate", "macGUI", "portablePS"].contains($0) }) == true }
    var verify: Bool { features?.contains("verify") == true }
    var nativeClient: Bool { webview || tray || macBackend || verify || features?.contains("macEntry") == true }
    var clientDetails: String? {
        var notes = [String]()
        if features?.contains("knownPackages") == true, let packages {
            notes.append("没有找到依赖清单。根据源码中的导入，确认后将安装 " + packages.joined(separator: "、") + "。")
        }
        if verify { notes.append("构建时会执行项目自带的 macos/verify.py，失败会停止安装。") }
        if webview { notes.append("使用 Mac 的 WKWebView，保留 Python 后台。") }
        if tray { notes.append("使用 Mac 版 pystray 显示原程序的菜单栏图标。") }
        if features?.contains("macBackend") == true { notes.append("将使用项目随附的 Mac 脚本替代对应的 PowerShell 调用。") }
        if features?.contains("nativeFiles") == true { notes.append("已识别的 PowerShell 文件读写会转为 Python。") }
        if features?.contains("portablePS") == true { notes.append("参数和 JSON 脚本将先做语法检查，再使用 Mac 版 PowerShell。") }
        if features?.contains("macTasks") == true { notes.append("允许原程序在打开期间定期运行包内的 Python 后台，退出即停。") }
        if features?.contains("macAPI") == true { notes.append("支持的系统调用会改用访达或 Mac 剪贴板。") }
        if features?.contains("macUpdate") == true { notes.append("更新转给 Mac 更新器，支持签名包或确认后从源码更新。") }
        if features?.contains("macEntry") == true { notes.append("使用项目提供的 macOS 入口。") }
        return notes.isEmpty ? nil : notes.joined(separator: "\n")
    }
    var windows: Bool { kind == "EXE" || kind == "MSI" }
}

struct SourceReport: Decodable {
    let name: String
    let summary: String
    let entries: [Entry]
    let blocker: String?
    let github: GitHubHint?

    var windowsFiles: SourceReport {
        let programs = entries.filter(\.windows)
        let problem = blocker ?? (programs.isEmpty ? "发布包中没有找到 Windows 主程序。没有安装包内脚本。" : nil)
        return SourceReport(name: name, summary: summary, entries: programs, blocker: problem, github: nil)
    }

    var automatic: Entry? {
        guard blocker == nil, let first = entries.first, first.reason.isEmpty, first.rank < 30 else { return nil }
        if entries.dropFirst().contains(where: { $0.reason.isEmpty && $0.rank <= first.rank }) { return nil }
        if first.kind == "HTML" && entries.contains(where: { $0.kind == "Python" || $0.kind == "PowerShell" }) { return nil }
        return first
    }

    var explanation: String {
        if let blocker { return blocker }
        if let chosen = automatic {
            let filename = (chosen.path as NSString).lastPathComponent
            if let problem = chosen.toolIssue { return problem }
            if let detail = chosen.clientDetails { return detail }
            if chosen.needsApproval { return "\(chosen.kind) 项目需要编译或安装依赖。请确认来源可信后单独安装。" }
            return "找到启动文件 \(filename)（\(chosen.kind)）。" +
                (chosen.requirements == nil && (chosen.packages ?? []).isEmpty ? "" : "安装时需要准备 Python 组件。")
        }
        guard let first = entries.first else {
            return "没有找到可用的启动文件。仅有安装说明或打包脚本无法生成应用。"
        }
        if !first.reason.isEmpty { return first.reason }
        return "无法确定主程序。请核对原软件的说明，选择平时用来打开软件的文件。"
    }
}

final class SourcePackage {
    var origin: GitHubHint?
    var repository: String?
    let folder = files.temporaryDirectory.appendingPathComponent("WinBridge-\(UUID().uuidString)")
    var source: URL { folder.appendingPathComponent("Source") }

    deinit { try? files.removeItem(at: folder) }

    func read(_ archive: URL, library: Library = .local, template: Bundle = .main) throws -> SourceReport {
        guard let helper = template.url(forResource: "inspect_zip", withExtension: "py") else {
            throw BridgeError("缺少 ZIP 检查程序。请重新打开完整的 Win小桥。")
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try files.createDirectory(at: source, withIntermediateDirectories: false)
        let result = folder.appendingPathComponent("report.json")
        let status = try execute(library.python, ["-I", "-B", helper.path, archive.path, source.path],
                                 in: folder, log: result)
        guard status == 0 else { throw BridgeError("未能检查这个压缩包。请检查 ZIP 文件是否完整。") }
        let data = try Data(contentsOf: result)
        if let problem = try? JSONDecoder().decode([String:String].self, from: data)["error"] {
            throw BridgeError(problem)
        }
        let report = try JSONDecoder().decode(SourceReport.self, from: data)
        origin = report.github
        return report
    }
}

extension Workspace {
    var source: URL { home.appendingPathComponent("Source") }
    var envPython: URL { home.appendingPathComponent("venv/bin/python3") }

    func buildSource(_ package: SourcePackage, entry: Entry, name: String, pair: PairReview? = nil,
                     useIcon: Bool = false, template: Bundle = .main) throws -> URL {
        guard entry.reason.isEmpty, !entry.windows else {
            throw BridgeError("这个文件不能直接生成 Mac 应用。")
        }
        if let issue = entry.toolIssue { throw BridgeError(issue) }
        if let pair, pair.blocker != nil || !pair.candidates.contains(entry) {
            throw BridgeError(pair.blocker ?? "配对的启动文件已经改变。")
        }
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        if let pair {
            try pair.report(entry: entry, useIcon: useIcon).write(to: home.appendingPathComponent("配对检查.txt"), atomically: true, encoding: .utf8)
        }
        try files.copyItem(at: package.source, to: source)
        let program = source.appendingPathComponent(entry.path)
        guard program.inside(source) else { throw BridgeError("启动文件路径无效。") }
        if entry.kind == "Python" {
            var lines = entry.packages ?? []
            if let req = entry.requirements {
                let list = source.appendingPathComponent(req)
                guard list.inside(source), let text = try? String(contentsOf: list, encoding: .utf8) else {
                    throw BridgeError("无法读取 requirements.txt。")
                }
                lines = text.components(separatedBy: .newlines)
            }
            if entry.macBackend {
                if entry.features?.contains("macAPI") == true || entry.features?.contains("macUpdate") == true {
                    guard let api = template.url(forResource: "mac_api", withExtension: "py") else {
                        throw BridgeError("缺少 Mac 文件与剪贴板组件。")
                    }
                    let support = home.appendingPathComponent("MacAPI")
                    try files.createDirectory(at: support, withIntermediateDirectories: false)
                    try files.copyItem(at: api, to: support.appendingPathComponent("winbridge_mac.py"))
                }
                guard let helper = template.url(forResource: "inspect_zip", withExtension: "py"),
                      try execute(library.python, ["-I", "-B", helper.path, "--prepare-mac", program.path, source.path, library.powershell.path],
                                  in: home, log: home.appendingPathComponent("后台适配.txt"), environment: cleanEnvironment) == 0 else {
                    throw BridgeError("无法准备 Mac 后台。已保留原 ZIP，未生成不完整的应用。")
                }
            }
            try dependencies(lines, entry: entry)
            guard let helper = template.url(forResource: "inspect_zip", withExtension: "py") else {
                throw BridgeError("缺少启动检查组件。")
            }
            let imports = home.appendingPathComponent("启动检查.txt")
            let check = ["-I", "-S", "-B", helper.path, "--check-imports", program.path, home.path]
            if try execute(library.python, check, in: home, log: imports, environment: cleanEnvironment) != 0 {
                if let note = try? String(contentsOf: imports, encoding: .utf8), note.hasPrefix("缺少") {
                    throw BridgeError(String(note.prefix(350)))
                }
                throw BridgeError("启动检查失败。请查看「启动检查.txt」。")
            }
        }
        if ["PowerShell", "Python"].contains(entry.kind) {
            _ = try dataFolder(false, windows: false)
            _ = try dataFolder(true, windows: false)
        }
        try prepareClient(entry: entry, program: program, template: template)
        return try makeApp(program: program, name: name, kind: entry.kind, ownWindow: entry.gui == true,
                           nativeClient: entry.nativeClient, origin: package.origin, repository: package.repository,
                           shell: entry.features?.contains("portablePS") == true, verify: entry.verify,
                           applicationIcon: useIcon ? pair?.icon : nil,
                           pairedEntry: pair != nil ? entry.projectPath : template.object(forInfoDictionaryKey: "WinBridgePairedEntry") as? String,
                           template: template)
    }

    func verifyPython(bundle: Bundle, entry: String) throws {
        let scratch = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: scratch) }
        let test = Workspace(Library(root: scratch, output: scratch), id: id)
        try test.restorePython(from: bundle)
        let folder = test.source.appendingPathComponent(entry).deletingLastPathComponent()
        let mac = folder.lastPathComponent == "macos" ? folder : folder.appendingPathComponent("macos")
        let verify = mac.appendingPathComponent("verify.py")
        guard verify.inside(test.source), folder.inside(test.source) || folder.path == test.source.path else {
            throw BridgeError("项目检查文件位置无效。")
        }
        let name = verify.pathComponents.dropFirst(test.source.pathComponents.count).joined(separator: "/")
        let task = try test.script(kind: "Python", path: name, nativeClient: true)
        task.currentDirectoryURL = folder
        task.environment?["PYTHONPATH"] = [folder.path, test.home.appendingPathComponent("MacAPI").path].joined(separator: ":")
        task.environment?["WINBRIDGE_ENTRY_DIR"] = folder.path
        task.environment?["WINBRIDGE_VERIFY"] = "1"
        let log = home.appendingPathComponent("项目自检.txt")
        let fd = open(log.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw BridgeError("无法写入自检记录。") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = handle
        task.standardError = handle
        try task.run()
        let end = ProcessInfo.processInfo.systemUptime + 90
        while task.isRunning && ProcessInfo.processInfo.systemUptime < end {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if task.isRunning {
            task.terminate()
            Thread.sleep(forTimeInterval: 0.5)
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            task.waitUntilExit()
            throw BridgeError("项目自检超过 90 秒，已停止安装。")
        }
        guard task.terminationReason == .exit, task.terminationStatus == 0 else {
            throw BridgeError("项目自检失败，未安装新版。请查看「项目自检.txt」。")
        }
    }

    private func dependencies(_ lines: [String], entry: Entry) throws {
        let webview = entry.webview
        var pins = lines
            .map { $0.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard pins.allSatisfy({ $0.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_.\[\],~><=!+* \-()]*([ ]*;[a-zA-Z0-9_.'"\- <>=!()]+)?$"#,
                                         options: .regularExpression) != nil }) else {
            throw BridgeError("依赖表包含链接、额外命令或复杂条件。小桥只自动安装常规的 Python 软件包。")
        }
        let declared = pins.contains { $0.range(of: #"(?i)^pywebview\b"#, options: .regularExpression) != nil }
        if entry.features?.contains("cocoaOnly") == true {
            // Windows pip freeze may list the Windows-only pywebview backend without markers.
            pins.removeAll { $0.range(of: #"(?i)^(pythonnet|clr[-_]loader)\s*(?:==\s*[0-9.]+)?$"#, options: .regularExpression) != nil }
        }
        if webview && !declared { pins.append("pywebview==6.2.1") }
        if entry.tray && !pins.contains(where: { $0.range(of: #"(?i)^pystray\b"#, options: .regularExpression) != nil }) {
            pins.append("pystray==0.19.5")
        }
        let foundation = entry.features?.contains(where: { ["macUpdate", "macTasks"].contains($0) }) == true
        if foundation && !webview && !entry.tray {
            pins.append("pyobjc-framework-Cocoa")
        }
        if pins.isEmpty { return }
        let venv = home.appendingPathComponent("venv")
        let code = try execute(library.python, ["-I", "-m", "venv", venv.path], in: home, log: log, environment: cleanEnvironment)
        var args = ["-I", "-m", "pip", "--isolated", "--disable-pip-version-check", "--no-input",
                    "install", "--only-binary=:all:", "--no-cache-dir"]
        if webview {
            // This single pywebview dependency ships no wheel. Pin the reviewed source instead of
            // letting pip silently pick an obsolete pywebview release or enabling arbitrary builds.
            args += ["--no-binary=proxy-tools",
                     "proxy-tools @ https://files.pythonhosted.org/packages/f2/cf/77d3e19b7fabd03895caca7857ef51e4c409e0ca6b37ee6e9f7daa50b642/proxy_tools-0.1.0.tar.gz#sha256=ccb3751f529c047e2d8a58440d86b205303cf0fe8146f784d1cbcd94f0a28010"]
        }
        guard code == 0, try execute(envPython, args + pins, in: home, log: log, environment: cleanEnvironment) == 0 else {
            throw BridgeError("无法准备 Python 组件。网络、版本或缺少 Mac 版本都可能导致失败。请查看运行记录。")
        }
        if webview || entry.tray || foundation {
            var probe = "from Foundation import NSDistributedNotificationCenter"
            if webview { probe += "; from webview.platforms import cocoa; import WebKit; print(WebKit.WKWebView)" }
            if entry.tray { probe += "; import pystray; assert pystray.Icon.__module__ == 'pystray._darwin'" }
            guard try execute(envPython, ["-I", "-B", "-c", probe], in: home, log: home.appendingPathComponent("界面检查.txt"),
                              environment: cleanEnvironment) == 0 else {
                throw BridgeError("Mac 界面或系统组件无法加载，未生成应用。请查看「界面检查.txt」。")
            }
        }
    }

    func script(kind: String, path: String, config: URL? = nil, nativeClient: Bool = false) throws -> Process {
        let entry = source.appendingPathComponent(path)
        guard entry.inside(source), files.fileExists(atPath: entry.path) else {
            throw BridgeError("启动文件不存在。请用原始 ZIP 重新生成应用。")
        }
        let process = Process()
        var env = cleanEnvironment
        if let path = sharedPath { env["WINBRIDGE_SHARED"] = path }
        process.currentDirectoryURL = entry.deletingLastPathComponent()
        if kind == "Python" || kind == "PowerShell" {
            env["APPDATA"] = try dataFolder(false, windows: false).path
            env["WINBRIDGE_CONFIG_DIR"] = env["APPDATA"]
            env["LOCALAPPDATA"] = try dataFolder(true, windows: false).path
            env["USERPROFILE"] = profile.path
            env["POWERSHELL_TELEMETRY_OPTOUT"] = "1"
            env["POWERSHELL_UPDATECHECK"] = "Off"
        }
        if let config {
            env["WINBRIDGE_CONFIG_DIR"] = config.path
            env["APPDATA"] = config.path
            env["LOCALAPPDATA"] = config.path
        }
        switch kind {
        case "Python":
            let python = files.isExecutableFile(atPath: envPython.path) ? envPython : library.python
            process.executableURL = python
            env["WINBRIDGE_ENTRY_DIR"] = entry.deletingLastPathComponent().path
            env["WINBRIDGE_PWSH"] = library.powershell.path
            if nativeClient {
                env["PYWEBVIEW_GUI"] = "cocoa"
                env["PYSTRAY_BACKEND"] = "darwin"
            }
            if files.fileExists(atPath: home.appendingPathComponent("MacAPI/winbridge_mac.py").path) {
                env["PYTHONPATH"] = home.appendingPathComponent("MacAPI").path
            }
            if python == envPython {
                env["VIRTUAL_ENV"] = home.appendingPathComponent("venv").path
                env["PATH"] = python.deletingLastPathComponent().path + ":" + (env["PATH"] ?? "")
            }
            let package = entry.deletingLastPathComponent()
            if entry.lastPathComponent == "__main__.py", package.inside(source),
               files.fileExists(atPath: package.appendingPathComponent("__init__.py").path),
               package.lastPathComponent.range(of: #"^[a-zA-Z_]\w*$"#, options: .regularExpression) != nil {
                process.currentDirectoryURL = package.deletingLastPathComponent()
                process.arguments = ["-u", "-m", package.lastPathComponent]
            } else { process.arguments = ["-u", entry.path] }
            env["PYTHONNOUSERSITE"] = "1"
            env["PYTHONUTF8"] = "1"
        case "PowerShell":
            process.executableURL = library.powershell
            process.arguments = ["-NoLogo", "-NoProfile", "-File", entry.path]
        case "Electron":
            process.executableURL = library.electron
            let dir = dirOfPackage(entry)
            process.currentDirectoryURL = dir
            process.arguments = [dir.path, "--user-data-dir=" + home.appendingPathComponent("ElectronData").path]
        case "JavaScript", "TypeScript":
            process.executableURL = library.node
            process.arguments = kind == "TypeScript" ? ["--experimental-transform-types", entry.path] : [entry.path]
        case "Java", "JAR":
            process.executableURL = try Tools.find("java")
            process.arguments = ["-jar", kind == "Java" ? binary.path : entry.path]
        case ".NET", "C#":
            process.executableURL = try Tools.find("dotnet")
            process.arguments = [binary.resolvingSymlinksInPath().path]
        default:
            if let interpreter = Tools.interpreters[kind] {
                process.executableURL = try Tools.find(interpreter)
                process.arguments = [entry.path]
            } else if kind == "Go" || Tools.sourceCompilers[kind] != nil {
                guard binary.inside(build), files.isExecutableFile(atPath: binary.path) else {
                    throw BridgeError("找不到已编译的 Mac 程序。请重新导入完整项目。")
                }
                process.executableURL = binary.resolvingSymlinksInPath()
            } else { throw BridgeError("无法识别这个启动文件。") }
        }
        process.environment = env
        return process
    }
}

struct BatchItem {
    let file: URL
    let app: URL?
    let message: String

    static func process(_ file: URL, inspectOnly: Bool, github: Bool) async -> BatchItem {
        let zip = SourcePackage()
        let job = Workspace()
        do {
            let report = try zip.read(file)
            if github, !inspectOnly, report.blocker == nil, report.automatic?.nativeClient != true, let hint = report.github,
               let release = try? await GitHub.lookup(hint) {
                return BatchItem(file: file, app: nil, message: "\(release.repository) · \(release.tag) 有 Windows 文件。请单独确认来源和版本。")
            }
            guard !inspectOnly, let entry = report.automatic, !entry.needsApproval else {
                return BatchItem(file: file, app: nil, message: report.explanation)
            }
            let app: URL
            if entry.windows {
                let exe = try WindowsFile(zip.source.appendingPathComponent(entry.path))
                guard !exe.looksLikeSetup else { throw BridgeError("这个安装包需要单独完成安装步骤。") }
                try job.prepare()
                let target = try job.portable(exe, folder: true, archiveRoot: zip.source)
                app = try job.makeApp(program: target, name: report.name)
            } else {
                app = try job.buildSource(zip, entry: entry, name: report.name)
            }
            return BatchItem(file: file, app: app, message: app.lastPathComponent)
        } catch {
            return BatchItem(file: file, app: nil, message: error.localizedDescription)
        }
    }
}

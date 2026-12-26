import Foundation
import CryptoKit
import Security

struct MacUpdate: Decodable {
    let feedURL: String
    let publicEDKey: String
    let version: String
    let build: Int

    static func valid(feed: String, key: String) -> Bool {
        guard let url = URL(string: feed), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.fragment == nil,
              let raw = Data(base64Encoded: key), raw.count == 32 else { return false }
        return url.pathExtension.lowercased() == "xml"
    }

    static func accepts(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil &&
            ["zip", "dmg", "pkg"].contains(url.pathExtension.lowercased()) &&
            name.range(of: #"(?:windows|\.exe|\.msi|win32|win64|[-_.]win[-_.]|linux)"#, options: .regularExpression) == nil
    }

    var identifier: String {
        let hash = SHA256.hash(data: Data((feedURL + "\n" + publicEDKey).utf8))
        return "local.winbridge.app.mac-" + hash.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func load(beside program: URL, root: URL) throws -> MacUpdate? {
        var directory = program.deletingLastPathComponent()
        while directory.path == root.path || directory.inside(root) {
            let file = directory.appendingPathComponent("winbridge-mac.json")
            if files.fileExists(atPath: file.path) {
                guard file.inside(root), (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max < 16384,
                      let update = try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file)),
                      valid(feed: update.feedURL, key: update.publicEDKey), update.build > 0,
                      update.version.range(of: #"^[0-9]+(\.[0-9]+){0,3}$"#, options: .regularExpression) != nil else {
                    throw BridgeError("winbridge-mac.json 中的更新地址、公钥或版本无效。")
                }
                return update
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }
}

/// Read the old mapping as data. Do not launch the bundle or change its signature.
struct InstalledLauncher {
    let job: Workspace
    let original: String
    let kind: String
    let relative: String
    let identifier: String

    init(_ app: URL, library: Library = .local) throws {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let invalid = BridgeError("请选择小桥生成的 .app。原应用不会被覆盖。")
        guard app.pathExtension.lowercased() == "app", plist.inside(app),
              (try? plist.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max < 128 * 1024,
              let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = (info["WinBridgeID"] as? String).flatMap(UUID.init(uuidString:)),
              info["CFBundleExecutable"] as? String == "WinBridge", let type = info["WinBridgeKind"] as? String,
              let bundle = info["CFBundleIdentifier"] as? String,
              let path = info["WinBridgeProgram"] as? String, !path.isEmpty else { throw invalid }
        if bundle != "local.winbridge.app.\(id)" && !bundle.hasPrefix("local.winbridge.app.\(id).") {
            guard let feed = info["SUFeedURL"] as? String, let key = info["SUPublicEDKey"] as? String,
                  MacUpdate.valid(feed: feed, key: key),
                  bundle == MacUpdate(feedURL: feed, publicEDKey: key, version: "", build: 0).identifier else { throw invalid }
        }
        job = Workspace(library, id: id)
        kind = type
        if type == "EXE" { try job.validateDrive() }
        else {
            try job.validateHome()
            guard job.source.inside(job.home), files.fileExists(atPath: job.source.path) else { throw invalid }
        }
        original = (path as NSString).lastPathComponent
        relative = path
        identifier = bundle
    }

    func validateStart(_ app: URL) throws {
        let current = try InstalledLauncher(app, library: job.library)
        var code: SecStaticCode?
        guard current.identifier == identifier, current.relative == relative, current.kind == kind,
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else {
            throw BridgeError("应用已更改或签名无效。请先修复启动或重新导入。")
        }
        let root = kind == "EXE" ? job.drive : job.source
        let program = root.appendingPathComponent(relative)
        guard program.inside(root), files.fileExists(atPath: program.path) else {
            throw BridgeError("主程序已移动或缺失，请先修复启动。")
        }
        if kind == "EXE" { try WindowsFile(program).requireProgram() }
    }
}

extension Workspace {
    /// Restore an embedded Python project into a new per-user workspace without invoking pip.
    func restorePython(from bundle: Bundle) throws {
        guard let digest = bundle.object(forInfoDictionaryKey: "WinBridgeSnapshot") as? String else { return }
        let shell = bundle.object(forInfoDictionaryKey: "WinBridgeShell") as? Bool == true
        try library.preparePython(bundle: bundle, shell: shell)
        if files.fileExists(atPath: home.path) {
            try validateHome()
            return
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle.bundleURL as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess,
              let archive = bundle.url(forResource: "PythonProject", withExtension: "zip"),
              let helper = bundle.url(forResource: "inspect_zip", withExtension: "py"),
              Data(SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))).base64EncodedString() == digest else {
            throw BridgeError("内嵌的 Mac 应用资源没有通过签名或完整性检查。")
        }
        let parent = home.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        guard parent.inside(library.root), (try? files.destinationOfSymbolicLink(atPath: parent.path)) == nil else {
            throw BridgeError("应用数据根目录无效。")
        }
        let stage = parent.appendingPathComponent(".restore-" + UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: stage) }
        let record = stage.appendingPathComponent("首次启动.txt")
        let unpack = ["-I", "-B", helper.path, "--restore-python", archive.path, stage.path]
        guard try execute(library.python, unpack, in: stage, log: record, environment: cleanEnvironment) == 0 else {
            throw BridgeError("无法恢复应用内嵌的项目。原数据未改动。")
        }
        let packages = stage.appendingPathComponent("site-packages")
        if files.fileExists(atPath: packages.path) {
            let venv = stage.appendingPathComponent("venv")
            let args = ["-I", "-m", "venv", "--without-pip", venv.path]
            guard try execute(library.python, args, in: stage, log: record, environment: cleanEnvironment) == 0 else {
                throw BridgeError("不能创建 Mac 运行环境。")
            }
            let destination = venv.appendingPathComponent("lib/python3.12/site-packages")
            guard destination.inside(stage), rmdir(destination.path) == 0 else { throw BridgeError("运行组件目录不可用。") }
            try files.moveItem(at: packages, to: destination)
        }
        try files.moveItem(at: stage, to: home)
    }

    func backgroundFile(for entry: URL) throws -> URL? {
        let directory = entry.deletingLastPathComponent()
        let mac = directory.lastPathComponent == "macos" ? directory : directory.appendingPathComponent("macos")
        let scripts = ["background.py", "background.sh"].map { mac.appendingPathComponent($0) }
            .filter { $0.inside(source) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        if scripts.count > 1 { throw BridgeError("macos 目录有两个后台入口，无法确定应运行哪一个。") }
        return scripts.first
    }
    func validateHome() throws {
        guard [home.deletingLastPathComponent(), home].allSatisfy({ dir in
            let values = try? dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }) else { throw BridgeError("应用数据目录缺失或已被替换。") }
    }

    func validateDrive() throws {
        try validateHome()
        guard [prefix, drive].allSatisfy({ dir in
            let values = try? dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }) else { throw BridgeError("软件的 C 盘缺失或目录已被替换。请重新导入可信的安装包。") }
    }

    // Prefer a single graphical program. Do not guess between multiple windows.
    func recommendedProgram(_ choices: [URL]) -> URL? {
        var apps: [URL] = [], graphical: [URL] = []
        for url in choices where url.inside(drive) {
            guard let file = try? WindowsFile(url), !file.looksLikeSetup, !file.isHelper else { continue }
            apps.append(url)
            if file.hasWindow { graphical.append(url) }
        }
        if graphical.count == 1 { return graphical.first }
        if graphical.count > 1 {
            let links = shortcutTargets()
            let preferred = graphical.filter { url in
                let path = url.pathComponents.dropFirst(drive.pathComponents.count).joined(separator: "\\")
                return links.contains("c:\\" + path.lowercased())
            }
            if preferred.count == 1 { return preferred.first }
        }
        return apps.count == 1 ? apps.first : nil
    }

    // Use LinkInfo as a hint only. Never launch shortcuts, follow their paths or run their arguments.
    private func shortcutTargets() -> Set<String> {
        var targets = Set<String>()
        for parent in ["users/\(NSUserName())/AppData/Roaming", "ProgramData"] {
            let folder = drive.appendingPathComponent(parent + "/Microsoft/Windows/Start Menu/Programs")
            guard folder.inside(drive), let walk = files.enumerator(at: folder, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walk.prefix(1000) where url.pathExtension.lowercased() == "lnk" {
                guard url.inside(folder), (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let file = try? FileHandle(forReadingFrom: url) else { continue }
                defer { try? file.close() }
                guard let bytes = try? file.read(upToCount: 65536), bytes.count >= 78,
                      bytes[0] == 76, bytes[20] & 0x22 == 2 else { continue }
                let start = bytes[20] & 1 == 0 ? 76 : 78 + Int(bytes[76]) + 256 * Int(bytes[77])
                guard start + 28 <= bytes.count else { continue }
                let offset = Int(bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: start + 16, as: UInt32.self) })
                guard offset >= 28, start + offset < bytes.count else { continue }
                let path = bytes[(start + offset)...].prefix { $0 != 0 }
                if let target = String(data: path, encoding: .utf8) { targets.insert(target.lowercased()) }
            }
        }
        return targets
    }

    var profile: URL { home.appendingPathComponent("Profile") }

    func dataFolder(_ local: Bool, windows: Bool) throws -> URL {
        if windows { try validateDrive() }
        else { try validateHome() }
        let root = windows ? drive : home
        let user = windows ? "users/\(NSUserName())" : "Profile"
        let dir = root.appendingPathComponent(user + "/AppData/" + (local ? "Local" : "Roaming"))
        return try privateDirectory(dir, in: root)
    }

    func exchangeFolder() throws -> URL {
        try validateDrive()
        return try privateDirectory(drive.appendingPathComponent("WinBridgeShare"), in: drive)
    }

    private var macLink: URL { home.appendingPathComponent("MacFolder") }
    private var wDrive: URL { prefix.appendingPathComponent("dosdevices/w:") }
    private var wTarget: String { "../../MacFolder" }

    var sharedPath: String? {
        try? files.destinationOfSymbolicLink(atPath: macLink.path)
    }

    func checkShare(_ folder: URL) throws -> URL {
        let target = folder.standardizedFileURL.resolvingSymlinksInPath()
        let user = files.homeDirectoryForCurrentUser
        let volume = target.pathComponents.starts(with: ["/", "Volumes"]) && target.pathComponents.count >= 4
        let support = user.appendingPathComponent("Library/Application Support")
        let config = user.appendingPathComponent(".config")
        let inLibrary = target.inside(user.appendingPathComponent("Library"))
        guard target.isFileURL, (target.inside(user) || volume),
              !inLibrary || target.inside(support),
              !target.pathComponents.contains(where: { $0.hasPrefix(".") }) || target.inside(config),
              target.path != library.root.path, !target.inside(library.root), !library.root.inside(target),
              try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw BridgeError("请选择一个具体的工作文件夹。不要共享个人主目录、系统目录、隐藏目录或小桥运行组件。")
        }
        return target
    }

    /// Only link an explicitly selected folder. Never replace a Wine drive or delete its target.
    func connect(_ folder: URL, windows: Bool) throws {
        try validateHome()
        let target = try checkShare(folder)
        if windows {
            try validateDrive()
            let devices = wDrive.deletingLastPathComponent()
            guard devices.inside(prefix), (try? files.destinationOfSymbolicLink(atPath: devices.path)) == nil,
                  !files.fileExists(atPath: wDrive.path),
                  (try? files.destinationOfSymbolicLink(atPath: wDrive.path)) == nil else {
                throw BridgeError("W 盘已被占用或目录无效，没有修改原映射。")
            }
        }
        try files.createSymbolicLink(at: macLink, withDestinationURL: target)
        if windows {
            do { try files.createSymbolicLink(atPath: wDrive.path, withDestinationPath: wTarget) }
            catch { try? files.removeItem(at: macLink); throw error }
        }
    }

    func disconnect(windows: Bool) throws {
        try validateHome()
        guard sharedPath != nil else { return }
        if windows {
            try validateDrive()
            guard (try? files.destinationOfSymbolicLink(atPath: wDrive.deletingLastPathComponent().path)) == nil,
                  (try? files.destinationOfSymbolicLink(atPath: wDrive.path)) == wTarget else {
                throw BridgeError("W 盘已经改变，没有删除文件或其他映射。")
            }
            guard unlink(wDrive.path) == 0 else { throw BridgeError("未能断开 W 盘。") }
        }
        guard unlink(macLink.path) == 0 else { throw BridgeError("未能断开文件夹。") }
    }

    private func privateDirectory(_ folder: URL, in base: URL) throws -> URL {
        var current = base
        for name in folder.pathComponents.dropFirst(base.pathComponents.count) {
            current.appendPathComponent(name)
            guard (try? files.destinationOfSymbolicLink(atPath: current.path)) == nil, current.inside(base) else {
                throw BridgeError("目录指向软件数据区以外，已停止访问。")
            }
            if !files.fileExists(atPath: current.path) {
                try files.createDirectory(at: current, withIntermediateDirectories: false)
            }
            guard try current.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw BridgeError("应用数据目录已被同名文件占用。")
            }
        }
        return current
    }

    var fixedRuntime: URL { drive.appendingPathComponent("WinBridgeRuntime") }

    static func hasWebView2(_ directory: URL) -> Bool {
        let browser = directory.appendingPathComponent("msedgewebview2.exe")
        guard (try? WindowsFile(browser)) != nil else { return false }
        return ["msedgewebview2.exe", "msedge.dll", "icudtl.dat"].allSatisfy { name in
            let file = directory.appendingPathComponent(name)
            return file.inside(directory) && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    func addRuntime(_ source: URL) throws {
        try validateDrive()
        guard Self.hasWebView2(source), !fixedRuntime.inside(source), !files.fileExists(atPath: fixedRuntime.path)
        else { throw BridgeError("请选择微软固定版 WebView2 的完整目录。已经存在的运行时不会被覆盖。") }
        let stage = home.appendingPathComponent("WebView2-\(UUID().uuidString)")
        defer { try? files.removeItem(at: stage) }
        try files.copyItem(at: source, to: stage)
        guard Self.hasWebView2(stage) else { throw BridgeError("WebView2 文件没有复制完整。") }
        try files.moveItem(at: stage, to: fixedRuntime)
    }

    /// Only inspect the selected application's directory. Text markers are clues, not runtime tests.
    func checkWindowsSupport(_ program: URL) throws -> String? {
        try validateDrive()
        let dir = program.deletingLastPathComponent()
        var runtime = Self.hasWebView2(fixedRuntime) ? fixedRuntime : nil
        var findings = WindowsRequirements()
        try findings.inspect(program)
        if dir.inside(drive), let walk = files.enumerator(at: dir, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey],
                                                          options: [.skipsHiddenFiles]) {
            var scripts = 0
            for case let url as URL in walk.prefix(4000) {
                guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
                      values.isSymbolicLink != true else { walk.skipDescendants(); continue }
                guard values.isRegularFile == true, url.inside(dir) else { continue }
                let filename = url.lastPathComponent.lowercased()
                if filename == "webview2loader.dll" || filename.hasPrefix("microsoft.web.webview2.") {
                    findings.edge = true
                }
                if filename == "msedgewebview2.exe", runtime == nil, Self.hasWebView2(url.deletingLastPathComponent()) {
                    runtime = url.deletingLastPathComponent()
                }
                if filename.hasSuffix(".ps1"), scripts < 32 {
                    scripts += 1
                    try findings.inspect(url)
                }
            }
        }
        findings.bundledEdge = runtime != nil
        if let issue = findings.problem { throw BridgeError(issue) }
        guard let runtime, runtime.inside(drive) else { return nil }
        return runtime.resolvingSymlinksInPath().pathComponents.dropFirst(drive.resolvingSymlinksInPath().pathComponents.count).joined(separator: "/")
    }
}

struct WindowsRequirements {
    var edge = false
    var bundledEdge = false
    var desktopShell = false
    var system = false

    mutating func inspect(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let binary = file.pathExtension.lowercased() == "exe"
        let limit = binary ? 2_097_152 : 131_072
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
        var data = try handle.read(upToCount: limit) ?? Data()
        if binary && size > limit {
            try handle.seek(toOffset: max(UInt64(limit), size - UInt64(limit)))
            data.append(try handle.read(upToCount: limit) ?? Data())
        }
        var text = Data()
        text.reserveCapacity(data.count)
        for byte in data where byte != 0 { text.append((65...90).contains(byte) ? byte + 32 : byte) }
        func mentions(_ tokens: [String]) -> Bool { tokens.contains { text.range(of: Data($0.utf8)) != nil } }
        if mentions(["webview2loader.dll", "microsoft.web.webview2", "createcorewebview2environment"]) { edge = true }
        if mentions(["powershell.exe", "-psedition desktop", "windows\\system32\\windowspowershell"]) { desktopShell = true }
        if mentions(["schtasks", "register-scheduledtask", "schedule.service", "isuseranadmin", "#requires -runasadministrator", "win32_process", "taskkill.exe"]) {
            system = true
        }
    }

    var problem: String? {
        var details: [String] = []
        if edge && !bundledEdge { details.append("检测到 WebView2 组件，未找到随附的 Edge 运行时。可在「应用文件」中选择微软固定版 WebView2 目录后重试。") }
        if desktopShell { details.append("发现 Windows PowerShell 调用。内置的 Mac 版 PowerShell 7 无法直接供 EXE 调用。") }
        if system { details.append("发现 Windows 系统管理接口。小桥不会接管 Mac 的计划任务或管理员权限。") }
        guard !details.isEmpty else { return nil }
        return details.joined(separator: "\n") + "\n无法确认完整功能，未生成启动器。可尝试导入跨平台源码 ZIP。"
    }
}

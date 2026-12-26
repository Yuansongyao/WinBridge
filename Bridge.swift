import Foundation
import CryptoKit

struct BridgeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

let files = FileManager.default

extension URL {
    var baseName: String { deletingPathExtension().lastPathComponent }

    func inside(_ parent: URL) -> Bool {
        let root = parent.standardizedFileURL.resolvingSymlinksInPath().path
        return standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(root + "/")
    }
}

struct WindowsFile {
    let url: URL
    let format: String
    let hasWindow: Bool
    let installerSignature: Bool
    var isMSI: Bool { url.pathExtension.lowercased() == "msi" }
    var looksLikeSetup: Bool {
        isMSI || installerSignature || ["setup", "install", "bootstrapper", "安装", "部署"]
            .contains { url.baseName.lowercased().contains($0) }
    }

    var isHelper: Bool {
        url.baseName.lowercased().range(of: #"^(unins|uninst|卸载)|(?:^|[-_. ])(?:updater?|helper|crashpad_handler|crashreporter|msedgewebview2|vcredist|vc_redist|uninstall)(?:$|[-_. ])"#,
                                       options: .regularExpression) != nil
    }

    func requireProgram() throws {
        guard !looksLikeSetup, !isHelper else {
            throw BridgeError("「\(url.lastPathComponent)」看起来是安装包或辅助程序。请在安装完成后选择软件本身的 .exe 文件。")
        }
    }

    init(_ path: URL) throws {
        url = path.standardizedFileURL.resolvingSymlinksInPath()
        guard ["exe", "msi"].contains(url.pathExtension.lowercased()),
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw BridgeError("请选择 ZIP、EXE 或 MSI 文件。")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let header = [UInt8](try handle.read(upToCount: 64) ?? Data())
        let invalid = BridgeError("文件不完整，或格式与扩展名不符。请从软件官网下载完整的 Windows 版。")
        guard header.count == 64 else { throw invalid }
        if url.pathExtension.lowercased() == "msi" {
            guard header.starts(with: [0xd0,0xcf,0x11,0xe0,0xa1,0xb1,0x1a,0xe1]) else { throw invalid }
            format = "MSI 安装包"
            hasWindow = false
            installerSignature = true
            return
        }
        guard header.starts(with: [0x4d, 0x5a]) else { throw invalid }
        let offset = header[60..<64].reversed().reduce(UInt64(0)) { $0 * 256 + UInt64($1) }
        try handle.seek(toOffset: offset)
        let pe = [UInt8](try handle.read(upToCount: 94) ?? Data())
        guard pe.count == 94, pe.starts(with: [0x50, 0x45, 0, 0]) else { throw invalid }
        guard pe[22] & 2 != 0, pe[23] & 0x20 == 0, pe[92] != 1 else {
            throw BridgeError("这是驱动或程序组件。请改选软件的主程序。")
        }
        hasWindow = pe[92] == 2 && pe[93] == 0
        try handle.seek(toOffset: 0)
        let stub = try handle.read(upToCount: 256 * 1024) ?? Data()
        installerSignature = ["Inno Setup Setup Data", "Inno Setup Messages", "NullsoftInst"]
            .contains { stub.range(of: Data($0.utf8)) != nil }
        switch Int(pe[4]) + 256 * Int(pe[5]) {
        case 0x8664: format = "EXE · 64 位"
        case 0x014c: format = "EXE · 32 位"
        default: throw BridgeError("暂不支持这种 Windows 版本。请选择 x64 或 x86 版。")
        }
    }

    var canIncludeFolder: Bool {
        let parent = url.deletingLastPathComponent()
        let home = files.homeDirectoryForCurrentUser
        return parent.pathComponents.count > 2 && parent != home &&
            parent.deletingLastPathComponent().path != home.path &&
            !Library.local.root.inside(parent) && !Library.local.output.inside(parent)
    }
}

@discardableResult
func execute(_ tool: URL, _ args: [String], in directory: URL, log: URL,
             environment: [String: String]? = nil, allowInterruption: Bool = false) throws -> Int32 {
    let process = Process()
    process.executableURL = tool
    process.arguments = args
    process.currentDirectoryURL = directory
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    let descriptor = open(log.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
    guard descriptor >= 0 else { throw BridgeError("无法写入运行记录。请检查可用空间和文件夹权限。") }
    let stream = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    process.standardOutput = stream
    process.standardError = stream
    try process.run()
    process.waitUntilExit()
    if allowInterruption && process.terminationReason == .uncaughtSignal &&
        [SIGINT, SIGTERM].contains(process.terminationStatus) { return 0 }
    return process.terminationStatus
}

struct Library {
    let root: URL
    let output: URL
    static let local = Library(
        root: files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WinBridge"),
        output: files.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Windows 应用")
    )
    var runtime: URL { root.appendingPathComponent("Wine-11.23") }
    var wine: URL { runtime.appendingPathComponent("Wine Devel.app/Contents/Resources/wine/bin/wine") }
    var python: URL { root.appendingPathComponent("Python-3.12.16/python/bin/python3") }
    var powershell: URL { root.appendingPathComponent("PowerShell-7.7.1/pwsh") }
    var ready: Bool { [wine, python, powershell].allSatisfy { files.isExecutableFile(atPath: $0.path) } }

    func prepareRuntime(bundle: Bundle = .main) throws {
        try preparePython(bundle: bundle, shell: true)
        try unpack(bundle, "wine.tar.xz", runtime.lastPathComponent, wine,
                   "65b8b5c9a3efce2c9048e3f1210d2e16800266fd641b4ed608a74332fad23a40")
    }

    func preparePython(bundle: Bundle, shell: Bool) throws {
        try unpack(bundle, "python.tar.gz", "Python-3.12.16", python,
                   "8f49cf65aeaf5f9e412ba809c8fd298bdd062e51995dcbe68fc566d70495ead4")
        guard shell else { return }
        try unpack(bundle, "powershell.tar.gz", "PowerShell-7.7.1", powershell,
                   "3f52dfa9246041c054f5014f43662e0823c25ad4a0e61401c878ad15b7863e27")
    }

    func unpack(_ bundle: Bundle, _ resource: String, _ folder: String,
                        _ executable: URL, _ expected: String) throws {
        if files.isExecutableFile(atPath: executable.path) { return }
        guard let archive = bundle.url(forResource: resource, withExtension: nil) else {
            throw BridgeError("缺少兼容组件。请重新打开完整版「Win小桥」。")
        }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == expected else {
            throw BridgeError("兼容组件校验失败。请重新解压原版 Win小桥。")
        }
        let stage = root.appendingPathComponent(".unpack-\(UUID().uuidString)")
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        guard try execute(URL(fileURLWithPath: "/usr/bin/tar"), ["-xf", archive.path],
                          in: stage, log: root.appendingPathComponent("unpack.log")) == 0 else {
            throw BridgeError("无法解压兼容组件。请检查磁盘可用空间。")
        }
        if !files.isExecutableFile(atPath: executable.path) {
            try files.moveItem(at: stage, to: root.appendingPathComponent(folder))
        }
        guard files.isExecutableFile(atPath: executable.path) else {
            throw BridgeError("没有找到 \(folder) 组件。请重新打开完整的 Win小桥。")
        }
    }
}

struct Workspace {
    let library: Library
    let id: UUID
    init(_ library: Library = .local, id: UUID = UUID()) {
        self.library = library
        self.id = id
    }

    var home: URL { library.root.appendingPathComponent("Apps/\(id.uuidString)") }
    var prefix: URL { home.appendingPathComponent("Prefix") }
    var drive: URL { prefix.appendingPathComponent("drive_c") }
    var log: URL { home.appendingPathComponent("运行记录.txt") }

    @discardableResult
    func wine(_ args: [String], in directory: URL, allowInterruption: Bool = false, browser: String? = nil) throws -> Int32 {
        guard files.isExecutableFile(atPath: library.wine.path) else { throw BridgeError("兼容组件缺失。请先打开「Win小桥」恢复组件。") }
        var env = ProcessInfo.processInfo.environment.filter {
            ["HOME", "PATH", "USER", "LOGNAME", "TMPDIR", "__CF_USER_TEXT_ENCODING"].contains($0.key)
        }
        env["WINEPREFIX"] = prefix.path
        env["WINEDEBUG"] = "-all,err+all"
        env["MVK_CONFIG_LOG_LEVEL"] = "0"
        env["WINEDLLOVERRIDES"] = "winemenubuilder.exe=d"
        env["LANG"] = "zh_CN.UTF-8"
        if sharedPath != nil { env["WINBRIDGE_SHARED"] = "W:\\" }
        if let browser {
            let runtime = drive.appendingPathComponent(browser)
            guard runtime.inside(drive), Self.hasWebView2(runtime) else {
                throw BridgeError("WebView2 目录已移动或不完整。请在小桥的「管理应用」中修复启动。")
            }
            env["WEBVIEW2_BROWSER_EXECUTABLE_FOLDER"] = "C:\\" + browser.replacingOccurrences(of: "/", with: "\\")
        }
        return try execute(library.wine, args, in: directory, log: log, environment: env,
                           allowInterruption: allowInterruption)
    }

    func prepare() throws {
        try files.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createDirectory(at: home, withIntermediateDirectories: false)
        guard try wine(["wineboot", "-i"], in: home) == 0,
              files.fileExists(atPath: drive.appendingPathComponent("windows/system32/ntdll.dll").path) else {
            throw BridgeError("无法创建 Windows 运行环境。请检查磁盘空间，并确认 Mac 能运行 Intel 应用。")
        }
        // Only detach links created by wineboot in this new prefix. Never touch their targets.
        let profiles = try files.contentsOfDirectory(at: drive.appendingPathComponent("users"),
                                                    includingPropertiesForKeys: nil)
        for profile in profiles where profile.inside(drive) {
            for name in ["Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos"] {
                let item = profile.appendingPathComponent(name)
                if (try? files.destinationOfSymbolicLink(atPath: item.path)) != nil {
                    try files.removeItem(at: item)
                    try files.createDirectory(at: item, withIntermediateDirectories: false)
                }
            }
        }
        try configureChineseFonts()
        _ = try exchangeFolder()
    }

    private func configureChineseFonts() throws {
        guard files.fileExists(atPath: "/System/Library/Fonts/STHeiti Light.ttc") else { return }
        let names = ["SimSun", "宋体", "Microsoft YaHei", "Microsoft YaHei UI",
                     "Segoe UI", "Tahoma", "MS Shell Dlg", "MS Shell Dlg 2"]
        let keys = [#"HKEY_CURRENT_USER\Software\Wine\Fonts\Replacements"#,
                    #"HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion\FontSubstitutes"#]
        let values = names.map { "\"\($0)\"=\"黑体-简\"\r\n" }.joined()
        let settings = "Windows Registry Editor Version 5.00\r\n\r\n" +
            keys.map { "[\($0)]\r\n\(values)\r\n" }.joined()
        let reg = home.appendingPathComponent("fonts.reg")
        try settings.write(to: reg, atomically: true, encoding: .utf16)
        defer { try? files.removeItem(at: reg) }
        try wine(["regedit", "/S", reg.path], in: home)
    }

    func portable(_ file: WindowsFile, folder: Bool, archiveRoot: URL? = nil) throws -> URL {
        let dest = drive.appendingPathComponent("WinBridge")
        try file.requireProgram()
        let target = dest.appendingPathComponent(file.url.lastPathComponent)
        if folder {
            if let archiveRoot, file.url.inside(archiveRoot) {
                let components = file.url.pathComponents.dropFirst(archiveRoot.resolvingSymlinksInPath().pathComponents.count)
                try files.copyItem(at: archiveRoot, to: dest)
                return dest.appendingPathComponent(components.joined(separator: "/"))
            }
            guard file.canIncludeFolder, !home.inside(file.url.deletingLastPathComponent()) else {
                throw BridgeError("请先把这款软件和配套文件放进单独的文件夹。")
            }
            try files.copyItem(at: file.url.deletingLastPathComponent(), to: dest)
        } else {
            try files.createDirectory(at: dest, withIntermediateDirectories: false)
            try files.copyItem(at: file.url, to: target)
        }
        return target
    }

    func install(_ file: WindowsFile, extra: [String] = []) throws -> Int32 {
        let windowsPath = "Z:" + file.url.path.replacingOccurrences(of: "/", with: "\\")
        let args = file.isMSI ? ["msiexec", "/i", windowsPath] : [file.url.path]
        return try wine(args + extra, in: file.url.deletingLastPathComponent())
    }

    func programs() -> [URL] {
        guard (try? validateDrive()) != nil else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        guard let walk = files.enumerator(at: drive, includingPropertiesForKeys: keys,
                                          options: [.skipsHiddenFiles]) else { return [] }
        var results = [URL]()
        for case let url as URL in walk {
            let name = url.lastPathComponent.lowercased()
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else { walk.skipDescendants(); continue }
            if values.isDirectory == true {
                if ["windows", "$recycle.bin", "temp", "package cache", "winbridgeshare", "winbridgeruntime",
                    "windows nt", "internet explorer", "windows media player"].contains(name) { walk.skipDescendants() }
                continue
            }
            if values.isRegularFile == true && name.hasSuffix(".exe"),
               let file = try? WindowsFile(url), !file.looksLikeSetup, !file.isHelper, file.url.inside(drive) {
                results.append(url)
            }
        }
        return results.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func makeApp(program: URL, name: String, kind: String = "EXE", ownWindow: Bool = false,
                 repairing: Bool = false, nativeClient: Bool = false, origin: GitHubHint? = nil,
                 repository: String? = nil, shell: Bool = false, verify: Bool = false,
                 applicationIcon: Data? = nil, pairedEntry: String? = nil, template: Bundle = .main) throws -> URL {
        let base = kind == "EXE" ? drive : source
        guard program.inside(base), files.fileExists(atPath: program.path) else {
            throw BridgeError("请选择本次导入的软件目录中的主程序。")
        }
        var browser: String?
        if kind == "EXE" {
            try WindowsFile(program).requireProgram()
            browser = try checkWindowsSupport(program)
        }
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix("."), clean.utf8.count <= 220 else {
            throw BridgeError("请使用简短的应用名，开头不能用点号。")
        }
        guard let main = template.executableURL, let icon = template.url(forResource: "Bridge", withExtension: "icns") else {
            throw BridgeError("启动器文件缺失。请重新解压 Win小桥。")
        }
        try files.createDirectory(at: library.output, withIntermediateDirectories: true)
        let staging = library.output.appendingPathComponent(".\(id.uuidString).app")
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let contents = staging.appendingPathComponent("Contents")
        let executable = contents.appendingPathComponent("MacOS/WinBridge")
        let resources = contents.appendingPathComponent("Resources")
        try files.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createDirectory(at: resources, withIntermediateDirectories: false)
        try files.copyItem(at: main, to: executable)
        let installedIcon = resources.appendingPathComponent("Bridge.icns")
        if let applicationIcon { try applicationIcon.write(to: installedIcon, options: .withoutOverwriting) }
        else { try files.copyItem(at: icon, to: installedIcon) }
        guard let framework = template.privateFrameworksURL?.appendingPathComponent("Sparkle.framework"),
              let license = template.url(forResource: "Sparkle-LICENSE", withExtension: "txt") else {
            throw BridgeError("缺少 Mac 更新组件。请打开完整版小桥。")
        }
        let frameworks = contents.appendingPathComponent("Frameworks")
        try files.createDirectory(at: frameworks, withIntermediateDirectories: false)
        try files.copyItem(at: framework, to: frameworks.appendingPathComponent("Sparkle.framework"))
        try files.copyItem(at: license, to: resources.appendingPathComponent("Sparkle-LICENSE.txt"))
        var target = library.output.appendingPathComponent(clean + ".app")
        var suffix = 2
        while files.fileExists(atPath: target.path) {
            target = library.output.appendingPathComponent("\(clean) \(suffix).app")
            suffix += 1
        }
        let relative = program.resolvingSymlinksInPath().pathComponents.dropFirst(base.resolvingSymlinksInPath().pathComponents.count)
        var info: [String: Any] = [
            "CFBundleIdentifier": "local.winbridge.app.\(id.uuidString)" + (repairing ? ".\(UUID().uuidString)" : ""),
            "CFBundleName": target.baseName, "CFBundleExecutable": "WinBridge",
            "CFBundlePackageType": "APPL", "CFBundleIconFile": "Bridge.icns",
            "CFBundleVersion": template.infoDictionary?["CFBundleVersion"] as? String ?? "1",
            "CFBundleShortVersionString": template.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
            "LSMinimumSystemVersion": "14.0", "CFBundleDevelopmentRegion": "zh_CN",
            "WinBridgeID": id.uuidString, "WinBridgeKind": kind, "WinBridgeProgram": relative.joined(separator: "/"),
            "WinBridgeWindow": ownWindow ? "application" : "console"
        ]
        if let browser { info["WinBridgeWebView2"] = browser }
        if nativeClient || kind == "HTML" {
            info["WinBridgeMacClient"] = "1"
        }
        if kind != "EXE" {
            if let pairedEntry { info["WinBridgePairedEntry"] = pairedEntry }
            for filename in ["inspect_zip.py", "mac_api.py", "check_portable.ps1"] {
                guard let helper = template.url(forResource: filename, withExtension: nil) else {
                    throw BridgeError("缺少源码更新组件。请从完整版小桥重新生成应用。")
                }
                try files.copyItem(at: helper, to: resources.appendingPathComponent(filename))
            }
            if kind == "Python" {
                let zip = resources.appendingPathComponent("PythonProject.zip")
                let helper = resources.appendingPathComponent("inspect_zip.py")
                let result = try execute(library.python, ["-I", "-B", helper.path, "--bundle-python", home.path, zip.path],
                                         in: home, log: home.appendingPathComponent("打包记录.txt"), environment: cleanEnvironment)
                guard result == 0 else { throw BridgeError("未能内嵌项目和依赖。请查看「打包记录.txt」。") }
                info["WinBridgeSnapshot"] = Data(SHA256.hash(data: try Data(contentsOf: zip, options: .mappedIfSafe))).base64EncodedString()
                info["WinBridgeShell"] = shell
                for filename in shell ? ["python.tar.gz", "powershell.tar.gz"] : ["python.tar.gz"] {
                    guard let runtime = template.url(forResource: filename, withExtension: nil) else {
                        throw BridgeError("新版需要额外运行组件，请用完整版小桥导入。")
                    }
                    try files.copyItem(at: runtime, to: resources.appendingPathComponent(filename))
                }
            }
            if let origin {
                info["WinBridgeSourceName"] = origin.name
                info["WinBridgeSourceRef"] = origin.ref
                info["WinBridgeSourceRevision"] = origin.revision
                if let repository { info["WinBridgeRepository"] = repository }
            }
            if let update = try MacUpdate.load(beside: program, root: source) {
                info["SUFeedURL"] = update.feedURL
                info["SUPublicEDKey"] = update.publicEDKey
                info["SURequireSignedFeed"] = true
                info["SUVerifyUpdateBeforeExtraction"] = true
                info["SUAllowsKeyRotationBeforeExtraction"] = false
                info["SURequireFeedBundleIdentifier"] = true
                info["SUEnableAutomaticChecks"] = false
                info["CFBundleIdentifier"] = update.identifier
                info["CFBundleShortVersionString"] = update.version
                info["CFBundleVersion"] = String(update.build)
            }
            if let background = try backgroundFile(for: program) {
                info["WinBridgeBackground"] = background.pathComponents.dropFirst(source.pathComponents.count).joined(separator: "/")
            }
        }
        for key in ["NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription",
                    "NSDownloadsFolderUsageDescription", "NSRemovableVolumesUsageDescription"] {
            info[key] = "「\(clean)」需要按你的选择读取或保存文件。"
        }
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        let code = try execute(URL(fileURLWithPath: "/usr/bin/codesign"),
                               ["--force", "--sign", "-", "--timestamp=none", staging.path],
                               in: home, log: home.appendingPathComponent("签名记录.txt"))
        guard code == 0 else { throw BridgeError("Mac 未能为启动器签名。请查看软件目录里的签名记录。") }
        if verify {
            guard kind == "Python", let bundle = Bundle(url: staging) else { throw BridgeError("无法载入待验证的应用。") }
            try verifyPython(bundle: bundle, entry: relative.joined(separator: "/"))
        }
        try files.moveItem(at: staging, to: target)
        return target
    }

    func launch(relative: String, browser: String? = nil) throws -> Int32 {
        try validateDrive()
        let program = drive.appendingPathComponent(relative)
        guard program.inside(drive), program.pathExtension.lowercased() == "exe",
              files.fileExists(atPath: program.path) else {
            throw BridgeError("找不到 Windows 主程序。请检查软件数据目录是否已移动或删除。")
        }
        try WindowsFile(program).requireProgram()
        return try wine([program.path], in: program.deletingLastPathComponent(), allowInterruption: true, browser: browser)
    }
}

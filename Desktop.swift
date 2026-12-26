import Foundation

extension Library {
    var node: URL { root.appendingPathComponent("Node-24.24.0/node-v24.24.0-darwin-arm64/bin/node") }
    var go: URL { root.appendingPathComponent("Go-1.27.5/go/bin/go") }
    var electron: URL { root.appendingPathComponent("Electron-45.8.2/Electron.app/Contents/MacOS/Electron") }

    func prepareTools(for kind: String, bundle: Bundle) throws {
        if ["JavaScript", "TypeScript", "Electron"].contains(kind) {
            try unpack(bundle, "node.tar.gz", "Node-24.24.0", node,
                       "a729e07b7a04780eaf657544ab0a6d6c25a64a06f835cbc4caf50d9fe4126e14")
        }
        if kind == "Electron" {
            try unpack(bundle, "electron.zip", "Electron-45.8.2", electron,
                       "4b70082b29acbb746d1a0d4f20290ca7f988f2c07a29a2082b2b3b88bac79b1e")
        }
        if kind == "Go" {
            try unpack(bundle, "go.tar.gz", "Go-1.27.5", go,
                       "fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0")
        }
    }
}

enum Tools {
    static let sourceCompilers = [
        "C": "clang", "C++": "clang++", "Objective-C": "clang", "Objective-C++": "clang++",
        "Swift": "swiftc", "SwiftPM": "swift", "Rust": "rustc", "Cargo": "cargo",
        "C#": "dotnet", ".NET": "dotnet", "Java": "javac"
    ]
    static let interpreters = ["Shell": "sh", "Bash": "bash", "Zsh": "zsh", "R": "Rscript",
                               "Ruby": "ruby", "PHP": "php", "Perl": "perl", "Lua": "lua", "JAR": "java"]
    static var bins: [String] {
        let jvms = ["/Library/Java/JavaVirtualMachines", files.homeDirectoryForCurrentUser.path + "/Library/Java/JavaVirtualMachines"]
        return ["/opt/homebrew/bin", "/usr/local/bin", files.homeDirectoryForCurrentUser.path + "/.cargo/bin",
                "/opt/homebrew/opt/openjdk/bin", "/opt/homebrew/opt/openjdk@21/bin",
                "/usr/local/share/dotnet", "/Library/Frameworks/R.framework/Resources/bin"] +
            jvms.flatMap { dir in ((try? files.contentsOfDirectory(atPath: dir)) ?? []).sorted().map { dir + "/" + $0 + "/Contents/Home/bin" } } +
            ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    }

    static func find(_ tool: String) throws -> URL {
        for dir in bins {
            // /usr/bin/java is a macOS stub even on a Mac without a JDK.
            if dir == "/usr/bin" && ["java", "javac", "jar"].contains(tool) { continue }
            let url = URL(fileURLWithPath: dir).appendingPathComponent(tool)
            if files.isExecutableFile(atPath: url.path) { return url }
        }
        let help: String
        switch tool {
        case "java", "javac", "jar": help = "需要安装 Mac 版 JDK。"
        case "rustc", "cargo": help = "需要安装 Rust 工具链。"
        case "dotnet": help = "需要安装 .NET SDK。单个 C# 文件需要 10 或更新版。"
        case "swift", "swiftc", "clang", "clang++": help = "需要安装 Xcode 命令行工具。"
        default: help = "请先安装对应的 Mac 运行环境。"
        }
        throw BridgeError("找不到 \(tool)。\(help)")
    }
}

extension Entry {
    var needsApproval: Bool {
        nativeClient || features?.contains("knownPackages") == true || npm == true || ["SwiftPM", "Cargo", ".NET", "C#", "Go"].contains(kind)
    }

    var toolIssue: String? {
        guard let name = Tools.sourceCompilers[kind] ?? Tools.interpreters[kind] else { return nil }
        do { _ = try Tools.find(name); return nil }
        catch { return error.localizedDescription }
    }
}

extension Workspace {
    var build: URL { home.appendingPathComponent("Build") }
    var binary: URL { build.appendingPathComponent("Program") }

    var cleanEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment.filter {
            ["HOME", "USER", "LOGNAME", "TMPDIR", "__CF_USER_TEXT_ENCODING"].contains($0.key)
        }
        env["PATH"] = ([library.python, library.powershell, library.node, library.go].map { $0.deletingLastPathComponent().path } + Tools.bins).joined(separator: ":")
        env["LANG"] = "zh_CN.UTF-8"
        env["DOTNET_CLI_TELEMETRY_OPTOUT"] = "1"
        env["DOTNET_NOLOGO"] = "1"
        env["GOTOOLCHAIN"] = "local"
        env["GIT_TERMINAL_PROMPT"] = "0"
        return env
    }

    func prepareClient(entry: Entry, program: URL, template: Bundle) throws {
        let kind = entry.kind
        if let issue = entry.toolIssue { throw BridgeError(issue) }
        try library.prepareTools(for: kind, bundle: template)
        let dir = program.deletingLastPathComponent()
        let log = home.appendingPathComponent("构建记录.txt")
        func run(_ tool: URL, _ args: [String], _ cwd: URL) throws {
            let status = try execute(tool, args, in: cwd, log: log, environment: cleanEnvironment)
            guard status == 0 else {
                throw BridgeError("\(kind) 项目没有完成构建，未生成应用。请查看「构建记录.txt」中的原始错误。")
            }
        }
        if entry.npm == true {
            let pkg = dirOfPackage(program)
            let lock = files.fileExists(atPath: pkg.appendingPathComponent("package-lock.json").path)
            let npm = library.node.deletingLastPathComponent().appendingPathComponent("npm")
            try run(npm, [lock ? "ci" : "install", "--omit=dev", "--ignore-scripts", "--no-audit", "--no-fund",
                          "--no-update-notifier", "--userconfig=/dev/null"], pkg)
        }
        if kind == "JavaScript" {
            try run(library.node, ["--check", program.path], dir)
        } else if kind == "TypeScript" {
            // Node's --check parses .ts files as JavaScript in Node 24.
            let parse = "require('node:module').stripTypeScriptTypes(require('node:fs').readFileSync(process.argv[1], 'utf8'), {mode:'transform'})"
            try run(library.node, ["-e", parse, program.path], dir)
        }
        guard kind == "Go" || Tools.sourceCompilers[kind] != nil else { return }
        try files.createDirectory(at: build, withIntermediateDirectories: false)
        let tool = kind == "Go" ? library.go : try Tools.find(Tools.sourceCompilers[kind]!)
        switch kind {
        case "C", "C++", "Objective-C", "Objective-C++":
            let extensions = ["c", "cc", "cpp", "cxx", "m", "mm"]
            let sources = try files.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { extensions.contains($0.pathExtension.lowercased()) }.map(\.path).sorted()
            var flags = kind.hasSuffix("++") ? ["-std=c++17"] : []
            if kind.hasPrefix("Objective-C") { flags += ["-fobjc-arc", "-framework", "Cocoa"] }
            try run(tool, flags + sources + ["-o", binary.path], dir)
        case "Swift":
            let sources = try files.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "swift" }.map(\.path).sorted()
            let text = try String(contentsOf: program, encoding: .utf8)
            let flags = text.contains("@main") ? ["-parse-as-library"] : []
            try run(tool, flags + sources + ["-o", binary.path], dir)
        case "Rust":
            try run(tool, ["--edition=2021", program.path, "-o", binary.path], dir)
        case "Go":
            let module = (dir.pathComponents.indices.reversed()).contains { index in
                let folder = URL(fileURLWithPath: NSString.path(withComponents: Array(dir.pathComponents[...index])))
                return (folder.path == source.path || folder.inside(source)) &&
                    files.fileExists(atPath: folder.appendingPathComponent("go.mod").path)
            }
            let inputs = module ? ["."] : try files.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "go" && !$0.lastPathComponent.hasSuffix("_test.go") }.map(\.path).sorted()
            try run(tool, ["build", "-o", binary.path] + inputs, dir)
        case "SwiftPM", "Cargo":
            let args = kind == "Cargo" ? ["build", "--release", "--target-dir", build.path] :
                ["build", "-c", "release", "--scratch-path", build.path]
            try run(tool, args, dir)
            var productDir = build.appendingPathComponent("release")
            if kind == "SwiftPM" {
                let location = home.appendingPathComponent("SwiftPM.txt")
                let result = try execute(tool, args + ["--show-bin-path"], in: dir, log: location, environment: cleanEnvironment)
                let path = try String(contentsOf: location, encoding: .utf8).split(separator: "\n").last
                guard result == 0, let path else { throw BridgeError("SwiftPM 未返回编译目录。") }
                productDir = URL(fileURLWithPath: String(path))
            }
            guard productDir.inside(build) else { throw BridgeError("编译结果位于项目目录之外。") }
            let bins = try files.contentsOfDirectory(at: productDir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension.isEmpty && files.isExecutableFile(atPath: $0.path) &&
                    (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            guard bins.count == 1 else { throw BridgeError("没有找到唯一的可执行程序，无法自动确定启动文件。") }
            try files.createSymbolicLink(at: binary, withDestinationURL: bins[0])
        case ".NET", "C#":
            try run(tool, ["publish", program.path, "--nologo", "-c", "Release", "-o", build.path,
                           "--self-contained", "false", "-p:UseAppHost=false", "-p:PublishAot=false"], dir)
            let configs = try files.contentsOfDirectory(at: build, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasSuffix(".runtimeconfig.json") }
            guard configs.count == 1 else { throw BridgeError("该项目没有生成可直接启动的 .NET 程序。") }
            let dll = configs[0].deletingPathExtension().deletingPathExtension().appendingPathExtension("dll")
            guard files.fileExists(atPath: dll.path) else { throw BridgeError("未找到 .NET 应用的主文件。") }
            try files.createSymbolicLink(at: binary, withDestinationURL: dll)
        case "Java":
            let classes = build.appendingPathComponent("classes")
            try files.createDirectory(at: classes, withIntermediateDirectories: false)
            try run(tool, ["-proc:none", "-encoding", "UTF-8", "-d", classes.path, program.path], dir)
            let text = try String(contentsOf: program, encoding: .utf8)
            let package = text.firstMatch(of: #/(?m)^\s*package\s+([\w.]+)\s*;/#).map { String($0.1) + "." } ?? ""
            try run(Tools.find("jar"), ["--create", "--file", binary.path, "--main-class", package + program.baseName, "-C", classes.path, "."], dir)
        default: break
        }
    }

    func dirOfPackage(_ script: URL) -> URL {
        var dir = script.deletingLastPathComponent()
        while dir.inside(source) {
            if files.fileExists(atPath: dir.appendingPathComponent("package.json").path) { break }
            dir.deleteLastPathComponent()
        }
        return dir
    }
}

import Foundation

@main
struct UpgradeCheck {
    static func main() {
        do { try run() }
        catch { print("FAIL", error.localizedDescription); exit(1) }
    }

    static func run() throws {
        let builder = Bundle(url: URL(fileURLWithPath: CommandLine.arguments[1]))!
        let temp = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let lib = Library(root: temp.appendingPathComponent("Library"), output: temp.appendingPathComponent("Apps"))
        defer { try? files.removeItem(at: temp) }
        try files.createDirectory(at: lib.root, withIntermediateDirectories: true)
        try files.createDirectory(at: lib.python.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: lib.python, withDestinationURL: Library.local.python)
        func zip(_ name: String, _ content: String, _ sha: String, verify: String = "") throws -> URL {
            let archive = temp.appendingPathComponent(name + ".zip")
            let build = """
            import sys,zipfile
            with zipfile.ZipFile(sys.argv[1],"x") as z:
                z.writestr("Mini-"+sys.argv[2]+"/main.py",sys.argv[3])
                if sys.argv[4]:
                    z.writestr("Mini-"+sys.argv[2]+"/macos/verify.py",sys.argv[4])
                z.comment=sys.argv[2].encode()
            """
            let result = try execute(lib.python, ["-I","-B","-c",build,archive.path,sha,content,verify],
                                     in: temp, log: temp.appendingPathComponent("zip.log"))
            guard result == 0 else { throw BridgeError("cannot build test input") }
            return archive
        }
        let before = String(repeating: "a", count: 40), after = String(repeating: "b", count: 40)
        let pack = SourcePackage()
        let report = try pack.read(zip("old","print(41)",before), library: lib, template: builder)
        let job = Workspace(lib)
        let app = try job.buildSource(pack, entry: report.automatic!, name: "Upgrade", template: builder)
        let template = Bundle(url: app)!
        let profile = try job.dataFolder(false, windows: false)
        try Data("ok".utf8).write(to: profile.appendingPathComponent("settings"))
        let original = try InstalledLauncher(app, library: lib)
        let version = GitHub.SourceVersion(repository: "test/Mini", ref: "main", revision: after)
        for bad in [try zip("wrong","print(42)",before),try zip("windows","import winreg",after)] {
            let rejected = try? SourceUpdate(app: app, archive: bad, version: version, library: lib, template: template)
            guard rejected == nil else { throw BridgeError("bad version accepted") }
            try original.validateStart(app)
        }
        print("PASS invalid revision and Windows-only code rejected, old app intact")
        for (name, main, verify, reason) in [("absent", "import nonexistent_winbridge_test_module", "", "缺少启动"),
                                              ("broken", "print(99)", "raise SystemExit(1)", "自检失败")] {
            let candidate = try SourceUpdate(app: app, archive: zip(name,main,after,verify: verify), version: version,
                                             library: lib, template: template)
            do {
                _ = try candidate.install(template: template)
                throw BridgeError("bad version installed")
            } catch let problem as BridgeError where problem.message.contains(reason) { }
            try original.validateStart(app)
        }
        print("PASS missing dependency and failed application self-test prevented replacement")
        let code = "from pathlib import Path\nimport os\nassert (Path(os.environ['APPDATA'])/'settings').read_text()=='ok'\nprint(42)"
        let upgrade = try SourceUpdate(app: app, archive: zip("good",code,after,verify: "import os\nassert os.environ['WINBRIDGE_VERIFY']=='1'"), version: version, library: lib, template: template)
        let backup = try upgrade.install(template: template)
        for (path, expected) in [(app, "42"), (backup,"41")] {
            let current = try InstalledLauncher(path, library: lib)
            try current.validateStart(path)
            let task = try current.job.script(kind: current.kind, path: current.relative)
            let status = try execute(task.executableURL!, task.arguments!, in: task.currentDirectoryURL!,
                                     log: current.job.log, environment: task.environment)
            let value = try String(contentsOf: current.job.log, encoding: .utf8)
            guard status == 0, value.trimmingCharacters(in: .whitespacesAndNewlines) == expected else {
                throw BridgeError("wrong source version or config " + value)
            }
        }
        print("PASS source update from launcher, preserved profile, atomic swap, upgraded program 42 and rollback program 41")
    }
}

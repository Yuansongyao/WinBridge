import Foundation

@main
struct Checks {
    static func main() throws {
        let temp = files.temporaryDirectory
        let log = temp.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: log) }
        func run(_ command: String, allow: Bool) throws -> Int32 {
            try execute(URL(fileURLWithPath: "/bin/sh"), ["-c", command], in: temp, log: log,
                        allowInterruption: allow)
        }
        let stopped = try run("kill -TERM $$", allow: true)
        let failed = try run("exit 15", allow: true)
        let installer = try run("kill -TERM $$", allow: false)
        precondition(stopped == 0 && failed == 15 && installer != 0)
        print("PASS · 区分终止信号、程序错误和安装中断")
        let hint = RunIssue.message("未指定" + "上游中转站地址", status: nil)
        precondition(hint?.contains("不会代填") == true)
        precondition(RunIssue.message("ModuleNotFoundError", status: 1)?.contains("缺少 Python") == true)
        precondition(RunIssue.message("WB 42", status: 0) == nil)
        func entry(_ kind: String, _ rank: Int) -> Entry {
            Entry(path: "demo", kind: kind, reason: "", requirements: nil, packages: nil, npm: nil, gui: nil, rank: rank)
        }
        func report(_ entries: [Entry]) -> SourceReport {
            SourceReport(name: "Test", summary: "", entries: entries, blocker: nil, github: nil)
        }
        precondition(report([entry("Python", 45)]).automatic == nil)
        precondition(report([entry("Python", 0), entry("PowerShell", 0)]).automatic == nil)
        precondition(report([entry("Python", 0)]).windowsFiles.blocker != nil)
        let zip = report([entry("Python", 0), entry("EXE", 22)]).windowsFiles
        precondition(zip.automatic?.kind == "EXE" && zip.entries.count == 1)
        let digest = "sha256:" + String(repeating: "a", count: 64)
        func supports(_ name: String, _ hash: String?, host: String = "github.com") -> Bool {
            let url = URL(string: "https://\(host)/org/demo/releases/download/v1/\(name)")!
            return ReleaseFile(name: name, size: 1024, digest: hash, browser_download_url: url)
                .supported(repository: "org/demo")
        }
        precondition(supports("demo-x64.zip", digest))
        precondition(supports("demo-win.exe", digest))
        precondition(!supports("demo.msi", nil))
        precondition(!supports("demo.msi", digest, host: "example.com"))
        precondition(!supports("demo-darwin-x64.zip", digest))
        precondition(!supports("demo-linux-x64.zip", digest))
        print("PASS · 运行提示、入口选择、Windows 发布包筛选")
        let feed = "https://example.invalid/mac/appcast.xml"
        let key = Data(repeating: 1, count: 32).base64EncodedString()
        precondition(MacUpdate.valid(feed: feed, key: key))
        precondition(!MacUpdate.valid(feed: feed, key: ""))
        precondition(!MacUpdate.valid(feed: "http://example.invalid/appcast.xml", key: key))
        for package in ["Client-macOS.zip", "Client.dmg", "Client.pkg"] {
            precondition(MacUpdate.accepts(URL(string: "https://example.invalid/" + package)!))
        }
        for package in ["Client.exe", "install.msi", "Client-Windows.zip", "Client.exe.zip", "Client-Win64.zip"] {
            precondition(!MacUpdate.accepts(URL(string: "https://example.invalid/" + package)!))
        }
        let job = Workspace()
        precondition((try? job.checkShare(files.homeDirectoryForCurrentUser)) == nil)
        precondition((try? job.checkShare(files.homeDirectoryForCurrentUser.appendingPathComponent("Library"))) == nil)
        var detected = WindowsRequirements()
        try "WebView2Loader.dll".data(using: .utf16)!.write(to: log)
        try detected.inspect(log)
        precondition(detected.edge && detected.problem != nil)
        detected.bundledEdge = true
        precondition(detected.problem == nil)
        try "powershell.exe schtasks".data(using: .utf8)!.write(to: log)
        try detected.inspect(log)
        precondition(detected.desktopShell && detected.system && detected.problem != nil)
        print("PASS · Mac 更新来源与包类型、目录限制、WebView2 和 Windows 系统依赖")
    }
}

import Foundation
import CryptoKit

@main
struct Smoke {
    static func main() {
        do { try check() }
        catch { print("FAIL", error.localizedDescription); exit(1) }
    }

    static func check() throws {
        let args = CommandLine.arguments
        let builder = Bundle(url: URL(fileURLWithPath: args[1]))!
        try Library.local.prepareRuntime(bundle: builder)
        let msi = try WindowsFile(URL(fileURLWithPath: args[2]))
        let hash = SHA256.hash(data: try Data(contentsOf: msi.url)).map { String(format: "%02x", $0) }.joined()
        precondition(hash == "6dc822569e777d9a3ecd5ffcbc22b55600af87e6c5d9810a64e8566cf5a4af9f")
        let output = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = Library(root: Library.local.root, output: output)
        let job = Workspace(library)
        let other = Workspace(library)
        print("7-Zip test", job.id, other.id)
        fflush(stdout)
        try job.prepare()
        let desktop = job.drive.appendingPathComponent("users/\(NSUserName())/Desktop")
        let link = try? files.destinationOfSymbolicLink(atPath: desktop.path)
        precondition(link == nil)
        let baseline = Set(job.programs())
        let result = try job.install(msi, extra: ["/qn", "REBOOT=ReallySuppress"])
        guard result == 0 else { throw BridgeError("安装失败 \(result) \(job.log.path)") }
        let entries = job.programs().filter { !baseline.contains($0) }
        print("MSI installed", entries.map { $0.lastPathComponent })
        guard let gui = job.recommendedProgram(entries), gui.lastPathComponent == "7zFM.exe" else {
            throw BridgeError("没有选中图形主程序")
        }
        let legacy = job.drive.appendingPathComponent("Setup.exe")
        try files.copyItem(at: gui, to: legacy)
        guard (try? job.makeApp(program: legacy, name: "Setup", template: builder)) == nil,
              !job.programs().contains(legacy) else { throw BridgeError("安装程序被误选") }
        let repaired = try job.makeApp(program: gui, name: "WB12-7Zip", repairing: true, template: builder)
        let launcher = try InstalledLauncher(repaired, library: library)
        try launcher.validateStart(repaired)
        guard launcher.job.id == job.id, launcher.original == "7zFM.exe",
              launcher.relative == "Program Files/7-Zip/7zFM.exe" else { throw BridgeError("入口映射有误") }
        print("PASS Setup.exe excluded, Info.plist", launcher.relative)
        guard let exe = entries.first(where: { $0.lastPathComponent == "7z.exe" }),
              entries.contains(where: { $0.lastPathComponent == "7zFM.exe" }) else { throw BridgeError("未找到 7-Zip") }
        let first = try job.makeApp(program: exe, name: "测试 7-Zip", template: builder)
        let share = files.homeDirectoryForCurrentUser.appendingPathComponent("WB12-\(UUID().uuidString)")
        try files.createDirectory(at: share, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: share) }
        try job.connect(share, windows: true)
        let input = share.appendingPathComponent("input.txt")
        try Data("42".utf8).write(to: input)
        let zipped = try job.wine([exe.path, "a", "W:\\test.7z", "W:\\input.txt"], in: job.drive)
        guard zipped == 0, files.fileExists(atPath: share.appendingPathComponent("test.7z").path) else {
            throw BridgeError("Mac 共享目录未生效")
        }
        try job.disconnect(windows: true)
        guard try String(contentsOf: input, encoding: .utf8) == "42", job.sharedPath == nil else {
            throw BridgeError("取消共享时原文件丢失")
        }
        print("PASS 7-Zip W: read, compress, disconnect")
        fflush(stdout)
        try other.prepare()
        let portable = try other.portable(WindowsFile(exe), folder: true)
        let second = try other.makeApp(program: portable, name: "测试 7-Zip", template: builder)
        precondition(first != second && second.baseName.hasSuffix(" 2"))
        for (space, app) in [(job, first), (other, second)] {
            let bundle = Bundle(url: app)!
            let signer = Process()
            signer.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            signer.arguments = ["--verify", "--strict", app.path]
            try signer.run()
            signer.waitUntilExit()
            precondition(signer.terminationStatus == 0)
            let run = Process()
            run.executableURL = bundle.executableURL!
            try run.run()
            let until = Date().addingTimeInterval(45)
            while run.isRunning && Date() < until { Thread.sleep(forTimeInterval: 0.25) }
            if run.isRunning { run.terminate(); throw BridgeError("启动器超时 \(space.log.path)") }
            let text = String(decoding: try Data(contentsOf: space.log), as: UTF8.self)
            guard text.contains("7-Zip") && text.contains("Usage:") else {
                throw BridgeError("未看到 7-Zip 的帮助文字 \(space.log.path)")
            }
            print("PASS", app.lastPathComponent, text.split(separator: "\n").first(where: { $0.contains("7-Zip") })!)
        }
        for item in [job, other] {
            let server = library.wine.deletingLastPathComponent().appendingPathComponent("wineserver")
            try execute(server, ["-w"], in: item.home, log: item.home.appendingPathComponent("wait.txt"),
                        environment: ["WINEPREFIX":item.prefix.path, "HOME":files.homeDirectoryForCurrentUser.path])
            try files.removeItem(at: item.home)
        }
        try files.removeItem(at: output)
    }
}

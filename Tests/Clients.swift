import Foundation

@main
struct Clients {
    static func main() throws {
        let args = CommandLine.arguments
        let builder = Bundle(url: URL(fileURLWithPath: args[1]))!
        let samples = URL(fileURLWithPath: args[2])
        let temp = files.temporaryDirectory.appendingPathComponent("Clients-\(UUID().uuidString)")
        let lib = Library(root: temp.appendingPathComponent("Library"), output: temp.appendingPathComponent("Apps"))
        defer { try? files.removeItem(at: temp) }
        try lib.prepareRuntime(bundle: builder)
        var count = 0
        var failures = 0
        for url in try files.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) where url.pathExtension == "zip" {
            let job = Workspace(lib)
            let pack = SourcePackage()
            do {
                let report = try pack.read(url, library: lib, template: builder)
                guard let entry = report.automatic else { throw BridgeError(report.explanation) }
                if url.baseName == "inferred" {
                    guard entry.needsApproval, entry.clientDetails?.contains("PyYAML") == true,
                          entry.packages == ["Pillow", "PyYAML", "requests"] else {
                        throw BridgeError("missing dependency confirmation")
                    }
                }
                let app = try job.buildSource(pack, entry: entry, name: report.name, template: builder)
                let info = Bundle(url: app)!.infoDictionary!
                let config = temp.appendingPathComponent("Test Settings")
                if entry.webview {
                    guard entry.macBackend, entry.needsApproval, let worker = info["WinBridgeBackground"] as? String,
                          info["WinBridgeMacClient"] as? String == "1" else { throw BridgeError("Native metadata missing") }
                    try files.createDirectory(at: config, withIntermediateDirectories: true)
                    let translated = try String(contentsOf: job.source.appendingPathComponent(entry.path), encoding: .utf8)
                    guard !translated.contains("windows.exe"), !translated.contains("powershell.exe"),
                          !translated.contains("edgechromium"), !translated.contains("explorer.exe") else {
                        throw BridgeError("Windows call still in Mac program")
                    }
                    let launcher = try InstalledLauncher(app, library: lib)
                    try launcher.validateStart(app)
                    guard launcher.identifier.hasPrefix("local.winbridge.app.mac-"),
                          info["CFBundleVersion"] as? String == "7",
                          info["SUEnableAutomaticChecks"] as? Bool == false,
                          info["SURequireSignedFeed"] as? Bool == true,
                          info["SURequireFeedBundleIdentifier"] as? Bool == true,
                          info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
                          info["SUFeedURL"] as? String == "https://example.invalid/mac/appcast.xml" else {
                        throw BridgeError("Missing Mac update configuration")
                    }
                    print("PASS Mac update metadata, stable ID, automatic checks opt-in")
                    let process = try job.script(kind: "Python", path: worker, config: config)
                    let result = try execute(process.executableURL!, process.arguments!, in: process.currentDirectoryURL!,
                                             log: job.log, environment: process.environment)
                    guard result == 0, try String(contentsOf: job.log, encoding: .utf8).contains("worker ready") else {
                        throw BridgeError("Mac worker failed")
                    }
                    print("PASS Mac worker, removed Windows updater and PowerShell calls")
                }
                var runtime = job
                if entry.kind == "Python" {
                    let empty = Library(root: temp.appendingPathComponent("Empty-\(job.id)"), output: lib.output)
                    runtime = Workspace(empty, id: job.id)
                    try runtime.restorePython(from: Bundle(url: app)!)
                    guard !files.fileExists(atPath: empty.wine.path) else { throw BridgeError("unexpected Wine dependency") }
                    if entry.webview {
                        guard files.isExecutableFile(atPath: empty.powershell.path),
                              files.isExecutableFile(atPath: runtime.envPython.path) else { throw BridgeError("missing bundled runtime") }
                        print("PASS fresh offline Python workspace restored with dependencies and PowerShell, no Wine")
                    }
                }
                let task = try runtime.script(kind: info["WinBridgeKind"] as! String, path: info["WinBridgeProgram"] as! String,
                                          config: entry.webview ? config : nil, nativeClient: entry.nativeClient)
                let code = try execute(task.executableURL!, task.arguments ?? [], in: task.currentDirectoryURL!, log: job.log, environment: task.environment)
                let output = try String(contentsOf: job.log, encoding: .utf8)
                guard code == 0, output.contains("WB 42") else { throw BridgeError("exit \(code) \(output.prefix(500))") }
                if entry.webview {
                    guard try String(contentsOf: config.appendingPathComponent("result.txt"), encoding: .utf8) == "42\n" else {
                        throw BridgeError("wrong output path")
                    }
                    guard output.contains("PASS Finder and pasteboard"), output.contains("PASS task lifecycle") else { throw BridgeError("Mac APIs not exercised") }
                    print("PASS private NSPasteboard round trip, Finder command arguments")
                    print("PASS app-local schedule create, worker run/end twice, query, delete")
                    print("PASS imported modules, JSON through arm64 PowerShell with Unicode parameter")
                    guard output.contains("PASS native tray") else { throw BridgeError("Mac tray not exercised") }
                    print("PASS pystray → NSStatusBar image and menu callback")
                    print("PASS WKWebView → Python → Mac file → JavaScript")
                    // Launch the generated Mac executable as well. Use only its fresh random workspace.
                    let userJob = Workspace(id: job.id)
                    guard !files.fileExists(atPath: userJob.home.path),
                          (try? files.destinationOfSymbolicLink(atPath: userJob.home.path)) == nil else {
                        throw BridgeError("unexpected existing workspace")
                    }
                    defer {
                        if (try? userJob.validateHome()) != nil && userJob.home.inside(Library.local.root) {
                            try? files.removeItem(at: userJob.home)
                        }
                    }
                    // Exercise Launch Services at the normal install location, outside the compiler's temp directory.
                    let testDir = Library.local.output.appendingPathComponent("WB13-Test-\(job.id)")
                    try files.createDirectory(at: testDir, withIntermediateDirectories: true)
                    defer { try? files.removeItem(at: testDir) }
                    let installed = testDir.appendingPathComponent(app.lastPathComponent)
                    try files.copyItem(at: app, to: installed)
                    let client = Process()
                    client.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    client.arguments = ["-n", "-g", "-W", installed.path]
                    try client.run()
                    let deadline = Date().addingTimeInterval(45)
                    while client.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
                    if client.isRunning { client.terminate(); throw BridgeError("app did not complete") }
                    let marker = userJob.profile.appendingPathComponent("AppData/Roaming/button-result.txt")
                    guard client.terminationStatus == 0, try String(contentsOf: marker, encoding: .utf8) == "42" else {
                        throw BridgeError("generated Mac app did not complete its workflow")
                    }
                    print("PASS Launch Services, generated arm64 .app, WKWebView button, default profile result and application exit")
                }
                print("PASS", url.baseName, entry.kind, "WB 42")
                count += 1
            } catch {
                failures += 1
                print("FAIL", url.baseName, error.localizedDescription)
                let log = job.home.appendingPathComponent("构建记录.txt")
                if let text = try? String(contentsOf: log, encoding: .utf8) { print(text.prefix(800)) }
                if let text = try? String(contentsOf: job.log, encoding: .utf8) { print(text.suffix(1300)) }
                if let text = try? String(contentsOf: job.home.appendingPathComponent("后台适配.txt"), encoding: .utf8) { print(text.suffix(1000)) }
                if let text = try? String(contentsOf: job.home.appendingPathComponent("打包记录.txt"), encoding: .utf8) { print(text.suffix(1000)) }
            }
            fflush(stdout)
        }
        print("passed \(count), failed \(failures)")
        if failures > 0 || count == 0 { exit(1) }
    }
}

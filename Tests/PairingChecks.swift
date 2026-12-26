import Foundation
import ImageIO

@main
struct PairingChecks {
    static func main() {
        do { try check() }
        catch { print("FAIL", error.localizedDescription); exit(1) }
    }

    static func check() throws {
        let args = CommandLine.arguments
        let builder = Bundle(url: URL(fileURLWithPath: args[1]))!
        let samples = URL(fileURLWithPath: args[2])
        let exe = samples.appendingPathComponent("RiverNote.exe")
        let zip = samples.appendingPathComponent("RiverNote-main.zip")
        let before = try [exe, zip].map { try Data(contentsOf: $0) }
        let temp = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let lib = Library(root: temp.appendingPathComponent("Library"), output: temp.appendingPathComponent("Apps"))
        defer { try? files.removeItem(at: temp) }
        try lib.preparePython(bundle: builder, shell: false)
        func expect(_ flag: Bool, _ reason: String) throws {
            if !flag { throw BridgeError(reason) }
        }
        func review(_ name: String, _ package: SourcePackage = SourcePackage(), program: String = "RiverNote.exe") throws -> PairReview {
            try package.reviewPair(archive: samples.appendingPathComponent(name + ".zip"),
                                   exe: samples.appendingPathComponent(program), library: lib, template: builder)
        }
        try expect(PairReview.filesForPair([zip, exe])?.exe == exe && PairReview.filesForPair([exe, zip])?.archive == zip &&
                   PairReview.filesForPair([zip, zip]) == nil && PairReview.filesForPair([exe, zip, exe]) == nil &&
                   PairReview.filesForPair([URL(fileURLWithPath: "/x.ZIP"), URL(fileURLWithPath: "/x.ExE")]) != nil, "pair routing")
        let broken = try? review("RiverNote-main", program: "invalid.exe")
        try expect(broken == nil, "accepted non-PE file")
        let unknown = try review("no-version")
        let installer = try review("RiverNote-main", program: "Setup.exe")
        try expect(!unknown.matched && unknown.blocker == nil && unknown.metadata.sourceVersion.isEmpty &&
                   !installer.matched && installer.icon == nil, "name alone or installer marked as verified")
        print("PASS order, case, multiple inputs, invalid EXE, unknown version and installer confirmation")
        for name in ["newer", "wrong-name"] {
            let pack = SourcePackage()
            let pair = try review(name, pack)
            let job = Workspace(lib)
            try expect(pair.metadata.status == "conflict" && pair.blocker != nil, "missed conflict")
            let output = try? job.buildSource(pack, entry: pair.candidates.first!, name: "Blocked", pair: pair, template: builder)
            try expect(output == nil && !files.fileExists(atPath: job.home.path), "conflict passed build guard")
        }
        for name in ["web", "windows", "missing"] {
            let pair = try review(name)
            try expect(pair.blocker != nil && pair.recommended == nil, "non-source fallback")
        }
        let mac = try review("mac")
        try expect(mac.recommended?.projectPath == "macos/main.py", "missing Mac priority")
        try expect(!files.fileExists(atPath: lib.output.path), "inspection created applications")
        print("PASS name and version conflict, no HTML/EXE fallback, missing declared entry, explicit Mac entry priority, no installation")
        let pack = SourcePackage()
        let pair = try review("RiverNote-main", pack)
        guard pair.matched, let chosen = pair.recommended, let icon = pair.icon else {
            throw BridgeError("missing match, entry or icon")
        }
        try expect(chosen.projectPath == "desktop.py" && chosen.path == pair.metadata.specEntry &&
                   chosen.features?.contains("nativeFiles") == true && chosen.verify &&
                   pair.source.automatic?.projectPath == "main.py", "failed to use .spec")
        let job = Workspace(lib)
        let app = try job.buildSource(pack, entry: chosen, name: "RiverNote", pair: pair, useIcon: true, template: builder)
        let installed = try InstalledLauncher(app, library: lib)
        try installed.validateStart(app)
        let iconURL = app.appendingPathComponent("Contents/Resources/Bridge.icns")
        guard let source = CGImageSourceCreateWithURL(iconURL as CFURL, nil) else { throw BridgeError("unreadable ICNS") }
        try expect(try Data(contentsOf: iconURL) == icon && CGImageSourceGetCount(source) >= 5 &&
                   CGImageSourceCreateImageAtIndex(source, 0, nil) != nil, "icon conversion")
        let report = try String(contentsOf: job.home.appendingPathComponent("配对检查.txt"), encoding: .utf8)
        try expect(report.contains("2.3.0") && report.contains("desktop.py") && installed.kind == "Python" &&
                   installed.relative == chosen.path && !files.fileExists(atPath: lib.wine.path), "incorrect report or entry")
        try expect(try execute(URL(fileURLWithPath: "/usr/bin/codesign"), ["--verify", "--strict", "--deep", app.path],
                               in: temp, log: job.log) == 0, "signature")
        let task = try job.script(kind: installed.kind, path: installed.relative, nativeClient: true)
        let status = try execute(task.executableURL!, task.arguments!, in: task.currentDirectoryURL!, log: job.log, environment: task.environment)
        let output = try String(contentsOf: job.log, encoding: .utf8)
        try expect(status == 0 && output.contains("RiverNote OK"), "run failed: " + output)
        try expect(try [exe, zip].map { try Data(contentsOf: $0) } == before, "input modified")
        print("PASS .spec overrides main.py, converted icon, strict signature, report, project test, file round trip, no Wine, unchanged inputs")
        let template = Bundle(url: app)!
        let changed = try? SourceUpdate(app: app, archive: samples.appendingPathComponent("other-entry.zip"), version: nil,
                                        library: lib, template: template)
        try expect(changed == nil, "update silently changed launch file")
        let upgrade = try SourceUpdate(app: app, archive: samples.appendingPathComponent("newer.zip"), version: nil,
                                       library: lib, template: template)
        try expect(upgrade.entry.projectPath == "desktop.py", "lost paired entry during update")
        _ = try upgrade.install(template: template)
        let newer = try InstalledLauncher(app, library: lib)
        try newer.validateStart(app)
        try expect(try Data(contentsOf: iconURL) == icon && newer.relative == "RiverNote-2.4.0/desktop.py", "updated app")
        print("PASS paired source update preserves icon and chosen entry across ZIP root rename, rejects missing entry")
    }
}

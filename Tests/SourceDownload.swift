import Foundation

// Only retrieve source metadata and the immutable ZIP. Never launch or install downloaded code.
@main
struct SourceDownload {
    static func main() async {
        do {
            let hint = GitHubHint(name: "yt-dlp", revision: "8e2116f51251506f0f041f089695a375b528ed4b", ref: "2026.12.06")
            let repo = try await GitHub.repository(hint)
            guard repo == "yt-dlp/yt-dlp", let version = try await GitHub.newerSource(hint, repository: repo) else {
                throw BridgeError("未找到预期仓库或后续版本")
            }
            let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try files.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: temp) }
            let archive = try await version.download(to: temp)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = ["-z", archive.path]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let response = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0, response.split(separator: "\n").last == Substring(version.revision) else {
                throw BridgeError("ZIP 注释和版本不一致")
            }
            print("PASS GitHub", repo, hint.ref, "→", version.ref, version.revision, "source ZIP commit matched")
        } catch { print("FAIL", error.localizedDescription); exit(1) }
    }
}

import Foundation

@main
struct PublicReleaseTest {
    static func main() async throws {
        let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: temp) }
        let hint = GitHubHint(name: "7zip", revision: "d3296e39e1f1f92c7b41c0c3848e65640428d42d", ref: "26.06")
        let release = try await GitHub.lookup(hint)
        guard release.exact, release.repository == "ip7z/7zip",
              let asset = release.assets.first, asset.name == "7z2606-x64.msi",
              asset.digest == "sha256:6dc822569e777d9a3ecd5ffcbc22b55600af87e6c5d9810a64e8566cf5a4af9f" else {
            throw BridgeError("测试发布记录已变化")
        }
        let file = try await release.download(asset, to: temp)
        let msi = try WindowsFile(file)
        precondition(msi.isMSI)
        print("PASS", release.repository, release.tag, file.lastPathComponent, asset.size, "SHA256")
    }
}

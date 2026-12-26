import Foundation
import CryptoKit

/// GitHub puts the commit SHA in a source ZIP's comment. It is a search hint, not a signature.
struct GitHubHint: Decodable {
    let name: String
    let revision: String
    let ref: String
}

struct ReleaseFile: Decodable, Hashable {
    let name: String
    let size: Int
    let digest: String?
    let browser_download_url: URL

    func supported(repository: String) -> Bool {
        let url = browser_download_url
        let lower = name.lowercased()
        guard (1...1_073_741_824).contains(size),
              digest?.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil,
              url.scheme == "https", url.host == "github.com", url.user == nil, url.port == nil,
              url.path.hasPrefix("/\(repository)/releases/download/"),
              url.lastPathComponent == name, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"),
              lower.range(of: #"(?:arm64|aarch64|[-_.]arm[.-]|darwin|macos|osx|linux|freebsd|symbols|debug|sources?)"#, options: .regularExpression) == nil else { return false }
        return lower.hasSuffix(".msi") || lower.hasSuffix(".exe") ||
            (lower.hasSuffix(".zip") && lower.range(of: #"(?:windows|win32|win64|win[-_.]|[-_.](?:x64|amd64|x86(?:_64)?)[-_.])"#, options: .regularExpression) != nil)
    }

    var priority: Int {
        let lower = name.lowercased()
        let is64 = ["x64", "amd64", "win64", "x86_64"].contains { lower.contains($0) }
        return (is64 ? 0 : 3) + (lower.hasSuffix(".msi") ? 0 : (lower.hasSuffix(".exe") ? 1 : 2))
    }
}

struct WindowsRelease {
    let repository: String
    let tag: String
    let exact: Bool
    let assets: [ReleaseFile]

    func download(_ asset: ReleaseFile, to folder: URL) async throws -> URL {
        guard assets.contains(asset), asset.supported(repository: repository) else {
            throw BridgeError("文件与发布记录不一致，已停止下载。")
        }
        var request = URLRequest(url: asset.browser_download_url)
        request.timeoutInterval = 120
        let (temp, response) = try await GitHub.session.download(for: request)
        defer { try? files.removeItem(at: temp) }
        let url = response.url
        guard (response as? HTTPURLResponse)?.statusCode == 200, url?.scheme == "https",
              ["github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"].contains(url?.host ?? ""),
              try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize == asset.size else {
            throw BridgeError("下载地址或文件大小与发布记录不符，已停止。")
        }
        let data = try Data(contentsOf: temp, options: .mappedIfSafe)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard asset.digest == "sha256:" + hash else { throw BridgeError("文件校验失败。没有安装或运行下载的文件。") }
        let directory = folder.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        let result = directory.appendingPathComponent(asset.name)
        try files.moveItem(at: temp, to: result)
        return result
    }
}

enum GitHub {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 300
        config.httpAdditionalHeaders = ["User-Agent": "WinBridge-macOS/1.4.1"]
        return URLSession(configuration: config)
    }()

    private struct Repo: Decodable { let full_name: String; let fork: Bool }
    private struct Repos: Decodable { let items: [Repo] }
    private struct Commit: Decodable { let sha: String }
    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [ReleaseFile]
    }

    private static func request<T: Decodable>(_ path: String) async throws -> T {
        guard let url = URL(string: "https://api.github.com/" + path) else { throw BridgeError("仓库地址无效。") }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https",
              response.url?.host == "api.github.com", response.url?.path == url.path else {
            throw BridgeError("GitHub 接口暂不可用，或已达到查询上限。")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func repository(_ hint: GitHubHint) async throws -> String {
        guard hint.name.range(of: #"^[A-Za-z0-9_.-]{1,100}$"#, options: .regularExpression) != nil,
              hint.revision.range(of: #"^[0-9a-f]{40}$"#, options: .regularExpression) != nil else {
            throw BridgeError("未找到 GitHub 源码包的版本标记。")
        }
        let results: Repos = try await request("search/repositories?q=\(hint.name)+in:name&per_page=15")
        let repos = results.items.filter {
            !$0.fork && $0.full_name.range(of: #"^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
                && $0.full_name.lowercased().hasSuffix("/" + hint.name.lowercased())
        }
        var matches = [String]()
        for repo in repos.prefix(4) {
            let commit: Commit? = try? await request("repos/\(repo.full_name)/commits/\(hint.revision)")
            if commit?.sha == hint.revision { matches.append(repo.full_name) }
        }
        guard matches.count == 1, let repo = matches.first else {
            throw BridgeError("无法用提交编号确定唯一仓库，没有下载文件。")
        }
        return repo
    }

    static func lookup(_ hint: GitHubHint) async throws -> WindowsRelease {
        let repo = try await repository(hint)
        let releases: [Release] = try await request("repos/\(repo)/releases?per_page=20")
        let stable = releases.filter { !$0.draft && !$0.prerelease }
        func version(_ value: String) -> String { value.hasPrefix("v") ? String(value.dropFirst()) : value }
        let target = stable.first { version($0.tag_name) == version(hint.ref) }
        let release = target ?? stable.first { $0.assets.contains { $0.supported(repository: repo) } }
        guard let release, let tag = release.tag_name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw BridgeError("仓库 \(repo) 近期没有可校验的 Windows 正式版。")
        }
        let commit: Commit = try await request("repos/\(repo)/commits/\(tag)")
        let assets = release.assets.filter { $0.supported(repository: repo) }
            .sorted { $0.priority == $1.priority ? $0.name < $1.name : $0.priority < $1.priority }
        guard !assets.isEmpty else { throw BridgeError("没有找到可核对 SHA256 的 Windows 发布文件。") }
        return WindowsRelease(repository: repo, tag: release.tag_name, exact: commit.sha == hint.revision, assets: assets)
    }

    struct SourceVersion {
        let repository: String
        let ref: String
        let revision: String

        func download(to folder: URL) async throws -> URL {
            guard GitHub.valid(repository, revision),
                  let url = URL(string: "https://codeload.github.com/\(repository)/zip/\(revision)") else {
                throw BridgeError("源码地址无效。")
            }
            let (temp, response) = try await GitHub.session.download(from: url)
            defer { try? files.removeItem(at: temp) }
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == url,
                  let size = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...268_435_456).contains(size) else { throw BridgeError("下载失败或源码 ZIP 超过 256 MB。") }
            let target = folder.appendingPathComponent("\(revision).zip")
            try files.moveItem(at: temp, to: target)
            return target
        }
    }

    private static func valid(_ repo: String, _ sha: String) -> Bool {
        repo.range(of: #"^[A-Za-z0-9-]{1,39}/[A-Za-z0-9_.-]{1,100}$"#, options: .regularExpression) != nil &&
        !repo.hasSuffix("/.") && !repo.hasSuffix("/..") &&
        sha.range(of: #"^[a-f0-9]{40}$"#, options: .regularExpression) != nil
    }

    static func newerSource(_ hint: GitHubHint, repository repo: String) async throws -> SourceVersion? {
        guard valid(repo, hint.revision), repo.lowercased().hasSuffix("/" + hint.name.lowercased()) else {
            throw BridgeError("项目名称与已确认的仓库不符。")
        }
        let ref: String
        if ["main", "master", "develop"].contains(hint.ref) {
            ref = hint.ref
        } else {
            let release: Release = try await request("repos/\(repo)/releases/latest")
            guard !release.draft, !release.prerelease,
                  release.tag_name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$"#, options: .regularExpression) != nil else {
                throw BridgeError("没有可核对的正式版本。")
            }
            ref = release.tag_name
        }
        let head: Commit = try await request("repos/\(repo)/commits/\(ref)")
        guard valid(repo, head.sha) else { throw BridgeError("GitHub 未返回有效的提交编号。") }
        if head.sha == hint.revision { return nil }
        struct Comparison: Decodable { let status: String; let base_commit: Commit }
        let comparison: Comparison = try await request("repos/\(repo)/compare/\(hint.revision)...\(head.sha)?per_page=1")
        guard comparison.base_commit.sha == hint.revision else { throw BridgeError("无法验证起始版本。") }
        if comparison.status == "behind" { return nil }
        guard comparison.status == "ahead" else { throw BridgeError("两个版本的历史已经分叉。没有替换应用。") }
        return SourceVersion(repository: repo, ref: ref, revision: head.sha)
    }
}

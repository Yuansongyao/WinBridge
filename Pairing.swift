import Foundation
import ImageIO

struct PairMetadata: Decodable {
    let product: String
    let version: String
    let sourceName: String
    let sourceVersion: String
    let status: String
    let reason: String
    let libraries: [String]
    let admin: Bool
    let managed: Bool
    let hasIcon: Bool
    let specEntry: String?
    let aliases: [String]
}

struct PairReview {
    let zipName: String
    let exeName: String
    let binaryType: String
    let source: SourceReport
    let metadata: PairMetadata
    let detected: WindowsRequirements
    let icon: Data?
    let installer: Bool

    var matched: Bool { metadata.status == "matched" && !installer }
    var explanation: String {
        if installer && blocker == nil { return "这是安装包，信息可能来自安装程序。请核对软件来源和版本。" }
        return metadata.reason
    }

    static func filesForPair(_ urls: [URL]) -> (archive: URL, exe: URL)? {
        guard urls.count == 2, urls.allSatisfy(\.isFileURL),
              let archive = urls.first(where: { $0.pathExtension.lowercased() == "zip" }),
              let exe = urls.first(where: { $0.pathExtension.lowercased() == "exe" }) else { return nil }
        return (archive, exe)
    }

    var candidates: [Entry] {
        source.entries.filter { !$0.windows && $0.kind != "HTML" && $0.reason.isEmpty }
    }

    var recommended: Entry? {
        let options = candidates
        if let mac = options.first(where: { $0.features?.contains("macEntry") == true }) { return mac }
        if let path = metadata.specEntry { return options.first(where: { $0.path == path }) }
        let named = options.filter {
            let stem = URL(fileURLWithPath: $0.path).baseName.lowercased().filter { $0.isLetter || $0.isNumber }
            return metadata.aliases.contains(stem)
        }
        if named.count == 1 { return named.first }
        if let normal = source.automatic, options.contains(normal) { return normal }
        return options.count == 1 ? options.first : nil
    }

    var blocker: String? {
        if metadata.status == "conflict" { return metadata.reason }
        if let problem = source.blocker { return problem }
        if let path = metadata.specEntry, recommended == nil {
            let reason = source.entries.first(where: { $0.path == path })?.reason ?? "源码包中没有这个可用入口。"
            return "打包说明指定了 \(path)。" + reason
        }
        if candidates.isEmpty {
            return source.entries.first { !$0.windows && !$0.reason.isEmpty }?.reason ??
                "没有可构建的客户端源码入口。仅有安装文件或网页不能还原 Windows 后台。"
        }
        return nil
    }

    func observations(_ entry: Entry?) -> [String] {
        var lines: [String] = []
        if detected.edge || metadata.libraries.contains("webview2loader.dll") {
            lines.append(entry?.webview == true ? "WebView2 → Mac 的 WKWebView" : "EXE 含 WebView2 线索，未确认源码有可替换的界面。")
        }
        if detected.desktopShell {
            let match = entry?.features?.contains { ["portablePS", "nativeFiles", "macBackend"].contains($0) } == true
            lines.append(match ? "源码已识别部分 PowerShell 操作，仍需核对实际结果。" : "发现 Windows PowerShell，未确认有对应的 Mac 脚本。")
        }
        if detected.system { lines.append("发现 Windows 系统管理调用，只支持应用内的部分操作。") }
        if metadata.admin { lines.append("EXE 要求管理员权限。Mac 应用不会自动获得这些权限。") }
        if metadata.managed { lines.append("检测到 .NET，Windows 桌面接口需单独适配。") }
        if let runtime = metadata.libraries.first(where: { $0.hasPrefix("python") }) {
            lines.append("Windows 端引用 \(runtime)，Mac 端 Python 使用 3.12。")
        }
        if let detail = entry?.clientDetails { lines.append(detail) }
        if let file = entry?.requirements { lines.append("Python 依赖清单 · " + file) }
        if let packages = entry?.packages, !packages.isEmpty, entry?.features?.contains("knownPackages") != true {
            lines.append("Python 依赖 · " + packages.joined(separator: "、"))
        }
        if entry?.npm == true { lines.append("将按 package.json 安装运行依赖。") }
        if let issue = entry?.toolIssue { lines.append(issue) }
        return lines
    }

    func report(entry: Entry, useIcon: Bool) -> String {
        let libraries = metadata.libraries.isEmpty ? "未读到" : metadata.libraries.joined(separator: "、")
        return [
            "Win小桥 · EXE 与源码核对", explanation,
            "Windows 文件  \(exeName) · \(binaryType)",
            "产品  \(metadata.product) · \(metadata.version.isEmpty ? "版本未知" : metadata.version)",
            "源码包  \(zipName)",
            "项目  \(metadata.sourceName) · \(metadata.sourceVersion.isEmpty ? "版本未知" : metadata.sourceVersion)",
            "安装入口  \(entry.kind) · \(entry.path)",
            "应用图标  " + (useIcon && icon != nil ? "已转换 EXE 图标" : "小桥默认图标"),
            "Windows 引用库（最多 100 个）  \(libraries)"
        ].joined(separator: "\n") + "\n" + observations(entry).joined(separator: "\n") +
            "\n以上是本地静态检查结果，不能证明来源安全或全部功能等价。未启动配对的 EXE。\n"
    }

    /// Decode a bounded ICO and write a fresh PNG-backed ICNS. No executable resources are copied.
    static func convertIcon(_ url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String:Any],
              let w = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let h = properties[kCGImagePropertyPixelHeight as String] as? Int,
              w == h, (16...256).contains(w), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var icons = Data()
        for (size, tag) in [(16,"icp4"), (32,"icp5"), (64,"icp6"), (128,"ic07"), (256,"ic08")] {
            guard let bitmap = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                         bytesPerRow: size*4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.interpolationQuality = .high
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            let png = NSMutableData()
            guard let resized = bitmap.makeImage(),
                  let encoder = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(encoder, resized, nil)
            guard CGImageDestinationFinalize(encoder) else { return nil }
            icons.append(Data(tag.utf8))
            withUnsafeBytes(of: UInt32(png.length + 8).bigEndian) { icons.append(contentsOf: $0) }
            icons.append(png as Data)
        }
        var output = Data("icns".utf8)
        withUnsafeBytes(of: UInt32(icons.count + 8).bigEndian) { output.append(contentsOf: $0) }
        output.append(icons)
        return output
    }
}

extension SourcePackage {
    func reviewPair(archive: URL, exe: URL, library: Library = .local, template: Bundle = .main) throws -> PairReview {
        let file = try WindowsFile(exe)
        guard !file.isMSI, !file.isHelper,
              let helper = template.url(forResource: "pair_review", withExtension: "py") else {
            throw BridgeError("请使用主程序 EXE 和对应的源码 ZIP。")
        }
        let report = try read(archive, library: library, template: template)
        let output = folder.appendingPathComponent("pair.json")
        let icon = folder.appendingPathComponent("icon.ico")
        let args = ["-I", "-B", helper.path, file.url.path, source.path, report.name, icon.path]
        guard try execute(library.python, args, in: folder, log: output) == 0 else {
            throw BridgeError("EXE 信息读取失败或超时，没有运行程序。")
        }
        let data = try Data(contentsOf: output)
        if let error = try? JSONDecoder().decode([String:String].self, from: data)["error"] {
            throw BridgeError(error)
        }
        guard let info = try? JSONDecoder().decode(PairMetadata.self, from: data) else {
            throw BridgeError("无法解析 EXE 信息，没有运行程序。")
        }
        var clues = WindowsRequirements()
        try clues.inspect(file.url)
        return PairReview(zipName: archive.lastPathComponent, exeName: exe.lastPathComponent,
                          binaryType: file.format + (file.looksLikeSetup ? " · 安装包" : ""),
                          source: report, metadata: info, detected: clues,
                          icon: info.hasIcon && info.status != "conflict" && !file.looksLikeSetup ? PairReview.convertIcon(icon) : nil,
                          installer: file.looksLikeSetup)
    }
}

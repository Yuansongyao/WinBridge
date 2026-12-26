import AppKit
import SwiftUI
import WebKit

enum RunIssue {
    static func message(_ output: String, status: Int32?) -> String? {
        let tail = output.suffix(8192).lowercased()
        if tail.contains("上游中转站地址") ||
            tail.range(of: #"上游(?:服务[器]?|代理)?(?:地址|url)|upstream[ _-]+(?:url|address|endpoint)"#,
                       options: .regularExpression) != nil {
            return "原软件提到了上游服务地址。小桥不需要这个地址，也不会代填。来源不明时请关闭窗口，别输入密钥。"
        }
        guard let status, status != 0 else { return nil }
        if tail.contains("modulenotfounderror") || tail.contains("no module named") {
            return "原软件缺少 Python 组件。请使用带有完整依赖清单的项目包。小桥不会猜测并安装同名软件包。"
        }
        if tail.contains("arguments are required") || tail.contains("mandatory parameters") || tail.contains("缺少必需") {
            return "原软件还需要启动参数，当前文件可能无法单独使用。请查看原软件的启动说明。"
        }
        if tail.contains("filenotfounderror") || tail.contains("no such file or directory") {
            return "原软件找不到配套文件。请确认导入的 ZIP 保留了完整目录。"
        }
        return "原软件运行失败，退出码 \(status)。请查看下方的原始输出。"
    }
}

@MainActor
final class Console: ObservableObject {
    @Published var output = ""
    @Published var status: Int32?
    private var captured = Data()
    private let input = Pipe()
    private let pipe = Pipe()
    private let process: Process

    init(_ task: Process) throws {
        process = task
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = input
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            Task { @MainActor in
                guard let self else { return }
                // A Chinese character can span two reads from the pipe.
                self.captured.append(data)
                if self.captured.count > 200_000 { self.captured = self.captured.suffix(120_000) }
                self.output = String(decoding: self.captured, as: UTF8.self)
            }
        }
        task.terminationHandler = { [weak self] result in
            let code = result.terminationStatus
            Task { @MainActor in self?.status = code }
        }
        try task.run()
    }

    func send(_ text: String) {
        if process.isRunning { try? input.fileHandleForWriting.write(contentsOf: Data((text + "\n").utf8)) }
    }

    func stop() {
        if process.isRunning { process.terminate() }
    }
}

struct ConsoleView: View {
    @ObservedObject var session: Console
    @State private var line = ""

    var body: some View {
        let issue = RunIssue.message(session.output, status: session.status)
        VStack(spacing: 10) {
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.primary, .orange)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            Text("原软件输出").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            ScrollViewReader { scroll in
                ScrollView {
                    Text(session.output.isEmpty ? "等待程序输出…" : session.output)
                        .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    Color.clear.frame(height: 1).id("last")
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: session.output) { _, _ in scroll.scrollTo("last") }
            }
            if session.status != nil || issue != nil {
                HStack {
                    Text(session.status == nil ? "原程序仍在运行" : "运行结束").foregroundStyle(.secondary)
                    Spacer()
                    Button("关闭") { NSApp.terminate(nil) }
                }
            } else {
                TextField("输入内容将发送给原软件，请勿在此填写密钥", text: $line)
                    .textFieldStyle(.roundedBorder).onSubmit {
                        session.send(line)
                        line = ""
                    }
            }
        }.padding().frame(minWidth: 460, minHeight: 270)
    }
}

extension Workspace {
    @MainActor func displayHTML(_ path: String) throws -> WKWebView {
        let file = source.appendingPathComponent(path)
        guard file.inside(source), files.fileExists(atPath: file.path) else {
            throw BridgeError("未找到网页，请用原始 ZIP 重新生成应用。")
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: id)
        let view = WKWebView(frame: .zero, configuration: config)
        view.loadFileURL(file, allowingReadAccessTo: source)
        return view
    }
}

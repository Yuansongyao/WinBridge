import SwiftUI
import UniformTypeIdentifiers

struct BridgeWindow: View {
    @ObservedObject var model: BridgeModel
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            content
                .padding(.horizontal, 26).padding(.vertical, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            Divider()
            HStack(spacing: 8) {
                Circle().fill(model.ready ? Color.green : Color.orange).frame(width: 7, height: 7)
                Text(model.lookupNote.isEmpty ? (model.ready ? "运行组件已就绪" : "正在准备兼容组件") : model.lookupNote).lineLimit(2).help(model.lookupNote)
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if case .empty = model.stage, !model.inspectOnly {
                    Button(action: model.chooseLauncher) { Label("管理应用", systemImage: "wrench") }
                        .buttonStyle(.borderless).help("修复启动、查看运行状态或选择共享目录")
                    Divider().frame(height: 15).padding(.horizontal, 4)
                }
                Button(action: model.showApps) { Label("我的应用", systemImage: "folder") }
                    .buttonStyle(.borderless)
                Divider().frame(height: 15).padding(.horizontal, 4)
                Button(action: model.help) { Image(systemName: "questionmark.circle").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("使用说明")
            }.padding(.horizontal, 24).frame(height: 50)
        }
        .frame(width: 554, height: 448)
        .onDrop(of: [UTType.fileURL], isTargeted: $hovering, perform: model.drop)
        .alert("Win小桥", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("知道了") { model.notice = nil }
        } message: { Text(model.notice ?? "") }
    }

    @ViewBuilder private var content: some View {
        switch model.stage {
        case .empty:
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Spacer()
                    TransferArt().scaleEffect(hovering ? 1.08 : 1).animation(.easeOut(duration: 0.15), value: hovering)
                    Text(hovering ? "松开鼠标，导入文件" : (model.inspectOnly ? "拖入 ZIP，只检查不安装" : "拖入 ZIP，安装到 Mac"))
                        .font(.system(size: 23, weight: .semibold)).padding(.top, 24)
                    Text("EXE 和源码 ZIP 可以分两次拖入，先放哪个都行")
                        .foregroundStyle(.secondary).padding(.top, 7)
                    Button("选择文件…", action: model.selectFile)
                        .primaryAction().padding(.top, 23)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(blue.opacity(hovering ? 0.12 : 0.045), in: RoundedRectangle(cornerRadius: 19))
                .overlay(RoundedRectangle(cornerRadius: 19)
                    .strokeBorder(blue.opacity(hovering ? 0.9 : 0.35), style: StrokeStyle(lineWidth: 1.4, dash: [6, 5])))
                HStack(spacing: 28) {
                    Toggle("只检查，不安装", isOn: $model.inspectOnly)
                    Toggle("从 GitHub 查找 Windows 版", isOn: $model.searchGitHub)
                        .disabled(model.inspectOnly)
                        .help("向 GitHub 查询公开仓库名和提交编号。不会上传 ZIP。")
                }.toggleStyle(.checkbox).padding(.top, 15)
                Label(model.inspectOnly ? "检查在本机完成，不联网、不运行。仍需确认文件来源。" :
                        (model.searchGitHub ? "查询会发送仓库名和提交编号。下载前请核对发布者。" :
                         "支持多个 ZIP 或单个 EXE、MSI。安装依赖可能联网。"), systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary).padding(.top, 10)
            }
        case .waiting(let first):
            waitingView(first)
        case .paired(let pair, let checking):
            pairView(pair, checking: checking)
        case .release(let report, let release):
            VStack(alignment: .leading, spacing: 13) {
                Text("找到 Windows 发布文件").font(.title2.bold())
                Text(release.repository + "  ·  " + release.tag).font(.headline).textSelection(.enabled)
                if release.exact {
                    Label("发布版本与 ZIP 的提交编号一致。", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                } else {
                    Label("这是该仓库的其他版本，与 ZIP 的提交编号不同。", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Picker("文件", selection: $model.asset) {
                    ForEach(release.assets, id: \.self) { asset in
                        Text(asset.name + "  ·  " + ByteCountFormatter.string(fromByteCount: Int64(asset.size), countStyle: .file))
                            .tag(Optional(asset))
                    }
                }
                Text("下载后会核对 SHA256。校验通过只说明文件与发布记录一致。请确认你信任这个仓库。")
                    .foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                Spacer()
                HStack {
                    Button("返回", action: model.reset)
                    Button("使用本地源码") { model.useLocal(report) }
                    Spacer()
                    Button("下载并校验") { model.download(report, release) }
                        .controlSize(.large).buttonStyle(.borderedProminent).tint(blue)
                }
            }.padding(.vertical, 6)
        case .checked(let report):
            VStack(spacing: 14) {
                Image(systemName: model.inspectOnly ? "doc.text.magnifyingglass" : "exclamationmark.triangle")
                    .font(.system(size: 36)).foregroundStyle(model.inspectOnly ? blue : Color.orange)
                Text(model.inspectOnly ? "检查完成，未安装" : "无法直接安装").font(.title2.bold())
                Text(report.name).lineLimit(1).truncationMode(.middle).font(.headline)
                if !report.summary.isEmpty {
                    Text(report.summary).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                }
                Text(report.explanation).multilineTextAlignment(.center).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text("没有运行包内程序，也没有安装依赖。").font(.callout).foregroundStyle(.secondary)
                Button("返回首页", action: model.reset).primaryAction()
            }
        case .batch(let items):
            VStack(alignment: .leading, spacing: 14) {
                let count = items.filter { $0.app != nil }.count
                Text(model.inspectOnly ? "已检查 \(items.count) 个 ZIP，未安装" : "共 \(items.count) 个 ZIP，生成 \(count) 个启动器").font(.title3.bold())
                List(items, id: \.file) { item in
                    HStack {
                        Image(systemName: item.app == nil ? "info.circle" : "checkmark.circle.fill")
                            .foregroundStyle(model.inspectOnly ? blue : (item.app == nil ? Color.orange : Color.green))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Text(item.message).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                        }
                        Spacer()
                        if let app = item.app {
                            Button("显示") { NSWorkspace.shared.activateFileViewerSelecting([app]) }
                        } else {
                            Button(model.inspectOnly ? "查看" : "单独处理") { model.processSingle(item.file) }
                        }
                    }.padding(.vertical, 3)
                }.listStyle(.bordered)
                HStack {
                    Button("返回首页", action: model.reset)
                    Spacer()
                    if !model.inspectOnly { Button("查看我的应用", action: model.showApps).primaryAction() }
                }
            }
        case .project(let report):
            VStack(alignment: .leading, spacing: 12) {
                Text(report.entries.allSatisfy { !$0.reason.isEmpty } ? "没有找到可直接启动的程序" : "选择要安装的启动文件").font(.title3.bold())
                Text(report.summary.isEmpty ? "未发现可用的 Python、PowerShell、网页或 Windows 文件。" : report.summary)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if report.entries.isEmpty {
                    Text("仅有安装说明或打包脚本时，无法还原软件。请使用含主程序的完整源码或发布包。")
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(5)
                    Spacer()
                } else {
                    Picker("启动文件", selection: $model.selected) {
                        ForEach(report.entries, id: \.self) { entry in
                            Text(entry.kind + "  ·  " + entry.path).tag(Optional(entry))
                        }
                    }.labelsHidden().frame(maxWidth: .infinity)
                    if let entry = model.selected {
                        if !entry.reason.isEmpty || entry.toolIssue != nil {
                            Text(entry.reason.isEmpty ? (entry.toolIssue ?? "") : entry.reason).lineSpacing(4).foregroundStyle(.orange)
                        } else if entry.windows {
                            Text("安装包需要按提示完成安装。").foregroundStyle(.secondary)
                        } else if entry.needsApproval {
                            nameField
                            if let detail = entry.clientDetails {
                                ScrollView {
                                    Text(detail).font(.callout).foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }.frame(maxHeight: 116)
                            }
                            Label("构建可能执行项目代码、下载依赖并访问本机文件。只安装你信任的项目。", systemImage: "exclamationmark.shield")
                                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        } else {
                            nameField
                            Text("请选择平时用来打开软件的文件。网页只显示本地内容，不能替代后台程序。")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                }
                HStack {
                    Button("返回", action: model.reset)
                    Spacer()
                    if let entry = model.selected {
                        Button(entry.needsApproval ? "信任并构建" : "安装到 Mac") { model.installEntry(entry) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .disabled(!entry.reason.isEmpty || entry.toolIssue != nil || model.title.isEmpty)
                    }
                }
            }.padding(.vertical, 8)
        case .review(let file):
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 12) {
                    Image(systemName: file.isMSI ? "shippingbox.fill" : "doc.fill")
                        .font(.system(size: 33)).foregroundStyle(blue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.url.lastPathComponent).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
                        Text(file.format).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("重新选择…", action: model.selectFile).buttonStyle(.link)
                }.padding(.bottom, 5)
                if !file.looksLikeSetup {
                    Picker("软件类型", selection: $model.installMode) {
                        Text("免安装").tag(false)
                        Text("安装包").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                if model.installMode {
                    Text("Windows 兼容模式（Wine）。按原来的步骤安装到默认 C 盘，装好后选择主程序。需要 Mac 原生适配时请导入源码 ZIP。")
                        .lineSpacing(4).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Label("继续会运行这个安装包。请确认文件来源可信。", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                } else {
                    Text("使用 Wine 兼容运行。需要 Mac 原生适配时请导入源码 ZIP。").foregroundStyle(.secondary)
                    nameField
                    Toggle("一起复制「\(file.url.deletingLastPathComponent().lastPathComponent)」里的所有文件", isOn: $model.includeFolder)
                        .disabled(!file.canIncludeFolder).lineLimit(1).truncationMode(.middle)
                    if !file.canIncludeFolder {
                        Text("需要配套文件时，请先把软件放进单独的文件夹。").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    Button("返回", action: model.reset).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(model.installMode ? "运行安装包" : "安装到 Mac") { model.begin(file) }
                        .primaryAction().disabled(!model.installMode && model.title.isEmpty)
                }
            }.padding(.vertical, 8)
        case .working(let activity):
            VStack(spacing: 16) {
                ProgressView().controlSize(.large)
                Text(activity).font(.title2.bold()).lineLimit(2).truncationMode(.middle)
                Text("首次准备需要一点时间，请保留这个窗口。").foregroundStyle(.secondary)
            }
        case .installing:
            VStack(spacing: 17) {
                Image(systemName: "shippingbox").font(.system(size: 44)).foregroundStyle(blue)
                Text("请在安装窗口中完成安装").font(.title2.bold())
                Text("装好后请关闭安装窗口。如果软件自动打开，请先退出它。")
                    .foregroundStyle(.secondary)
                Button("安装完成，查找主程序", action: model.refresh).primaryAction().padding(.top, 9)
                Button("查看运行记录", action: model.showData).buttonStyle(.link)
            }
        case .choose:
            chooser
        case .manage(let app, let launcher):
            VStack(alignment: .leading, spacing: 13) {
                Text(app.baseName).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
                Text("当前入口 · \(launcher.original)").lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                if let folder = model.workspace.sharedPath {
                    Label(folder, systemImage: "folder").lineLimit(1).truncationMode(.middle).help(folder)
                } else {
                    Text("还没有为这款应用选择 Mac 共享文件夹。").foregroundStyle(.secondary)
                }
                Divider()
                AppControls(model: model, app: app, launcher: launcher).id(app)
                Spacer()
                HStack {
                    Button("返回首页", action: model.reset)
                    dataMenu
                    Spacer()
                    if model.windowsApp {
                        Button("修复启动", action: model.refresh).buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
            }.padding(.vertical, 6)
        case .done(let url):
            VStack(spacing: 14) {
                BridgeMark().frame(width: 67, height: 67)
                Text(model.previousEntry == nil ? "已生成「\(url.baseName)」" : "已另存「\(url.baseName)」")
                    .font(.title2.bold()).lineLimit(2).truncationMode(.middle)
                if !model.installedFrom.isEmpty {
                    Text(model.installedFrom).font(.callout).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
                Text(model.windowsApp ? "使用 Wine 运行 Windows 程序，实际功能仍需核对。" :
                     (model.installedFrom.hasPrefix("Python") ?
                      (model.selected?.verify == true ? "已通过项目自带的检查。检查范围由项目作者决定。" :
                        "已检查启动依赖，应用内含 Python 和项目文件。原项目没有提供功能测试，按钮和业务流程尚未验证。") :
                      "已生成本机应用，实际功能仍需核对。打开后可从菜单栏选择配置文件夹。"))
                    .multilineTextAlignment(.center).lineSpacing(4).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .controlSize(.large)
                    Button("打开应用") {
                        if !NSWorkspace.shared.open(url) { model.notice = "Mac 未能打开应用，请在访达中查看。" }
                    }.buttonStyle(.borderedProminent).tint(blue).controlSize(.large)
                }.padding(.vertical, 6)
                HStack(spacing: 18) {
                    if model.windowsApp || model.installedFrom.hasPrefix("Python") || model.installedFrom.hasPrefix("PowerShell") {
                        dataMenu
                    }
                    if let report = model.pairReport {
                        Button("打开配对报告") { NSWorkspace.shared.open(report) }.buttonStyle(.link)
                    }
                    Button("继续添加软件", action: model.reset).buttonStyle(.link)
                }
            }
        case .failure(let reason):
            VStack(spacing: 15) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text("这次没有完成").font(.title2.bold())
                Text(reason).multilineTextAlignment(.center).foregroundStyle(.secondary)
                HStack {
                    Button("查看数据目录", action: model.showData)
                    Button("返回", action: model.reset).primaryAction()
                }
            }
        }
    }

    private func waitingView(_ file: URL) -> some View {
        let isZip = file.pathExtension.lowercased() == "zip"
        let wanted = isZip ? "EXE 主程序" : "源码 ZIP"
        return VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: isZip ? "doc.zipper" : "app.dashed")
                    .font(.system(size: 28)).foregroundStyle(blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle).help(file.path)
                    Text("已选中 · 尚未检查").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新选择", action: model.reset).keyboardShortcut(.cancelAction)
            }
            VStack(spacing: 11) {
                Image(systemName: "plus.circle").font(.system(size: 35, weight: .light)).foregroundStyle(blue)
                Text(hovering ? "松开鼠标，添加第二个文件" : "再拖入同款软件的 \(wanted)")
                    .font(.system(size: 20, weight: .semibold))
                Text("没有时间限制。两个文件到齐后自动核对。").foregroundStyle(.secondary)
                Button("选择\(isZip ? " EXE" : "源码 ZIP")…", action: model.selectFile).primaryAction().padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(blue.opacity(hovering ? 0.12 : 0.045), in: RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19)
                .strokeBorder(blue.opacity(hovering ? 0.9 : 0.35), style: StrokeStyle(lineWidth: 1.4, dash: [6, 5])))
            HStack {
                if model.inspectOnly && !isZip {
                    Label("只检查模式下，EXE 需要配合源码 ZIP。", systemImage: "lock")
                        .foregroundStyle(.secondary)
                } else {
                    Text(model.inspectOnly ? "只检查，不安装" : "只有这一个文件？").foregroundStyle(.secondary)
                    Spacer()
                    Button(model.inspectOnly ? "单独检查 ZIP" : (isZip ? "单独处理 ZIP" : "单独处理 EXE")) {
                        model.processSingle(file)
                    }.controlSize(.large)
                }
            }.frame(height: 34)
        }
    }

    private func pairView(_ pair: PairReview, checking: Bool) -> some View {
        let info = pair.metadata
        let blocked = pair.blocker != nil
        let matched = pair.matched
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: blocked ? "exclamationmark.triangle.fill" : (matched ? "checkmark.circle.fill" : "questionmark.circle.fill"))
                    .foregroundStyle(blocked ? Color.orange : (matched ? Color.green : blue)).font(.title2)
                Text(blocked ? "无法配对构建" : (matched ? "名称和版本一致" : "请核对两个文件")).font(.title2.bold())
                Spacer()
                Text(checking ? "只检查 · 未安装" : "只读 EXE · 从源码构建").foregroundStyle(.secondary).font(.callout)
            }
            VStack(spacing: 7) {
                pairFile("EXE", pair.exeName, info.product, info.version)
                pairFile("ZIP", pair.zipName, info.sourceName, info.sourceVersion)
            }.padding(10).background(blue.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            if !blocked {
                Picker("启动文件", selection: $model.selected) {
                    Text("请选择启动文件").tag(Optional<Entry>.none)
                    ForEach(pair.candidates, id: \.self) { entry in
                        Text(entry.kind + "  ·  " + entry.path).lineLimit(1).truncationMode(.middle).tag(Optional(entry))
                    }
                }.frame(maxWidth: .infinity)
                if !checking {
                    HStack {
                        nameField
                        if let data = pair.icon, let icon = NSImage(data: data) {
                            Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                            Toggle("沿用 EXE 图标", isOn: $model.usePairIcon)
                        }
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    if let issue = pair.blocker {
                        Text(issue).foregroundStyle(.orange)
                    } else if !matched {
                        Text(pair.explanation)
                    }
                    if !blocked, let entry = model.selected, entry.path == info.specEntry {
                        Text("已选中 Windows 打包说明指定的启动文件。")
                    }
                    Text(([pair.binaryType] + pair.observations(blocked ? nil : model.selected)).joined(separator: "\n"))
                        .foregroundStyle(.secondary)
                    if !info.libraries.isEmpty {
                        Text("Windows 引用库 · " + info.libraries.joined(separator: "、")).foregroundStyle(.secondary)
                    }
                }
                .font(.callout).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            if !checking && !blocked {
                if !matched { Toggle("我已确认这两个文件属于同一款软件", isOn: $model.acceptedPair) }
                Label("构建可能运行源码、联网下载依赖并读写本机文件。", systemImage: "exclamationmark.shield").font(.callout)
            }
            HStack {
                Button("返回首页", action: model.reset)
                if !checking, blocked, pair.source.blocker == nil, !pair.candidates.isEmpty {
                    Button("仅看源码", action: model.sourceOnly)
                }
                Spacer()
                if !checking && !blocked {
                    Button("信任源码并构建") { if let entry = model.selected { model.installEntry(entry) } }
                        .buttonStyle(.borderedProminent).tint(blue).controlSize(.large)
                        .disabled(model.selected == nil || model.selected?.toolIssue != nil ||
                                  (!matched && !model.acceptedPair) || model.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func pairFile(_ type: String, _ filename: String, _ name: String, _ version: String) -> some View {
        HStack(spacing: 9) {
            Text(type).font(.system(.callout, design: .monospaced).bold()).foregroundStyle(blue).frame(width: 30)
            Text(name).fontWeight(.medium).help(name)
            Text(filename).foregroundStyle(.secondary).help(filename)
            Spacer(minLength: 0)
            Text(version.isEmpty ? "版本未知" : version).monospacedDigit().help(version).layoutPriority(1)
        }.lineLimit(1).truncationMode(.middle)
    }

    private var nameField: some View {
        HStack {
            Text("应用名称")
            TextField("输入应用名称", text: $model.title).textFieldStyle(.roundedBorder)
        }
    }

    private var dataMenu: some View {
        Menu("应用文件") {
            if model.windowsApp {
                Button("互传文件夹 · C:\\WinBridgeShare") { model.showFiles() }
                if case .choose = model.stage {
                    Button("选择固定版 WebView2…", action: model.selectRuntime)
                }
            }
            Button("配置目录 · APPDATA") { model.showFiles(local: false) }
            Button("本机数据 · LOCALAPPDATA") { model.showFiles(local: true) }
            Divider()
            if model.workspace.sharedPath != nil {
                Button("断开共享文件夹", action: model.changeShare)
            } else {
                Button("选择 Mac 共享文件夹…", action: model.changeShare)
            }
        }.fixedSize()
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.previousEntry == nil ? "选择安装好的主程序" : "修复启动文件").font(.title3.bold())
                Spacer()
                Button("重新查找", action: model.refresh).buttonStyle(.link)
                Button("手动选择…", action: model.locate).buttonStyle(.link)
            }
            if let old = model.previousEntry {
                Text("原入口为 \(old)。新启动器共用原数据，原应用会保留。")
                    .lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary)
            }
            if let status = model.installerStatus, status != 0 {
                Text("安装程序返回 \(status)，可能已取消或失败。请确认安装完成。")
                    .font(.callout).foregroundStyle(.orange)
            }
            if model.choices.isEmpty {
                VStack(spacing: 8) {
                    Text("还没找到新的 .exe 文件").font(.headline)
                    Text("请确认安装已经完成。安装包和卸载程序不能作为启动文件。")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("查看软件目录", action: model.showData).buttonStyle(.link)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.choices, id: \.self, selection: $model.picked) { url in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent).font(.body.bold())
                        Text(url.pathComponents.dropFirst(model.workspace.drive.pathComponents.count).joined(separator: "/"))
                            .font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }.tag(url)
                }.listStyle(.bordered).onChange(of: model.picked) { _, url in model.title = url?.baseName ?? "" }
                if model.picked == nil { Text("有多个候选程序，请选平时使用的那个。").foregroundStyle(.secondary) }
                nameField
            }
            HStack {
                Button("返回首页", action: model.reset)
                dataMenu
                Spacer()
                Button(model.previousEntry == nil ? "安装到 Mac" : "另存修复版", action: model.finish).primaryAction()
                    .disabled(model.picked == nil || model.title.isEmpty)
            }
        }
    }
}

/// A one-shot launch while this view is open. No login item or system-wide task is created.
private struct AppControls: View {
    @ObservedObject var model: BridgeModel
    let app: URL
    let launcher: InstalledLauncher
    @State private var date = Date().addingTimeInterval(600)
    @State private var pending = false
    @State private var running: NSRunningApplication?

    private func updateStatus() {
        running = NSRunningApplication.runningApplications(withBundleIdentifier: launcher.identifier).first {
            $0.bundleURL?.standardizedFileURL.path == app.standardizedFileURL.path && !$0.isTerminated
        }
    }

    private func openApp() {
        pending = false
        do {
            try launcher.validateStart(app)
            if !NSWorkspace.shared.open(app) { model.notice = "Mac 未能打开应用。" }
        } catch { model.notice = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(running.map { "启动器运行中 · 进程 \($0.processIdentifier)" } ?? "启动器未运行").font(.headline)
                Spacer()
                if let running, launcher.kind != "EXE" {
                    Button("请求退出") {
                        let alert = NSAlert()
                        alert.messageText = "请求退出「\(app.baseName)」？"
                        alert.informativeText = "请先保存工作。原软件未保存的更改可能丢失。"
                        alert.addButton(withTitle: "取消")
                        alert.addButton(withTitle: "退出应用")
                        if alert.runModal() == .alertSecondButtonReturn && !running.terminate() {
                            model.notice = "无法请求退出，请在原应用内关闭。"
                        }
                    }
                } else if running == nil {
                    Button("立即打开", action: openApp).disabled(pending)
                }
            }
            HStack {
                DatePicker("打开时间", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    .disabled(pending)
                Button(pending ? "取消定时" : "定时打开一次") {
                    if pending { pending = false; return }
                    guard date > Date() else { model.notice = "请选择未来的时间。"; return }
                    do { try launcher.validateStart(app); pending = true }
                    catch { model.notice = error.localizedDescription }
                }
            }
            Text(pending ? "已安排一次打开。离开本页或退出小桥会取消。" :
                    "定时打开仅在本页生效。小桥不会注册系统任务或获取管理员权限。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: updateStatus)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
            updateStatus()
            if pending && now >= date {
                if now.timeIntervalSince(date) > 60 { pending = false; model.notice = "已错过打开时间，未补执行。" }
                else { openApp() }
            }
        }
    }
}

private extension View {
    func primaryAction() -> some View {
        buttonStyle(.borderedProminent).tint(blue).controlSize(.large).keyboardShortcut(.defaultAction)
    }
}

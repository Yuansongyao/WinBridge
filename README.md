# Win小桥｜在 Mac 上使用只有 Windows 版的软件

**想用的软件只有 Windows 版，手里却只有一台 Mac？** Win小桥可以帮你尝试把它做成能双击打开的 Mac 应用（`.app`）。

| 你手里有什么 | Win小桥能做什么 |
| --- | --- |
| 从 GitHub 下载的源码 ZIP | 检查项目能否在 Mac 上运行。对支持的项目，准备依赖并构建 Mac 桌面应用 |
| 只有 Windows 程序或安装包（EXE、MSI） | 通过 Wine 兼容运行部分 Windows 软件，生成 Mac 启动图标。程序仍是 Windows 版 |
| 同款软件的 EXE 和源码 ZIP | 用 EXE 核对名称、版本和启动文件，再从源码构建 Mac 应用。配对时不会运行 EXE |

不确定能不能用？先勾选 **只检查，不安装**。依赖 Windows 驱动或专属系统功能的软件可能无法运行。小桥本身无需账号、会员、密钥或中转站。

**[下载 Win小桥 1.4.1 在线安装包](https://github.com/Yuansongyao/WinBridge/releases/download/v1.4.1/WinBridge-1.4.1-macOS-arm64.zip)** · [查看版本说明和校验值](https://github.com/Yuansongyao/WinBridge/releases/tag/v1.4.1)

需要 Apple 芯片 Mac 和 macOS 14 或更新版本。解压后保留整个文件夹，阅读安装说明，确认来源可信后双击 `安装 Win小桥.command`。安装程序会从各项目官网下载约 560 MB 组件，核对文件后安装到 `~/Applications/Win小桥.app`。已有同名应用时会停止。此版本未经过 Apple 公证。若系统拦截，请保留系统安全设置，按下方说明[从源码构建](#从源码构建)。

<img src="docs/home.png" width="470" alt="Win小桥首页，有只检查和查找 Windows 版两个选项">

## 先试一个软件

1. 使用 Apple 芯片的 Mac，系统需 macOS 14 或更新版本。运行 Windows 软件还需系统支持 Intel 应用（Rosetta）。首次启动请留出解压空间。
2. 想先了解软件能否适配时，勾选 **只检查，不安装**。拖入一个 ZIP 后点 **单独检查 ZIP**，或再添加对应的 EXE。此时只在本机检查，不联网查询、不安装依赖、不运行导入的程序。检查结果无法证明文件安全。
3. 来源可信时取消勾选。只用一个 ZIP 时，拖入后点 **单独处理 ZIP**。需要批量处理多个 ZIP 时，请一次选中它们一起拖入。小桥会自动处理启动文件明确的简单项目。需要编译、选择主程序或运行安装包时，按窗口提示操作。
4. 点 **我的应用**。找到生成的应用，双击打开。用真实操作确认需要的功能，例如保存文件再打开。生成启动器本身无法验证这些功能。

只有 EXE 时，拖入后点 **单独处理 EXE**。MSI 可以直接拖入。免安装软件依赖其他文件时，建议把整个专用目录压缩成 ZIP。安装包请保留默认 C 盘位置，装好后选择常用的主程序。以 7-Zip 为例，文件管理器是 `7zFM.exe`。

## 导入 EXE 和源码 ZIP

先拖入其中一个文件。小桥会显示文件名，等你拖入或点按钮选择另一个文件。等待没有时间限制，期间不会检查、联网或安装。拖错第二个文件时会保留第一个。想换掉第一个文件时点 **重新选择**。退出小桥后，等待中的选择会清空。

<img src="docs/waiting.png" width="470" alt="已选中源码 ZIP，等待拖入或选择 EXE，也可单独处理 ZIP">

也可以在访达中按住 Command 选中两个文件，一起拖到小桥窗口。文件到齐后自动核对。请尽量使用主程序 EXE 和相同版本的完整源码。配对检查在本机完成，即使开启 GitHub 查询也会跳过在线搜索。

<img src="docs/pair.png" width="470" alt="小桥核对两个文件的名称和版本，根据 Windows 打包说明选中 Python 主程序">

| 窗口提示 | 下一步 |
| --- | --- |
| 名称和版本一致 | 核对来源和启动文件。需要时可修改应用名，选择是否沿用 EXE 图标。确认可信后点 **信任源码并构建** |
| 请核对两个文件 | 有一方缺少可用的名称或版本信息，或者 EXE 是安装包。确认属于同一款软件后再勾选确认框 |
| 无法配对构建 | 请按提示更换文件。名称或版本冲突时，若仍有可用源码，可以点 **仅看源码**。这样会丢弃 EXE 的参考信息，重新选择启动文件 |

小桥只读参考 EXE，不启动它。小桥检查 EXE 的产品信息、图标、引用库和部分 Windows 系统调用。源码侧可读取常见 Python、Node、Rust 和 C# 项目的名称和版本。名称和版本能被改写，不能证明 EXE 来自这份源码。安装器图标会跳过。配对成功后点 **打开配对报告** 可查看本次入口、版本和依赖线索。

选择入口时优先用项目自带的 Mac 入口。对部分 Python 项目，小桥还会读 PyInstaller 的 `.spec` 打包说明，寻找与 EXE 名称对应的单一启动脚本。小桥不会执行这份打包说明。指定脚本缺失时会停止配对。后续用源码更新时，小桥会保留配对时选定的项目内路径。新版缺少可用的同路径入口时，原应用会保留。

**配对不会从 EXE 补回缺失的源码。** 只有 Windows 安装文件或静态网页的 ZIP 无法配对构建客户端。驱动、Windows 专属接口、远程服务和闭源组件仍可能需要原作者适配。构建可能运行项目代码、安装依赖并访问本机文件。发布应用前请确认源码、图标和依赖的使用许可。

## 如何适配 Mac

拖入源码 ZIP 后，先查看小桥识别出的启动文件和要改的功能。需要改写源码或下载界面组件时，确认项目可信再点 **信任并构建**。改动只写入导入的副本。可用的 `macos/main.py`、`macos/app.py` 或 `macos/start.py` 优先。旧版生成的源码应用需要用原 ZIP 重新导入，原数据不会自动迁移。

| 你想做的事 | 如何使用 | 适用条件 |
| --- | --- | --- |
| 保留现代网页界面 | 打开应用后直接使用桌面窗口 | 识别到 Python 入口导入 `webview` 时使用 Mac 的 WKWebView，保留 Python 与网页之间的调用。可替换明确指定的 `edgechromium`、`mshtml`、`winforms` 参数 |
| 读写真实配置文件 | 在屏幕顶部点小桥生成的菜单栏图标，点 **选择配置文件夹**，选择具体应用的目录，然后退出并重新打开 | 例如 `~/Library/Application Support/应用名` 或 `~/.config/应用名`。程序必须使用下述路径变量。macOS 仍决定能否访问 |
| 运行或重启后台 | 在同一菜单里选择 **启动或重启后台**、**停止后台**、**查看后台状态** | 启动文件旁的 `macos/background.py` 或 `macos/background.sh` 只能有一个。入口已在 `macos` 中时，后台放在同一目录。只管理本应用启动的后台脚本 |
| 定期运行 | 在菜单栏选择 **在打开期间定期运行** | 约每 15 分钟执行，由 macOS 安排。应用退出后停止。单次定时打开在小桥的 **管理应用** 页操作，离开该页会取消 |
| 使用访达和剪贴板 | 菜单栏可打开配置文件夹或复制其路径 | Python 入口中可识别的 `os.startfile(目录)`、`explorer.exe` 打开目录、`pyperclip.copy`、`clip.exe` 调用可改用访达和系统剪贴板 |
| 使用原托盘菜单 | 支持的 `pystray` 项目使用 Mac 菜单栏 | 原软件的菜单和小桥的管理菜单可能同时显示。直接调用 Windows 托盘接口或依赖特定窗口线程的程序还需适配 |
| 获取更新 | 在菜单栏中检查签名 Mac 包、GitHub 新源码，或选择新版源码 ZIP | 可用选项根据项目来源显示。没有 Mac 发行包时可以重新构建。源码更新始终需要你确认 |

### 先检查，再安装

对可识别的 Python 主入口，小桥会跟随本地静态导入检查相关模块。转换后再检查模块顶层直接导入的依赖能否找到。缺少依赖时停止安装。自动加载插件、函数内部的导入和按条件拼出的命令仍可能在使用时失败。

项目作者可在主入口旁提供 `macos/verify.py`。主入口本身位于 `macos` 时，检查脚本放在同一目录。构建页会提示该脚本将运行。你确认信任项目后，小桥从打包好的应用恢复一份临时运行环境，以项目入口目录作为工作目录执行检查。脚本可用 `WINBRIDGE_VERIFY=1` 标识测试环境。退出码为 0 才能安装。失败或超过 90 秒会停止安装，原版本保留。临时数据目录不限制脚本本身的文件和网络访问权限。

没有检查脚本时，小桥会注明业务功能尚未验证。检查脚本通过只能说明项目作者写进测试的部分可以工作。请用自己的文件副本核对保存、重开和其它重要操作。

### 文件与后台

首次运行默认使用本应用的独立配置目录。通过系统文件选择框授权后，小桥保存带访问范围的书签。下次打开时，`WINBRIDGE_CONFIG_DIR`、`APPDATA` 和 `LOCALAPPDATA` 都指向所选目录。选择 **恢复独立配置目录** 后重启即可取消映射。文件不会自动搬移、恢复或删除。选择前请备份。不要共享整个用户目录或含有密钥的目录。请勿为陌生程序授予完全磁盘访问权限。

小桥识别 Python 入口和本地模块中的 `subprocess` 命令及其 `-File` 参数。支持字面路径、部分常量、`Path(__file__)` 和 `os.path.join` 写法。以 `save.ps1` 为例，优先匹配同目录的 `save.macos.py`、`save.macos.sh` 或其下的 `macos/save.py`、`macos/save.sh`。发现多份候选时停止。没有对应文件时，对已识别的简单 UTF-8 文件读写生成 Python 脚本。带参数、JSON、CSV、文件和日期操作的部分脚本会用 [语法检查程序](check_portable.ps1) 检查命令，确认后交给 Apple 芯片版 PowerShell 7。检查过程不运行原脚本。

小桥也能识别 `import subprocess as sp`、`from subprocess import run` 等写法，以及只赋值一次、只使用一次的简单命令列表。对可转换的调用，会移除 Windows 用来隐藏控制台窗口的 `creationflags=subprocess.CREATE_NO_WINDOW` 选项。

`subprocess.run` 直接调用 `schtasks` 时，支持一个应用内任务的创建、立即运行、查询、停止和删除。任务须使用固定名称，按分钟或小时调度，目标限项目内的单个 Python 文件。macOS 负责定期调度，实际时间可能推迟。状态只保留在本次进程中，退出后不再调度。不会注册开机启动、提升权限或按名称结束其他进程。依赖 Windows 原始表格输出、跨重启任务、多个任务或管理员账户的程序仍需单独适配。

常规独立 PowerShell 脚本可以尝试 Mac 版 PowerShell 7。Windows PowerShell 5.1、注册表、管理员提权、计划任务和控制其他程序的接口无法一一对应。检测到无法替换的关键依赖时，小桥会给出原因。动态拼接、其他模块中的调用和未识别的接口可能仍在运行时失败。请按实际工作流程验收。

### 修复 Windows 启动和共享目录

- 旧应用打开后反复出现安装向导时，点 **管理应用** 选择旧 `.app`，或把它拖入小桥。点 **修复启动**，核对安装后的主程序，选择 **另存修复版**。新启动器共用原数据，保留旧应用。小桥排除常见安装、卸载和辅助程序。多个候选时参考开始菜单快捷方式的目标，不执行快捷方式。
- 在 **应用文件** 中可打开独立配置目录或互传目录。选择 **选择 Mac 共享文件夹** 并授权后，重新打开 Windows 应用可使用 `W:` 读写该目录。选择 **断开共享文件夹** 后重启，原文件保留。源码项目可通过 `WINBRIDGE_SHARED` 得到共享路径。
- Windows 程序如缺少 WebView2，在选择主程序时可从 **应用文件** 指定可信的微软固定版 WebView2 完整目录。此选项只用于 Wine，兼容性需自行核对。小桥不会把 EXE 的 WebView2 自动换成 WKWebView。

### 软件自带的更新

有发布者签名的 Mac 更新源时，使用 [Sparkle](https://sparkle-project.org/documentation/publishing/)。没有这种更新源时，小桥生成的源码客户端可以在菜单栏里更新源码。自动检查默认关闭。

1. **检查 GitHub 源码更新** 适用于保留了项目名和提交编号的 GitHub 原始 ZIP。确认后，小桥按公开仓库和提交编号核对来源。`main`、`master`、`develop` 跟踪同一分支，其他已识别版本查看最新正式发布。只允许沿原提交往前更新。历史分叉、仓库不唯一或 ZIP 注释不匹配就会停止。选择 **自动检查 GitHub 源码更新** 后，应用打开时最多每天查询一次。下载前请核对仓库和提交编号。
2. **从新版源码 ZIP 更新** 适合本地项目。请确认新版确实属于当前应用。小桥无法仅凭文件名验证发布者身份。两条路径都要求有唯一、同类型的入口，且不能将桌面界面改为命令行。更新流程不下载 EXE 或 MSI。
3. 先保存工作。确认信任新版后，小桥在本机重新构建，检查入口、签名和项目提供的测试。成功后才在原路径切换版本。退出再打开即可使用新版。上个版本在应用旁的 `旧版本-编号` 目录，必要时可直接打开。独立的 APPDATA 和 LOCALAPPDATA 文件会复制到新版本。其它自定义数据不自动迁移。外部文件夹需要重新授权。

小桥能把 Python 入口及其本地模块中符合条件的顶层 `auto_update`、`check_for_updates` 或 `check_update` 函数转给 Mac 更新器。函数须能识别出下载 Windows 安装包的逻辑，不带装饰器，也不返回业务数据。自动请求遵循用户的开关。手动检查请用菜单。没有签名源和 GitHub 信息时仅支持手动导入。其他脚本、第三方框架和 Wine 内原有更新器可能仍按原方式运行。此功能不能拦截任意程序的网络请求。

发布者可在启动文件所在目录或它的项目上级目录放入 `winbridge-mac.json`，文件应小于 16 KiB。

| 字段 | 值 |
| --- | --- |
| `feedURL` | 发布者提供的 HTTPS 更新清单地址，路径以 `.xml` 结尾 |
| `publicEDKey` | Sparkle 的 Ed25519 **公钥**，32 字节经过 Base64 编码。私钥只能由发布者保管 |
| `version` | 1 至 4 段数字组成的版本字符串 |
| `build` | 每次发布递增的正整数 |

更新源与公钥共同决定应用标识。请从生成的 `Contents/Info.plist` 读取 `CFBundleIdentifier`。发布的 Mac 应用及更新清单应使用相同标识。小桥自身的发行构建可同时设置 `WINBRIDGE_UPDATE_FEED` 和 `WINBRIDGE_UPDATE_KEY`。请用 Sparkle 2.11.1 的 `generate_appcast` 为清单和更新包签名，包含 `sparkle:bundleIdentifier`。小桥要求清单签名通过，解压前验证更新包，只接受 HTTPS 的 Mac ZIP、DMG 或 PKG。拒绝 EXE、MSI 和标有 Windows 的常见压缩包。应提供完整更新包。

**签名更新包须包含真正能独立运行的 Mac 程序或合适的安装包。** 应用替换不会代为迁移外部数据。用于本机测试的包没有内置正式更新地址或私钥，也未经过 Apple 公证。

## 只有 GitHub 源码时

勾选 **从 GitHub 查找 Windows 版**，再拖入从公开仓库下载的原始源码 ZIP。默认关闭，开启后会记住。小桥从文件夹名和 ZIP 注释识别项目名及提交编号，查询公开仓库和发布记录。它不会上传你的 ZIP，也不读取 GitHub 账号。

<img src="docs/github.png" width="470" alt="核对仓库、提交和 Windows 安装包">

- 请核对仓库所有者、版本和文件名。发布版本与 ZIP 提交不同时会提示。ZIP 注释可以被改写，即使编号相同也无法证明源码来源或完整性。
- 确认可信后点 **下载并校验**。仅提供近期正式发布中带 SHA256 的候选 EXE、MSI 和 Windows 压缩包，单个文件最多 1 GiB。小桥核对文件大小和校验值，安装程序需要另行确认。校验能检查下载是否一致，无法判断代码是否安全。
- 也可以选 **使用本地源码**。压缩包重新打过、项目名有歧义、仓库没有合适的发布文件或 GitHub 限流时，可能只能做本地识别。批量导入发现 Windows 发布文件时，请点 **单独处理**。
- 仅支持公开仓库。搜索结果和查询数量有限，无法覆盖所有分支、标签及历史版本。

## 支持范围

| 输入 | 小桥会尝试什么 | 常见限制 |
| --- | --- | --- |
| 一个 x86 或 x64 EXE 加一个源码 ZIP | 对照产品信息与源码入口，按源码类型构建，支持可选图标转换 | EXE 上限 1 GiB。只读线索可能不完整。不能判断两个文件确实来自同一次构建 |
| Windows x86、x64 EXE 和 MSI | 用 Wine 在 Mac 上执行原程序，每款软件单独建一个 C 盘 | 驱动、反作弊、特定硬件、部分图形接口及 Windows 组件常有兼容问题 |
| Python、PowerShell | 自带 Python 3.12 和 PowerShell 7，保留项目文件，图形程序可显示原窗口 | Windows 注册表、COM、WinForms 等专属功能需另行处理 |
| JavaScript、TypeScript、Electron | 自带 Node 和 Electron，识别常见入口和已构建的桌面项目 | 需要自定义打包、前端编译、原生扩展或特定版本的项目可能失败 |
| Go、C、C++、Objective-C、Objective-C++、Swift、SwiftPM | 在本机编译简单程序和部分标准项目 | 内置 Go，其他类型通常需要 Xcode 命令行工具，复杂工程需单独适配 |
| Java、JAR、Rust、Cargo、C#、.NET | 使用本机 JDK、Rust 或 .NET 工具 | 需要匹配的工具和目标框架，单文件 C# 需要 .NET 10 以上 |
| Shell、Bash、Zsh、Ruby、Perl、PHP、Lua、R | 使用本机解释器，命令行项目显示输入输出窗口 | 需要对应解释器和脚本所调用的命令 |
| 静态 HTML | 在独立窗口显示本地页面 | 混合项目不会拿帮助页代替主程序。Inno Setup 的 `.iss` 是安装说明，单独提供无法生成应用 |

**自动准备依赖**包括 Python 的常规 `requirements.txt` 或 `pyproject.toml` 依赖。小桥使用独立环境，优先使用现成二进制包。唯一例外是校验过来源和 SHA256 的 `proxy_tools` 源包。识别到网页窗口和菜单栏调用时按需补充 `pywebview`、`pystray` 和相关 Mac 组件。没有发现直接使用 .NET 时，可跳过 Windows 环境中简单固定版本的 `pythonnet` 和 `clr_loader`。Node 依赖在确认后由 npm 安装，跳过开发依赖和安装脚本。有锁文件时用 `npm ci`。Go、Cargo、SwiftPM、.NET 的构建工具可能联网。小桥不会根据错误信息猜包名，也不会自动安装系统级开发工具。

如果缺少 Python 依赖清单，小桥还能根据入口和可识别的本地模块里的顶层导入，列出 `PIL` 对应的 Pillow、`yaml` 对应的 PyYAML 和 requests。只有点击信任并构建后才会安装。项目已声明的依赖优先。小桥不会把任意模块名或 Windows DLL 名当成软件包去下载。

**请只安装可信项目。** 编译、安装依赖和运行程序可能访问本机文件与网络。分开的目录无法阻止恶意行为。自行确认软件许可、来源和使用条件。遇到“缺少上游服务地址”等提示，小桥会尽量识别并解释。原服务如需账号或配置，请以原作者说明为准，不要向陌生软件输入密钥。

## 文件在哪里

- 启动器保存在 `~/Applications/Windows 应用/`。同名应用自动加序号。
- 运行组件和项目数据保存在 `~/Library/Application Support/WinBridge/`。每款应用对应 `Apps/<编号>/`。删除启动器会保留这些数据。原软件还可能在自己的位置保存设置。迁移前请备份。
- Python 应用内嵌首次运行前的项目副本、Python、已安装的 Python 库和按需使用的 PowerShell 7。数据目录不存在时可从应用自身恢复初始程序，无需用 pip 重新下载。生成后保存的个人设置不会随包迁移。项目依赖的外部程序、独立命令行工具、系统库和在线服务可能仍要另行准备。内嵌项目可能含有原 ZIP 中的个人配置，请勿直接公开分发。
- 其他语言和 Wine 启动器仍依赖这台 Mac 上的文件。请勿只复制启动器给别人。更新小桥后，之前生成的启动器仍使用生成时的代码。
- 安装失败时点 **查看数据目录**，检查构建记录或运行记录。图形源码应用可从菜单 **文件 → 显示运行信息** 查看输出。分享日志前请去掉个人路径和密钥。

## 从源码构建

在 Apple 芯片 Mac 上安装 Xcode 命令行工具或 Xcode，在项目目录运行以下命令。

```sh
bash build.sh
open "成品/Win小桥.app"
```

脚本从上游下载六个固定版本的运行组件、`sparkle.tar.xz` 和 `pefile.whl`，核对 SHA256 后打包。也可通过 `RUNTIME_ARCHIVES` 指定已备好的组件目录，文件名见 [build.sh](build.sh)。已有同名成品时请用 `bash build.sh 其他输出目录`。本机构建使用临时签名，未经过 Apple 公证。

## 开发测试

ZIP 测试需要 Python 3.11 以上。桌面示例生成在临时目录，计算器和笔记可安装，另外两个示例应提示缺少条件。

```sh
python3 -I -B Tests/zip_cases.py
samples="$(mktemp -d)"
python3 -I -B Tests/desktop_samples.py "$samples"
open "$samples"
xcrun swiftc -parse-as-library Bridge.swift WindowsSupport.swift Pairing.swift Source.swift Desktop.swift GitHub.swift Player.swift Tests/Checks.swift -o "$samples/checks"
"$samples/checks"
```

<img src="docs/tkOK.png" width="320" alt="桌面计算器保存了计算结果"> <img src="docs/electronOK.png" width="380" alt="Electron 笔记显示已保存在本机">

首次打开小桥并等待运行组件就绪后，可运行 `bash Tests/pairing.sh "成品/Win小桥.app"`。测试需要本机 .NET SDK 和 Python 3.11 以上。它现场编译一个只有版本信息、图标和空入口的 EXE，不运行 EXE。测试覆盖两种拖入顺序、错配拦截、只检查、入口选择、实际写入、图标、签名和配对后的源码更新。用 `bash Tests/clients.sh "成品/Win小桥.app" --inferred` 可联网测试没有清单时的三种 Python 依赖。

用 `bash Tests/clients.sh "成品/Win小桥.app"` 检查 22 个自建小项目。加上 `--dependencies` 会联网测试 Python 和 Node 两种依赖。测试用例需要本机有 JDK、Rust、.NET 11、Xcode 命令行工具和对应脚本解释器。测试按生成的启动器记录执行程序并核对输出。真实软件的所有功能仍需单独测试。

用 `bash Tests/clients.sh "成品/Win小桥.app" --native` 单独测试 Python 应用离线恢复、WKWebView 按钮、跨模块配置读写、后台任务、更新配置、独立剪贴板和菜单栏回调。首次构建会联网安装 Python 依赖。会打开隐藏的测试程序，并清理测试专用的随机工作目录。用 `python3 -I -B Tests/sparkle.py /路径/Sparkle/bin/sign_update /路径/Mac版.zip` 离线核对临时测试签名及损坏文件的拒绝处理。此项不测试线上升级。

以下两项分别验证本地升级与回退、公开仓库后续提交和下载文件的匹配。第二项只下载和核对源码归档，不安装或运行项目。

```sh
xcrun swiftc -parse-as-library Bridge.swift WindowsSupport.swift Pairing.swift Source.swift Desktop.swift GitHub.swift SourceUpdate.swift Tests/Upgrade.swift -o "$samples/upgrade"
"$samples/upgrade" "成品/Win小桥.app"
xcrun swiftc -parse-as-library Bridge.swift WindowsSupport.swift Pairing.swift Source.swift Desktop.swift GitHub.swift Tests/SourceDownload.swift -o "$samples/download"
"$samples/download"
```

`Tests/PublicRelease.swift` 可核对公开的 7-Zip 26.06 发布包，测试只下载和校验。`Tests/Windows.swift` 是独立的安装测试，会在核对文件哈希后运行该 MSI。请先查看测试源码，再决定是否执行。

## 分享前

源码包不含内置组件、用户导入文件或安装记录。原项目授权由权利人决定，当前未指定开源许可证。分发二进制前请核对 [第三方组件说明](THIRD_PARTY.md)，处理许可、签名和公证。

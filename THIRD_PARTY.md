# 第三方组件

[构建脚本](build.sh) 列有准确的下载地址、版本和各个压缩包的 SHA256。源码包只提供构建脚本。构建后的应用保留六个运行组件归档，另包含解开的 Sparkle 框架、pefile 软件包及许可文件。

| 组件 | 使用范围 | 上游许可线索 |
| --- | --- | --- |
| [Wine Devel 11.23](https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.23) | 运行 Windows 软件 | [Wine LGPL](https://gitlab.winehq.org/wine/wine/-/blob/master/LICENSE)，另核对该 Mac 构建包含的补丁和其他库 |
| [PowerShell 7.7.1](https://github.com/PowerShell/PowerShell/releases/tag/v7.7.1) | PowerShell 脚本 | MIT，另含 .NET 和第三方声明 |
| [CPython 3.12.16](https://github.com/astral-sh/python-build-standalone/releases/tag/20261215) | ZIP 识别与 Python 程序 | [Python 许可](https://docs.python.org/3.12/license.html)，另核对独立构建中的库 |
| [Node.js 24.24.0](https://nodejs.org/dist/v24.24.0/) | JS、TS 和 npm | [Node LICENSE](https://github.com/nodejs/node/blob/v24.24.0/LICENSE)，核对随附 npm 等声明 |
| [Go 1.27.5](https://go.dev/dl/) | 编译 Go | [BSD 风格许可](https://go.dev/LICENSE)，保留随附版权及许可 |
| [Electron 45.8.2](https://github.com/electron/electron/releases/tag/v45.8.2) | Electron 桌面窗口 | MIT，保留 LICENSE 和 LICENSES.chromium.html 及适用的其他声明 |
| [Sparkle 2.11.1](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.1) | Mac 软件更新 | MIT 及随附组件许可，主程序和生成的启动器均保留 `Contents/Resources/Sparkle-LICENSE.txt` |
| [pefile 2024.8.26](https://pypi.org/project/pefile/2024.8.26/) | 只读 EXE 元数据与资源 | MIT，小桥包含原始 wheel 和 `Contents/Resources/pefile-LICENSE.txt` |

导入 Python 项目时，小桥按需从 PyPI 下载依赖。默认网页窗口组件为 [pywebview 6.2.1](https://pypi.org/project/pywebview/6.2.1/)（BSD）。默认菜单栏组件为 [pystray 0.19.5](https://pypi.org/project/pystray/0.19.5/)（LGPL 3.0 或更新版）。它们可使用 [PyObjC](https://pypi.org/project/pyobjc-framework-Cocoa/) 和 Pillow 等组件。实际版本取决于项目的声明和可用的 Mac 包。

pywebview 的依赖 [proxy_tools 0.1.0](https://pypi.org/project/proxy-tools/0.1.0/) 使用固定的 PyPI 源码归档。SHA256 为 `ccb3751f529c047e2d8a58440d86b205303cf0fe8146f784d1cbcd94f0a28010`。URL 和校验值见 [Source.swift](Source.swift)。构建此依赖时会在本机运行上游构建代码。这些按项目下载的依赖不随小桥源码包发布。

生成的 Python 应用还会包含 Python 运行归档、项目源码和该项目下载的 Python 库。没有依赖清单时，用户确认后可按需补充 [Pillow](https://pypi.org/project/Pillow/)、[PyYAML](https://pypi.org/project/PyYAML/) 和 [requests](https://pypi.org/project/requests/)。需要可移植的 PowerShell 后台时也会包含 PowerShell 运行归档。再次分发前，请核查项目、依赖、沿用的 EXE 图标、嵌入文件和原始数据的授权。

分发前应核实实际发布文件中的全部组件和条款。保留所需版权、许可与第三方声明。针对 Wine 等组件，按适用许可提供对应版本的完整源码、修改及构建材料，满足替换、重新链接等适用要求。仅列上游链接可能不足以履行义务。本说明不替代许可原文或完整审查。

小桥只在本机引用已有中文字体。源代码包不附带 Apple 字体、Windows 应用、GitHub 发布文件或示例第三方依赖。导入软件、数据和服务的权利归各自权利人。重新分发生成的应用前需要另行确认授权。

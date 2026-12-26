"""Read a ZIP as data. Never import the user's project or run its scripts here."""
import ast
import importlib.util
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tomllib
import zipfile
from collections import Counter
from pathlib import Path

KINDS = {".py": "Python", ".pyw": "Python", ".ps1": "PowerShell", ".html": "HTML",
         ".htm": "HTML", ".iss": "Inno Setup", ".exe": "EXE", ".msi": "MSI",
         ".js": "JavaScript", ".mjs": "JavaScript", ".cjs": "JavaScript",
         ".ts": "TypeScript", ".mts": "TypeScript", ".cts": "TypeScript",
         ".java": "Java", ".jar": "JAR", ".c": "C", ".cpp": "C++", ".cc": "C++",
         ".cxx": "C++", ".m": "Objective-C", ".mm": "Objective-C++",
         ".swift": "Swift", ".go": "Go", ".rs": "Rust", ".cs": "C#",
         ".csproj": ".NET", ".fsproj": ".NET", ".vbproj": ".NET",
         ".rb": "Ruby", ".pl": "Perl", ".php": "PHP", ".lua": "Lua",
         ".sh": "Shell", ".bash": "Bash", ".zsh": "Zsh", ".r": "R"}
IGNORE = {"__macosx", ".git", "__pycache__", ".venv", "venv", "node_modules"}
KNOWN_PACKAGES = {"PIL": "Pillow", "yaml": "PyYAML", "requests": "requests"}
PACKAGING = re.compile(r"^(?:build|pack(?:age)?|setup|install|uninstall|deploy|publish|release|update|test)(?:$|[-_. ])|打包|卸载|安装", re.I)
WINDOWS_PS = re.compile(r"(?i)(?:#requires\s+-psedition\s+desktop|system\.(?:windows\.(?:forms|controls)|management\.automation\.pssnapin)|presentationframework|(?:HKCU|HKLM):\\|new-object\s+-comobject|(?:get|invoke)-wmi(?:object|method)|\$(?:env:windir|env:systemroot)|\b(?:reg|cmd|msiexec|rundll32)\.exe\b|[A-Z]:\\(?:Windows|Program Files)\\)")
WINDOWS_PY = re.compile(r"(?im)^\s*(?:from|import)\s+(?:winreg|win32\w*|pythoncom|msvcrt|pywinauto|wmi|comtypes)\b|ctypes\.(?:windll|WinDLL)\b")
COMPONENT = re.compile(r"(?:^|[._-])(?:proxy|relay|helper|worker|daemon|updater|后台|代理|中转)(?:[._-]|$)", re.I)
MISSING_SERVER = re.compile(
    r"(?:未(?:指定|配置|设置|提供)|缺少|请先(?:填写|指定|设置|配置))\s*上游(?:中转站|服务[器]?|代理)?\s*(?:地址|URL)"
    r"|(?:missing|no)\s+upstream[ _-]+(?:url|address|endpoint)"
    r"|upstream[ _-]+(?:url|address|endpoint)\s+(?:is\s+)?(?:required|not (?:set|configured))", re.I)
NEEDS_ARGUMENT = "这个脚本启动时需要额外参数。小桥没有这些参数，不能把它单独安装成应用。"
WINDOWS_TASKS = re.compile(r"(?i)\b(?:schtasks|(?:Register|Start|Get|Set|Unregister|New)-ScheduledTask\w*|Schedule\.Service|ITaskService)\b")
WINDOWS_ADMIN = re.compile(r"(?i)#requires\s+-RunAsAdministrator|\b(?:IsUserAnAdmin|WindowsPrincipal|WindowsBuiltInRole|TokenElevation)\b|-Verb\s+['\"]?RunAs\b")
WINDOWS_PROCESS = re.compile(r"(?i)\b(?:taskkill|tasklist|Win32_Process|CreateToolhelp32Snapshot|OpenProcess|TerminateProcess|QueryFullProcessImageName\w*)\b")
WINDOWS_SHELL = re.compile(r"(?i)#requires\s+-PSEdition\s+Desktop|WindowsPowerShell\\v1\.0|\bAdd-PSSnapin\b|powershell(?:\.exe)?\s+-Version\s+5\.1\b")


def system_issue(text):
    needs = []
    if WINDOWS_TASKS.search(text):
        needs.append("计划任务")
    if WINDOWS_ADMIN.search(text):
        needs.append("管理员权限")
    if WINDOWS_PROCESS.search(text):
        needs.append("进程接口")
    if WINDOWS_SHELL.search(text):
        needs.append("Windows PowerShell 桌面环境")
    if needs:
        return "发现 Windows 专用功能（" + "、".join(needs) + "）。Mac 版 PowerShell 7 无法等价执行这些操作。"
    return ""


def translate_file_script(text):
    """Translate only fully understood UTF-8 file operations. Never evaluate PowerShell."""
    out = ["import os", "from pathlib import Path"]
    location = r"""\(Join-Path\s+\$env:(APPDATA|LOCALAPPDATA)\s+['"]([\w .-]+)['"]\)"""
    for raw in text.splitlines():
        line = raw.strip()
        if not line or (line.startswith("#") and not line.lower().startswith("#requires")):
            continue
        read = re.fullmatch(r"Get-Content\s+-Raw\s+-(?:Literal)?Path\s+" + location, line, re.I)
        write = re.fullmatch(r"Set-Content\s+-(?:Literal)?Path\s+" + location +
                             r"\s+-Encoding\s+utf8\s+-Value\s+'([^']*)'", line, re.I)
        match = read or write
        if not match or match[2] in (".", "..") or match[2].endswith((" ", ".")):
            return None
        out.append(f"file = Path(os.environ[{match[1].upper()!r}]) / {match[2]!r}")
        if read:
            out.append("print(file.read_bytes().decode('utf-8-sig'))")
        else:
            out.append(f"file.write_bytes(({match[3]!r} + '\\n').encode('utf-8'))")
    return "\n".join(out) + "\n" if len(out) > 2 else None


def module_files(tree, path, entry, project):
    """Follow local static imports only. Never consult or execute project import hooks."""
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            names, level = [alias.name for alias in node.names], 0
        elif isinstance(node, ast.ImportFrom):
            base = node.module or ""
            names = [base] + [f"{base}.{a.name}".strip(".") for a in node.names if a.name != "*"]
            level = node.level
        else:
            continue
        if level > len(path.relative_to(project).parts):
            continue
        folders = [path.parents[level - 1]] if level else [entry.parent, project]
        for name in names:
            if not name:
                continue
            for root in folders:
                target = root.joinpath(*name.split("."))
                options = (target / "__init__.py", target.with_suffix(".py"))
                found = next((item for item in options if item.is_file()), None)
                if found:
                    for folder in reversed(target.parents):
                        if folder != root and root in folder.parents and (folder / "__init__.py").is_file():
                            yield folder / "__init__.py"
                    yield found
                    break


def python_project(entry, project, tree, pwsh=None):
    pending, seen, features, translations = [(entry, tree)], set(), set(), {}
    total = 0
    while pending:
        path, code = pending.pop()
        if path in seen:
            continue
        seen.add(path)
        size = path.stat().st_size
        total += size
        if size > 1024**2 or total > 16 * 1024**2 or len(seen) > 256:
            return features, "本地模块超过自动适配范围，无法核对完整调用。"
        text = read_text(path)
        code = code or ast.parse(text)
        if WINDOWS_PY.search(text):
            return features, f"{path.name} 引用了 Windows 专用接口，无法保留其功能。"
        issue = system_issue(re.sub(r"(?i)\bschtasks\b", "", text))
        if issue:
            return features, f"{path.name} · {issue}"
        imports = set(module_files(code, path, entry, project))
        pending.extend((file, None) for file in imports - seen)
        found, issue = python_client(code, path, project, entry, translations, pwsh)
        features.update(found)
        if issue:
            return features, f"{path.name} · {issue}"
    names = {item[5:] for item in features if item.startswith("task:")}
    created = {item[7:] for item in features if item.startswith("create:")}
    if names and (names != created or len(names) != 1):
        return features, "只能适配同一个应用内创建的单个计划任务。"
    features.difference_update({item for item in features if item.startswith(("task:", "create:"))})
    if pwsh:
        for file, value in translations.items():
            with file.open("x", encoding="utf-8") as stream:
                stream.write(value)
    return features, ""


def script_path(value, tree, path, entry):
    """Resolve constant arguments and common __file__ expressions without eval."""
    definitions = {}
    for stmt in tree.body:
        if isinstance(stmt, ast.Assign) and len(stmt.targets) == 1 and isinstance(stmt.targets[0], ast.Name):
            name = stmt.targets[0].id
            definitions[name] = stmt.value if name not in definitions else None

    def resolve(node, depth=0):
        if depth > 10:
            return None
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            return node.value.replace("\\", "/")
        if isinstance(node, ast.Name):
            if node.id == "__file__":
                return str(path)
            return resolve(definitions.get(node.id), depth + 1)
        if isinstance(node, ast.Attribute) and node.attr == "parent":
            parent = resolve(node.value, depth + 1)
            return str(Path(parent).parent) if parent else None
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Div):
            left, right = resolve(node.left, depth + 1), resolve(node.right, depth + 1)
            return str(Path(left) / right) if left and right else None
        if isinstance(node, ast.Call) and not node.keywords:
            fn = ast.unparse(node.func)
            args = [resolve(arg, depth + 1) for arg in node.args]
            if not all(args):
                return None
            if fn in ("str", "Path", "pathlib.Path", "os.path.join") and args:
                return str(Path(*args))
            if fn == "os.path.dirname" and len(args) == 1:
                return str(Path(args[0]).parent)
            if isinstance(node.func, ast.Attribute) and node.func.attr in ("resolve", "with_name"):
                base = resolve(node.func.value, depth + 1)
                if base and not args and node.func.attr == "resolve":
                    return base
                if base and len(args) == 1 and node.func.attr == "with_name":
                    return str(Path(base).with_name(args[0]))
        return None

    name = resolve(value)
    if not name or not name.lower().endswith(".ps1"):
        return None
    return (entry.parent / name).resolve()


def scheduled_call(command, entry, project):
    """Accept a single in-app Python job. No shell, login trigger, privilege or external process."""
    if len(command) < 4 or any(not isinstance(v, ast.Constant) or not isinstance(v.value, str) for v in command):
        return None
    args = [v.value for v in command]
    action = args[1].lower()
    if action not in ("/create", "/run", "/end", "/delete", "/query"):
        return None
    options = {}
    i = 2
    while i < len(args):
        key = args[i].lower()
        if key in options or key not in ("/tn", "/tr", "/sc", "/mo", "/f"):
            return None
        i += 1
        if key == "/f":
            options[key] = True
        elif i < len(args):
            options[key] = args[i]
            i += 1
        else:
            return None
    name = options.get("/tn", "")
    if not re.fullmatch(r"[\w .-]{1,100}", name):
        return None
    worker, seconds = None, 0
    if action == "/create":
        match = re.fullmatch(r"(?i)python(?:3|w)?(?:\.exe)?\s+([\w./\\-]+\.py)", options.get("/tr", ""))
        interval = options.get("/mo", "1")
        unit = {"minute": 60, "hourly": 3600}.get(options.get("/sc", "").lower())
        if not match or not unit or not re.fullmatch("[1-9][0-9]{0,2}", interval):
            return None
        path = (entry.parent / match[1].replace("\\", "/")).resolve()
        if not path.is_relative_to(project.resolve()) or not path.is_file() or path == entry.resolve():
            return None
        text = read_text(path)
        if system_issue(text) or WINDOWS_PY.search(text) or re.search(r"(?i)\b(?:powershell|cmd)\.exe\b", text):
            return None
        ast.parse(text)
        worker, seconds = os.path.relpath(path, entry.parent.resolve()), int(interval) * unit
    elif set(options) - {"/tn", "/f"}:
        return None
    return (action[1:], name.casefold(), worker, seconds, "/f" in options)


def python_client(tree, path, project, entry, generated, pwsh=None):
    """Inspect local GUI imports and direct subprocess file calls without running them."""
    features = set()
    replacements = []
    prepare = pwsh is not None
    for statement in tree.body:
        if isinstance(statement, ast.Import):
            imported = [a.name.partition(".")[0] for a in statement.names]
        elif isinstance(statement, ast.ImportFrom) and not statement.level and statement.module:
            imported = [statement.module.partition(".")[0]]
        else:
            continue
        for name in imported:
            if name in KNOWN_PACKAGES and not any((base / item).exists() for base in (project, entry.parent, path.parent)
                                                  for item in (name, name + ".py")):
                features.add("package:" + KNOWN_PACKAGES[name])
    webview_names = set()
    start_names = set()
    process_modules = set()
    process_calls = {}
    commands = {}
    references = Counter(n.id for n in ast.walk(tree) if isinstance(n, ast.Name))
    from_webview = False
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            webview_names.update(a.asname or a.name for a in node.names if a.name == "webview")
            process_modules.update(a.asname or a.name for a in node.names if a.name == "subprocess")
        elif isinstance(node, ast.ImportFrom) and node.module == "subprocess" and not node.level:
            process_calls.update((a.asname or a.name, a.name) for a in node.names)
        elif isinstance(node, ast.ImportFrom) and node.module == "webview" and not node.level:
            from_webview = True
            start_names.update(a.asname or a.name for a in node.names if a.name == "start")
        elif (isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name)
              and references[node.targets[0].id] == 2 and isinstance(node.value, (ast.List, ast.Tuple))):
            # One assignment and one use. A list changed or shared elsewhere cannot be rewritten safely.
            commands[node.targets[0].id] = node.value
    if (webview_names or from_webview) and not any(
            (folder / item).exists() for folder in (project, path.parent) for item in ("webview.py", "webview")):
        features.add("webview")
    # Only replace pyperclip imports when every use is a plain copy operation.
    references = [n for n in ast.walk(tree) if isinstance(n, ast.Name) and n.id == "pyperclip"]
    copies = [n.value for n in ast.walk(tree) if isinstance(n, ast.Attribute) and n.attr == "copy"
              and isinstance(n.value, ast.Name) and n.value.id == "pyperclip"]
    copy_only = references and set(references) == set(copies)
    windows_updaters = []
    task_calls = 0
    script_text = read_text(path)
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name in ("auto_update", "check_for_updates", "check_update"):
            body = ast.get_source_segment(script_text, node) or ""
            if re.search(r"(?i)\.(?:exe|msi)\b", body) and re.search(r"(?i)requests\.|urlretrieve|urlopen|https://", body):
                windows_updaters.append(node)
    for node in ast.walk(tree):
        if (copy_only and isinstance(node, ast.Import) and
                any(a.name == "pyperclip" and not a.asname for a in node.names)):
            features.add("macAPI")
            for alias in node.names:
                if alias.name == "pyperclip" and not alias.asname:
                    replacements.append((alias, alias, "winbridge_mac as pyperclip"))
        if (isinstance(node, ast.ImportFrom) and not node.level and node.module == "pyperclip"
                and len(node.names) == 1 and node.names[0].name == "copy"):
            features.add("macAPI")
            alias = node.names[0].asname
            replacements.append((node, node, "from winbridge_mac import copy" + (" as " + alias if alias else "")))
        if (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
                and isinstance(node.func.value, ast.Name) and node.func.value.id == "os"
                and node.func.attr == "startfile" and len(node.args) == 1 and not node.keywords):
            features.add("macAPI")
            replacements.append((node.func, node.func, "__import__('winbridge_mac').open_folder"))
        if ((isinstance(node, ast.Import) and any(a.name == "pystray" for a in node.names))
                or (isinstance(node, ast.ImportFrom) and node.module == "pystray" and not node.level)):
            if not any((folder / item).exists() for folder in (project, path.parent)
                       for item in ("pystray.py", "pystray")):
                features.add("tray")
        if "webview" in features and isinstance(node, ast.Call):
            fn = node.func
            if ((isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name)
                 and fn.value.id in webview_names and fn.attr == "start")
                    or (isinstance(fn, ast.Name) and fn.id in start_names)):
                for kw in node.keywords:
                    if (kw.arg == "gui" and isinstance(kw.value, ast.Constant)
                            and str(kw.value.value).lower() in ("edgechromium", "mshtml", "winforms")):
                        features.add("macGUI")
                        replacements.append((kw.value, kw.value, "'cocoa'"))
        if isinstance(node, ast.Import) and any(a.name in ("clr", "pythonnet", "clr_loader") for a in node.names):
            features.add("dotnet")
        if isinstance(node, ast.ImportFrom) and node.module in ("clr", "pythonnet", "clr_loader"):
            features.add("dotnet")
        if not isinstance(node, ast.Call) or not node.args:
            continue
        fn = node.func
        if isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name) and fn.value.id in process_modules:
            operation = fn.attr
        elif isinstance(fn, ast.Name):
            operation = process_calls.get(fn.id)
        else:
            continue
        if operation not in ("run", "check_output", "Popen", "call", "check_call"):
            continue
        command = node.args[0]
        if isinstance(command, ast.Name):
            command = commands.get(command.id)
        if not isinstance(command, (ast.List, ast.Tuple)):
            if isinstance(command, ast.Constant) and isinstance(command.value, str) and re.match(
                    r"(?i)^\s*powershell(?:\.exe)?\b", command.value):
                return features, "启动命令是 Windows PowerShell 字符串，无法确认 Mac 后台参数。"
            continue
        argv = [a.value.lower() if isinstance(a, ast.Constant) and isinstance(a.value, str) else None for a in command.elts]
        if not argv or argv[0] not in ("schtasks", "schtasks.exe", "clip", "clip.exe", "explorer", "explorer.exe",
                                       "powershell", "powershell.exe", "pwsh"):
            continue
        for kw in node.keywords:
            if kw.arg != "creationflags":
                continue
            flag = kw.value
            if not ((isinstance(flag, ast.Attribute) and flag.attr == "CREATE_NO_WINDOW"
                     and isinstance(flag.value, ast.Name) and flag.value.id in process_modules)
                    or (isinstance(flag, ast.Constant) and flag.value == 0)):
                return features, "Windows 子进程启动选项需要单独适配。"
            replacements.append((kw, kw, "**{}"))
        if argv and argv[0] in ("schtasks", "schtasks.exe"):
            spec = scheduled_call(command.elts, entry, project)
            if (not spec or operation != "run" or len(node.args) != 1
                    or any(k.arg not in ("check", "capture_output", "text", "encoding", "creationflags") for k in node.keywords)):
                return features, "此 Windows 计划任务无法在应用内等价执行。"
            task_calls += 1
            features.update(("task:" + spec[1], "macTasks", "macAPI"))
            if spec[0] == "create":
                features.add("create:" + spec[1])
            replacements.append((node.func, node.func, "__import__('winbridge_mac').scheduled"))
            replacements.append((command, command, repr(spec)))
            continue
        if argv in (["clip"], ["clip.exe"]) and all(k.arg != "shell" for k in node.keywords):
            features.add("macAPI")
            replacements.append((command.elts[0], command.elts[0], "'/usr/bin/pbcopy'"))
            continue
        if (len(argv) == 2 and argv[0] in ("explorer", "explorer.exe")
                and not any(k.arg in ("shell", "executable", "cwd") for k in node.keywords)):
            value = command.elts[1]
            if isinstance(value, ast.Constant) and (not argv[1] or argv[1].startswith(("/select,", "/e,"))):
                return features, "无法将此资源管理器参数转换为打开普通文件夹。"
            features.add("macAPI")
            replacements.append((command, command, "__import__('winbridge_mac').finder_arguments(" + ast.unparse(value) + ")"))
            continue
        if not argv or argv[0] not in ("powershell", "powershell.exe", "pwsh"):
            continue
        if "-file" not in argv:
            if argv[0] == "pwsh":
                continue
            return features, "程序要求 Windows PowerShell 命令，无法确认可由 Mac 版替代。"
        index = argv.index("-file") + 1
        script = script_path(command.elts[index], tree, path, entry) if index < len(argv) else None
        if not script:
            return features, "无法确定程序要调用哪个 PowerShell 文件，未生成启动器。"
        if not script.is_relative_to(project.resolve()) or not script.is_file():
            return features, "程序调用的 PowerShell 文件未包含在项目内。"
        if (any(a not in ("-noprofile", "-nologo", "-noninteractive") for a in argv[1:index-1])
                or any(k.arg in ("shell", "executable", "cwd") for k in node.keywords)):
            return features, "这个 PowerShell 启动方式需要单独适配。"
        alternatives = [file for file in (script.with_suffix(".macos.py"), script.with_suffix(".macos.sh"),
                                           script.parent / "macos" / (script.stem + ".py"),
                                           script.parent / "macos" / (script.stem + ".sh")) if file.is_file()]
        if len(alternatives) > 1:
            return features, f"{script.name} 有多个 Mac 后台实现，无法确定对应关系。"
        text = read_text(script)
        if alternatives:
            backend = alternatives[0]
            features.add("macBackend")
        else:
            issue = system_issue(text)
            if issue or WINDOWS_PS.search(text):
                return features, f"{script.name} · " + (issue or "脚本使用了 Windows 专属接口，不能直接在 Mac 上运行。")
            converted = translate_file_script(text) if len(argv) == index + 1 and script.stat().st_size <= 1024 * 1024 else None
            if converted:
                backend = script.with_suffix(".winbridge.py")
                if backend.exists():
                    return features, "目标文件已存在，未覆盖原项目的文件。"
                generated[backend] = converted
                features.add("nativeFiles")
            else:
                if script.stat().st_size > 1024**2 or not re.search(
                        r"(?i)\b(Get-Content|Set-Content|Add-Content|ConvertFrom-Json|ConvertTo-Json|Test-Path|Write-Output|Join-Path|Out-File)\b", text):
                    return features, f"{script.name} 的操作无法完整移植。需要对应的 .macos.py 或 .macos.sh 文件。"
                if prepare:
                    check = subprocess.run([pwsh, "-NoLogo", "-NoProfile", "-NonInteractive", "-File",
                                            Path(__file__).with_name("check_portable.ps1"), script], timeout=15)
                    if check.returncode:
                        return features, f"{script.name} 依赖无法确认可移植的命令。"
                backend = script
                features.add("portablePS")
        if prepare:
            interpreter = "__import__('sys').executable" if backend.suffix == ".py" else "'/bin/sh'"
            if backend == script:
                interpreter = "__import__('os').environ['WINBRIDGE_PWSH'], '-NoLogo', '-NoProfile', '-NonInteractive', '-File'"
            relative = os.path.relpath(backend, entry.parent.resolve())
            location = f"__import__('os').path.join(__import__('os').environ['WINBRIDGE_ENTRY_DIR'], {relative!r})"
            replacements.append((command.elts[0], command.elts[index], f"{interpreter}, {location}"))
    if len(WINDOWS_TASKS.findall(script_text)) != task_calls:
        return features, "无法核对 Windows 计划任务的范围。"
    for updater in windows_updaters:
        if (updater.decorator_list or
                any(isinstance(n, (ast.Yield, ast.YieldFrom)) or (isinstance(n, ast.Return) and n.value)
                    for n in ast.walk(updater))):
            return features, "发现依赖 Windows 安装包的更新逻辑，无法安全替换。需要项目提供 Mac 入口。"
        features.add("macUpdate")
        replacements = [r for r in replacements if not updater.lineno <= r[0].lineno <= updater.end_lineno]
        replacements.append((updater.body[0], updater.body[-1], "__import__('winbridge_mac').check_for_updates()"))
    if prepare and replacements:
        # Only change the copied argv prefix. Preserve all remaining arguments and the original source ZIP.
        body = script_text.encode("utf-8")
        offsets = [0]
        for line in body.splitlines(keepends=True):
            offsets.append(offsets[-1] + len(line))
        for first, last, value in sorted(replacements, key=lambda r: (r[0].lineno, r[0].col_offset), reverse=True):
            start = offsets[first.lineno - 1] + first.col_offset
            end = offsets[last.end_lineno - 1] + last.end_col_offset
            body = body[:start] + value.encode("utf-8") + body[end:]
        ast.parse(body)
        path.write_bytes(body)
    return features, ""


def requires_arguments(tree):
    """Check literal argparse declarations without loading any project code."""
    for call in ast.walk(tree):
        if not (isinstance(call, ast.Call) and isinstance(call.func, ast.Attribute)
                and call.func.attr == "add_argument" and call.args):
            continue
        first = call.args[0]
        if not isinstance(first, ast.Constant) or not isinstance(first.value, str):
            continue
        opts = {k.arg: k.value.value for k in call.keywords if isinstance(k.value, ast.Constant)}
        if opts.get("required") is True:
            return True
        if not first.value.startswith("-") and opts.get("nargs") not in ("?", "*", 0):
            return True
    return False


def extract(archive, target, snapshot=False):
    with zipfile.ZipFile(archive) as z:
        entries = z.infolist()
        if len(entries) > 30000 or sum(i.file_size for i in entries) > 2 * 1024**3:
            raise ValueError("这个 ZIP 展开后超过 2 GB 或 3 万个文件。请只打包软件需要的文件。")
        for item in entries:
            name = item.filename.replace("\\", "/")
            parts = name.rstrip("/").split("/")
            mode = stat.S_IFMT(item.external_attr >> 16)
            if (mode not in (0, stat.S_IFREG, stat.S_IFDIR) or
                    any(p in ("", ".", "..") or ":" in p for p in parts) or
                    any(ord(c) < 32 for c in name)):
                raise ValueError("压缩包中有链接或不安全的路径，已停止解压。")
            if item.flag_bits & 1:
                raise ValueError("请先解锁 ZIP，再打包成不带密码的文件。")
            if snapshot and parts[0] not in ("Source", "MacAPI", "site-packages"):
                raise ValueError("应用资源目录不正确。")
            if (not snapshot and any(p.lower() in IGNORE for p in parts)) or item.is_dir():
                continue
            dest = target.joinpath(*parts)
            dest.parent.mkdir(parents=True, exist_ok=True)
            with z.open(item) as src, dest.open("xb") as out:
                shutil.copyfileobj(src, out, 128 * 1024)
        return z.comment.decode("ascii", "replace").lower()


def read_text(path):
    with path.open("rb") as f:
        data = f.read(1024 * 1024)
    if data.startswith((b"\xff\xfe", b"\xfe\xff")):
        return data.decode("utf-16", "replace")
    return data.decode("utf-8-sig", "replace")


def node_entry(package):
    """Resolve literal package entry points. Never run npm scripts to discover them."""
    data = json.loads(read_text(package))
    if not isinstance(data, dict):
        raise ValueError("package.json 的格式有误。")
    packages = data.get("dependencies") or {}
    dev = data.get("devDependencies") or {}
    scripts = data.get("scripts") or {}
    if not all(isinstance(item, dict) for item in (packages, dev, scripts)):
        raise ValueError("package.json 的依赖或命令格式有误。")
    electron = "electron" in packages or "electron" in dev
    start = re.fullmatch(r"node\s+([\w./-]+)", str(scripts.get("start", "")).strip())
    main = data.get("main") if electron or not start else start[1]
    if not main:
        main = data.get("bin") if isinstance(data.get("bin"), str) else "index.js"
    if not isinstance(main, str):
        return None, electron, False
    target = (package.parent / main).resolve()
    if not target.is_relative_to(package.parent.resolve()):
        raise ValueError("package.json 中的启动文件不在项目内。")
    return target, electron, bool(set(packages) - {"electron"})


def python_deps(project):
    path = project / "pyproject.toml"
    if not path.is_file():
        return []
    try:
        dependencies = tomllib.loads(read_text(path)).get("project", {}).get("dependencies", [])
    except (ValueError, AttributeError):
        raise ValueError("无法解析 pyproject.toml，请检查文件是否完整。") from None
    if not isinstance(dependencies, list) or any(not isinstance(d, str) or "\n" in d for d in dependencies):
        raise ValueError("项目没有提供可识别的 Python 依赖清单。")
    return dependencies


def program_kind(path):
    if path.name == "Cargo.toml":
        return "Cargo"
    if path.name == "Package.swift":
        return "SwiftPM"
    return KINDS.get(path.suffix.lower())


def inspect(root, archive_name, revision):
    children = [p for p in root.iterdir() if not p.name.startswith(".")]
    project = children[0] if len(children) == 1 and children[0].is_dir() else root
    name = archive_name if project == root else project.name
    name = re.sub(r"-(?:main|master)$", "", name, flags=re.I) or "新应用"
    paths = sorted(p for p in project.rglob("*") if p.is_file() and program_kind(p))
    kinds = Counter(program_kind(p) for p in paths)
    package = project / "package.json"
    spec_scripts = set()
    for spec in list(project.glob("*.spec"))[:12]:
        try:
            for node in ast.walk(ast.parse(read_text(spec))):
                if isinstance(node, ast.Constant) and isinstance(node.value, str) and node.value.endswith((".py", ".pyw")):
                    spec_scripts.add(node.value.replace("\\", "/").split("/")[-1])
        except (SyntaxError, ValueError, RecursionError):
            continue
    js_main, electron, needs_npm = node_entry(package) if package.is_file() else (None, False, False)
    has_page = any(p.name.lower() in ("index.html", "index.htm") for p in paths)
    has_client = bool(package.is_file() or any(k not in ("HTML", "JavaScript", "TypeScript", "Inno Setup") for k in kinds))
    candidates = []
    missing_backend = ""
    needs_dotnet = False
    for p in paths:
        kind = program_kind(p)
        stem = p.stem.lower()
        parts = p.relative_to(project).parts
        if p.name.endswith((".macos.py", ".macos.sh")) or (p.parent.name == "macos" and stem not in ("main", "app", "start")):
            continue
        if kind == "Inno Setup":
            continue
        if any(d.lower() in ("tests", "test", "docs", "examples", "site-packages", ".build", "target", "obj") for d in parts[:-1]):
            continue
        if kind not in ("EXE", "MSI", "SwiftPM") and (PACKAGING.search(stem) or stem == "__init__"):
            continue
        if kind == "HTML" and any(d.lower() in ("templates", "partials") for d in parts[:-1]):
            continue
        if kind == "EXE" and re.match(r"(?i)unins|uninstall|卸载", stem):
            continue
        score = 5 * (len(parts) - 1)
        issue = ""
        req = None
        deps = []
        npm = False
        gui = False
        features = set()
        if kind in ("Python", "PowerShell"):
            text = read_text(p)
            code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#"))
            if MISSING_SERVER.search(code):
                # Don't silently substitute a bundled web page for a service-dependent app.
                return dict(name=name, summary=f"{kind} · {p.name}", entries=[],
                            blocker="源码提示缺少上游服务地址。这个地址由原软件决定，小桥无法推断。已停止安装，无需在小桥填写地址或密钥。")
            if COMPONENT.search(stem):
                issue = "文件名表明它可能是后台组件。小桥不会把它单独当作主程序。"
        if kind == "Python":
            gui = p.suffix == ".pyw" or bool(re.search(r"\.mainloop\s*\(|\bQApplication\s*\(|\bwx\.App\s*\(", text))
            if not issue:
                issue = system_issue(re.sub(r"(?i)\bschtasks\b", "", code))
            if not issue and WINDOWS_PY.search(text):
                issue = "此文件引用了 Windows 专用功能。请换一个跨平台入口，或使用作者发布的 Windows 版。"
            if not issue and p.stat().st_size <= 1024 * 1024:
                try:
                    tree = ast.parse(text)
                    if (stem in ("main", "app", "run", "start", "__main__", name.lower()) or "__main__" in text
                            or len(paths) == 1 or p.name in spec_scripts or WINDOWS_TASKS.search(code)):
                        features, issue = python_project(p, project, tree)
                    else:
                        features, issue = python_client(tree, p, project, p, {})
                    needs_dotnet = needs_dotnet or "dotnet" in features
                    mac = p.parent if p.parent.name == "macos" else p.parent / "macos"
                    if (mac / "verify.py").is_file():
                        features.add("verify")
                    gui = gui or "webview" in features or "tray" in features
                    if not issue and requires_arguments(tree):
                        issue = NEEDS_ARGUMENT
                except (SyntaxError, ValueError, RecursionError):
                    issue = "该文件无法用内置 Python 3.12 解析。请检查源码或版本。"
            guarded = bool(re.search(r'''if\s+__name__\s*==\s*["']__main__["']''', text))
            score += 0 if stem in ("main", "app", "run", "start", "__main__", name.lower()) else (6 if guarded else 45)
            if p.parent.name == "macos" and stem in ("app", "main", "start") and not issue:
                score = -1
                features.add("macEntry")
            if issue and score < 30 and ("webview" in features or "webview" in code or system_issue(code) or ".ps1" in code.lower()
                                         or "更新逻辑" in issue or "Windows" in issue or "计划任务" in issue or "本地模块" in issue):
                missing_backend = issue
            for folder in (p.parent, project):
                requirements = folder / "requirements.txt"
                if requirements.is_file() and requirements.stat().st_size:
                    req = str(requirements.relative_to(root))
                    break
            if not req and not issue:
                deps = python_deps(project)
                if not deps:
                    deps = sorted(item[8:] for item in features if item.startswith("package:"))
                    if deps:
                        features.add("knownPackages")
            features = {item for item in features if not item.startswith("package:")}
        elif kind == "PowerShell":
            if not issue:
                issue = system_issue(text)
            if not issue and WINDOWS_PS.search(text):
                issue = "此脚本使用了 Windows 专属命令或界面。Mac 版 PowerShell 不能直接运行这些功能。"
            if not issue and re.search(r"(?is)\[\s*Parameter\s*\([^)]*\bMandatory\b(?!\s*=\s*\$false)", code):
                issue = NEEDS_ARGUMENT
            score += 3 if stem in ("start", "run", "launch", "main", "启动", name.lower()) else 35
        elif kind == "HTML":
            score += 18 if stem in ("index", "main", "app") else 56
            if has_client:
                issue = "这是混合项目里的网页。单独打开可能缺少后台功能，小桥不会把它当成完整客户端。"
            elif re.search(r'<script[^>]+src=["\'][^"\']+\.tsx?["\']', read_text(p), re.I):
                issue = "这个页面需要先编译。请选构建好的网页目录中的 index.html。"
        elif kind in ("JavaScript", "TypeScript"):
            if p.name.endswith(".d.ts") or (js_main and p.resolve() != js_main):
                continue
            if not js_main and has_page:
                continue
            if electron:
                kind = "Electron"
                gui = True
                if p.suffix in (".ts", ".mts", ".cts"):
                    issue = "该 Electron 项目需要先构建 JavaScript 主程序。"
            npm = needs_npm
            score += 0 if js_main else (5 if stem in ("main", "app", "index", "start") else 32)
        elif kind in ("SwiftPM", "Cargo", ".NET"):
            if kind == ".NET" and re.search(r"(?i)-windows|<Use(?:WindowsForms|WPF)>\s*true|Microsoft.NET.Sdk.WindowsDesktop", read_text(p)):
                issue = "该 .NET 项目需要 Windows 桌面框架，不能直接编译为 Mac 应用。"
        elif kind in ("C", "C++", "Objective-C", "Objective-C++", "Rust", "Go", "Swift", "C#", "Java"):
            if ((kind == "Rust" and kinds["Cargo"]) or (kind == "Swift" and kinds["SwiftPM"])
                    or (kind == "C#" and kinds[".NET"])):
                continue
            code = read_text(p)
            gui = bool(re.search(r"\b(?:NSApplication|NSApp|JFrame|javafx\.application|SwiftUI|QApplication)\b", code))
            if kind in ("C", "C++", "Objective-C", "Objective-C++") and not re.search(r"\bmain\s*\(", code):
                continue
            if (kind == "Rust" and not re.search(r"\bfn\s+main\b", code)
                    or kind == "Java" and not re.search(r"\bvoid\s+main\s*\(", code)
                    or kind == "Go" and not re.search(r"\bfunc\s+main\s*\(", code)):
                continue
            if re.search(r"(?i)#\s*include\s*[<\"]windows\.h|System.Windows.Forms|DllImport\(\"(?:user32|kernel32)", code):
                issue = "源码使用了 Windows 专用接口。直接编译无法保留完整功能。"
            score += 1 if stem in ("main", "program", "app") or "@main" in code else 9
        elif kind == "JAR":
            score += 10
            try:
                with zipfile.ZipFile(p) as jar, jar.open("META-INF/MANIFEST.MF") as mf:
                    if b"main-class:" not in mf.read(65536).lower():
                        continue
            except (zipfile.BadZipFile, KeyError, RuntimeError):
                continue
        elif kind in ("Shell", "Bash", "Zsh", "Ruby", "PHP", "Perl", "Lua", "R"):
            if kind == "Shell" and "bash" in read_text(p).split("\n", 1)[0]:
                kind = "Bash"
            score += 8 if stem in ("main", "run", "app", "start", "launch", name.lower()) else 35
        else:
            score += 22
        if kind not in ("HTML", "MSI") and not issue and COMPONENT.search(stem):
            issue = "文件名表明它可能是后台组件。小桥不会把它单独当作主程序。"
        if kind in ("Python", "PowerShell") and p.stat().st_size > 1024 * 1024:
            score = max(score, 45)
        candidates.append(dict(kind=kind, path=str(p.relative_to(root)), projectPath=str(p.relative_to(project)), reason=issue,
                               requirements=req, rank=score, packages=deps, npm=npm, gui=gui, features=sorted(features)))
    if any("macEntry" in e["features"] for e in candidates):
        missing_backend = ""
    for entry in candidates:
        if "webview" in entry["features"] and not needs_dotnet:
            entry["features"].append("cocoaOnly")
    if missing_backend:
        for entry in candidates:
            if entry["kind"] not in ("EXE", "MSI") and not entry["reason"]:
                entry["reason"] = missing_backend
    candidates.sort(key=lambda x: (bool(x["reason"]), x["rank"], x["path"].lower()))
    summary = "  ·  ".join(f"{k} {v}" for k, v in kinds.most_common())
    result = dict(name=name, summary=summary, entries=candidates)
    if missing_backend and all(e["reason"] for e in candidates):
        result["blocker"] = missing_backend
    if project != root and re.fullmatch(r"[0-9a-f]{40}", revision):
        match = re.fullmatch(r"([a-zA-Z0-9_.-]{1,100}?)-(main|master|develop|v?\d+(?:[._]\d+)+(?:[-.]\w+)*|[0-9a-f]{7,40})", project.name)
        if match:
            result["github"] = dict(name=match[1], revision=revision, ref=match[2])
    return result


def check_imports(entry, home):
    """Check required module names without running the program, .pth files or package initializers."""
    source = home / "Source"
    children = [p for p in source.iterdir() if not p.name.startswith(".")]
    project = children[0] if len(children) == 1 and children[0].is_dir() else source
    directory = entry.parent.parent if entry.name == "__main__.py" else entry.parent
    sys.path.extend(map(str, (directory, home / "MacAPI", home / "venv/lib/python3.12/site-packages")))
    todo, seen, missing = [entry], set(), set()
    while todo:
        path = todo.pop()
        if path in seen:
            continue
        seen.add(path)
        if len(seen) > 256 or path.stat().st_size > 1024**2:
            raise ValueError("本地模块过大，不能验证入口。")
        tree = ast.parse(read_text(path))
        todo.extend(module_files(tree, path, entry, project))
        for node in tree.body:
            if isinstance(node, ast.Import):
                names = [a.name for a in node.names]
            elif isinstance(node, ast.ImportFrom) and not node.level:
                names = [node.module]
            else:
                continue
            for name in names:
                top = name.partition(".")[0]
                if importlib.util.find_spec(top) is None:
                    missing.add(top)
    if missing:
        print("缺少启动时需要的模块 " + "、".join(sorted(missing)[:12]) + "。请检查项目的依赖清单。")
        return 1
    print(f"已检查入口及本地模块 {len(seen)} 个。")
    return 0


def bundle_python(home, archive):
    # Capture the project before first run. Do not include profiles, logs or granted folders.
    count = total = 0
    with zipfile.ZipFile(archive, "x", zipfile.ZIP_DEFLATED, compresslevel=2) as z:
        for relative in ("Source", "MacAPI", "venv/lib/python3.12/site-packages"):
            folder = home / relative
            if folder.is_symlink() or not folder.resolve().is_relative_to(home.resolve()):
                raise ValueError("无法内嵌外部目录。")
            for item in folder.rglob("*"):
                if item.is_symlink():
                    raise ValueError("项目依赖中含有链接，无法生成独立应用。")
                if not item.is_file() or "__pycache__" in item.parts:
                    continue
                count += 1
                total += item.stat().st_size
                if count > 30000 or total > 2 * 1024**3:
                    raise ValueError("项目与依赖超过应用内嵌上限。")
                z.write(item, Path(folder.name) / item.relative_to(folder))


def main():
    if sys.argv[1] == "--check-imports":
        sys.exit(check_imports(*map(Path, sys.argv[2:])))
    if sys.argv[1] == "--bundle-python":
        bundle_python(*map(Path, sys.argv[2:]))
        return
    if sys.argv[1] == "--restore-python":
        extract(*map(Path, sys.argv[2:]), snapshot=True)
        return
    if sys.argv[1] == "--prepare-mac":
        path, root, pwsh = map(Path, sys.argv[2:])
        if not path.resolve().is_relative_to(root.resolve()) or path.stat().st_size > 1024 * 1024:
            raise ValueError("Invalid program")
        children = [p for p in root.iterdir() if not p.name.startswith(".")]
        project = children[0] if len(children) == 1 and children[0].is_dir() else root
        flags, problem = python_project(path, project, ast.parse(read_text(path)), pwsh)
        if problem or not {"macBackend", "nativeFiles", "macAPI", "macUpdate", "macGUI", "portablePS"}.intersection(flags):
            raise ValueError(problem or "Missing Mac backend")
        return
    archive, dest = map(Path, sys.argv[1:])
    try:
        revision = extract(archive, dest)
        result = inspect(dest, archive.stem, revision)
    except FileExistsError:
        result = {"error": "压缩包中有重名文件，无法安全地合并它们。"}
    except (ValueError, zipfile.BadZipFile, OSError, RuntimeError, EOFError) as error:
        result = {"error": str(error) if isinstance(error, ValueError) else "不能读取这个 ZIP。请检查压缩包是否完整，或磁盘空间是否充足。"}
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()

"""Local ZIP checks. All samples are created in a new temporary directory."""
import json
import stat
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

helper = Path(__file__).resolve().parents[1] / "inspect_zip.py"


def scan(files, comment=b""):
    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp) / "Sample.zip"
        root = Path(tmp) / "Source"
        root.mkdir()
        with zipfile.ZipFile(archive, "w") as z:
            z.comment = comment
            for path, value in files.items():
                z.writestr(path, value)
        data = subprocess.check_output([sys.executable, "-I", "-B", helper, archive, root])
        assert not (root.parent / "outside").exists()
        return json.loads(data)


def test():
    mixed = scan({"Demo-main/main.py": 'raise ValueError("should not execute")',
                  "Demo-main/build.ps1": 'throw "should not execute"',
                  "Demo-main/index.html": "Hello",
                  "Demo-main/requirements.txt": "six==1.17.0", "Demo-main/setup.iss": "[Setup]"})
    assert mixed["name"] == "Demo" and mixed["entries"][0]["path"] == "Demo-main/main.py"
    assert mixed["entries"][0]["requirements"] == "Demo-main/requirements.txt"
    assert len(mixed["entries"]) == 2
    assert scan({"start.ps1": 'Write-Host "Hello"'})["entries"][0]["reason"] == ""
    assert scan({"index.html": "<p>Demo</p>"})["entries"][0]["kind"] == "HTML"
    assert "Windows" in scan({"run.ps1": "Add-Type -AssemblyName System.Windows.Forms"})["entries"][0]["reason"]
    assert "Windows" in scan({"demo.py": "import winreg"})["entries"][0]["reason"]
    assert scan({"windows.iss": "[Setup]", "setup.ps1": "Write-Host 'setup'"})["entries"] == []
    assert "error" in scan({"../outside": "not allowed"})
    assert "error" in scan({"folder\\..\\outside": "not allowed"})
    link = zipfile.ZipInfo("linked")
    link.external_attr = (stat.S_IFLNK | 0o777) << 16
    assert "error" in scan({link: ".."})
    blocked = scan({"demo-proxy.py": 'raise ValueError("未指定上游中转站地址")',
                    "index.html": "cannot replace the app", "main.py": "print(42)"})
    assert "无需" in blocked["blocker"] and not blocked["entries"]
    assert "blocker" in scan({"run.ps1": 'throw "Missing upstream URL"'.encode("utf-16")})
    helpers = scan({"helper.py": "print(1)", "main.py": "# Missing upstream URL\nprint(42)"})
    assert helpers["entries"][0]["path"] == "main.py" and "后台" in helpers["entries"][1]["reason"]
    assert "参数" in scan({"main.py": 'p.add_argument("input")'})["entries"][0]["reason"]
    assert "参数" in scan({"run.ps1": 'param([Parameter(Mandatory=$true)] $Name)'})["entries"][0]["reason"]
    assert not scan({"main.py": 'p.add_argument("input", nargs="?")'})["entries"][0]["reason"]
    assert not scan({"run.ps1": 'param([Parameter(Mandatory=$false)] $Name)'})["entries"][0]["reason"]
    windows = scan({"run.ps1": 'Add-Type -AssemblyName System.Windows.Forms', "index.html": "help"})
    assert all(e["reason"] for e in windows["entries"])
    assert scan({"main.py": "print(42)", "pyproject.toml": '[project]\ndependencies=["six==1.17.0"]'})["entries"][0]["packages"] == ["six==1.17.0"]
    node = scan({"package.json": '{"main":"app.js","devDependencies":{"electron":"1"}}',
                 "index.html": "view", "app.js": 'console.log(42)'})
    assert node["entries"][0]["kind"] == "Electron" and node["entries"][1]["reason"]
    assert "error" in scan({"package.json": '{"main":"../outside.js"}'})
    demo = {"demo-app-1.2.3/README.md": "No code"}
    assert scan(demo, b"a"*40)["github"] == {"name": "demo-app", "revision": "a"*40, "ref": "1.2.3"}
    assert "github" not in scan(demo)
    assert "github" not in scan({"demo-main/main.py": 'raise ValueError("缺少上游服务地址")'}, b"a"*40)
    client = 'import webview, subprocess\nsubprocess.run(["powershell.exe", "-File", "action.ps1"])'
    simple = scan({"main.py": client, "action.ps1": "Get-Content -Raw -LiteralPath (Join-Path $env:APPDATA 'data.txt')"})
    assert {"webview", "nativeFiles", "cocoaOnly"} <= set(simple["entries"][0]["features"])
    for text, label in [("schtasks", "计划任务"), ("#requires -RunAsAdministrator", "管理员权限"),
                        ("#requires -PSEdition Desktop", "PowerShell"), ("Win32_Process", "进程接口")]:
        data = scan({"main.py": client, "action.ps1": text, "index.html": "partial"})
        assert label in data["blocker"] and all(item["reason"] for item in data["entries"])
    twin = scan({"main.py": client, "action.ps1": "schtasks", "action.macos.py": "print(42)"})
    assert twin["entries"][0]["kind"] == "Python" and "macBackend" in twin["entries"][0]["features"]
    missing = scan({"main.py": client, "index.html": "partial"})
    assert "未包含" in missing["blocker"]
    local = scan({"main.py": "import webview", "webview.py": "version=1"})
    assert "webview" not in local["entries"][0]["features"]
    calls = scan({"main.py": 'import os, pyperclip\nos.startfile("project")'})
    assert "macAPI" in calls["entries"][0]["features"]
    assert "macAPI" in scan({"main.py": 'import pyperclip\npyperclip.copy("value")'})["entries"][0]["features"]
    update = 'import webview\ndef check_for_updates():\n    url = "https://example.invalid/app.exe"\n'
    assert "macUpdate" in scan({"main.py": update})["entries"][0]["features"]
    assert "blocker" in scan({"main.py": update + "    return url\n"})
    data = scan({"main.py": "import winreg", "macos/main.py": "print(42)"})
    assert "macEntry" in data["entries"][0]["features"]
    assert "macGUI" in scan({"main.py": 'from webview import start as run\nrun(gui="edgechromium")'})["entries"][0]["features"]
    assert "tray" in scan({"main.py": "from pystray import Icon"})["entries"][0]["features"]
    assert "macAPI" in scan({"main.py": "from pyperclip import copy as publish"})["entries"][0]["features"]
    assert "macUpdate" in scan({"main.py": update.removeprefix("import webview\n")})["entries"][0]["features"]
    nested = {"main.py": "from mod.view import start\nstart()", "mod/__init__.py": "",
              "mod/view.py": 'from .settings import save\nimport webview\ndef start(): webview.start(gui="edgechromium")',
              "mod/settings.py": 'import subprocess\nfrom pathlib import Path\nSCRIPT = Path(__file__).with_name("save.ps1")\n'
                                 'def save(v): subprocess.run(["powershell", "-File", str(SCRIPT), "-Value", v])',
              "mod/save.ps1": "param([string]$Value)\nWrite-Output $Value"}
    entry = scan(nested)["entries"][0]
    assert entry["path"] == "main.py" and {"webview", "macGUI", "portablePS"} <= set(entry["features"])
    assert "blocker" in scan({**nested, "mod/save.ps1": "schtasks /query"})
    assert "blocker" in scan({**nested, "mod/settings.py": "import winreg"})
    assert "macUpdate" in scan({"main.py": "import updater", "updater.py": update})["entries"][0]["features"]
    assert "blocker" in scan({"main.py": "import updater", "updater.py": update + "    return url\n"})
    task = 'import subprocess\nsubprocess.run(["schtasks", "/create", "/tn", "Local", "/tr", "python worker.py", "/sc", "hourly"])'
    assert "macTasks" in scan({"main.py": task, "worker.py": "pass"})["entries"][0]["features"]
    assert "blocker" in scan({"main.py": task.replace("hourly", "onlogon"), "worker.py": "pass"})
    assert "blocker" in scan({"main.py": task.replace("python worker.py", "python ../other.py")})
    assert "blocker" in scan({"main.py": task.replace('"/sc"', '"/ru", "SYSTEM", "/sc"'), "worker.py": "pass"})
    assert "blocker" in scan({"main.py": 'import subprocess\nsubprocess.run(["schtasks","/end","/tn","External"])'})
    assert "blocker" in scan({"main.py": "import ops", "ops.py": 'import subprocess\nsubprocess.run(["taskkill", "/im", "other.exe"])'})
    assert "macAPI" in scan({"main.py": "from a import copy", "a.py": "from b import copy", "b.py": "import a\nfrom pyperclip import copy"})["entries"][0]["features"]
    aliased = 'import subprocess as sp\nfrom subprocess import run as launch\n' \
              'cmd = ["powershell.exe", "-File", "save.ps1"]\nlaunch(cmd, creationflags=sp.CREATE_NO_WINDOW)'
    files = {"main.py": aliased, "save.ps1": "Set-Content -Path (Join-Path $env:APPDATA 'data.txt') -Encoding utf8 -Value 'saved'"}
    assert "nativeFiles" in scan(files)["entries"][0]["features"]
    assert "blocker" in scan({**files, "main.py": aliased.replace("CREATE_NO_WINDOW", "CREATE_NEW_CONSOLE")})
    assert "macAPI" in scan({"main.py": 'import subprocess as sp\nsp.Popen(["explorer.exe", "."])'})["entries"][0]["features"]
    assert "macTasks" in scan({"main.py": task.replace("import subprocess\nsubprocess.run", "from subprocess import run\nrun"),
                               "worker.py": "pass"})["entries"][0]["features"]
    assert "nativeFiles" not in scan({**files, "main.py": aliased.replace("launch(cmd", "cmd.clear()\nlaunch(cmd")})["entries"][0]["features"]
    inferred = scan({"main.py": "import logic", "logic.py": "import requests, yaml\nfrom PIL import Image"})["entries"][0]
    assert inferred["packages"] == ["Pillow", "PyYAML", "requests"] and "knownPackages" in inferred["features"]
    assert not scan({"main.py": "import requests, anything", "requests.py": "pass"})["entries"][0]["packages"]
    assert not scan({"main.py": "import yaml", "requirements.txt": "PyYAML==6.0.2"})["entries"][0]["packages"]
    assert scan({"main.py": "import requests", "pyproject.toml": '[project]\ndependencies=["requests<3"]'})["entries"][0]["packages"] == ["requests<3"]
    print("PASS · 61 ZIP cases")


if __name__ == "__main__":
    test()

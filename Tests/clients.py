"""Create harmless standalone project samples for the desktop integration check."""
from pathlib import Path
import sys
from zipfile import ZipFile

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
samples = {
    "python": {"main.py": 'from pathlib import Path\nprint("WB", int(Path("value.txt").read_text()) * 6)', "value.txt": "7"},
    "module": {"demo/__main__.py": 'from .util import answer\nprint("WB", answer)', "demo/__init__.py": "", "demo/util.py": "answer = 7 * 6"},
    "ps": {"start.ps1": 'Write-Output "WB $(6*7)"'},
    "js": {"index.js": 'console.log("WB", 6*7)'},
    "ts": {"main.ts": 'const x: number = 7; console.log("WB", 6*x)'},
    "ruby": {"main.rb": 'puts "WB #{6*7}"'},
    "perl": {"main.pl": 'print "WB ", 6*7, "\\n";'},
    "shell": {"run.sh": 'echo "WB $((6*7))"'},
    "bash": {"main.bash": 'echo "WB $((6*7))"'},
    "zsh": {"main.zsh": 'echo "WB $((6*7))"'},
    "c": {"main.c": '#include <stdio.h>\nint mul(int,int);\nint main(void){printf("WB %d\\n",mul(6,7));return 0;}', "mul.c":"int mul(int a,int b){return a*b;}"},
    "cpp": {"main.cpp": '#include <iostream>\nint main(){std::cout << "WB " << 6*7 << std::endl;}'},
    "objectivec": {"main.m": '#import <Foundation/Foundation.h>\nint main(void){@autoreleasepool{printf("WB %d\\n",[@42 intValue]);}return 0;}'},
    "objectivecpp": {"main.mm": '#import <Foundation/Foundation.h>\n#include <iostream>\nint main(){std::cout<<"WB "<<[@42 intValue]<<std::endl;}'},
    "swift": {"main.swift": 'print("WB", 6*7)'},
    "swiftpm": {"Package.swift": '// swift-tools-version: 5.9\nimport PackageDescription\nlet package = Package(name: "Mini", targets: [.executableTarget(name: "Mini")])', "Sources/Mini/main.swift":'print("WB", 6*7)'},
    "java": {"Main.java": 'public class Main { public static void main(String[] args){ System.out.println("WB "+(6*7)); } }'},
    "cs": {"Program.cs": 'System.Console.WriteLine("WB "+(6*7));'},
    "dotnet": {"Mini.csproj": '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net11.0</TargetFramework></PropertyGroup></Project>', "Program.cs":'System.Console.WriteLine("WB "+(6*7));'},
    "go": {"main.go": 'package main\nimport "fmt"\nfunc main(){ fmt.Println("WB", 6*7) }', "go.mod": "module example.org/demo\n\ngo 1.22\n"},
    "rust": {"main.rs": 'fn main(){println!("WB {}",6*7);}'},
    "cargo": {"Cargo.toml": '[package]\nname="demo"\nversion="1.0.0"\nedition="2021"\n', "src/main.rs": 'fn main(){println!("WB {}",6*7);}'}
}
if "--dependencies" in sys.argv:
    samples.update({
        "pip": {"main.py": 'from importlib.metadata import version\nassert version("six") == "1.17.0"\nprint("WB", 6*7)',
                "pyproject.toml": '[project]\nname="mini"\nversion="1.0"\ndependencies=["six==1.17.0"]'},
        "npm": {"main.js": 'const p = require("./node_modules/is-number/package.json"); if (p.version==="7.0.0") console.log("WB",6*7)',
                "package.json": '{"name":"mini","version":"1.0.0","main":"main.js","dependencies":{"is-number":"7.0.0"},"scripts":{"postinstall":"exit 1"}}'},
    })
if "--inferred" in sys.argv:
    samples = {"inferred": {
        "main.py": "from widget import answer\nprint('WB', answer)",
        "widget.py": '''from PIL import Image
import yaml, requests
assert requests.Request("GET", "https://example.invalid").prepare().method == "GET"
answer = Image.new("L", (1, 1), yaml.safe_load("value: 42")["value"]).getpixel((0, 0))
'''}}
if "--native" in sys.argv:
    samples = {"native": {
        "requirements.txt": "pywebview==6.2.1\npythonnet==3.0.5\nclr_loader==0.2.7\n",
        "winbridge-mac.json": '{"feedURL":"https://example.invalid/mac/appcast.xml","publicEDKey":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=","version":"1.0","build":7}',
        "save.ps1": "Set-Content -LiteralPath (Join-Path $env:APPDATA 'result.txt') -Encoding utf8 -Value '42'",
        "read.ps1": "Get-Content -Raw -LiteralPath (Join-Path $env:APPDATA 'result.txt')",
        "macos/background.py": "print('worker ready')",
        "worker.py": '''import os, time
from pathlib import Path
Path(os.environ["APPDATA"], str(os.getpid()) + ".ready").write_text("ready")
time.sleep(45)
''',
        "ops/__init__.py": "",
        "ops/store.ps1": '''param([string]$Name)
$file = Join-Path $env:APPDATA 'settings.json'
@{name=$Name; value=42} | ConvertTo-Json | Set-Content -LiteralPath $file -Encoding utf8
$data = Get-Content -Raw -LiteralPath $file | ConvertFrom-Json
Write-Output $data.value
''',
        "ops/config.py": '''import subprocess
from pathlib import Path
STORE = Path(__file__).with_name("store.ps1")
def store(name):
    return int(subprocess.check_output(["powershell.exe", "-File", str(STORE), "-Name", name], text=True))
''',
        "ops/tasks.py": '''import os, subprocess, time
from pathlib import Path
def exercise():
    folder = Path(os.environ["APPDATA"])
    subprocess.run(["schtasks.exe", "/create", "/tn", "Local", "/tr", "python worker.py", "/sc", "minute", "/mo", "15", "/f"], check=True)
    try:
        for count in (1, 2):
            subprocess.run(["schtasks", "/run", "/tn", "Local"], check=True)
            for _ in range(150):
                if len(list(folder.glob("*.ready"))) == count: break
                time.sleep(.02)
            assert len(list(folder.glob("*.ready"))) == count
            status = subprocess.run(["schtasks", "/query", "/tn", "Local"], text=True, capture_output=True)
            assert "Running" in status.stdout
            subprocess.run(["schtasks", "/end", "/tn", "Local"], check=True)
            assert "Ready" in subprocess.run(["schtasks", "/query", "/tn", "Local"], text=True, capture_output=True).stdout
    finally:
        subprocess.run(["schtasks", "/delete", "/tn", "Local", "/f"], check=True)
    assert subprocess.run(["schtasks", "/query", "/tn", "Local"], capture_output=True).returncode != 0
''',
        "main.py": '''import webview, subprocess, os, time
import pyperclip, pystray
from ops import tasks
from ops.config import store
import json
from pathlib import Path
def check_for_updates():
    url = "https://example.invalid/windows.exe"
    raise RuntimeError("Windows updater should not run")
check_for_updates()
from AppKit import NSPasteboard, NSPasteboardTypeString
private = NSPasteboard.pasteboardWithUniqueName()
try:
    pyperclip.copy("小桥 42", pasteboard=private)
    assert private.stringForType_(NSPasteboardTypeString) == "小桥 42"
finally:
    private.releaseGlobally()
tasks.exercise()
print("PASS task lifecycle", flush=True)
from unittest.mock import patch
with patch("subprocess.run") as call:
    os.startfile(".")
    finder = ["/usr/bin/open", "-a", "Finder", "--", str(Path.cwd().resolve())]
    call.assert_called_once_with(finder, check=True)
    call.reset_mock()
    subprocess.run(["explorer.exe", "."], check=True)
    call.assert_called_once_with(finder, check=True)
print("PASS Finder and pasteboard", flush=True)
assert pystray.Icon.__module__ == "pystray._darwin"
from PIL import Image
selected = []
tray = pystray.Icon("WB12-test", Image.new("RGBA", (16,16)), menu=pystray.Menu(
    pystray.MenuItem("测试", lambda: selected.append(42))))
try:
    tray.update_menu()
    tray.visible = True
    assert tray._status_item.button().image() is not None
    tray._status_item.menu().performActionForItemAtIndex_(0)
    assert selected == [42]
finally:
    tray._status_bar.removeStatusItem_(tray._status_item)
print("PASS native tray", flush=True)
class API:
    def calculate(self):
        assert store("测试 空格") == 42
        assert json.loads((Path(os.environ["WINBRIDGE_CONFIG_DIR"]) / "settings.json").read_text())["name"] == "测试 空格"
        subprocess.run(["powershell.exe", "-NoProfile", "-File", "save.ps1"], check=True)
        value = subprocess.check_output(["powershell.exe", "-File", "read.ps1"], text=True).strip()
        assert value == (Path(os.environ["WINBRIDGE_CONFIG_DIR"]) / "result.txt").read_text().strip()
        return int(value)
page = """<main>waiting</main><button id="go" onclick="window.pywebview.api.calculate().then(x => document.querySelector('main').textContent=x)">保存并读取</button>"""
window = webview.create_window("WB13 integration", html=page, js_api=API(), hidden=True)
def verify():
    try:
        assert window.events.loaded.wait(15)
        from webview.platforms import cocoa
        assert cocoa.renderer == "wkwebview"
        window.evaluate_js("document.querySelector('#go').click();void 0;")
        for _ in range(100):
            if window.evaluate_js("document.querySelector('main').textContent") == "42":
                (Path(os.environ["WINBRIDGE_CONFIG_DIR"]) / "button-result.txt").write_text("42")
                print("WB 42", flush=True)
                return
            time.sleep(.1)
        raise RuntimeError("WebKit callback failed")
    finally:
        window.destroy()
webview.start(verify, gui="edgechromium")
'''
    }}
for name, contents in samples.items():
    with ZipFile(out / (name + ".zip"), "w") as z:
        for path, text in contents.items():
            z.writestr(f"Mini-{name}-main/{path}", text)

"""Build inert Windows metadata and toy source archives. Never launch a Windows program."""
import os
import re
import struct
import subprocess
import sys
import zipfile
import zlib
from pathlib import Path


def make_exe(folder):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

    pixels = (b"\0" + b"\x1c\x8e\xab\xff" * 32) * 32
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 32, 32, 8, 6, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))
    header = struct.pack("<HHHBBBBHHII", 0, 1, 1, 32, 32, 0, 0, 1, 32, len(png), 22)
    (folder / "icon.ico").write_bytes(header + png)
    (folder / "sample.cs").write_text('''using System.Reflection;
[assembly: AssemblyProduct("RiverNote")]
[assembly: AssemblyVersion("2.3.0.0")]
[assembly: AssemblyFileVersion("2.3.0.0")]
[assembly: AssemblyInformationalVersion("2.3.0")]
class Program { public static void Main() {} }
''')
    env = dict(os.environ, DOTNET_CLI_TELEMETRY_OPTOUT="1", DOTNET_NOLOGO="1")
    sdks = subprocess.check_output(["dotnet", "--list-sdks"], text=True, env=env)
    version, path = re.findall(r"^([\d.]+) \[(.*)\]$", sdks, re.M)[-1]
    sdk = Path(path) / version
    major = version.split(".")[0]
    reference = sorted((sdk.parent.parent / "packs/Microsoft.NETCore.App.Ref").glob(
        f"{major}.*/ref/net{major}.0/System.Runtime.dll"))[-1]
    subprocess.run(["dotnet", sdk / "Roslyn/bincore/csc.dll", "/nologo", "/target:winexe", "/platform:x64",
                    "/reference:" + str(reference), "/win32icon:icon.ico", "/out:RiverNote.exe", "sample.cs"],
                   cwd=folder, env=env, check=True)
    (folder / "Setup.exe").write_bytes((folder / "RiverNote.exe").read_bytes())
    (folder / "invalid.exe").write_bytes(b"not a program")


def make_sources(folder):
    def write(name, contents, prefix="RiverNote-main"):
        with zipfile.ZipFile(folder / (name + ".zip"), "x") as archive:
            for path, body in contents.items():
                archive.writestr(prefix + "/" + path, body)

    desktop = '''from actions import save
import os
from pathlib import Path
save()
assert (Path(os.environ["APPDATA"]) / "data.txt").read_text() == "saved\\n"
print("RiverNote OK")
'''
    files = {
        "main.py": 'raise RuntimeError("wrong entry")',
        "desktop.py": desktop,
        "RiverNote.spec": "a = Analysis(['desktop.py'])\nexe = EXE(a, name='RiverNote')\nraise RuntimeError('do not evaluate')",
        "pyproject.toml": '[project]\nname="RiverNote"\nversion="2.3.0"',
        "actions.py": 'import subprocess as sp\nfrom subprocess import run as launch\ndef save():\n'
                      '    cmd = ["powershell.exe", "-File", "save.ps1"]\n'
                      '    launch(cmd, creationflags=sp.CREATE_NO_WINDOW, check=True)',
        "save.ps1": "Set-Content -Path (Join-Path $env:APPDATA 'data.txt') -Encoding utf8 -Value 'saved'",
        "macos/verify.py": "import os\nassert os.environ['WINBRIDGE_VERIFY']=='1'\nimport desktop",
        "index.html": "<p>No backend</p>",
    }
    write("RiverNote-main", files)
    write("wrong-name", {**files, "pyproject.toml": '[project]\nname="BlueNote"\nversion="2.3.0"'})
    newer = {**files, "pyproject.toml": '[project]\nname="RiverNote"\nversion="2.4.0"'}
    write("newer", newer, "RiverNote-2.4.0")
    write("no-version", {"main.py": "print(1)"}, "RiverNote-v2.3.0")
    write("other-entry", {"main.py": "print(2)"})
    write("windows", {"setup.exe": (folder / "Setup.exe").read_bytes(), "index.html": "incomplete"})
    write("web", {"index.html": "<body>only</body>"})
    write("mac", {**files, "macos/main.py": "print(3)"})
    write("missing", {name: body for name, body in files.items() if name != "desktop.py"})


if __name__ == "__main__":
    root = Path(sys.argv[1]).resolve()
    root.mkdir()
    make_exe(root)
    make_sources(root)

"""Compare a Windows release with an already inspected source tree. Never import project code."""
import ast
import json
import re
import signal
import struct
import sys
import tomllib
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).with_name("pefile.whl")))
import pefile


def clean(value):
    if isinstance(value, bytes):
        value = value.decode("utf-8", "replace")
    if not isinstance(value, str):
        return ""
    return "".join(c for c in value[:160] if unicodedata.category(c)[0] != "C").strip()


def numeric(value):
    match = re.fullmatch(r"[vV]?(\d+(?:\.\d+){1,3})([-+][\w.-]+)?", clean(value).replace(", ", "."))
    if not match:
        return None
    parts = [int(x) for x in match[1].split(".")]
    return (parts + [0] * (4 - len(parts)), (match[2] or "").lower())


def key(value):
    value = unicodedata.normalize("NFKC", clean(value)).casefold()
    value = re.sub(r"\.(?:exe|pyw?|js|ts)$", "", value)
    value = re.sub(r"(?:^|[\s._-])(?:win(?:dows)?(?:32|64)?|x(?:86|64)|amd64|portable|setup|installer|release|main|master|src|source|[0-9a-f]{40}|v?\d+(?:\.\d+){1,3})(?=$|[\s._-])", "", value)
    value = re.sub(r"[\W_]+", "", value)
    return "" if value in {"app", "program", "client", "python", "application", "project", "源码", "安装包", "新应用"} else value


def resource(pe, number):
    for kind in getattr(getattr(pe, "DIRECTORY_ENTRY_RESOURCE", None), "entries", []):
        if kind.id != number:
            continue
        for item in kind.directory.entries[:128]:
            if item.id is None or not getattr(item, "directory", None) or not item.directory.entries:
                continue
            data = getattr(item.directory.entries[0], "data", None)
            if data and 0 < data.struct.Size <= 2**20:
                yield item.id, pe.get_data(data.struct.OffsetToData, data.struct.Size)


def write_icon(pe, target):
    # Keep just one bounded square image from the Windows icon group. The Mac re-encodes it.
    group = next(resource(pe, 14), (None, b""))[1]
    if len(group) < 6 or group[:4] != b"\x00\x00\x01\x00":
        return False
    count = struct.unpack_from("<H", group, 4)[0]
    if count > 64 or len(group) < 6 + count * 14:
        return False
    options = []
    for i in range(count):
        entry = group[6+14*i:20+14*i]
        width, height, _, _, planes, depth, size, index = struct.unpack("<BBBBHHIH", entry)
        if width == height and (width or 256) >= 16 and 0 < size <= 2**20:
            options.append((width or 256, depth, index, size, entry[:12]))
    if not options:
        return False
    side, _, wanted, length, header = max(options)
    data = next((data for index, data in resource(pe, 3) if index == wanted), b"")
    if len(data) != length or len(data) < 24:
        return False
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        if struct.unpack_from(">II", data, 16) != (side, side):
            return False
    elif struct.unpack_from("<Iii", data) not in [(n, side, side*2) for n in (40, 108, 124)]:
        return False
    target.write_bytes(struct.pack("<HHH", 0, 1, 1) + header + struct.pack("<I", 22) + data)
    return True


def read_file(path):
    with path.open("rb") as stream:
        return stream.read(1024**2).decode("utf-8-sig", "replace")


def identity(root):
    names, versions = [], []
    def add(name, version):
        if key(name):
            names.append(clean(name))
        if numeric(version):
            versions.append(clean(version))
    for manifest in ["pyproject.toml", "package.json", "Cargo.toml"]:
        file = root / manifest
        if not file.is_file():
            continue
        try:
            if manifest == "package.json":
                data = json.loads(read_file(file))
                add(data.get("productName"), data.get("version"))
                add(clean(data.get("name")).split("/")[-1], None)
            else:
                doc = tomllib.loads(read_file(file))
                data = doc.get("project") or doc.get("package") or doc.get("tool", {}).get("poetry", {})
                add(data.get("name"), data.get("version"))
        except (ValueError, AttributeError):
            continue
    dotnet = list(root.glob("*.csproj"))
    if len(dotnet) == 1:
        xml = read_file(dotnet[0])
        def field(name):
            match = re.search(fr"<{name}>\s*([^<$]+?)\s*</{name}>", xml)
            return match[1] if match else ""
        add(field("Product") or field("AssemblyName") or dotnet[0].stem, field("Version") or field("AssemblyVersion"))
    if not versions:
        for name in ("__init__.py", "__version__.py", "version.py", "main.py", "app.py"):
            if (root / name).is_file():
                match = re.search(r'''(?m)^\s*(?:__version__|VERSION)\s*=\s*['"]([\w.+-]+)['"]''', read_file(root / name))
                if match and numeric(match[1]):
                    versions.append(match[1])
                    break
    return names, versions


def pyinstaller_entry(root, binary_names):
    # Read literal PyInstaller build declarations without evaluating the .spec file.
    choices = set()
    for spec in list(root.glob("*.spec"))[:12]:
        try:
            tree = ast.parse(read_file(spec))
        except (SyntaxError, RecursionError, ValueError):
            continue
        calls = [n for n in ast.walk(tree) if isinstance(n, ast.Call) and isinstance(n.func, ast.Name)]
        products = [k.value.value for n in calls if n.func.id == "EXE" for k in n.keywords
                    if k.arg == "name" and isinstance(k.value, ast.Constant)]
        if not any(key(name) in binary_names for name in products):
            continue
        for call in calls:
            if call.func.id == "Analysis" and call.args and isinstance(call.args[0], (ast.List, ast.Tuple)):
                scripts = call.args[0].elts
                if len(scripts) == 1 and isinstance(scripts[0], ast.Constant) and isinstance(scripts[0].value, str):
                    path = (root / scripts[0].value.replace("\\", "/")).resolve()
                    if path.is_relative_to(root.resolve()) and path.suffix in (".py", ".pyw"):
                        choices.add(str(path.relative_to(root.resolve())))
    return choices.pop() if len(choices) == 1 else None


def review(exe, source, fallback, icon):
    if not 158 <= exe.stat().st_size <= 1024**3:
        raise ValueError("只支持不超过 1 GB 的完整 EXE。")
    children = [p for p in source.iterdir() if not p.name.startswith(".")]
    root = children[0] if len(children) == 1 and children[0].is_dir() else source
    names, versions = identity(root)
    with pefile.PE(str(exe), fast_load=True) as pe:
        if not pe.sections or len(pe.sections) > 96 or not pe.is_exe():
            raise ValueError("该文件没有完整的 Windows 主程序结构。")
        pe.parse_data_directories(directories=[1, 2, 13])
        info = {}
        for group in getattr(pe, "FileInfo", []):
            for node in group:
                for table in getattr(node, "StringTable", []):
                    for k, value in table.entries.items():
                        info.setdefault(clean(k), clean(value))
        product = info.get("ProductName") or ""
        version = info.get("ProductVersion") or info.get("FileVersion") or ""
        libraries = sorted({clean(item.dll).lower() for directory in ("DIRECTORY_ENTRY_IMPORT", "DIRECTORY_ENTRY_DELAY_IMPORT")
                            for item in getattr(pe, directory, []) if re.fullmatch(r"[\w.-]{1,100}\.dll", clean(item.dll), re.I)})
        manifest = next(resource(pe, 24), (None, b""))[1].replace(b"\0", b"").lower()
        admin = b"requireadministrator" in manifest
        managed = len(pe.OPTIONAL_HEADER.DATA_DIRECTORY) > 14 and pe.OPTIONAL_HEADER.DATA_DIRECTORY[14].Size > 0
        try:
            has_icon = write_icon(pe, icon)
        except (AttributeError, IndexError, struct.error, pefile.PEFormatError):
            has_icon = False
    aliases = {key(v) for v in [product, info.get("OriginalFilename"), info.get("InternalName"), exe.stem]} - {""}
    declared = {key(v) for v in names} - {""}
    spec = pyinstaller_entry(root, aliases)
    primary = key(product)
    name_match = bool((declared or {key(fallback)}) & aliases) or bool(spec)
    status, reason = "uncertain", "缺少可对照的软件名称，请核对文件来源。"
    if numeric(version) and versions and not all(numeric(v) == numeric(version) for v in versions):
        status, reason = "conflict", "版本不一致，请换成同一版本的两个文件。"
    elif primary and declared and primary not in declared:
        status, reason = "conflict", "EXE 产品名与源码声明的项目名不一致。"
    elif primary in declared and versions and numeric(version):
        status, reason = "matched", "项目名称和版本一致，仍需确认文件来源可信。"
    elif name_match:
        reason = "名称有对应线索，无法完整核对项目身份或版本。"
    elif aliases and (declared or key(fallback)):
        reason = "两个文件的名称不同。请先确认是否来自同一项目。"
    return dict(product=product or clean(exe.stem), version=version, sourceName=names[0] if names else clean(fallback),
                sourceVersion=" / ".join(dict.fromkeys(versions)), status=status, reason=reason,
                libraries=libraries[:100], admin=admin, managed=managed, hasIcon=has_icon,
                specEntry=str((root / spec).relative_to(source)) if spec else None,
                aliases=sorted(aliases))


if __name__ == "__main__":
    signal.alarm(25)
    try:
        result = review(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3], Path(sys.argv[4]))
    except ValueError as error:
        result = {"error": str(error)[:200]}
    except Exception:
        result = {"error": "无法读取 EXE 的程序信息。请检查文件是否完整。"}
    print(json.dumps(result))

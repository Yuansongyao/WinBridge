"""Generate local examples. Only the calculator demos create a result file, next to their own entry."""
import sys
from pathlib import Path
from zipfile import ZipFile

out = Path(sys.argv[1])
out.mkdir(exist_ok=True, parents=True)
samples = {
    "小桥示例-计算器": {
        "main.py": """import tkinter as tk
from pathlib import Path
root = tk.Tk()
root.title("小桥示例 · 订单计算")
root.geometry("390x230")
units, price = map(int, Path("数据/单价.txt").read_text().split())
def save():
    result = f"合计 {units * price} 元"
    Path("结果.txt").write_text(result, encoding="utf-8")
    status.config(text=result + "，已保存")
tk.Label(root, text=f"{units} 件 × {price} 元", font=("Helvetica", 25)).pack(pady=25)
tk.Button(root, text="计算并保存", command=save).pack()
status = tk.Label(root, text="等待计算")
status.pack(pady=12)
root.mainloop()
""",
        "数据/单价.txt": "3 14", "worker.py": "raise RuntimeError('辅助脚本不应运行')",
        "build.ps1": "throw '打包脚本不应运行'", "setup.iss": "[Setup]", "index.html": "<p>仅供帮助</p>"
    },
    "小桥示例-桌面笔记": {
        "package.json": '{"name":"bridge-note","version":"1.0.0","main":"main.js","devDependencies":{"electron":"45.8.2"}}',
        "main.js": """const {app,BrowserWindow}=require('electron');
let win;
app.whenReady().then(()=>{
  win=new BrowserWindow({width:480,height:300,webPreferences:{sandbox:true,contextIsolation:true,nodeIntegration:false}});
  win.loadFile('index.html');
});
app.on('window-all-closed',()=>app.quit());
""",
        "index.html": """<meta charset="utf-8"><title>小桥示例 · 桌面笔记</title>
<style>body{font:17px system-ui;margin:26px;color:#163868}textarea,button{font:inherit}button{background:#1949c4;border:0;border-radius:8px;color:white;padding:7px 18px;margin-top:12px}textarea{box-sizing:border-box;padding:12px;width:100%;border:1px solid #acceea;border-radius:12px;background:#f8fcff}</style>
<textarea id="note" rows="4">这是本地笔记</textarea><button id="save">保存笔记</button> <span id="msg"></span>
<script>note.value=localStorage.getItem('note')||note.value;save.onclick=()=>{localStorage.setItem('note',note.value);msg.textContent='已保存在本机'}</script>"""
    },
    "小桥示例-后台组件": {"demo-proxy.py": "raise ValueError('未指定上游中转站地址')", "index.html": "fallback must not run"},
    "小桥示例-输入参数": {"run.ps1": "param([Parameter(Mandatory=$true)] [string] $Name)\nWrite-Host $Name"}
}
for name, contents in samples.items():
    with ZipFile(out / (name + ".zip"), "w") as bundle:
        for file, text in contents.items():
            bundle.writestr(f"{name}-main/{file}", text)

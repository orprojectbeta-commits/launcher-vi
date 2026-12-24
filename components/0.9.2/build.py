import ctypes as c, struct, tempfile, zipfile, re
from pathlib import Path
def branded(exe):
    ico = Path("icon.ico").read_bytes()
    k = c.WinDLL("kernel32", use_last_error=True)
    k.BeginUpdateResourceW.restype = c.c_void_p
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)/"gtavi.exe"
        path.write_bytes(exe)
        h = c.c_void_p(k.BeginUpdateResourceW(str(path), 0))
        if not h: raise c.WinError(c.get_last_error())
        def put(kind, ident, data):
            if not k.UpdateResourceW(h,c.c_void_p(kind),c.c_void_p(ident),0,data,len(data)):
                raise c.WinError(c.get_last_error())
        group = ico[:6]
        for i in range(struct.unpack_from("<H", ico, 4)[0]):
            entry = ico[6+16*i:22+16*i]
            size, start = struct.unpack_from("<II",entry,8)
            put(3,i+1,ico[start:start+size])
            group += entry[:12]+struct.pack("<H",i+1)
        put(14,1,group)
        if not k.EndUpdateResourceW(h,0): raise c.WinError(c.get_last_error())
        return path.read_bytes()

root=Path("source")
files={"gtavi.exe": branded((root/"target/x86_64-pc-windows-msvc/release/vodka.exe").read_bytes())}
for n in ["LICENSE","README.md","CHANGELOG.md","scripts/get-runtimes.ps1"]:
    files[n]=(root/n).read_bytes()
for n,p in re.findall(r"'(licenses/[^']+)' = '([^']+)'",(root/"scripts/build-release.ps1").read_text(encoding="utf8")):
    files[n]=(root/p).read_bytes()
assert len(files)==10
for n in Path("shaders.txt").read_text().splitlines():
    files["shader-replace/"+n]=(root/"target/shader-replace"/n).read_bytes()
files["LauncherVI-NOTICE.txt"]=Path("README.md").read_bytes()
with zipfile.ZipFile("full-win64.zip","w") as out:
    for name,data in files.items():
        out.writestr(zipfile.ZipInfo(name),data,zipfile.ZIP_DEFLATED)
print(len(files))

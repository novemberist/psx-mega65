"""Make a reviewed bundle of source, reports and portable test evidence."""

import hashlib
from pathlib import Path
import tempfile
import re
import subprocess
import sys
import os
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

root=Path.cwd()
top="psx-mega65"
archive=Path(sys.argv[1])
include={".gitignore","README.md","feasibility-study.md","feasibility-study.pdf",
         "work-plan.md","work-plan.pdf","work-plan.xlsx"}
directories=("assets","experiments","phase-a","phase-b1","results","tests","tools")
files = sorted([root/name for name in include] +
               [file for name in directories for file in (root/name).rglob("*")
                if file.is_file() and "__pycache__" not in file.parts and ".Xil" not in file.parts])
portable={file.relative_to(root).as_posix() for file in files}
assert len(portable)==len(files)
assert sum(file.stat().st_size for file in files)<45_000_000
for file in files:
    assert not file.is_symlink() and file.suffix not in (".bit",".dcp",".pyc",".jou",".p65",".rom",".iso")
    data=file.read_bytes()
    assert b'/home/alex/' not in data and b'@fedora' not in data and not re.search(rb'/run/user/[0-9]', data), file
    if file.suffix == ".md":
        text=data.decode()
        for link in re.findall(r'\]\(([^) ]+)\)',text):
            if link.startswith(("http:","https:","#")): continue
            path=(file.parent/link.split("#")[0]).resolve()
            rel=path.relative_to(root).as_posix()
            assert rel in portable or any(i.startswith(rel+"/") for i in portable), (file,link)

def entry(relative,data,executable=False):
    info=ZipInfo(f"{top}/{relative}",date_time=(2026,12,17,0,0,0))
    info.compress_type=ZIP_DEFLATED
    info.external_attr=(0o100755 if executable else 0o100644)<<16
    info.create_system=3
    z.writestr(info,data)

with ZipFile(archive,'x',compression=ZIP_DEFLATED,compresslevel=9) as z:
    hashes=[]
    for file in files:
        name=file.relative_to(root).as_posix()
        data=file.read_bytes()
        hashes.append(f"{hashlib.sha256(data).hexdigest()}  {name}\n")
        entry(name,data,bool(file.stat().st_mode & 0o111))
    entry("SHA256SUMS","".join(hashes).encode())
with tempfile.TemporaryDirectory() as work:
    with ZipFile(archive) as z:
        assert not z.testzip()
        z.extractall(work)
        for info in z.infolist(): (Path(work) / info.filename).chmod((info.external_attr >> 16) & 0o777)
    base=Path(work)/top
    subprocess.run(["sha256sum","-c","--quiet","SHA256SUMS"],check=True,cwd=base)
    subprocess.run([sys.executable,"-B","-m","unittest","discover","-s","tests","-q"],check=True,cwd=base)
    subprocess.run(["sha256sum","-c","--quiet","SHA256SUMS"],check=True,cwd=base)
print(len(files),'artifacts',archive.stat().st_size,'bytes',hashlib.sha256(archive.read_bytes()).hexdigest())

#!/usr/bin/env python3
"""Check all proof logs and compress them for portable review."""

import argparse
import gzip
import hashlib
import json
from pathlib import Path
import shutil


def export(source, out):
    evidence = source / "export"
    manifest = json.loads((evidence / "manifest.json").read_text())
    out.mkdir(exist_ok=True, parents=True)
    for artifact in evidence.iterdir():
        target = out / artifact.name
        if target.exists() and target.read_bytes() != artifact.read_bytes():
            raise FileExistsError(target)
        if not target.exists():
            shutil.copyfile(artifact, target)
    count = 0
    for name, sha in manifest["log_sha256"].items():
        if Path(name).is_absolute() or ".." in Path(name).parts:
            raise ValueError(f"{name}: unexpected log name")
        data = (source / name).read_bytes()
        if sha != hashlib.sha256(data).hexdigest():
            raise ValueError(f"{name}: checksum mismatch")
        if name.endswith("/witness.log"):
            # Icarus prints the local absolute simulation source path at
            # $finish. The public edge sequence is in commands.csv.
            continue
        if any(s in data for s in (str(Path.home()).encode(), b"/home/", b"/tmp/", b"/run/user/")):
            raise ValueError(f"{name}: local path in log")
        target = out / (name+".gz")
        target.parent.mkdir(exist_ok=True)
        with target.open("xb") as file:
            file.write(gzip.compress(data, compresslevel=9, mtime=0))
        count += 1
    return count


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    print(export(args.source, args.out), "verified logs compressed")

#!/usr/bin/env python3
"""Compare two complete R6 builds, retaining all bytes of the configuration payload."""

import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
import re

import evidence
import hardware
from prepare import digest


def split_bitstream(data):
    """Parse this project's unencrypted Vivado .bit header including its lengths."""
    raw = BytesIO(data)

    def read(n):
        block = raw.read(n)
        if len(block) != n:
            raise ValueError("Truncated bitstream")
        return block

    def counted(width=2):
        return read(int.from_bytes(read(width), "big"))

    if counted() != b"\x0f\xf0"*4 + b"\x00" or read(2) != b"\x00\x01":
        raise ValueError("Unexpected Vivado header")
    header = {}
    for key, name in zip(b"abcd", ("design", "part", "date", "time")):
        if read(1) != bytes([key]):
            raise ValueError(f"Missing field {name}")
        item = counted()
        if not item.endswith(b"\0") or b"\0" in item[:-1]:
            raise ValueError("Invalid text header")
        header[name] = item[:-1].decode("ascii")
    if (header["part"] != "7a200tfbg484" or not header["design"].startswith("mega65_r6;")
            or not re.fullmatch(r"\d{4}/\d\d/\d\d", header["date"])
            or not re.fullmatch(r"\d\d:\d\d:\d\d", header["time"]) or read(1) != b"e"):
        raise ValueError("Wrong target, format or timestamp")
    config = counted(4)
    if raw.read(1) or b"\xaa\x99\x55\x66" not in config[:512]:
        raise ValueError("Invalid payload length or sync")
    return header, config


def describe(stage):
    info, _ = evidence.collect(stage)
    manifest = json.loads((stage / "manifest.json").read_text())
    if manifest["target"] != "probe" or not manifest["audio_muted"]:
        raise ValueError("Expected a silent probe")
    bit, sha = hardware.check_build(stage, manifest)
    header, data = split_bitstream(bit.read_bytes())
    return dict(manifest_sha256=digest(stage / "manifest.json"), bitstream_sha256=sha,
                payload_sha256=hashlib.sha256(data).hexdigest(), payload_bytes=len(data),
                header=header, timing_ns=info["timing_ns"], tools=info["version"],
                resources=info["routed"]["mega65_r6"]), data


def compare(first, second):
    if first.samefile(second):
        raise ValueError("Choose distinct stages")
    a, left = describe(first)
    b, right = describe(second)
    if a["manifest_sha256"] != b["manifest_sha256"] or a["tools"] != b["tools"]:
        raise ValueError("Different staged sources or Vivado versions")
    equal = left == right and all(a["header"][k] == b["header"][k] for k in ("design", "part"))
    return dict(first=a, second=b, identical_except_date_time=equal,
                identical_timing=a["timing_ns"] == b["timing_ns"],
                identical_resources=a["resources"] == b["resources"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("first", type=Path)
    parser.add_argument("second", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    result = compare(args.first, args.second)
    text = json.dumps(result, indent=2, sort_keys=True)
    if args.out:
        with args.out.open("x") as stream:
            print(text, file=stream)
    print(text)
    raise SystemExit(0 if result["identical_except_date_time"] else 1)

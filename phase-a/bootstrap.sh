#!/usr/bin/env bash
# Install local, pinned HDL tools. No system or shell profile changes.
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build/phase-a"
mkdir -p "$dest"
if [ "$(uname -sm)" != 'Linux x86_64' ]; then
    echo 'Install Verilator and Yosys for your platform and add them to PATH.' >&2
    exit 1
fi
if [ -e "$dest/oss-cad-suite" ]; then
    echo "Using existing installation in $dest/oss-cad-suite"
else
    stage=$(mktemp -d "$dest/install.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    (
        cd "$stage"
        curl -fLSs --retry 3 'https://github.com/YosysHQ/oss-cad-suite-build/releases/download/2026-12-15/oss-cad-suite-linux-x64-20261215.tgz' -o oss.tgz
        printf '%s  oss.tgz\n' e50876177d6f86a6c8b732105e4ea8e59b0516038860732548d824c2e0a88acc | sha256sum -c -
        tar -xzf oss.tgz
        mv oss-cad-suite "$dest/"
    )
fi
"$dest/oss-cad-suite/bin/verilator" --version
"$dest/oss-cad-suite/bin/yosys" -V

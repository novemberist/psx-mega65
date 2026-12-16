#!/usr/bin/env bash
# Fetch a fixed revision into a new local directory. Do not update an existing checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
dest=${1:-build/phase-b1/psx}
rev=$(python3 -B phase-b1/prepare.py --revision)
if [[ ! -e $dest && ! -L $dest ]]; then
    git init -q "$dest"
    git -C "$dest" remote add origin https://github.com/MiSTer-devel/PSX_MiSTer.git
    git -C "$dest" fetch --no-tags --depth=1 origin "$rev"
    git -C "$dest" checkout -q --detach "$rev"
fi
python3 -B phase-b1/prepare.py --verify --source "$dest"

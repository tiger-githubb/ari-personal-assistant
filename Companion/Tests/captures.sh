#!/bin/bash
# Refait docs/captures à partir de données fictives. Usage : Tests/captures.sh [dossier]
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-$PWD/../docs/captures}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/src" "$out"
python3 demo.py "$work/data" > /dev/null
cp Mac/*.swift Shared/*.swift Tests/Captures.swift "$work/src"
sed -i '' 's/^@main struct MemoApp/struct MemoApp/' "$work/src/Desk.swift"
swiftc -parse-as-library -swift-version 5 "$work"/src/*.swift -o "$work/captures"
ARIS_HOME="$work/data" "$work/captures" "$out"

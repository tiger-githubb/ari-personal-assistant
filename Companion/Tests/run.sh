#!/bin/bash
# Compile la logique de l'app avec les tests, dans un dossier temporaire.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/src" "$work/home"
cp Mac/*.swift Shared/*.swift Tests/Logique.swift "$work/src"
sed -i '' 's/^@main struct MemoApp/struct MemoApp/' "$work/src/Desk.swift"
swiftc -parse-as-library -swift-version 5 "$work"/src/*.swift -o "$work/tests"
ARIS_HOME="$work/home" "$work/tests"

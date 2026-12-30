#!/bin/bash
# Montre l'analyse de conversations fictives par le modèle Apple. Demande Apple Intelligence.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/src" "$work/home"
cp Mac/*.swift Shared/*.swift Tests/Modele.swift "$work/src"
sed -i '' 's/^@main struct MemoApp/struct MemoApp/' "$work/src/Desk.swift"
swiftc -parse-as-library -swift-version 5 "$work"/src/*.swift -o "$work/modele"
if [[ $# -gt 0 ]]; then ARI_HOME="$work/home" "$work/modele" "$@"; exit; fi
for f in Tests/Conversations/*.txt; do ARI_HOME="$work/home" "$work/modele" "$f"; done

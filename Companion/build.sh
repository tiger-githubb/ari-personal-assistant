#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${1:-} == mobile ]]; then
  xcodebuild -project Memo.xcodeproj -scheme Mobile -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
  exit
fi
# Select a persistent local development identity when available to preserve TCC grants.
identity="${MEMO_SIGN_IDENTITY:-}"
# Une version publique ne porte jamais le certificat personnel de celui qui la compile.
build=.build
if [[ ${1:-} == release ]]; then identity="-"; build=.build/public; fi
installed="$HOME/Applications/Ari.app"
if [[ -d /Applications/Ari.app ]]; then installed=/Applications/Ari.app; fi
# L’app s’appelait Aris jusqu’à la version 15.
former=""
for old in /Applications/Aris.app "$HOME/Applications/Aris.app"; do
  if [[ -d "$old" && ! -d "$installed" ]]; then former="$old"; installed="$old"; break; fi
done
if [[ -z "$identity" && -d "$installed" ]]; then
  # Reuse only the existing Mémo development identity, never an arbitrary keychain entry.
  identity="$(codesign -dv --verbose=3 "$installed" 2>&1 | sed -n 's/^Authority=\(Apple Development: .*\)$/\1/p' | head -1 || true)"
fi
identity="${identity:--}"
# Xcode registers the embedded widget at build time. Sign it with the final
# identity from the outset so LaunchServices never sees a temporary ad hoc copy.
team=""
if [[ "$identity" != "-" && -d "$installed" ]]; then
  team="$(codesign -dv --verbose=3 "$installed" 2>&1 | sed -n 's/^TeamIdentifier=\([A-Z0-9]\{10\}\)$/\1/p')"
fi
xcodebuild -project Memo.xcodeproj -scheme Memo -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$build" CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$team" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO ENABLE_HARDENED_RUNTIME=YES build
app=$build/Build/Products/Release/Memo.app
mkdir -p .build/Memo.iconset "$app/Contents/Resources"
xcrun swift Icon.swift .build/Memo.iconset
iconutil -c icns .build/Memo.iconset -o "$app/Contents/Resources/Memo.icns"
if [[ ${1:-} == release ]]; then
  # Les symboles de débogage contiennent les chemins de la machine qui compile.
  strip -S -x "$app/Contents/MacOS/Memo" "$app/Contents/PlugIns/Control.appex/Contents/MacOS/Control"
fi
if [[ "$identity" != "-" || ${1:-} == release ]]; then
  codesign --force --options runtime --sign "$identity" --entitlements Control/Control.entitlements "$app/Contents/PlugIns/Control.appex"
fi
codesign --force --options runtime --sign "$identity" --entitlements Mac/Ari.entitlements "$app"
codesign --verify --strict --deep "$app"
# Xcode registers its intermediate app too. Keep only the installed copy in the gallery.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/$app" || true
if [[ ${1:-} == release ]]; then
  # Image disque à joindre à une version GitHub, avec la licence exigée pour chaque copie.
  out="$PWD/.build/release"
  rm -rf "$out"; mkdir -p "$out/Ari"
  ditto "$app" "$out/Ari/Ari.app"
  cp ../LICENSE ../NOTICE "$out/Ari/"
  ln -s /Applications "$out/Ari/Applications"
  hdiutil create -quiet -volname Ari -srcfolder "$out/Ari" -format UDZO "$out/Ari.dmg"
  (cd "$out" && shasum -a 256 Ari.dmg > Ari.dmg.sha256)
  echo "$out/Ari.dmg"
  exit
fi
if [[ ${1:-} == demo ]]; then
  # Copie séparée : ses propres réglages, des données fictives, aucun accès aux vraies.
  demo="$PWD/.build/Ari Démo.app"
  data="$(mktemp -d)/Ari"
  python3 demo.py "$data"
  rm -rf "$demo"; ditto "$app" "$demo"; rm -rf "$demo/Contents/PlugIns"
  for key in CFBundleName CFBundleDisplayName; do plutil -replace "$key" -string "Ari Démo" "$demo/Contents/Info.plist"; done
  plutil -replace CFBundleIdentifier -string fr.aristide.Memo.Demo "$demo/Contents/Info.plist"
  codesign --force --sign - "$demo"
  open -n -g --env ARI_HOME="$data" "$demo"
  echo "Données de démonstration : $data"
  exit
fi
if [[ ${1:-} == install ]]; then
  mkdir -p "$HOME/Applications" "$HOME/.local/bin"
  if pgrep -x Memo > /dev/null; then echo "Ferme Ari avant la mise à jour."; exit 1; fi
  if [[ -n "$former" ]]; then installed="$(dirname "$former")/Ari.app"; mv "$former" "$installed"; fi
  ditto "$app" "$installed"
  install -m 755 memo "$HOME/.local/bin/ari"
  # Les anciens noms de la commande restent valables là où ils étaient installés.
  for old in memo aris; do if [[ -f "$HOME/.local/bin/$old" ]]; then install -m 755 memo "$HOME/.local/bin/$old"; fi; done
  # Mode d’emploi lu par les tâches locales de ChatGPT, donc par Dot.
  if [[ -d "$HOME/.codex" ]]; then install -d "$HOME/.codex/skills/ari" && install -m 644 dot/SKILL.md "$HOME/.codex/skills/ari/SKILL.md"; fi
  if [[ -f "$HOME/.codex/skills/aris/SKILL.md" ]]; then rm "$HOME/.codex/skills/aris/SKILL.md"; rmdir "$HOME/.codex/skills/aris" 2>/dev/null || true; fi
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$installed"
  pluginkit -a "$installed/Contents/PlugIns/Control.appex"
fi

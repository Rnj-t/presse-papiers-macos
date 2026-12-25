#!/bin/bash
# Compile l'app et prépare « dist/Presse-papiers.app ».
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64
app="dist/Presse-papiers.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --arch arm64 --show-bin-path)/PressePapiers" "$app/Contents/MacOS/"
cp Ressources/Info.plist "$app/Contents/"
# « swift build » de Xcode 27 inscrit la version minimale de macOS à la place de celle du SDK, et macOS donnerait à l'app
# le rendu d'une version plus ancienne : https://github.com/swiftlang/swift-build/issues/1887
binaire="$app/Contents/MacOS/PressePapiers"
lire() { vtool -show-build "$binaire" | awk -v champ="$1" '$1 == champ { print $2; exit }'; }
sdk=$(xcrun --sdk macosx --show-sdk-version)
if [ "$(lire sdk)" != "$sdk" ]; then
  vtool -set-build-version macos "$(lire minos)" "$sdk" -replace -output "$binaire.corrige" "$binaire"
  mv "$binaire.corrige" "$binaire"
  chmod +x "$binaire"
fi
[ "$(lire sdk)" = "$sdk" ]
echo "SDK déclaré : $sdk"
# Le numéro de compilation distingue deux versions qui portent le même nom.
plutil -replace CFBundleVersion -string "${NUMERO:-1}" "$app/Contents/Info.plist"
cp Ressources/AppIcon.icns Ressources/remplacer.sh Ressources/desinstaller.sh "$app/Contents/Resources/"

# Avec un certificat, macOS garde les autorisations d'une version à l'autre, et l'app accepte de se mettre à jour.
# SIGNATURE : l'empreinte du certificat à utiliser. Sinon, un certificat « Apple Development » s'il existe.
identite=${SIGNATURE:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)".*/\1/p' | head -1)}
codesign --force --options runtime --sign "${identite:--}" "$app"
codesign --verify --strict "$app"
if [ -n "$identite" ]; then echo "Prêt : $app"; else echo "Prêt : $app (sans certificat : l'autorisation de coller sera à redonner)"; fi

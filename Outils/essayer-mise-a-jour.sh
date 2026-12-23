#!/bin/bash
# Essaie le remplacement de l'app par elle-même, sur la machine de GitHub seulement : il écrit dans /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${GITHUB_ACTIONS:-}" != true ]; then echo "À lancer sur GitHub seulement." >&2; exit 1; fi
app="/Applications/Presse-papiers.app"
essai=$(mktemp -d)
dossier="$essai/mises-a-jour"
mkdir "$dossier"
exigence() { codesign -d -r- "$app" 2>/dev/null; }
numero() { plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"; }
processus() { pgrep -f "^$app/Contents/MacOS/PressePapiers"; }
# Copie l'app compilée sous un autre numéro. Avec « casse », elle s'arrête dès le lancement.
preparer() {
  local copie="$essai/$1/Presse-papiers.app"
  mkdir "$essai/$1"
  ditto dist/Presse-papiers.app "$copie"
  plutil -replace CFBundleVersion -string "$1" "$copie/Contents/Info.plist"
  if [ "${2:-}" = casse ]; then cp /usr/bin/false "$copie/Contents/MacOS/PressePapiers"; fi
  codesign --force --options runtime --sign "$SIGNATURE" "$copie"
}
remplacer() {
  local pid
  pid=$(processus)
  kill -TERM "$pid"
  Ressources/remplacer.sh "$pid" "$app" "$essai/$1/Presse-papiers.app" "$dossier" "$1"
}

preparer 1001; preparer 1002; preparer 1003 casse
ditto "$essai/1001/Presse-papiers.app" "$app"
avant=$(exigence)
grep -q 'certificate' <<< "$avant"
open "$app"; sleep 4

printf 'Copie avant la mise à jour' | pbcopy; sleep 2
remplacer 1002
[ "$(numero)" = 1002 ]
# Même identité : macOS garde l'autorisation de coller, et la prochaine mise à jour sera acceptée.
[ "$(exigence)" = "$avant" ]
codesign --verify --strict -R="${avant#*=> }" "$app"
processus
grep -rq 'Copie avant la mise' "$HOME/Library/Application Support/Presse-papiers"
[ ! -e "$dossier/refusee" ]
echo "Mise à jour réussie, historique conservé"

if remplacer 1003; then echo "La version cassée aurait dû être refusée." >&2; exit 1; fi
sleep 3
[ "$(numero)" = 1002 ]
[ "$(cat "$dossier/refusee")" = 1003 ]
processus
echo "Retour arrière réussi"
kill -TERM "$(processus)"

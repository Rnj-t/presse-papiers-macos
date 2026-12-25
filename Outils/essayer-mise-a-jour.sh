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

journal="$HOME/Library/Logs/Presse-papiers.log"
trap 'echo "Journal :"; tail -30 "$journal"' EXIT

preparer 1001; preparer 1002; preparer 1003 casse
ditto "$essai/1001/Presse-papiers.app" "$app"
avant=$(exigence)
grep -q 'certificate' <<< "$avant"
open "$app"; sleep 4

# TEMPORAIRE : la copie d'essai a manqué une fois dans l'historique. Répéter pour trouver pourquoi.
historique="$HOME/Library/Application Support/Presse-papiers"
for i in 1 2 3 4 5 6; do
  echo "$(date -u +%T) copie $i"
  printf "Repetition $i." | pbcopy; sleep 2
  grep -rq "Repetition $i\." "$historique" && echo "copie $i avant l'arrêt : oui" || echo "copie $i avant l'arrêt : NON"
  kill -TERM "$(processus)"; sleep 3
  grep -rq "Repetition $i\." "$historique" && echo "copie $i après l'arrêt : oui" || echo "copie $i après l'arrêt : NON"
  processus && echo "encore ouverte"
  rm -rf "$app"; ditto "$essai/1001/Presse-papiers.app" "$app"
  open "$app"; echo "$(date -u +%T) ouverte"; sleep 4
done

printf 'Copie avant la mise à jour' | pbcopy; sleep 2
remplacer 1002
[ "$(numero)" = 1002 ]
# Même identité : macOS garde l'autorisation de coller, et la prochaine mise à jour sera acceptée.
[ "$(exigence)" = "$avant" ]
codesign --verify --strict -R="${avant#*=> }" "$app"
processus
grep -rq 'Copie avant la mise' "$HOME/Library/Application Support/Presse-papiers"
[ ! -e "$dossier/refusee" ]
[ ! -e "$dossier/precedente" ]
echo "Mise à jour réussie, historique conservé"

# Une ancienne copie, lancée depuis le dossier de travail, ne doit ni se remplacer ni se supprimer.
ancienne="$dossier/precedente/Presse-papiers.app"
ditto "$essai/1001/Presse-papiers.app" "$ancienne"
if Ressources/remplacer.sh 999999 "$ancienne" "$essai/1003/Presse-papiers.app" "$dossier" 1003; then
  echo "L'ancienne copie aurait dû être refusée." >&2; exit 1
fi
[ -e "$ancienne/Contents/Info.plist" ]
[ ! -e "$dossier/refusee" ]
echo "Ancienne copie laissée intacte"

if remplacer 1003; then echo "La version cassée aurait dû être refusée." >&2; exit 1; fi
sleep 3
[ "$(numero)" = 1002 ]
[ "$(cat "$dossier/refusee")" = 1003 ]
processus
echo "Retour arrière réussi"
kill -TERM "$(processus)"

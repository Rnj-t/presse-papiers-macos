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
notes="$HOME/Library/Application Support/Presse-papiers-mises-a-jour"
trap 'echo "Journal :"; tail -30 "$journal"; ls -l "$notes" 2>/dev/null || true' EXIT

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
[ ! -e "$dossier/precedente" ]
# La nouvelle version enregistre : l'ancienne lui a bien laissé l'historique.
printf 'Copie après la mise à jour' | pbcopy; sleep 2
grep -rq 'Copie après la mise' "$HOME/Library/Application Support/Presse-papiers"
echo "Mise à jour réussie, historique conservé"

# Une deuxième copie ne doit pas toucher à l'historique de la première.
avant_copie=$(processus)
open -n "$essai/1001/Presse-papiers.app"; sleep 6
grep -q 'une autre copie' "$journal"
[ "$(processus)" = "$avant_copie" ]
pkill -9 -f "^$essai/1001/Presse-papiers.app/Contents/MacOS/PressePapiers" || true
echo "Deuxième copie refusée"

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

# Disque plein : la copie de la nouvelle version échoue, l'app en place doit rester entière.
mkdir "$essai/faux"
printf '#!/bin/bash\nmkdir -p "$2"\nexit 1\n' > "$essai/faux/ditto"
chmod +x "$essai/faux/ditto"
preparer 1004
if PATH="$essai/faux:$PATH" remplacer 1004; then echo "La copie incomplète aurait dû être refusée." >&2; exit 1; fi
sleep 3
[ "$(numero)" = 1002 ]
codesign --verify --strict "$app"
processus
[ ! -e /Applications/.Presse-papiers-nouvelle ]
echo "Disque plein : rien n'a changé"

# Après le redémarrage, l'app dit ce qui s'est passé, d'après la note laissée par la précédente.
mkdir -p "$notes"
relancer() {
  kill -TERM "$(processus)"
  for _ in $(seq 20); do processus > /dev/null || break; sleep 0.5; done
  open "$app"; sleep 4
}
noter() { printf '{"version":"0.0","build":%s,"news":["Essai."],"asked":true}' "$1" > "$notes/installation.json"; }
noter 1002
relancer
grep -q 'mise à jour installée : 0.0 (1002)' "$journal"
[ -e "$notes/installation.json" ]
noter 1005
printf 1005 > "$notes/refusee"
relancer
grep -q 'mise à jour non installée : 0.0 (1005)' "$journal"
[ ! -e "$notes/installation.json" ]
rm "$notes/refusee"
echo "Résultat de la mise à jour annoncé"

# Le téléchargement de l'app, sur le fichier publié. Cette adresse échappe à la limite de demandes de l'API de GitHub.
swiftc -parse-as-library Sources/PressePapiers/Download.swift Outils/essayer-telechargement.swift -o "$essai/telechargement"
adresse=https://github.com/Rnj-t/presse-papiers-macos/releases/latest/download/Presse-papiers.zip
"$essai/telechargement" "$adresse" || { sleep 10; "$essai/telechargement" "$adresse"; }
echo "Progression du téléchargement suivie"

# Une très ancienne version télécharge la dernière publiée : la progression doit être suivie. L'autre signature doit être refusée.
preparer 1
kill -TERM "$(processus)"; sleep 3
rm -rf "$app"
ditto "$essai/1/Presse-papiers.app" "$app"
open "$app"
for _ in $(seq 30); do sleep 2; tail -n +"$(($(grep -n 'démarrage' "$journal" | tail -1 | cut -d: -f1) + 1))" "$journal" | grep -q 'mise à jour : ' && break; done
sleep 8
suite=$(tail -n +"$(($(grep -n 'démarrage' "$journal" | tail -1 | cut -d: -f1) + 1))" "$journal")
echo "$suite"
if grep -q 'octets suivis' <<< "$suite"; then
  if grep -q ' 0 octets suivis' <<< "$suite"; then echo "La progression n'est pas suivie." >&2; exit 1; fi
  grep -q 'même signature' <<< "$suite"
  echo "Téléchargement suivi, autre signature refusée"
else
  # GitHub limite les demandes venant d'une même adresse : ce n'est pas un défaut de l'app.
  echo "::warning::GitHub n'a pas répondu : le refus d'une autre signature n'a pas été essayé."
fi
[ "$(numero)" = 1 ]
kill -TERM "$(processus)"

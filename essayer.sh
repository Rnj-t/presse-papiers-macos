#!/bin/bash
# Lance l'app avec un historique d'exemple et vérifie l'enregistrement des copies et le clic dans le Dock.
set -euo pipefail
cd "$(dirname "$0")"
app="dist/Presse-papiers.app"
log="$HOME/Library/Logs/Presse-papiers.log"
history="${TMPDIR%/}/Presse-papiers-demo/historique.json"

# L'écran des machines GitHub refuse parfois une capture (« could not create image from display ») : réessayer.
screencapture() {
  for _ in 1 2 3 4 5; do
    command screencapture "$@" && return
    sleep 3
  done
  return 1
}

defaults write com.apple.universalaccess reduceTransparency -bool false || true
swift Outils/ecran.swift || true
open "$app" --args --demo --fond "$PWD/Outils/fond.svg"
sleep 4
pgrep -x PressePapiers
screencapture -x dist/panneau-rapide.png

printf 'Copie faite pendant l’essai' | pbcopy
sleep 2
grep -q 'Copie faite pendant' "$history" && echo "Copie enregistrée"

# Rouvrir une app déjà lancée lui envoie le même événement qu'un clic sur son icône du Dock.
open "$app"
sleep 2
screencapture -x dist/panneau-dock.png
grep 'Dock :' "$log" | tail -1

for _ in $(seq 15); do grep -q 'Vercors' "$history" && break; sleep 1; done
grep -q 'Vercors' "$history" && echo "Texte de l'image lu"
pkill -x PressePapiers
sleep 1

# Au clavier : raccourci global, recherche dans le texte d'une image, modification, bibliothèque.
touche() { osascript -e "tell application \"System Events\" to $1" || echo "Frappe refusée : $1"; sleep 1; }
open "$app" --args --demo --fond "$PWD/Outils/fond.svg" --ecran rien
sleep 6
touche 'key code 9 using {command down, shift down}'
touche 'keystroke "vercors"'
screencapture -x dist/clavier-recherche.png
touche 'keystroke "a" using command down'
touche 'keystroke "camille"'
touche 'keystroke "r" using command down'
touche 'key code 125 using command down'
touche 'keystroke " Merci."'
screencapture -x dist/clavier-modifier.png
touche 'key code 36 using command down'
grep -q 'lundi. Merci.' "$history" && echo "Modification enregistrée"
touche 'key code 51 using command down'
touche 'key code 53'
touche 'key code 11 using {command down, option down}'
screencapture -x dist/clavier-bibliotheque.png
pkill -x PressePapiers
sleep 1

# Au curseur : le panneau rapide se déplace en tirant ses zones libres.
open "$app" --args --demo --fond "$PWD/Outils/fond.svg" --ecran rien
sleep 4
touche 'key code 9 using {command down, shift down}'
swift Outils/glisser.swift "$(pgrep -x PressePapiers)"
screencapture -x dist/panneau-deplace.png
pkill -x PressePapiers
sleep 1

# TEMPORAIRE : rapport de plantage, à retirer avant la fusion.
trap 'c=$?; if [ $c != 0 ]; then sleep 8; tail -20 "$log"; for r in $(ls -t ~/Library/Logs/DiagnosticReports/PressePapiers* 2>/dev/null | head -1); do head -c 20000 "$r"; done; fi' EXIT
# Les autres écrans, un lancement chacun.
capture() {
  echo "Écran : $1"
  open "$app" --args --demo --fond "$PWD/Outils/fond.svg" "${@:2}"
  sleep 3
  screencapture -x "dist/$1.png"
  pkill -x PressePapiers
  sleep 1
}
capture panneau-rapide-sombre --sombre
capture bibliotheque --ecran bibliotheque
capture fichiers --fichiers
capture bibliotheque-fichiers --fichiers --ecran bibliotheque
capture barre-fichiers --fichiers --ecran barre
capture bibliotheque-sombre --ecran bibliotheque --sombre
capture reglages-general --ecran reglages
capture reglages-raccourcis --ecran raccourcis
capture reglages-confidentialite --ecran confidentialite
capture reglages-autorisations --ecran autorisations
capture barre-des-menus --ecran barre --sombre
capture bienvenue --ecran bienvenue
capture verrou --verrou
# TEMPORAIRE : dix ouvertures de chaque écran de réglages, pour trouver un arrêt vu une fois.
for i in $(seq 10); do for e in confidentialite autorisations raccourcis reglages; do capture "repete-$e" --ecran "$e"; done; done
for i in panneau-rapide panneau-dock fichiers bibliotheque bibliotheque-fichiers reglages-general reglages-confidentialite bienvenue verrou barre-des-menus; do
  sips -s format jpeg -s formatOptions 70 "dist/$i.png" --out "/tmp/$i.jpg" >/dev/null
  echo "DEBUT $i"; base64 -b 4000 -i "/tmp/$i.jpg"; echo "FIN $i"
done
cat "$log"

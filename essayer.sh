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

# Les machines GitHub mettent parfois plus de trois secondes à afficher la première fenêtre : l'attendre.
attendre() {
  for _ in $(seq 20); do
    [ "$(osascript -e "tell application \"System Events\" to count windows of (first process whose unix id is $(pgrep -x PressePapiers || echo 0))" 2>/dev/null || echo 0)" != 0 ] && break
    sleep 1
  done
  sleep "$1"
}

defaults write com.apple.universalaccess reduceTransparency -bool false || true
swift Outils/ecran.swift || true
# Le journal aide surtout après un échec.
trap 'cat "$log"' EXIT
open "$app" --args --demo --fond "$PWD/Outils/fond.svg"
attendre 4
pgrep -x PressePapiers
screencapture -x dist/panneau-rapide.png

printf 'Copie faite pendant l’essai' | pbcopy
sleep 2
grep -q 'Copie faite pendant' "$history" && echo "Copie enregistrée"

# Un mot de passe marqué confidentiel juste après son texte, comme le font certaines apps, ne doit pas être enregistré.
swift Outils/copier-secret.swift
sleep 2
if grep -q 'Secret marqué après' "$history"; then echo "Un contenu confidentiel a été enregistré." >&2; exit 1; fi
grep -q 'copie non enregistrée : contenu confidentiel' "$log" && echo "Contenu confidentiel ignoré"

# Rouvrir une app déjà lancée lui envoie le même événement qu'un clic sur son icône du Dock.
open "$app"
sleep 2
screencapture -x dist/panneau-dock.png
grep 'Dock :' "$log" | tail -1
# Au survol d'une copie, le bouton de la pile apparaît. Un clic la copie, et sa confirmation ne déplace rien.
swift Outils/survoler.swift 800 530 && sleep 1
screencapture -x dist/panneau-dock-survol.png
swift Outils/survoler.swift 800 530 clic
screencapture -x dist/panneau-dock-clic.png
if [ "$(pbpaste)" = 'Copie faite pendant l’essai' ]; then echo "Le clic dans le panneau du Dock n'a rien copié." >&2; exit 1; fi
echo "Copie au clic dans le panneau du Dock"
swift Outils/survoler.swift 10 10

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

# Un bouton rond activé et une pile remplie.
open "$app" --args --demo --fond "$PWD/Outils/fond.svg" --ecran rien
sleep 4
touche 'key code 9 using {command down, shift down}'
touche 'key code 34 using {command down, option down}'
touche 'keystroke "e" using command down'
screencapture -x dist/panneau-pile.png
pkill -x PressePapiers
sleep 1

# Les autres écrans, un lancement chacun.
capture() {
  echo "Écran : $1"
  open "$app" --args --demo --fond "$PWD/Outils/fond.svg" "${@:2}"
  attendre 3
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
for limites in moitie presque taille plein sans confirmation; do
  capture "limites-$limites" --ecran confidentialite --limites "$limites"
done
capture limites-sombre --ecran confidentialite --sombre
capture reglages-autorisations --ecran autorisations
capture barre-des-menus --ecran barre --sombre
capture bienvenue --ecran bienvenue
capture verrou --verrou
capture maj-reglages --ecran reglages --maj
capture maj-barre --ecran barre --sombre --maj

# Le parcours de mise à jour, étape par étape.
for etape in ajour recherche telechargement verification prete redemarrage installee erreur retour; do
  capture "parcours-$etape" --ecran maj --maj --etape "$etape"
done
capture parcours-pile --ecran maj-pile --maj
capture parcours-sombre --ecran maj --etape telechargement --sombre
capture parcours-barre --ecran barre --etape telechargement
capture parcours-reglages --ecran reglages --etape telechargement
open "$app" --args --demo --fond "$PWD/Outils/fond.svg" --ecran rien --etape installee
sleep 4
open "$app"
sleep 2
screencapture -x dist/parcours-dock.png
pkill -x PressePapiers
sleep 1

# Une mise à jour attend : la bibliothèque et le panneau du Dock le disent, avec ce qui la retient.
open "$app" --args --demo --fond "$PWD/Outils/fond.svg" --ecran bibliotheque --maj
attendre 3
screencapture -x dist/maj-bibliotheque.png
open "$app"
sleep 2
screencapture -x dist/maj-dock.png
pkill -x PressePapiers
sleep 1
open "$app" --args --demo --fond "$PWD/Outils/fond.svg" --ecran rien --maj
sleep 4
touche 'key code 9 using {command down, shift down}'
touche 'keystroke "e" using command down'
open "$app"
sleep 2
screencapture -x dist/maj-dock-pile.png
pkill -x PressePapiers
sleep 1

# Le panneau du Dock en sombre, avec des fichiers.
open "$app" --args --demo --fond "$PWD/Outils/fond.svg" --ecran rien --sombre --fichiers
sleep 6
open "$app"
sleep 2
screencapture -x dist/panneau-dock-sombre.png
pkill -x PressePapiers

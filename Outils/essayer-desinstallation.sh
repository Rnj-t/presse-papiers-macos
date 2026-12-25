#!/bin/bash
# Essaie la désinstallation, sur la machine de GitHub seulement : elle efface l'historique et les réglages.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${GITHUB_ACTIONS:-}" != true ]; then echo "À lancer sur GitHub seulement." >&2; exit 1; fi
app="/Applications/Presse-papiers.app"
support="$HOME/Library/Application Support"
reglages="$HOME/Library/Preferences/app.pressepapiers.mac.plist"
journal="$HOME/Library/Logs/Presse-papiers.log"
corbeille="$HOME/.Trash"
certificat="$support/Presse-papiers-signature/original"
processus() { pgrep -f "^$app/Contents/MacOS/PressePapiers"; }
# Les images ne sortent de la machine qu'après une publication : en mettre une petite copie dans le journal.
montrer() {
  command screencapture -x "dist/$1.png" || return 0
  sips -Z 1100 -s format jpeg -s formatOptions 60 "dist/$1.png" --out "$TMPDIR/$1.jpg" >/dev/null
  echo "IMAGE $1 $(base64 -i "$TMPDIR/$1.jpg")"
}
trap '[ $? = 0 ] || { montrer desinstallation-echec; cat "$journal" 2>/dev/null; ls -la "$support" "$corbeille" || true; }' EXIT

installer() {
  rm -rf "$app"
  ditto dist/Presse-papiers.app "$app"
  open "$app"; sleep 5
  printf 'Copie avant la désinstallation %s' "$1" | pbcopy; sleep 2
  grep -rq "désinstallation $1" "$support/Presse-papiers"
  mkdir -p "$support/Presse-papiers-mises-a-jour" "$(dirname "$certificat")"
  echo essai > "$certificat"
  defaults write app.pressepapiers.mac essai -bool true
}
cliquer() { "$TMPDIR/cliquer" "$(processus)" "$1"; }
ouvrir_alerte() {
  osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $(processus)) to true"
  sleep 1
  osascript -e 'tell application "System Events" to keystroke "," using command down'
  sleep 3
  [ -e dist/reglages-bouton.png ] || montrer reglages-bouton
  cliquer desinstaller
  sleep 2
}
attendre_retrait() {
  for _ in $(seq 40); do [ -e "$app" ] || break; sleep 0.5; done
  sleep 3
  [ ! -e "$app" ]
  if processus; then echo "L'app tourne encore." >&2; exit 1; fi
  compgen -G "$corbeille/Presse-papiers*" >/dev/null
  [ ! -e "$support/Presse-papiers-mises-a-jour" ]
  [ ! -e "$journal" ]
  [ -s "$certificat" ]
}

swiftc Outils/cliquer.swift -o "$TMPDIR/cliquer"

installer une
ouvrir_alerte
montrer desinstallation
cliquer 'Annuler'
sleep 2
processus
[ -e "$app" ]
echo "Annulation : rien n'a changé"

ouvrir_alerte
cliquer 'Garder l’historique'
attendre_retrait
grep -rq 'désinstallation une' "$support/Presse-papiers"
defaults read app.pressepapiers.mac essai
echo "Désinstallée, historique et réglages gardés"

installer deux
ouvrir_alerte
cliquer 'Tout supprimer'
attendre_retrait
[ ! -e "$support/Presse-papiers" ]
[ ! -e "$reglages" ]
if defaults read app.pressepapiers.mac 2>/dev/null; then echo "Il reste des réglages." >&2; exit 1; fi
echo "Désinstallée, tout est supprimé, certificat intact"

# Une autre app ne doit jamais être jetée, même sur une erreur de chemin.
autre=$(mktemp -d)/Autre.app
mkdir -p "$autre/Contents"
plutil -create xml1 "$autre/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string essai.autre "$autre/Contents/Info.plist"
if Ressources/desinstaller.sh 999999 "$autre" tout; then echo "Une autre app aurait dû être refusée." >&2; exit 1; fi
[ -e "$autre" ]
pkill -x osascript || true
rm -rf "$support/Presse-papiers-signature" "$journal"

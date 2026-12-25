#!/bin/bash
# Lancé par l'app pour se désinstaller. L'app va dans la corbeille, les données sont supprimées pour de bon.
# Usage : desinstaller.sh <processus à attendre> <app en place> <tout|garder>
# « garder » laisse l'historique et les réglages, pour une réinstallation.
set -uo pipefail
pid=$1 app=$2 mode=$3
identifiant="app.pressepapiers.mac"
bibliotheque="${HOME:?}/Library"
journal="$bibliotheque/Logs/Presse-papiers.log"
renoncer() {
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) désinstallation : $1" >> "$journal"
  osascript -e 'on run argv' -e 'display alert "Presse-papiers n’a pas été désinstallé" message (item 1 of argv)' -e 'end run' \
    "$1 Ton historique et tes réglages sont intacts. ${retire:-}" >/dev/null 2>&1 &
  exit 1
}

case "$mode" in tout|garder) ;; *) echo "Mode inconnu : $mode" >&2; exit 2 ;; esac
# Ne jamais jeter autre chose que cette app.
if [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null)" != "$identifiant" ]; then
  renoncer "L’app est introuvable."
fi

# L'app enregistre l'historique en quittant : attendre, sinon elle recréerait ses fichiers.
for _ in $(seq 60); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
if kill -0 "$pid" 2>/dev/null; then
  retire="L’ouverture à la connexion a pu être désactivée : vérifie-la dans les réglages de l’app."
  renoncer "L’app ne s’est pas fermée."
fi

# Déjà retirées si la suite échoue : l'alerte le dit.
retire="Les autorisations et l’ouverture à la connexion ont pu être retirées : redonne-les dans les réglages de l’app."
# Avant la corbeille : macOS ne retrouve plus les autorisations d'une app absente.
tccutil reset All "$identifiant" >/dev/null 2>&1

/usr/bin/trash "$app" >/dev/null 2>&1
if [ -e "$app" ]; then
  open "$app"
  renoncer "macOS a refusé de mettre l’app à la corbeille."
fi

# Des chemins complets, un par un. « Presse-papiers-signature », à côté, contient le certificat de qui publie l'app : ne pas y toucher.
rm -rf "$bibliotheque/Application Support/Presse-papiers-mises-a-jour" \
       "$(dirname "$app")/.Presse-papiers-nouvelle" \
       "$bibliotheque/Caches/$identifiant" \
       "$bibliotheque/HTTPStorages/$identifiant" \
       "$bibliotheque/Saved Application State/$identifiant.savedState"
if [ "$mode" = tout ]; then
  rm -rf "$bibliotheque/Application Support/Presse-papiers"
  # Par « defaults » d'abord : macOS garde les réglages en mémoire et réécrirait le fichier.
  defaults delete "$identifiant" >/dev/null 2>&1
  rm -f "$bibliotheque/Preferences/$identifiant.plist"
fi
rm -f "$journal"

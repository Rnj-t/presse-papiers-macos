#!/bin/bash
# Lancé par l'app pour se mettre à jour. L'historique et les réglages ne sont pas touchés.
# Usage : remplacer.sh <processus à attendre> <app en place> <nouvelle app> <dossier de travail> <numéro>
set -uo pipefail
pid=$1 app=$2 nouvelle=$3 dossier=$4 numero=$5
precedente="${dossier:?}/precedente"
# À côté de l'app, sans « .app » : l'échange final n'est qu'un changement de nom, qui ne demande pas de place.
attente="$(dirname "$app")/.Presse-papiers-nouvelle"
journal="$HOME/Library/Logs/Presse-papiers.log"
noter() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) mise à jour : $1" >> "$journal"; }
tourne() { ps -axww -o command= | programme="$app/Contents/MacOS/PressePapiers" awk 'index($0, ENVIRON["programme"]) == 1 { vu = 1 } END { exit !vu }'; }
# « -g » : sans passer devant l'app utilisée à ce moment.
ouvrir() { open -g "$app"; }
# Ne plus proposer cette version : sinon l'app se fermerait toutes les six heures pour rien.
refuser() { echo "$numero" > "$dossier/refusee"; noter "$1"; }

# macOS peut lancer une ancienne copie rangée ici. La remplacer viderait ce dossier, donc supprimerait l'app en cours.
case "$app" in "$dossier"/*) noter "l'app ouverte est une ancienne copie, rien n'a changé"; exit 1 ;; esac

for _ in $(seq 60); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
if kill -0 "$pid" 2>/dev/null; then noter "l'app ne s'est pas fermée, rien n'a changé"; exit 1; fi

# Copier avant de toucher à l'app en place : c'est l'étape qui échoue si le disque est plein.
rm -rf "$attente"
if ! ditto "$nouvelle" "$attente"; then
  rm -rf "$attente"
  refuser "la version $numero n'a pas pu être copiée, rien n'a changé"
  ouvrir
  exit 1
fi

rm -rf "$precedente"
mkdir -p "$precedente"
# Sans « .app » : ni Spotlight ni macOS ne doivent pouvoir lancer cette copie.
if ! mv "$app" "$precedente/Presse-papiers"; then
  rm -rf "$attente"
  refuser "macOS a refusé de déplacer l'app, rien n'a changé"
  ouvrir
  exit 1
fi

demarre() {
  mv "$attente" "$app" && ouvrir || return 1
  for _ in $(seq 20); do tourne && break; sleep 0.5; done
  # Toujours là quelques secondes après : pas de plantage au démarrage.
  sleep 5
  tourne
}
if demarre; then
  rm -rf "$nouvelle" "$precedente"
  noter "version $numero installée"
else
  rm -rf "${app:?}" "$attente"
  if mv "$precedente/Presse-papiers" "$app"; then
    refuser "la version $numero n'a pas démarré, la précédente est remise en place"
    rm -rf "$precedente"
    ouvrir
  else
    refuser "la version $numero n'a pas démarré, et la précédente est restée dans $precedente"
  fi
  exit 1
fi

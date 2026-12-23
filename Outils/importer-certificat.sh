#!/bin/bash
# Sur la machine de GitHub : prépare le certificat et donne son empreinte à construire.sh (variable SIGNATURE).
# Sans le secret CERTIFICAT, un certificat jetable sert aux essais, et rien n'est publié.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${GITHUB_ACTIONS:-}" != true ]; then echo "À lancer sur GitHub seulement." >&2; exit 1; fi
umask 077
travail=$(mktemp -d)
trap 'rm -rf "${travail:?}"' EXIT
publiable=oui
if [ -z "${CERTIFICAT:-}" ]; then
  publiable=non
  Outils/creer-certificat.sh "$travail"
  CERTIFICAT=$(cat "$travail/secret")
fi
secret=${CERTIFICAT%%:*}
echo "::add-mask::$secret"
/usr/bin/openssl base64 -d -A <<< "${CERTIFICAT#*:}" > "$travail/certificat.p12"

trousseau="$RUNNER_TEMP/signature.keychain-db"
security create-keychain -p "$secret" "$trousseau"
security set-keychain-settings "$trousseau"
security unlock-keychain -p "$secret" "$trousseau"
security import "$travail/certificat.p12" -k "$trousseau" -P "$secret" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$secret" "$trousseau" >/dev/null
security list-keychains -d user -s "$trousseau" login.keychain-db
empreinte=$(security find-certificate -a -Z "$trousseau" | awk '/SHA-1 hash/ { print $NF; exit }')
[ -n "$empreinte" ]
echo "SIGNATURE=$empreinte" >> "$GITHUB_ENV"
echo "publiable=$publiable" >> "$GITHUB_OUTPUT"
echo "Certificat : $empreinte (publiable : $publiable)"

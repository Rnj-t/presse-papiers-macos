#!/bin/bash
# Crée le certificat qui signe toutes les versions publiées. À lancer une seule fois, sur le Mac de qui publie l'app.
# Il est rangé sur ce Mac, puis copié dans le presse-papiers pour le secret GitHub « CERTIFICAT ».
# Le garder : avec un autre certificat, les apps déjà installées refuseraient les mises à jour.
# Usage : creer-certificat.sh [dossier]   (avec un dossier, rien n'est copié : pour les essais)
set -euo pipefail
dossier=${1:-"$HOME/Library/Application Support/Presse-papiers-signature"}
if [ ! -s "$dossier/secret" ]; then
  umask 077
  mkdir -p "$dossier"
  temporaire=$(mktemp -d)
  trap 'rm -rf "${temporaire:?}"' EXIT
  /usr/bin/openssl rand -hex 24 > "$temporaire/mot-de-passe"
  cat > "$temporaire/certificat.cnf" <<'FIN'
[req]
distinguished_name = nom
x509_extensions = usage
prompt = no
[nom]
CN = Presse-papiers
[usage]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
FIN
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$temporaire/certificat.cnf" \
    -keyout "$temporaire/cle.pem" -out "$temporaire/certificat.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$temporaire/cle.pem" -in "$temporaire/certificat.pem" \
    -out "$temporaire/certificat.p12" -passout "file:$temporaire/mot-de-passe"
  # Un seul secret à coller : le mot de passe, puis le certificat.
  echo "$(cat "$temporaire/mot-de-passe"):$(/usr/bin/openssl base64 -A -in "$temporaire/certificat.p12")" > "$dossier/secret"
fi
if [ $# -gt 0 ]; then exit 0; fi

# Marqué confidentiel : les gestionnaires de presse-papiers ne l'enregistrent pas.
osascript -l JavaScript - "$dossier/secret" >/dev/null <<'FIN'
function run(arguments) {
  ObjC.import("AppKit")
  const secret = $.NSString.stringWithContentsOfFileEncodingError(arguments[0], $.NSUTF8StringEncoding, null)
    .stringByTrimmingCharactersInSet($.NSCharacterSet.whitespaceAndNewlineCharacterSet)
  const board = $.NSPasteboard.generalPasteboard
  board.clearContents
  board.setStringForType(secret, "public.utf8-plain-text")
  board.setStringForType("", "org.nspasteboard.ConcealedType")
}
FIN
echo "Certificat copié. Colle-le dans le secret GitHub « CERTIFICAT »."
echo "Il est gardé dans : $dossier"

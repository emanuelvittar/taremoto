#!/usr/bin/env bash
# firmar-taremoto.sh — Firma de codigo a costo $0 para TARemoto.
#
# Firma un PE (TARemoto.exe) con el certificado de la CA propia de
# TechAlliance usando osslsigncode, y deja constancia de los hashes
# SHA-256 antes/despues (la regla de los kits: todo binario distribuido
# lleva su hash en el manifest del ERP).
#
# La CA propia solo es "conocida" dentro de la flota: su raiz (ca.crt) se
# despliega una sola vez a las PCs administradas por el Agente de Soporte.
# Fuera de la flota el efecto es el de un certificado self-signed.
#
# El material privado (ca.key, codesign.key, codesign.pfx) NUNCA va en este
# repo: vive en el directorio de firma de TechAlliance y, en CI, como
# secrets de Actions.
#
# Uso:
#   TAREMOTO_PFX=/ruta/codesign.pfx ./firmar-taremoto.sh TARemoto.exe
#   (TAREMOTO_PFX_PASS, vacio por defecto)

set -euo pipefail

PE="${1:?Uso: firmar-taremoto.sh <archivo.exe>}"
PFX="${TAREMOTO_PFX:?Definir TAREMOTO_PFX con la ruta al .pfx de firma}"
PASS="${TAREMOTO_PFX_PASS:-}"

echo "Antes:  $(sha256sum "$PE" | awk '{print $1}')  $PE"
osslsigncode sign \
  -pkcs12 "$PFX" -pass "$PASS" \
  -n "TechAlliance Remoto" \
  -i "https://techalliancesrl.com" \
  -in "$PE" -out "$PE.signed"
mv "$PE.signed" "$PE"
# La cadena es self-signed (CA propia): la verificacion necesita la raiz de
# la CA como CAfile, salvo que ya este instalada en el almacen del sistema.
if [ -n "${TAREMOTO_CAFILE:-}" ]; then
  osslsigncode verify -CAfile "$TAREMOTO_CAFILE" -in "$PE" >/dev/null
else
  osslsigncode verify -in "$PE" >/dev/null
fi
echo "Despues: $(sha256sum "$PE" | awk '{print $1}')  $PE (firma verificada)"

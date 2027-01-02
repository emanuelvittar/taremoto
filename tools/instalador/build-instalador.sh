#!/usr/bin/env bash
# build-instalador.sh - Build de PRODUCCION del instalador grafico
# autocontenido de TARemoto (InstaladorTARemoto.cs), para x64 y x86.
#
# El payload que se embebe es el de los KITS PUBLICADOS (dist/*.zip):
# el TARemoto.exe YA FIRMADO de cada arquitectura + su sciter.dll, y el
# motor Instalar-TARemoto.ps1 del repo (identico al de los kits). Asi
# el instalador distribuye exactamente los binarios que ya corren en
# la flota, y al final el propio instalador se firma con la misma CA.
#
# Requisitos: SDK de .NET 8 (solo para compilar; el exe resultante es
# .NET Framework 4.6.2 y no necesita nada en el equipo destino),
# osslsigncode y el material de firma de TechAlliance (TAREMOTO_PFX).
#
# Uso:
#   TAREMOTO_PFX=/ruta/codesign.pfx TAREMOTO_CAFILE=/ruta/ca.crt \
#     ./build-instalador.sh [dir-dist]
#
# Salida en <dir-dist>: TARemoto-Instalador-1.5.5-x64.exe y
# TARemoto-Instalador-1.5.5-x86.exe, firmados, con su SHA-256 impreso.
# OJO: compilar cada arquitectura con su PROPIO obj/ — MSBuild con el
# obj compartido reutiliza la salida de la primera arquitectura y el
# segundo exe sale con el payload (y el PlatformTarget) de la primera
# (paso en el primer build de esta etapa; verificado despues con el
# extractor de recursos: hashes del payload == binarios firmados).

set -euo pipefail

DIST="${1:-$(cd "$(dirname "$0")/../../.." && pwd)/dist}"
AQUI="$(cd "$(dirname "$0")" && pwd)"
RAIZ="$(cd "$AQUI/../../.." && pwd)"
TRABAJO="$(mktemp -d)"
trap 'rm -rf "$TRABAJO"' EXIT

DOTNET="${DOTNET:-dotnet}"
command -v "$DOTNET" >/dev/null || { echo "Falta el SDK de .NET (dotnet)"; exit 1; }
: "${TAREMOTO_PFX:?Definir TAREMOTO_PFX con la ruta al .pfx de firma}"

for ARQ in x64 x86; do
    KIT="$DIST/TARemoto-1.5.5-$ARQ-r6.zip"
    [ -f "$KIT" ] || { echo "Falta el kit publicado $KIT (de ahi sale el payload firmado)"; exit 1; }
    P="$TRABAJO/payload-$ARQ"
    mkdir -p "$P"
    unzip -q -o "$KIT" 'TARemoto.exe' 'sciter.dll' -d "$P"
    cp "$RAIZ/repo-files/tools/Instalar-TARemoto.ps1" "$P/"
    # T8/F3: las constantes Hash*Esperado del instalador se parchan
    # en una COPIA de compilacion con los SHA-256 del payload de ESTA
    # arquitectura, para que la verificacion en runtime compare
    # contra el payload realmente embebido en este exe.
    H_EXE="$(sha256sum "$P/TARemoto.exe" | awk '{print $1}')"
    H_DLL="$(sha256sum "$P/sciter.dll" | awk '{print $1}')"
    H_PS1="$(sha256sum "$P/Instalar-TARemoto.ps1" | awk '{print $1}')"
    SRC="$TRABAJO/src-$ARQ"
    cp -r "$AQUI" "$SRC"
    sed -i -E "s/HashExeEsperado = \"[0-9a-f]{64}\"/HashExeEsperado = \"$H_EXE\"/" "$SRC/InstaladorTARemoto.cs"
    sed -i -E "s/HashDllEsperado = \"[0-9a-f]{64}\"/HashDllEsperado = \"$H_DLL\"/" "$SRC/InstaladorTARemoto.cs"
    sed -i -E "s/HashScriptEsperado = \"[0-9a-f]{64}\"/HashScriptEsperado = \"$H_PS1\"/" "$SRC/InstaladorTARemoto.cs"
    grep -q "$H_EXE" "$SRC/InstaladorTARemoto.cs" || { echo "No se pudo parchar HashExeEsperado ($ARQ)"; exit 1; }
    grep -q "$H_PS1" "$SRC/InstaladorTARemoto.cs" || { echo "No se pudo parchar HashScriptEsperado ($ARQ)"; exit 1; }
    "$DOTNET" build "$SRC/InstaladorTARemoto.csproj" -c Release \
        -p:PayloadDir="$P" -p:PlatformTarget="$ARQ" \
        -p:BaseIntermediateOutputPath="$TRABAJO/obj-$ARQ/" \
        -p:OutputPath="$TRABAJO/out-$ARQ/"
    SALIDA="$DIST/TARemoto-Instalador-1.5.5-$ARQ.exe"
    cp "$TRABAJO/out-$ARQ/InstaladorTARemoto.exe" "$SALIDA"
    bash "$RAIZ/repo-files/tools/firma/firmar-taremoto.sh" "$SALIDA"
done

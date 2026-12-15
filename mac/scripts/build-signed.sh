#!/bin/bash
# Script para construir e assinar o Space Micro.app com o certificado correto
set -euo pipefail

# Defina SIGN_IDENTITY com o seu certificado (veja: security find-identity -v -p codesigning)
: "${SIGN_IDENTITY:?defina SIGN_IDENTITY, ex.: Apple Development: Seu Nome (XXXXXXXXXX)}"

cd "$(dirname "$0")/.."
./scripts/build-app.sh

# Re-assinar com entitlements se existir
if [ -f "SpaceMicro.entitlements" ]; then
    echo "Aplicando entitlements..."
    codesign --force --deep --sign "$SIGN_IDENTITY" --entitlements SpaceMicro.entitlements "build/Space Micro.app"
fi

echo ""
echo "Para instalar e reiniciar o app:"
echo "  pkill -f 'Space Micro' || true"
echo "  cp -R 'build/Space Micro.app' ~/Applications/"
echo "  open ~/Applications/Space\ Micro.app"
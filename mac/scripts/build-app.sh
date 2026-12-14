#!/bin/bash
# Gera "Projeto Keyboard.app" em mac/build/. Rode no Mac, dentro da pasta mac/.
#
# Assinatura: as permissões de Acessibilidade e Monitoramento de Entrada ficam presas à
# assinatura. Com assinatura ad-hoc ("-"), o macOS pede de novo a cada build.
# Use seu certificado de desenvolvedor (você já tem um do iOS):
#   SIGN_IDENTITY="Apple Development: Seu Nome (XXXXXXXXXX)" ./scripts/build-app.sh
#   (liste com: security find-identity -v -p codesigning)
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="build/Projeto Keyboard.app"

swift build -c "$CONFIG" --product ProjetoKeyboard
BIN="$(swift build -c "$CONFIG" --show-bin-path)/ProjetoKeyboard"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ProjetoKeyboard"
cp Resources/Info.plist "$APP/Contents/Info.plist"
VSIX="../cursor-extension/projeto-keyboard-bridge.vsix"
[ -f "$VSIX" ] || ../cursor-extension/package.sh || true
if [ -f "$VSIX" ]; then cp "$VSIX" "$APP/Contents/Resources/"; else echo "aviso: $VSIX não existe (rode cursor-extension/package.sh)"; fi

codesign --force --options runtime --timestamp=none -s "$SIGN_IDENTITY" "$APP"
echo "OK: $APP"
echo "Instale com: cp -R \"$APP\" /Applications/ && open \"/Applications/Projeto Keyboard.app\""

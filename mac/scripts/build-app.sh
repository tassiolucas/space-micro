#!/bin/bash
# Gera "Space Micro.app" em mac/build/. Rode no Mac, dentro da pasta mac/.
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
APP="build/Space Micro.app"
ICON_SRC="Resources/AppIcon-1024.png"   # 1024x1024, art 824x824 centred (Big Sur grid)

swift build -c "$CONFIG" --product SpaceMicro
BIN="$(swift build -c "$CONFIG" --show-bin-path)/SpaceMicro"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SpaceMicro"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# AppIcon.icns from the padded 1024 PNG (sips resizes, iconutil packs). Must precede codesign.
[ -f "$ICON_SRC" ] || { echo "erro: $ICON_SRC não existe" >&2; exit 1; }
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
VSIX="../cursor-extension/space-micro-bridge.vsix"
[ -f "$VSIX" ] || ../cursor-extension/package.sh || true
if [ -f "$VSIX" ]; then cp "$VSIX" "$APP/Contents/Resources/"; else echo "aviso: $VSIX não existe (rode cursor-extension/package.sh)"; fi

codesign --force --options runtime --timestamp=none -s "$SIGN_IDENTITY" "$APP"
echo "OK: $APP"
echo "Instale com: cp -R \"$APP\" /Applications/ && open \"/Applications/Space Micro.app\""

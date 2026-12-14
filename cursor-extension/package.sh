#!/bin/bash
# Gera projeto-keyboard-bridge.vsix (precisa de Node.js).
set -euo pipefail
cd "$(dirname "$0")"
npx --yes @vscode/vsce@3 package --allow-missing-repository --skip-license -o projeto-keyboard-bridge.vsix

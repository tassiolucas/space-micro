#!/usr/bin/env python3
"""Compila o firmware do Projeto Keyboard com o ESP-IDF 5.5.4 já ativado (export.sh / export.ps1)."""
import argparse
import os
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--build-dir", type=Path, default=root / "build")
parser.add_argument("--compat-codex", action="store_true",
                    help="usa a identidade USB/BLE Codex Micro (303A:8360) em vez de Projeto Keyboard")
args = parser.parse_args()
idf = Path(os.environ.get("IDF_PATH", ""))
if not (idf / "tools/idf.py").is_file():
    parser.error("Ative o ESP-IDF 5.5.4 primeiro (export.sh / export.ps1).")
build = args.build_dir.resolve()
build.mkdir(parents=True, exist_ok=True)
extra = build / "extra.defaults"
extra.write_text(f"CONFIG_PK_COMPAT_CODEX_IDENTITY={'y' if args.compat_codex else 'n'}\n", encoding="utf-8")
subprocess.run([sys.executable, str(idf / "tools/idf.py"), "-C", str(root), "-B", str(build),
                "-D", f"SDKCONFIG={build / 'sdkconfig'}",
                "-D", f"SDKCONFIG_DEFAULTS={root / 'sdkconfig.defaults'};{extra}", "build"], check=True)
print(f"\nOK: {build / 'projeto_keyboard.bin'}")

#!/usr/bin/env python3
"""Testes de host (C++17 + cJSON do ESP-IDF): protocolo da base AI Micro e protocolo sm.*."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--idf-path", type=Path, default=Path(os.environ.get("IDF_PATH", ".")))
parser.add_argument("--compiler", default="g++")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
cjson = args.idf_path / "components/json/cJSON"
if not (cjson / "cJSON.c").is_file():
    parser.error("需要 --idf-path 指向 ESP-IDF 5.5.4")
with tempfile.TemporaryDirectory(prefix="ai-micro-basic-test-") as tmp:
    binary = Path(tmp) / ("core.exe" if os.name == "nt" else "core")
    subprocess.run([args.compiler, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-I", str(root / "main"), "-I", str(cjson),
                    str(root / "tests/core_test.cpp"), str(root / "main/protocol/protocol.cpp"), str(cjson / "cJSON.c"), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
    sm = Path(tmp) / ("sm.exe" if os.name == "nt" else "sm")
    subprocess.run([args.compiler, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-I", str(root / "main"), "-I", str(cjson),
                    str(root / "tests/sm_test.cpp"), str(root / "main/app/sm_protocol.cpp"), str(cjson / "cJSON.c"), "-o", str(sm)], check=True)
    subprocess.run([str(sm)], check=True)
    keymap = Path(tmp) / ("keymap.exe" if os.name == "nt" else "keymap")
    subprocess.run([args.compiler, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-I", str(root / "main"),
                    str(root / "tests/keymap_test.cpp"), str(root / "main/app/agent_keymap.cpp"), "-o", str(keymap)], check=True)
    subprocess.run([str(keymap)], check=True)

#!/usr/bin/env python3
"""Testes de host (C++17 + cJSON do ESP-IDF): protocolo da base AI Micro e protocolo pk.*."""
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
    pk = Path(tmp) / ("pk.exe" if os.name == "nt" else "pk")
    subprocess.run([args.compiler, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-I", str(root / "main"), "-I", str(cjson),
                    str(root / "tests/pk_test.cpp"), str(root / "main/app/pk_protocol.cpp"), str(cjson / "cJSON.c"), "-o", str(pk)], check=True)
    subprocess.run([str(pk)], check=True)

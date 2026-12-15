#!/usr/bin/env python3
"""Checks the files and the chip identity, backs up the whole flash, then writes fixed offsets; never erases the chip."""
import argparse
import hashlib
from pathlib import Path
import re
import subprocess
import sys
import esptool
from datetime import datetime
import checksum_manifest

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--port", required=True, help="ROM download port")
parser.add_argument("--expected-mac", required=True, help="base_mac from STATUS, or the confirmed chip MAC of this unit")
parser.add_argument("--build-dir", type=Path, required=True, help="IDF build directory or a directory of prebuilt files such as dist")
parser.add_argument("--backup-dir", type=Path, required=True, help="private device backup directory; do not upload it")
args = parser.parse_args()
expected = args.expected_mac.replace(":", "").replace("-", "").upper()
if not re.fullmatch(r"[0-9A-F]{12}", expected):
    parser.error("invalid --expected-mac format")
build = args.build_dir.resolve()
paths = [(0, "bootloader/bootloader.bin"), (0x8000, "partition_table/partition-table.bin"),
         (0xF000, "ota_data_initial.bin"), (0x20000, "projeto_keyboard.bin")]
limits = [0x8000, 0x1000, 0x2000, 0x200000]
for (_, name), maximum in zip(paths, limits):
    file = build / name
    if not file.is_file() or not 0 < file.stat().st_size <= maximum:
        parser.error(f"file missing or out of bounds: {name}")
try:
    verified = checksum_manifest.verify(build, [name for _, name in paths])
except checksum_manifest.ManifestError as error:
    parser.error(f"integrity check failed, nothing was written: {error}")
if verified:
    print(f"{checksum_manifest.MANIFEST} verified.", flush=True)
else:
    print(f"WARNING: no {checksum_manifest.MANIFEST} in {build}; flashing without an integrity check.", flush=True)
command = [sys.executable, "-m", "esptool", "--chip", "esp32s3", "--port", args.port,
           "--baud", "460800", "--before", "no_reset", "--after", "no_reset"]
esp = esptool.detect_chip(args.port, 115200, connect_mode="no_reset")
if bytes(esp.read_mac()).hex().upper() != expected:
    esp._port.close()
    raise SystemExit("chip MAC does not match --expected-mac; nothing was written")
backup = args.backup_dir.resolve() / f"{datetime.now():%Y%m%d-%H%M%S}-{expected}"
backup.mkdir(parents=True, exist_ok=False)
esp = esp.run_stub()
esp.change_baud(460800)
# Read the backup in small packets and check every 64 KiB against the chip's digest.
esp.FLASH_SECTOR_SIZE = 1024
try:
    with (backup / "flash.bin").open("wb") as output:
        for offset in range(0, 0x1000000, 0x10000):
            block = esp.read_flash(offset, 0x10000)
            if len(block) != 0x10000 or hashlib.md5(block).hexdigest() != esp.flash_md5sum(offset, len(block)).lower():
                raise RuntimeError("device backup verification failed; nothing was written")
            output.write(block)
            output.flush()
            if offset % 0x100000 == 0:
                print(f"backup {offset // 0x100000}/16 MiB", flush=True)
finally:
    esp._port.close()
data = (backup / "flash.bin").read_bytes()
if len(data) != 0x1000000:
    raise SystemExit("backup has the wrong length; nothing was written")
(backup / "sha256.txt").write_text(hashlib.sha256(data).hexdigest() + "  flash.bin\n", encoding="utf-8")
flash_args = [str(item) for address, name in paths for item in (hex(address), build / name)]
subprocess.run(command + ["write_flash", "--flash_mode", "dio", "--flash_freq", "80m", "--flash_size", "16MB"] + flash_args, check=True)
subprocess.run(command + ["verify_flash"] + flash_args, check=True)
# Only a full reset clears the ROM's force-download bit: watchdog reset over native USB.
reset = command.copy()
reset[reset.index("--after") + 1] = "watchdog_reset"
subprocess.run(reset + ["read_mac"], check=True)
print("Write and chip verification done. Confirm the boot with the version reported by STATUS; backup saved in:", backup)

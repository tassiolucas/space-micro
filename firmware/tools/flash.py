#!/usr/bin/env python3
"""校验芯片身份、备份完整 Flash 后，按固定地址安装示例；不执行整片擦除。"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import esptool
from datetime import datetime

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--port", required=True, help="ROM 下载端口")
parser.add_argument("--expected-mac", required=True, help="STATUS 的 base_mac 或机身对应的已确认芯片 MAC")
parser.add_argument("--build-dir", type=Path, required=True, help="IDF build 目录或解压后的示例目录")
parser.add_argument("--backup-dir", type=Path, required=True, help="设备私有备份目录，请勿上传")
args = parser.parse_args()
expected = args.expected_mac.replace(":", "").replace("-", "").upper()
if not re.fullmatch(r"[0-9A-F]{12}", expected):
    parser.error("expected-mac 格式无效")
build = args.build_dir.resolve()
paths = [(0, "bootloader/bootloader.bin"), (0x8000, "partition_table/partition-table.bin"),
         (0xF000, "ota_data_initial.bin"), (0x20000, "projeto_keyboard.bin")]
limits = [0x8000, 0x1000, 0x2000, 0x200000]
for (_, name), maximum in zip(paths, limits):
    file = build / name
    if not file.is_file() or not 0 < file.stat().st_size <= maximum:
        parser.error(f"文件缺失或越界: {name}")
manifest = build / "SHA256SUMS.json"
if manifest.is_file():
    hashes = json.loads(manifest.read_text(encoding="utf-8"))
    for _, name in paths:
        if hashlib.sha256((build / name).read_bytes()).hexdigest() != hashes.get(name):
            parser.error(f"文件校验失败: {name}")
command = [sys.executable, "-m", "esptool", "--chip", "esp32s3", "--port", args.port,
           "--baud", "460800", "--before", "no_reset", "--after", "no_reset"]
esp = esptool.detect_chip(args.port, 115200, connect_mode="no_reset")
if bytes(esp.read_mac()).hex().upper() != expected:
    esp._port.close()
    raise SystemExit("备份前芯片身份变化，未写入")
backup = args.backup_dir.resolve() / f"{datetime.now():%Y%m%d-%H%M%S}-{expected}"
backup.mkdir(parents=True, exist_ok=False)
esp = esp.run_stub()
esp.change_baud(460800)
# 用较小的接收包读取备份，每 64 KiB 与芯片摘要核对。
esp.FLASH_SECTOR_SIZE = 1024
try:
    with (backup / "flash.bin").open("wb") as output:
        for offset in range(0, 0x1000000, 0x10000):
            block = esp.read_flash(offset, 0x10000)
            if len(block) != 0x10000 or hashlib.md5(block).hexdigest() != esp.flash_md5sum(offset, len(block)).lower():
                raise RuntimeError("设备备份校验失败，未写入")
            output.write(block)
            output.flush()
            if offset % 0x100000 == 0:
                print(f"备份 {offset // 0x100000}/16 MiB", flush=True)
finally:
    esp._port.close()
data = (backup / "flash.bin").read_bytes()
if len(data) != 0x1000000:
    raise SystemExit("备份长度不正确，未写入")
(backup / "sha256.txt").write_text(hashlib.sha256(data).hexdigest() + "  flash.bin\n", encoding="utf-8")
flash_args = [str(item) for address, name in paths for item in (hex(address), build / name)]
subprocess.run(command + ["write_flash", "--flash_mode", "dio", "--flash_freq", "80m", "--flash_size", "16MB"] + flash_args, check=True)
subprocess.run(command + ["verify_flash"] + flash_args, check=True)
# ROM 的强制下载位需由完整复位清除；原生 USB watchdog-reset。
reset = command.copy()
reset[reset.index("--after") + 1] = "watchdog_reset"
subprocess.run(reset + ["read_mac"], check=True)
print("写入与芯片校验完成。请以 STATUS 实际返回的版本确认启动；备份保存在:", backup)

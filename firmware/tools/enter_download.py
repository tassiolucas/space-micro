#!/usr/bin/env python3
"""让仍正常运行的 AI Micro 应用进入 ROM 下载模式；不会写入 Flash。"""
import argparse
import time
import serial
from serial.tools import list_ports

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--port", required=True)
args = parser.parse_args()
ports = {p.device: p for p in list_ports.comports()}
port = ports.get(args.port)
if not port or (port.vid, port.pid) != (0x303A, 0x8360):
    parser.error("所选端口不是 AI Micro 应用端口 (303A:8360)")
try:
    with serial.Serial(args.port, 1200, timeout=0.5):
        time.sleep(0.15)
except serial.SerialException:
    # 设置波特率后设备可能立即断开；以新 ROM 枚举为准。
    pass
rom = []
for _ in range(40):
    time.sleep(0.5)
    rom = [p.device for p in list_ports.comports() if (p.vid, p.pid) == (0x303A, 0x1001)]
    if rom:
        break
if not rom:
    raise SystemExit("未找到 ROM 端口。检查占用与连接；仅有 CDC 并不能保证保留下载入口。")
print("ROM ports: " + ", ".join(rom))

#!/usr/bin/env python3
"""Puts a running AI Micro application into ROM download mode; never writes to flash."""
import argparse
import time

# Factory / Codex compat identity and Projeto Keyboard identity.
APP_IDS = {(0x303A, 0x8360), (0x303A, 0x8362)}
ROM_ID = (0x303A, 0x1001)


def is_app_port(ports, device):
    return any(p.device == device and (p.vid, p.pid) in APP_IDS for p in ports)


def rom_ports(ports):
    return [p.device for p in ports if (p.vid, p.pid) == ROM_ID]


def touch_1200_baud(device, open_serial, serial_error, sleep=time.sleep):
    try:
        with open_serial(device, 1200, timeout=0.5):
            sleep(0.15)
    except serial_error:
        # The device may drop as soon as the baud rate is set; the new ROM enumeration is what counts.
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", required=True, help="serial port of the running application")
    args = parser.parse_args()
    import serial
    from serial.tools import list_ports

    if not is_app_port(list_ports.comports(), args.port):
        parser.error("the selected port is not an AI Micro application port (303A:8360 or 303A:8362)")
    touch_1200_baud(args.port, serial.Serial, serial.SerialException)
    rom = []
    for _ in range(40):
        time.sleep(0.5)
        rom = rom_ports(list_ports.comports())
        if rom:
            break
    if not rom:
        raise SystemExit("ROM port not found. Check that the port is free and the cable connected; "
                         "a CDC port alone does not guarantee that the download entry point is available.")
    print("ROM ports: " + ", ".join(rom))


if __name__ == "__main__":
    main()

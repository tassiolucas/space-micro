#!/usr/bin/env python3
"""Ferramenta de teste do Projeto Keyboard (Windows, macOS ou Linux).

Fala com o canal HID vendor do firmware (report 6), igual ao app do Mac.

  pip install hidapi
  python tools/pk_cli.py list               # aparelhos encontrados
  python tools/pk_cli.py monitor            # liga o "modo app" e mostra teclas/knob/joystick
  python tools/pk_cli.py demo               # pisca os LEDs dos 6 agentes e o anel
  python tools/pk_cli.py beep               # bipe curto
  python tools/pk_cli.py status             # device.status completo

Sem o app (ou este script) mandando pk.hello, o teclado volta ao modo plug and play em ~3 s.
"""
import argparse
import json
import sys
import time

try:
    import hid
except ImportError:
    sys.exit("Instale a dependência: pip install hidapi")

VID = 0x303A
PIDS = (0x8362, 0x8360)  # Projeto Keyboard, identidade de compatibilidade
REPORT_ID, REPORT_SIZE, FRAGMENT = 6, 63, 61


def find():
    out = []
    for d in hid.enumerate(VID, 0):
        if d["product_id"] in PIDS and d.get("usage_page", 0xFF00) == 0xFF00:
            out.append(d)
    return out


class Device:
    def __init__(self, info):
        self.h = hid.device()
        self.h.open_path(info["path"])
        self.h.set_nonblocking(True)
        self.buf = b""
        self.next_id = 1

    def send(self, obj):
        wire = (json.dumps(obj, separators=(",", ":")) + "\n").encode()
        for i in range(0, len(wire), FRAGMENT):
            part = wire[i:i + FRAGMENT]
            report = bytes([REPORT_ID, 2, len(part)]) + part
            self.h.write(report + bytes(REPORT_SIZE + 1 - len(report)))

    def request(self, method, params=None):
        msg = {"method": method, "id": self.next_id}
        self.next_id += 1
        if params is not None:
            msg["params"] = params
        self.send(msg)

    def notify(self, method, params):
        self.send({"method": method, "params": params})

    def poll(self):
        msgs = []
        while True:
            data = self.h.read(REPORT_SIZE + 1)
            if not data:
                return msgs
            data = bytes(data)
            if len(data) == REPORT_SIZE + 1 and data[0] == REPORT_ID:
                data = data[1:]
            if len(data) < 2 or data[0] != 2:
                continue
            self.buf += data[2:2 + data[1]]
            while b"\n" in self.buf:
                line, self.buf = self.buf.split(b"\n", 1)
                try:
                    msgs.append(json.loads(line))
                except ValueError:
                    pass


def open_first():
    devices = find()
    if not devices:
        sys.exit("Teclado não encontrado (VID 303A, PID 8362/8360). Está com o firmware do Projeto Keyboard?")
    return Device(devices[0])


def cmd_list(_):
    for d in find():
        print(f"{d['product_string']!r} pid=0x{d['product_id']:04X} usage_page=0x{d.get('usage_page', 0):04X} path={d['path']!r}")


def cmd_monitor(_):
    dev = open_first()
    names = ["AG1", "AG2", "AG3", "AG4", "AG5", "AG6", "⚡", "✓", "⊗", "↗", "🎤", "✎", "☺"]
    print("Modo app ligado. Mexa no teclado (Ctrl+C para sair).")
    last = 0
    while True:
        if time.time() - last > 1:
            dev.request("pk.hello", {"app": "pk_cli"})
            last = time.time()
        for m in dev.poll():
            p = m.get("params", {})
            if m.get("method") == "pk.in":
                t = p.get("t")
                if t == "key":
                    print(f"tecla {names[p['i']]:>3} {'↓' if p['d'] else '↑'}")
                elif t == "enc":
                    print(f"knob {'horário' if p['v'] > 0 else 'anti-horário'} ({p['v']:+d})")
                else:
                    print(f"{t} {p}")
            elif "result" in m and isinstance(m["result"], dict) and "firmware" in m["result"]:
                pass  # resposta do heartbeat
            else:
                print("<-", m)
        time.sleep(0.01)


def cmd_demo(_):
    dev = open_first()
    colors = [0xEF4444, 0xF59E0B, 0x22C55E, 0x06B6D4, 0x3B82F6, 0x8B5CF6]
    for step in range(12):
        dev.request("pk.hello", {"app": "pk_cli"})
        agents = [{"c": colors[(i + step) % 6], "b": 0.3, "e": 1} for i in range(6)]
        dev.notify("pk.lights", {"agents": agents, "commands": {"c": 0xFFFFFF, "b": 0.05}})
        dev.notify("pk.ring", {"level": step % 5 + 1, "count": 5, "c": colors[step % 6], "ms": 800})
        time.sleep(0.4)
        dev.poll()
    print("ok")


def cmd_beep(_):
    dev = open_first()
    dev.request("pk.beep", {"hz": 2200, "ms": 120})
    time.sleep(0.2)
    print(dev.poll())


def cmd_status(_):
    dev = open_first()
    dev.request("device.status")
    deadline = time.time() + 2
    while time.time() < deadline:
        for m in dev.poll():
            if "result" in m:
                print(json.dumps(m["result"], indent=2, ensure_ascii=False))
                return
        time.sleep(0.02)
    print("sem resposta")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("list", "monitor", "demo", "beep", "status"):
        sub.add_parser(name)
    args = ap.parse_args()
    {"list": cmd_list, "monitor": cmd_monitor, "demo": cmd_demo, "beep": cmd_beep, "status": cmd_status}[args.cmd](args)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass

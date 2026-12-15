#!/usr/bin/env python3
"""Host tests for the flashing tools' pure logic (stdlib only, no hardware)."""
import hashlib
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "tools"))

import checksum_manifest  # noqa: E402
import enter_download  # noqa: E402

FILES = ["bootloader/bootloader.bin", "projeto_keyboard.bin"]


def sha(data):
    return hashlib.sha256(data).hexdigest()


class ChecksumManifestTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.build = Path(tmp.name)
        for name in FILES:
            (self.build / name).parent.mkdir(parents=True, exist_ok=True)
            (self.build / name).write_bytes(name.encode())
        self.lines = [f"{sha(name.encode())}  {name}" for name in FILES]

    def write(self, lines, newline="\n", encoding="utf-8"):
        text = "".join(line + newline for line in lines)
        (self.build / "SHA256SUMS").write_bytes(text.encode(encoding))

    def assert_rejected(self, message):
        with self.assertRaisesRegex(checksum_manifest.ManifestError, message):
            checksum_manifest.verify(self.build, FILES)

    def test_matching_manifest_is_verified(self):
        self.write(self.lines)
        self.assertTrue(checksum_manifest.verify(self.build, FILES))

    def test_accepts_crlf_bom_binary_marker_uppercase_and_extra_entries(self):
        lines = [f"{sha(name.encode()).upper()} *{name}" for name in FILES]
        self.write(lines + ["", f"{sha(b'x')}  other.bin"], newline="\r\n", encoding="utf-8-sig")
        self.assertTrue(checksum_manifest.verify(self.build, FILES))

    def test_absent_manifest_is_reported_as_not_verified(self):
        self.assertFalse(checksum_manifest.verify(self.build, FILES))

    def test_changed_file_is_rejected(self):
        self.write(self.lines)
        (self.build / FILES[1]).write_bytes(b"tampered")
        self.assert_rejected("mismatch: projeto_keyboard.bin")

    def test_missing_entry_is_rejected(self):
        self.write(self.lines[:1])
        self.assert_rejected("no entry for projeto_keyboard.bin")

    def test_empty_manifest_is_rejected(self):
        self.write([])
        self.assert_rejected("no entry for")

    def test_malformed_line_is_rejected(self):
        for bad in ["not-a-hash  projeto_keyboard.bin", sha(b"x"), "abc123  projeto_keyboard.bin"]:
            with self.subTest(bad=bad):
                self.write(self.lines + [bad])
                self.assert_rejected("line 3")

    def test_conflicting_duplicate_is_rejected(self):
        self.write(self.lines + [f"{sha(b'x')}  {FILES[0]}"])
        self.assert_rejected("line 3")

    def test_undecodable_manifest_is_rejected(self):
        (self.build / "SHA256SUMS").write_bytes(b"\xff\xfe\x00")
        self.assert_rejected("UTF-8")

    def test_shipped_dist_matches_its_manifest(self):
        names = ["bootloader/bootloader.bin", "partition_table/partition-table.bin",
                 "ota_data_initial.bin", "projeto_keyboard.bin"]
        self.assertTrue(checksum_manifest.verify(root / "dist", names))


class SerialError(Exception):
    pass


def port(device, vid, pid):
    return SimpleNamespace(device=device, vid=vid, pid=pid)


class EnterDownloadTest(unittest.TestCase):
    def test_accepts_factory_compat_and_project_identities(self):
        for pid in (0x8360, 0x8362):
            with self.subTest(pid=hex(pid)):
                self.assertTrue(enter_download.is_app_port([port("COM27", 0x303A, pid)], "COM27"))

    def test_rejects_other_devices_and_unknown_ports(self):
        ports = [port("COM1", None, None), port("COM28", 0x303A, 0x1001), port("COM3", 0x1234, 0x8362)]
        for device in ("COM1", "COM28", "COM3", "COM99"):
            with self.subTest(device=device):
                self.assertFalse(enter_download.is_app_port(ports, device))

    def test_rom_ports_lists_only_rom_devices(self):
        ports = [port("COM27", 0x303A, 0x8362), port("COM28", 0x303A, 0x1001)]
        self.assertEqual(enter_download.rom_ports(ports), ["COM28"])

    def test_touch_opens_at_1200_baud(self):
        calls = []

        class FakeSerial:
            def __init__(self, *args, **kwargs):
                calls.append((args, kwargs))

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                calls.append("closed")

        enter_download.touch_1200_baud("COM27", FakeSerial, SerialError, sleep=lambda _: None)
        self.assertEqual(calls, [(("COM27", 1200), {"timeout": 0.5}), "closed"])

    def test_touch_tolerates_the_device_dropping_on_open(self):
        def dropped(*_args, **_kwargs):
            raise SerialError("device disconnected")

        enter_download.touch_1200_baud("COM27", dropped, SerialError, sleep=lambda _: None)

    def test_touch_does_not_hide_other_errors(self):
        def broken(*_args, **_kwargs):
            raise ValueError("bug")

        with self.assertRaises(ValueError):
            enter_download.touch_1200_baud("COM27", broken, SerialError, sleep=lambda _: None)


if __name__ == "__main__":
    unittest.main()

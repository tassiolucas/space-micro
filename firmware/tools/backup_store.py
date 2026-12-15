"""Lookup and bookkeeping of full-flash backups on the host (no hardware access)."""
import hashlib
from pathlib import Path
import re
import shutil

FLASH_SIZE = 0x1000000
IMAGE = "flash.bin"
DIGEST = "sha256.txt"
_FOLDER = re.compile(r"\d{8}-\d{6}-([0-9A-F]{12})")
_DIGEST_LINE = re.compile(r"([0-9a-fA-F]{64})[ \t]+\*?" + re.escape(IMAGE))


def is_verified(folder):
    """True when flash.bin is exactly 16 MiB and matches the hash recorded in sha256.txt."""
    image, digest = Path(folder) / IMAGE, Path(folder) / DIGEST
    try:
        if not image.is_file() or image.stat().st_size != FLASH_SIZE or not digest.is_file():
            return False
        match = _DIGEST_LINE.fullmatch(digest.read_text(encoding="utf-8-sig").strip())
        if not match:
            return False
        hasher = hashlib.sha256()
        with image.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1 << 20), b""):
                hasher.update(chunk)
    except (OSError, UnicodeDecodeError):
        return False
    return hasher.hexdigest() == match.group(1).lower()


def find_verified(backup_dir, mac):
    """Newest verified backup folder of this MAC (12 uppercase hex digits), or None."""
    root = Path(backup_dir)
    if not root.is_dir():
        return None
    folders = sorted((f for f in root.iterdir() if f.is_dir()), key=lambda f: f.name, reverse=True)
    for folder in folders:
        match = _FOLDER.fullmatch(folder.name)
        if match and match.group(1) == mac and is_verified(folder):
            return folder
    return None


def choose(backup_dir, mac, force):
    """Existing verified backup to rely on, or None when a new one must be made."""
    return None if force else find_verified(backup_dir, mac)


def partial_path(final):
    """Temporary folder name; it never matches the backup folder pattern."""
    final = Path(final)
    return final.with_name(final.name + ".partial")


def discard(folder):
    shutil.rmtree(folder, ignore_errors=True)

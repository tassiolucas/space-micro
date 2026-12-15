"""Verification of a build directory against its SHA256SUMS manifest (no hardware access)."""
import hashlib
from pathlib import Path
import re

MANIFEST = "SHA256SUMS"
_LINE = re.compile(r"([0-9a-fA-F]{64})[ \t]+\*?(\S.*)")


class ManifestError(Exception):
    """The manifest is unreadable or does not vouch for the files about to be flashed."""


def parse(text):
    """Maps relative path to lowercase hash from `<hash>  <relative path>` lines."""
    hashes = {}
    for number, line in enumerate(text.splitlines(), 1):
        if not line.strip():
            continue
        match = _LINE.fullmatch(line.rstrip())
        if not match:
            raise ManifestError(f"{MANIFEST} line {number} is malformed")
        digest, name = match.group(1).lower(), match.group(2)
        if hashes.setdefault(name, digest) != digest:
            raise ManifestError(f"{MANIFEST} line {number} conflicts with an earlier entry for {name}")
    return hashes


def verify(build_dir, names):
    """Returns False when there is no manifest, True when every name matches it, else raises."""
    manifest = Path(build_dir) / MANIFEST
    if not manifest.is_file():
        return False
    try:
        hashes = parse(manifest.read_text(encoding="utf-8-sig"))
    except UnicodeDecodeError:
        raise ManifestError(f"{MANIFEST} is not UTF-8 text") from None
    for name in names:
        if name not in hashes:
            raise ManifestError(f"{MANIFEST} has no entry for {name}")
        if hashlib.sha256((Path(build_dir) / name).read_bytes()).hexdigest() != hashes[name]:
            raise ManifestError(f"checksum mismatch: {name}")
    return True

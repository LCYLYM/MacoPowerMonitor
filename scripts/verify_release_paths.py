"""Reject local paths in release files, including the Mach-O string table."""

from pathlib import Path
import sys
import unicodedata
from zipfile import ZipFile


def verify(label, data):
    # 'strings' can miss paths containing non-ASCII directory names.
    for prefix in ("/Users/", "/var/folders/", str(Path(__file__).resolve().parents[1]) + "/"):
        for form in ("NFC", "NFD"):
            text = unicodedata.normalize(form, prefix)
            for encoding in ("utf-8", "utf-16le", "utf-16be"):
                if text.encode(encoding) in data:
                    sys.exit(f"Local path detected in {label}")


def check(path):
    if path.is_symlink():
        verify(path.name, bytes(path.readlink()))
    elif path.is_dir():
        for child in path.iterdir():
            check(child)
    elif path.suffix == ".zip":
        with ZipFile(path) as archive:
            for entry in archive.infolist():
                verify("ZIP entry name", entry.filename.encode())
                verify(entry.filename, archive.read(entry))
    elif path.is_file():
        verify(path.name, path.read_bytes())
    else:
        sys.exit(f"Missing release file: {path.name}")


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        check(Path(arg))

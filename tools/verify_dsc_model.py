#!/usr/bin/env python3
"""Verify the checked-in DSC model and its reference answers against their lock file."""

from __future__ import annotations

import json
from pathlib import Path

from verify_maia_model import sha256

ROOT = Path(__file__).resolve().parent.parent
LOCK = ROOT / "tools" / "dsc_model.lock.json"


def main() -> int:
    manifest = json.loads(LOCK.read_text(encoding="utf-8"))
    entries = [manifest["model"], manifest["answers"]]
    failures: list[str] = []

    for entry in entries:
        path = ROOT / entry["path"]
        if not path.is_file():
            failures.append(f"missing: {entry['path']}")
            continue
        size = path.stat().st_size
        if size != entry["bytes"]:
            failures.append(
                f"size mismatch: {entry['path']} ({size}, expected {entry['bytes']})"
            )
        if sha256(path) != entry["sha256"]:
            failures.append(f"checksum mismatch: {entry['path']}")

    if failures:
        print("DSC asset verification failed:")
        for failure in failures:
            print(f"  - {failure}")
        return 1

    print(f"DSC assets verified ({len(entries)} files).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""JSON command bridge used by the native menu-bar app."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "toppingctl_upstream"))

from dx5_backend import DX5Backend


def main() -> None:
    mock = os.environ.get("TOPPING_MOCK") == "1"
    backend = DX5Backend(mock=mock)
    command = sys.argv[1]
    if command == "read":
        volume, muted = backend.read()
    elif command == "set-volume":
        volume, muted = backend.set_volume(float(sys.argv[2]))
    elif command == "step-volume":
        directions = sys.argv[2:]
        db_per_tap = None
        if directions[:1] == ["--db-per-tap"]:
            db_per_tap = float(directions[1])
            directions = directions[2:]
        volume, muted = backend.step_volume(*directions, db_per_tap=db_per_tap)
    elif command == "set-mute":
        current = float(sys.argv[3]) if len(sys.argv) > 3 else None
        volume, muted = backend.set_mute(sys.argv[2] == "1", current)
    else:
        raise ValueError(f"unknown command: {command}")
    print(json.dumps({"volume": volume, "muted": muted}))


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(str(exc), file=sys.stderr)
        raise SystemExit(1)


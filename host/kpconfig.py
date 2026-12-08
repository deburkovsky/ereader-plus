"""Личные настройки из config.env (в git не попадает; образец — config.example.env).
Значения уже заданные в окружении не перезаписываются."""
from __future__ import annotations

import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def load() -> None:
    f = ROOT / "config.env"
    if not f.exists():
        return
    for line in f.read_text(errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        v = v.split(" #", 1)[0].strip().strip('"').strip("'")
        os.environ.setdefault(k.strip(), os.path.expanduser(v))


def get(key: str, default: str = "") -> str:
    load()
    return os.environ.get(key, default)

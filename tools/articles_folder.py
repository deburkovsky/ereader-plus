#!/usr/bin/env python3
"""Плитки папки «Статьи» для библиотеки Boox в трёх стилях: веер, выдвинутый ящик, журнальный лоток.

    python3 tools/articles_folder.py [--push]

Берёт статьи, которые лежат на Boox в /sdcard/Books/Статьи (если Boox недоступен — все из output/articles),
их обложки (output/articles/*.jpg или из самого epub), рисует 3 PNG размером с плитку библиотеки
(299x446, как обложки книг на экране 1072x1448) -> output/boox/folder/ ; --push кладёт их на Boox
как скрытые файлы .kp-folder-<стиль>.png в папку «Статьи». Стиль выбирается на Boox долгим нажатием на папку.
"""
from __future__ import annotations

import io
import re
import subprocess
import sys
import zipfile
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import article  # noqa: E402
from boox_folder_mock import TILE, f, fit  # noqa: E402
from boox_folder_mock2 import base, card, drop, ribbon  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
ART = ROOT / "output" / "articles"
OUT = ROOT / "output" / "boox" / "folder"
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "host"))
import kpconfig  # noqa: E402
BOOX = kpconfig.get("BOOX_ADB")      # config.env; пусто — первое подключённое устройство


def adb(*args: str) -> list[str]:
    """Команда adb для Boox: по Wi-Fi-адресу из config.env или единственное подключённое устройство."""
    if BOOX and ":" in BOOX:
        return ["adb"] + (["-s", BOOX] if BOOX else []) + list(args)
REMOTE = "/sdcard/Books/Статьи"
SW, SH = 1072, 1448


def plural(n: int) -> str:
    if n % 10 == 1 and n % 100 != 11:
        return "лонгрид"
    if 2 <= n % 10 <= 4 and not 12 <= n % 100 <= 14:
        return "лонгрида"
    return "лонгридов"


def boox_list() -> list[str] | None:
    r = subprocess.run(adb("shell", "ls", REMOTE), capture_output=True, text=True, timeout=20)
    if r.returncode != 0:
        return None
    return sorted(l.strip() for l in r.stdout.splitlines() if l.strip().endswith(".epub"))


def epub_cover(p: Path) -> Image.Image | None:
    try:
        with zipfile.ZipFile(p) as z:
            names = [n for n in z.namelist() if re.search(r"cover.*\.(jpe?g|png)$|file0\.(jpe?g|png)$", n, re.I)]
            if names:
                return Image.open(io.BytesIO(z.read(names[0]))).convert("L")
    except Exception:
        pass
    return None


def blank_sheet() -> Image.Image:
    """Пустой лист «под» статьёй, чтобы стопка не выглядела одной книгой, пока статей мало."""
    im = Image.new("L", (1600, 2400), 248)
    d = ImageDraw.Draw(im)
    for k in range(14):
        y = 300 + k * 130
        d.rectangle((140, y, 1460 - (k % 3) * 180, y + 34), fill=215)
    return im


def collect() -> tuple[list[Image.Image], int, int]:
    names = boox_list()
    epubs = [ART / n for n in names] if names is not None else sorted(ART.glob("*.epub"))
    epubs.sort(key=lambda p: p.stat().st_mtime if p.exists() else 0, reverse=True)   # свежие сверху
    covers, minutes = [], 0
    for e in epubs:
        jpg = e.with_suffix(".jpg")
        im = Image.open(jpg).convert("L") if jpg.exists() else (epub_cover(e) if e.exists() else None)
        if im is not None:
            covers.append(im)
        md = e.with_suffix(".md")
        if md.exists():
            minutes += article.parse(md.read_text(errors="replace"))["minutes"]
    return covers, len(epubs), minutes


def padded(cv: list[Image.Image], k: int = 3) -> list[Image.Image]:
    return (cv + [blank_sheet() for _ in range(k)])[:k] if cv else [blank_sheet() for _ in range(k)]


# ---------- стили (рисуют в TILE на белом холсте размера экрана) ----------

def fan(im, cv, n, minutes):
    x0, y0, x1, y1 = TILE
    h = y1 - y0 - 110                     # с запасом: повёрнутые листы не должны вылезать за плитку
    w = int(h / 1.5)
    bx, by = x0 + (x1 - x0 - w) // 2, y0 + 35
    c = padded(cv)
    for img, ang, dx in [(c[2], 7, 22), (c[1], -5, -18), (c[0], 0, 0)]:
        card(im, img, (bx + dx, by, bx + dx + w, by + h), outline=3, rot=ang)
    d = ImageDraw.Draw(im)
    cx, cy = x1 - 30, y0 + 30
    d.ellipse((cx - 30, cy - 30, cx + 30, cy + 30), fill=0)
    ft = f("Inter-Bold.ttf", 30)
    d.text((cx - d.textlength(str(n), font=ft) / 2, cy - 19), str(n), font=ft, fill=255)


def drawer(im, cv, n, minutes):
    d = base(im)
    x0, y0, x1, y1 = TILE
    top_y, mid_y = y0 + 120, y0 + 300
    d.polygon([(x0 + 50, top_y), (x1 - 50, top_y), (x1 - 18, mid_y), (x0 + 18, mid_y)], fill=90, outline=0)
    for i, c in enumerate(reversed(padded(cv))):          # свежая статья — передняя карточка
        w = x1 - x0 - 110 + i * 14
        cx, cy = (x0 + x1) // 2 - w // 2, y0 + 40 + i * 45
        im.paste(fit(c, w, int(w * 1.5)).crop((0, 0, w, 150)), (cx, cy))
        ImageDraw.Draw(im).rectangle((cx, cy, cx + w, cy + 150), outline=0, width=2)
    d = ImageDraw.Draw(im)
    fy = mid_y
    d.rectangle((x0 + 18, fy, x1 - 18, y1 - 20), fill=60, outline=0, width=3)
    lx0, ly0, lx1, ly1 = x0 + 70, fy + 30, x1 - 70, fy + 86
    d.rectangle((lx0 - 5, ly0 - 5, lx1 + 5, ly1 + 5), fill=170, outline=0, width=2)
    d.rectangle((lx0, ly0, lx1, ly1), fill=250)
    ft = f("Inter-Bold.ttf", 30)
    d.text(((lx0 + lx1) / 2 - d.textlength("СТАТЬИ", font=ft) / 2, ly0 + 10), "СТАТЬИ", font=ft, fill=0)
    hx = (x0 + x1) // 2
    d.rounded_rectangle((hx - 40, fy + 104, hx + 40, fy + 122), radius=9, fill=200, outline=0, width=2)
    ribbon(d, n)


def tray(im, cv, n, minutes):
    from PIL import ImageFilter
    d = base(im)
    x0, y0, x1, y1 = TILE
    w = int((x1 - x0) * 0.62)
    h = int(w * 1.5)
    c = padded(cv)
    for i, img in enumerate(reversed(c)):
        k = 2 - i
        bx, by = x0 + 30 + k * 26, y0 + 24 + k * 16
        card(im, img, (bx, by, bx + w, by + h))
    ty = y0 + 250
    poly = [(x0 + 16, ty + 60), (x1 - 16, ty - 10), (x1 - 16, y1 - 16), (x0 + 16, y1 - 16)]
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).polygon([(p[0] + 4, p[1] - 6) for p in poly], fill=60)
    im.paste(0, (0, 0), m.filter(ImageFilter.GaussianBlur(6)))
    d = ImageDraw.Draw(im)
    d.polygon(poly, fill=45, outline=0)
    ft, fs = f("Inter-Bold.ttf", 34), f("Inter-Regular.ttf", 21)
    d.text((x0 + 40, y1 - 120), "СТАТЬИ", font=ft, fill=245)
    sub = f"{n} {plural(n)}" + (f" · ≈ {minutes} мин" if minutes else "")
    d.text((x0 + 42, y1 - 74), sub, font=fs, fill=200)


STYLES = {"fan": fan, "drawer": drawer, "tray": tray}


def render() -> list[Path]:
    cv, n, minutes = collect()
    OUT.mkdir(parents=True, exist_ok=True)
    out = []
    for name, fn in STYLES.items():
        im = Image.new("L", (SW, SH), 255)
        fn(im, cv, n, minutes)
        p = OUT / f".kp-folder-{name}.png"
        im.crop(TILE).save(p)
        out.append(p)
    print(f"плитки папки: {n} {plural(n)}, ≈{minutes} мин -> {OUT}")
    return out


def push(files: list[Path]) -> None:
    for p in files:
        subprocess.run(adb("push", str(p), f"{REMOTE}/{p.name}"), check=True, capture_output=True)
    print(f"на Boox: {REMOTE}/.kp-folder-*.png")


if __name__ == "__main__":
    files = render()
    if "--push" in sys.argv:
        push(files)

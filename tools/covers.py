#!/usr/bin/env python3
"""Обложки для экрана сна: миниатюры Kindle (JPEG) -> серые PNG 303x451 в kindleplus/covers.
   eips на Kindle рисует PNG, а FBInk из KOReader картинки не умеет.
   python3 tools/covers.py /Volumes/Kindle"""
import sys
from pathlib import Path
from PIL import Image, ImageOps

root = Path(sys.argv[1])
src, dst = root / "system" / "thumbnails", root / "kindleplus" / "covers"
dst.mkdir(parents=True, exist_ok=True)
W, H = 303, 451
made = 0
for jpg in src.glob("thumbnail_*.jpg"):
    png = dst / (jpg.stem + ".png")
    if png.exists():
        continue
    try:
        img = ImageOps.fit(Image.open(jpg).convert("L"), (W, H), Image.LANCZOS)
        img = ImageOps.autocontrast(img, cutoff=1)
        img.save(png, optimize=True)
        made += 1
    except OSError as e:
        print(f"skip {jpg.name}: {e}")
total = len(list(dst.glob("thumbnail_*.png")))
print(f"covers: новых {made}, всего {total}")

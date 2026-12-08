#!/usr/bin/env python3
"""Снимок экрана Kindle (/dev/fb0, сохранён KindlePlus) -> PNG.
   python3 tools/fb2png.py /Volumes/Kindle/kindleplus/debug output/kindle-screen.png"""
import re
import sys
from pathlib import Path
from PIL import Image

dbg, out = Path(sys.argv[1]), Path(sys.argv[2])
raw_name = sys.argv[3] if len(sys.argv) > 3 else "fb-final.raw"
info = (dbg / "fbinfo.txt").read_text()
val = lambda k, d=0: int(m.group(1)) if (m := re.search(rf"\b{k}=(\d+)", info)) else d
W = val("screenWidth") or val("viewWidth", 1264)
H = val("screenHeight") or val("viewHeight", 1680)
bpp = val("BPP", 8)
raw = (dbg / raw_name).read_bytes()
stride = -(-W * bpp // 8 // 32) * 32          # строка выровнена до 32 байт
for cand in (stride, W * bpp // 8, len(raw) // H, len(raw) // (2 * H)):
    if cand and cand * H <= len(raw) and cand >= W * bpp // 8:
        stride = cand
        break
mode = {8: "L", 16: "I;16", 32: "RGBA"}.get(bpp, "L")
rows = b"".join(raw[y * stride: y * stride + W * bpp // 8] for y in range(H))
img = Image.frombytes(mode, (W, H), rows).convert("L")
img.save(out)
print(f"{out}: {W}x{H} bpp={bpp} stride={stride}")

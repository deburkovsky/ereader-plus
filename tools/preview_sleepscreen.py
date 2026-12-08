#!/usr/bin/env python3
"""Эмулятор FBInk: рисует план экрана сна (plan.txt) в PNG, чтобы проверить вёрстку на Mac.
   python3 tools/preview_sleepscreen.py plan.txt out.png [fonts_dir]"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

W, H, DPI = 1264, 1680, 300
plan, out = Path(sys.argv[1]), Path(sys.argv[2])
fonts = Path(sys.argv[3]) if len(sys.argv) > 3 else Path("assets/fonts")


def gray(name: str) -> int:
    return {"BLACK": 0, "WHITE": 255}.get(name, int(name[4], 16) * 17 if name.startswith("GRAY") else 0)


img = Image.new("L", (W, H), 255)
d = ImageDraw.Draw(img)
for line in plan.read_text().splitlines():
    p = line.split("|")
    if p[0] == "R":
        t, l, w, h = map(int, p[1:5])
        d.rectangle([l, t, l + w - 1, t + h - 1], fill=gray(p[5]))
    elif p[0] == "I":
        t, l, w, h = map(int, p[2:6])
        try:
            img.paste(Image.open(p[1]).convert("L").resize((w, h)), (l, t))
        except OSError:
            pass
    elif p[0] == "T":
        style, pt, t, l, r, color, text = p[1], float(p[2]), int(p[3]), int(p[4]), int(p[5]), p[6], "|".join(p[7:])
        fam = "NotoSans" if pt <= 9 else "NotoSerif"
        font = ImageFont.truetype(str(fonts / f"{fam}-{'Bold' if style == 'BOLD' else 'Regular'}.ttf"), round(pt * DPI / 72))
        maxw, y, cur = W - r - l, t, ""
        lines = []
        for word in text.split(" "):
            test = (cur + " " + word).strip()
            if d.textlength(test, font=font) > maxw and cur:
                lines.append(cur); cur = word
            else:
                cur = test
        lines.append(cur)
        for ln in lines:
            d.text((l, y), ln, font=font, fill=gray(color))
            y += round(pt * DPI / 72 * 1.25)
img.save(out)
print(out)

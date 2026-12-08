#!/usr/bin/env python3
"""Макеты папки «Статьи», раунд 2: стопка журналов и ящик картотеки на мягком фоне-подложке.

    python3 tools/boox_folder_mock2.py <снимок библиотеки.png> -> output/boox/mock/folder2-*.png + folder2-all.png
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
from boox_folder_mock import LABEL, OUT, TILE, covers, f, fit, label  # noqa: E402

BG = 232          # подложка плитки — светлее книжных обложек, но не белая


def base(im):
    """Подложка той же формы и размера, что обложки книг: скруглённая, светло-серая, тонкая рамка."""
    x0, y0, x1, y1 = TILE
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((x0, y0, x1, y1), radius=12, fill=BG, outline=0, width=2)
    return d


def ribbon(d, n: int):
    """Флажок с числом — как флажок с процентами у книг."""
    x1, y0 = TILE[2], TILE[1]
    w, h = 56, 52
    x = x1 - w - 14
    d.polygon([(x, y0), (x + w, y0), (x + w, y0 + h), (x + w / 2, y0 + h - 14), (x, y0 + h)], fill=0)
    ft = f("Inter-Bold.ttf", 26)
    t = str(n)
    d.text((x + w / 2 - d.textlength(t, font=ft) / 2, y0 + 6), t, font=ft, fill=255)


def drop(im, box, r=7, off=(4, 6), a=70):
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rectangle((box[0] + off[0], box[1] + off[1], box[2] + off[0], box[3] + off[1]), fill=a)
    im.paste(0, (0, 0), m.filter(ImageFilter.GaussianBlur(r)))


def card(im, c, box, outline=2, rot=0):
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    pic = fit(c, w, h).convert("RGBA")
    ImageDraw.Draw(pic).rectangle((0, 0, w - 1, h - 1), outline=(0, 0, 0, 255), width=outline)
    if rot:
        pic = pic.rotate(rot, resample=Image.BICUBIC, expand=True)
    px, py = x0 - (pic.width - w) // 2, y0 - (pic.height - h) // 2
    a = pic.split()[3]
    sm = Image.new("L", im.size, 0)
    sm.paste(a.point(lambda v: 70 if v else 0), (px + 5, py + 7))
    im.paste(0, (0, 0), sm.filter(ImageFilter.GaussianBlur(7)))
    im.paste(pic.convert("L"), (px, py), a)


# ---------- стопка ----------

def s1_cascade(im, cv):
    """Каскад: обложки лесенкой вправо-вниз, видны края задних — «пачка» без поворотов."""
    d = base(im)
    x0, y0, x1, y1 = TILE
    w = int((x1 - x0) * 0.66)
    h = int(w * 1.5)
    for i, c in enumerate(reversed(cv[:3])):
        k = 2 - i
        bx, by = x0 + 22 + k * 30, y0 + 22 + k * 30
        card(im, c, (bx, by, bx + w, by + h))
    ribbon(ImageDraw.Draw(im), 3)
    return "Стопка: каскад"


def s2_fan(im, cv):
    """Веер на подложке: задние повёрнуты, передняя ровно; флажок с числом."""
    d = base(im)
    x0, y0, x1, y1 = TILE
    w = int((x1 - x0) * 0.70)
    h = int(w * 1.5)
    cx, cy = (x0 + x1) // 2, (y0 + y1) // 2
    for c, ang, dx in [(cv[2], 8, 26), (cv[1], -6, -24), (cv[0], 0, 0)]:
        bx, by = cx - w // 2 + dx, cy - h // 2 + 6
        card(im, c, (bx, by, bx + w, by + h), rot=ang)
    ribbon(ImageDraw.Draw(im), 3)
    return "Стопка: веер"


def s3_pile(im, cv):
    """Лежащая пачка: сверху обложка, под ней торцы нескольких журналов (видно, что их много)."""
    d = base(im)
    x0, y0, x1, y1 = TILE
    w = x1 - x0 - 50
    h = int(w * 1.3)
    bx, by = x0 + 25, y0 + 30
    # торцы снизу
    n = 3
    for k in range(n, 0, -1):
        ty = by + h + k * 9
        d.rounded_rectangle((bx + 2, ty - 12, bx + w - 2, ty), radius=3, fill=255 - k * 25, outline=0, width=2)
    card(im, cv[0], (bx, by, bx + w, by + h))
    d = ImageDraw.Draw(im)
    ft = f("Inter-SemiBold.ttf", 22)
    t = "+ ещё 2"
    d.text((x1 - 22 - d.textlength(t, font=ft), y1 - 40), t, font=ft, fill=60)
    ribbon(d, 3)
    return "Стопка: пачка с торцами"


# ---------- ящик ----------

def d1_drawer_light(im, cv):
    """Светлый ящик на подложке: белая передняя стенка, рамка ярлыка, ручка-скоба; сверху верхушки обложек."""
    d = base(im)
    x0, y0, x1, y1 = TILE
    # обложки, торчащие из ящика
    for i, c in enumerate(cv[:3]):
        w = x1 - x0 - 60 - i * 16
        cx = x0 + 30 + i * 8
        cy = y0 + 36 + i * 40
        top = fit(c, w, int(w * 1.5)).crop((0, 0, w, 170))
        im.paste(top, (cx, cy))
        ImageDraw.Draw(im).rectangle((cx, cy, cx + w, cy + 170), outline=0, width=2)
    fy = y0 + 250
    drop(im, (x0 + 14, fy, x1 - 14, y1 - 14), off=(0, -6), a=60)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((x0 + 14, fy, x1 - 14, y1 - 14), radius=8, fill=250, outline=0, width=3)
    lx0, ly0, lx1, ly1 = x0 + 60, fy + 36, x1 - 60, fy + 100
    d.rectangle((lx0 - 6, ly0 - 6, lx1 + 6, ly1 + 6), fill=120)
    d.rectangle((lx0, ly0, lx1, ly1), fill=255, outline=0, width=1)
    ft = f("Inter-Bold.ttf", 32)
    d.text(((lx0 + lx1) / 2 - d.textlength("СТАТЬИ", font=ft) / 2, ly0 + 13), "СТАТЬИ", font=ft, fill=0)
    hx = (x0 + x1) // 2
    d.rounded_rectangle((hx - 55, fy + 130, hx + 55, fy + 152), radius=11, fill=200, outline=0, width=3)
    ribbon(d, 3)
    return "Ящик: светлый"


def d2_drawer_open(im, cv):
    """Выдвинутый ящик в перспективе: видна внутренность с обложками-карточками, ярлык на торце."""
    d = base(im)
    x0, y0, x1, y1 = TILE
    # внутренность ящика (трапеция)
    top_y, mid_y = y0 + 120, y0 + 300
    inner = [(x0 + 50, top_y), (x1 - 50, top_y), (x1 - 18, mid_y), (x0 + 18, mid_y)]
    d.polygon(inner, fill=90, outline=0)
    # карточки стоят в ящике
    for i, c in enumerate(cv[:3]):
        w = x1 - x0 - 110 + i * 14
        cx = (x0 + x1) // 2 - w // 2
        cy = y0 + 40 + i * 45
        im.paste(fit(c, w, int(w * 1.5)).crop((0, 0, w, 150)), (cx, cy))
        ImageDraw.Draw(im).rectangle((cx, cy, cx + w, cy + 150), outline=0, width=2)
    d = ImageDraw.Draw(im)
    # передняя стенка
    fy = mid_y
    d.rectangle((x0 + 18, fy, x1 - 18, y1 - 20), fill=60, outline=0, width=3)
    lx0, ly0, lx1, ly1 = x0 + 70, fy + 30, x1 - 70, fy + 86
    d.rectangle((lx0 - 5, ly0 - 5, lx1 + 5, ly1 + 5), fill=170, outline=0, width=2)
    d.rectangle((lx0, ly0, lx1, ly1), fill=250)
    ft = f("Inter-Bold.ttf", 30)
    d.text(((lx0 + lx1) / 2 - d.textlength("СТАТЬИ", font=ft) / 2, ly0 + 10), "СТАТЬИ", font=ft, fill=0)
    hx = (x0 + x1) // 2
    d.rounded_rectangle((hx - 40, fy + 104, hx + 40, fy + 122), radius=9, fill=200, outline=0, width=2)
    ribbon(d, 3)
    return "Ящик: выдвинутый"


def m1_magazine_file(im, cv):
    """Журнальный лоток (гибрид): журналы стоят в лотке со скошенной стенкой, на лотке ярлык."""
    d = base(im)
    x0, y0, x1, y1 = TILE
    w = int((x1 - x0) * 0.62)
    h = int(w * 1.5)
    for i, c in enumerate(reversed(cv[:3])):
        k = 2 - i
        bx, by = x0 + 30 + k * 26, y0 + 24 + k * 16
        card(im, c, (bx, by, bx + w, by + h))
    d = ImageDraw.Draw(im)
    # лоток: скошенная передняя стенка
    ty = y0 + 250
    poly = [(x0 + 16, ty + 60), (x1 - 16, ty - 10), (x1 - 16, y1 - 16), (x0 + 16, y1 - 16)]
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).polygon([(p[0] + 4, p[1] - 6) for p in poly], fill=60)
    im.paste(0, (0, 0), m.filter(ImageFilter.GaussianBlur(6)))
    d = ImageDraw.Draw(im)
    d.polygon(poly, fill=45, outline=0)
    ft, fs = f("Inter-Bold.ttf", 34), f("Inter-Regular.ttf", 21)
    d.text((x0 + 40, y1 - 120), "СТАТЬИ", font=ft, fill=245)
    d.text((x0 + 42, y1 - 74), "3 лонгрида · ≈ 66 мин", font=fs, fill=200)
    return "Журнальный лоток"


VARIANTS = [s1_cascade, s2_fan, s3_pile, d1_drawer_light, d2_drawer_open, m1_magazine_file]


def main():
    shot = Image.open(sys.argv[1]).convert("L")
    cv = covers()
    OUT.mkdir(parents=True, exist_ok=True)
    res = []
    for i, fn in enumerate(VARIANTS, 1):
        im = shot.copy()
        ImageDraw.Draw(im).rectangle((TILE[0] - 12, TILE[1] - 12, TILE[2] + 12, LABEL[3]), fill=255)
        name = fn(im, cv)
        label(ImageDraw.Draw(im), "Статьи", "3 лонгрида")
        p = OUT / f"folder2-{i}.png"
        im.save(p)
        res.append((name, im))
        print(p, name)
    # сводный лист: плитка в окружении соседних книг (чтобы видно, выделяется ли)
    crop = (20, 70, 1052, 620)
    cw, chh = 516, 275
    sheet = Image.new("L", (3 * (cw + 20) + 20, 2 * (chh + 60) + 20), 255)
    d = ImageDraw.Draw(sheet)
    ft = f("Inter-Bold.ttf", 22)
    for i, (name, im) in enumerate(res):
        x, y = 20 + (i % 3) * (cw + 20), 20 + (i // 3) * (chh + 60)
        sheet.paste(im.crop(crop).resize((cw, chh), Image.LANCZOS), (x, y))
        d.text((x, y + chh + 10), f"{i + 1}. {name}", font=ft, fill=0)
    sheet.save(OUT / "folder2-all.png")
    print(OUT / "folder2-all.png")


if __name__ == "__main__":
    main()

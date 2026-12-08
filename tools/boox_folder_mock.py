#!/usr/bin/env python3
"""Макеты плитки папки «Статьи» в библиотеке Boox: 5 вариантов на реальном снимке библиотеки.

    python3 tools/boox_folder_mock.py <снимок библиотеки.png>  -> output/boox/mock/folder-*.png + folder-all.png
"""
from __future__ import annotations

import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import article  # noqa: E402

OUT = ROOT / "output" / "boox" / "mock"
FONTS = ROOT / "assets" / "fonts"
UI = Path.home() / "Library" / "Fonts"
TILE = (386, 85, 685, 531)          # плитка папки на снимке 1072x1448
LABEL = (370, 540, 700, 620)        # подпись под плиткой


def f(name, size):
    return article.font(name, size)


def covers() -> list[Image.Image]:
    """Обложки статей: настоящая + две примерные (в макете их будет несколько)."""
    real = sorted((ROOT / "output" / "articles").glob("*.jpg"))
    out = [Image.open(p).convert("L") for p in real[:1]]
    fake = [
        {"title": "Как думать о деньгах в 30", "orig": "", "author": "Morgan Housel", "date": "1 ноября 2026",
         "url": "https://collabfund.com", "image": "", "minutes": 18},
        {"title": "Почему города делают нас умнее", "orig": "", "author": "Paul Graham", "date": "март 2008",
         "url": "https://paulgraham.com", "image": "", "minutes": 22},
    ]
    with tempfile.TemporaryDirectory() as t:
        for i, m in enumerate(fake):
            p = Path(t) / f"{i}.jpg"
            article.cover(m, p)
            out.append(Image.open(p).convert("L"))
    return out


def fit(im: Image.Image, w: int, h: int) -> Image.Image:
    return im.resize((w, h), Image.LANCZOS)


def shadow(base: Image.Image, box, r=10, off=(6, 8), strength=90):
    sh = Image.new("L", base.size, 0)
    ImageDraw.Draw(sh).rectangle((box[0] + off[0], box[1] + off[1], box[2] + off[0], box[3] + off[1]), fill=strength)
    sh = sh.filter(ImageFilter.GaussianBlur(r))
    base.paste(Image.new("L", base.size, 0), (0, 0), sh)


def label(d: ImageDraw.ImageDraw, title: str, sub: str):
    ft, fs = f("Inter-Bold.ttf", 28), f("Inter-Regular.ttf", 22)
    cx = (LABEL[0] + LABEL[2]) // 2
    d.text((cx - d.textlength(title, font=ft) / 2, LABEL[1] + 6), title, font=ft, fill=0)
    d.text((cx - d.textlength(sub, font=fs) / 2, LABEL[1] + 44), sub, font=fs, fill=70)


# ---------- 5 вариантов: каждый рисует в квадрате TILE на листе L ----------

def v1_drawer(im, cv):
    """Ящик картотеки: передняя стенка с латунной рамкой для ярлыка и ручкой, сверху торчат карточки-обложки."""
    x0, y0, x1, y1 = TILE
    d = ImageDraw.Draw(im)
    # карточки, выглядывающие из ящика
    for i, c in enumerate(cv[:3]):
        w = x1 - x0 - 40 - i * 14
        h = 150
        cx = x0 + 20 + i * 7
        cy = y0 + 70 + i * 34
        card = fit(c, w, int(w * 1.5)).crop((0, 0, w, h))
        shadow(im, (cx, cy, cx + w, cy + h), r=6, off=(0, -4), strength=60)
        im.paste(card, (cx, cy))
        d.rectangle((cx, cy, cx + w, cy + h), outline=0, width=2)
    # передняя стенка
    fy = y0 + 230
    shadow(im, (x0, fy, x1, y1), r=10, strength=110)
    d.rounded_rectangle((x0, fy, x1, y1), radius=10, fill=40, outline=0, width=3)
    for k in range(6):                                          # «волокна» дерева
        yy = fy + 22 + k * 36
        d.line((x0 + 10, yy, x1 - 10, yy + (k % 2) * 3), fill=55, width=2)
    # рамка для ярлыка
    lx0, ly0, lx1, ly1 = x0 + 55, fy + 40, x1 - 55, fy + 120
    d.rounded_rectangle((lx0 - 8, ly0 - 8, lx1 + 8, ly1 + 8), radius=6, fill=150, outline=0, width=2)
    d.rectangle((lx0, ly0, lx1, ly1), fill=245, outline=0, width=2)
    t = "СТАТЬИ"
    ft = f("Inter-Bold.ttf", 40)
    d.text(((lx0 + lx1) / 2 - d.textlength(t, font=ft) / 2, ly0 + 18), t, font=ft, fill=0)
    # ручка
    hx = (x0 + x1) // 2
    d.rounded_rectangle((hx - 60, fy + 150, hx + 60, fy + 175), radius=12, fill=170, outline=0, width=3)
    return "Ящик картотеки"


def v2_stack(im, cv):
    """Стопка журналов: несколько обложек веером, сверху — самая свежая."""
    x0, y0, x1, y1 = TILE
    w, h = x1 - x0 - 50, int((x1 - x0 - 50) * 1.5)
    if h > y1 - y0 - 30:
        h = y1 - y0 - 30
        w = int(h / 1.5)
    base_x, base_y = x0 + (x1 - x0 - w) // 2, y0 + 15
    for i, (c, ang, dx) in enumerate([(cv[2], 7, 22), (cv[1], -5, -18), (cv[0], 0, 0)]):
        card = fit(c, w, h).convert("RGBA")
        ImageDraw.Draw(card).rectangle((0, 0, w - 1, h - 1), outline=(0, 0, 0, 255), width=3)
        rot = card.rotate(ang, resample=Image.BICUBIC, expand=True)
        px, py = base_x + dx - (rot.width - w) // 2, base_y - (rot.height - h) // 2
        a = rot.split()[3]
        shadow_mask = Image.new("L", im.size, 0)
        shadow_mask.paste(a.point(lambda v: 80 if v else 0), (px + 6, py + 8))
        im.paste(0, (0, 0), shadow_mask.filter(ImageFilter.GaussianBlur(8)))
        im.paste(rot.convert("L"), (px, py), a)
    d = ImageDraw.Draw(im)
    # счётчик
    cx, cy = x1 - 30, y0 + 30
    d.ellipse((cx - 30, cy - 30, cx + 30, cy + 30), fill=0)
    ft = f("Inter-Bold.ttf", 30)
    d.text((cx - d.textlength("3", font=ft) / 2, cy - 19), "3", font=ft, fill=255)
    return "Стопка журналов"


def v3_folder(im, cv):
    """Папка-конверт с вкладкой: обложки выглядывают изнутри."""
    x0, y0, x1, y1 = TILE
    d = ImageDraw.Draw(im)
    # задняя стенка с вкладкой
    tab_w = 150
    d.rounded_rectangle((x0, y0 + 4, x0 + tab_w, y0 + 80), radius=12, fill=205, outline=0, width=3)
    d.rounded_rectangle((x0, y0 + 60, x1, y1), radius=12, fill=205, outline=0, width=3)
    ft = f("Inter-Bold.ttf", 26)
    d.text((x0 + 18, y0 + 16), "Статьи", font=ft, fill=0)
    # листы внутри
    for i, c in enumerate(cv[:3]):
        w = x1 - x0 - 50 - i * 10
        cx, cy = x0 + 25 + i * 5 + (i * 14), y0 + 95 + i * 26
        sheet = fit(c, w, int(w * 1.5)).crop((0, 0, w, 220))
        im.paste(sheet, (cx, cy))
        d.rectangle((cx, cy, cx + w, cy + 220), outline=0, width=2)
    # передняя стенка (чуть ниже, перекрывает листы)
    fy = y0 + 250
    shadow(im, (x0, fy, x1, y1), r=8, off=(0, -6), strength=70)
    d.rounded_rectangle((x0, fy, x1, y1), radius=12, fill=225, outline=0, width=3)
    t1, t2 = "3 статьи", "≈ 66 мин чтения"
    f1, f2 = f("Inter-Bold.ttf", 34), f("Inter-Regular.ttf", 24)
    d.text(((x0 + x1) / 2 - d.textlength(t1, font=f1) / 2, fy + 70), t1, font=f1, fill=0)
    d.text(((x0 + x1) / 2 - d.textlength(t2, font=f2) / 2, fy + 120), t2, font=f2, fill=60)
    return "Папка с вкладкой"


def v4_slipcase(im, cv):
    """Футляр-коробка: чёрный короб с торца видны корешки статей."""
    x0, y0, x1, y1 = TILE
    d = ImageDraw.Draw(im)
    shadow(im, (x0, y0, x1, y1), r=10, strength=110)
    d.rounded_rectangle((x0, y0, x1, y1), radius=10, fill=20, outline=0, width=3)
    # корешки сверху (выглядывают из короба)
    sp_y0, sp_y1 = y0 + 22, y0 + 140
    tones = [235, 200, 250, 180, 225]
    x = x0 + 22
    for i, tone in enumerate(tones):
        w = 44 + (i % 2) * 10
        d.rectangle((x, sp_y0 + (i % 3) * 6, x + w, sp_y1), fill=tone, outline=0, width=2)
        x += w + 4
    d.rectangle((x0 + 12, sp_y1, x1 - 12, sp_y1 + 10), fill=60)
    # надпись
    f1, f2, f3 = f("Bookerly-Bold.ttf", 56), f("Inter-SemiBold.ttf", 20), f("Inter-Regular.ttf", 24)
    t = "Статьи"
    d.text(((x0 + x1) / 2 - d.textlength(t, font=f1) / 2, y0 + 220), t, font=f1, fill=245)
    s = "Л О Н Г Р И Д Ы"
    d.text(((x0 + x1) / 2 - d.textlength(s, font=f2) / 2, y0 + 300), s, font=f2, fill=200)
    d.line((x0 + 60, y0 + 345, x1 - 60, y0 + 345), fill=150, width=2)
    c = "3 статьи · 2 новые"
    d.text(((x0 + x1) / 2 - d.textlength(c, font=f3) / 2, y0 + 370), c, font=f3, fill=210)
    return "Футляр «Лонгриды»"


def v5_shelf(im, cv):
    """Полочка в рамке: маленькие обложки стоят на своей доске — «полка внутри полки»."""
    x0, y0, x1, y1 = TILE
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((x0, y0, x1, y1), radius=14, fill=238, outline=0, width=3)
    ft = f("Inter-Bold.ttf", 28)
    d.text((x0 + 20, y0 + 18), "Статьи", font=ft, fill=0)
    fs = f("Inter-Regular.ttf", 22)
    n = "3"
    d.text((x1 - 22 - d.textlength(n, font=fs), y0 + 22), n, font=fs, fill=80)
    d.line((x0 + 20, y0 + 62, x1 - 20, y0 + 62), fill=0, width=2)
    # два ряда маленьких обложек на досках
    w = (x1 - x0 - 60) // 2
    h = int(w * 1.5)
    rows = [(y0 + 80, cv[:2]), (y0 + 80 + h + 30, cv[2:3])]
    for ry, items in rows:
        if ry + h > y1 - 10:
            break
        for i, c in enumerate(items):
            cx = x0 + 20 + i * (w + 20)
            shadow(im, (cx, ry, cx + w, ry + h), r=5, strength=80)
            im.paste(fit(c, w, h), (cx, ry))
            d.rectangle((cx, ry, cx + w, ry + h), outline=0, width=2)
        d.rectangle((x0 + 10, ry + h, x1 - 10, ry + h + 8), fill=30)
    return "Полочка внутри полки"


VARIANTS = [v1_drawer, v2_stack, v3_folder, v4_slipcase, v5_shelf]


def main():
    shot = Image.open(sys.argv[1]).convert("L")
    cv = covers()
    OUT.mkdir(parents=True, exist_ok=True)
    tiles = []
    for i, fn in enumerate(VARIANTS, 1):
        im = shot.copy()
        d = ImageDraw.Draw(im)
        d.rectangle((TILE[0] - 12, TILE[1] - 12, TILE[2] + 12, LABEL[3]), fill=255)   # стереть старую плитку
        name = fn(im, cv)
        label(ImageDraw.Draw(im), "Статьи", "3 лонгрида")
        p = OUT / f"folder-{i}.png"
        im.save(p)
        tiles.append((name, im))
        print(p, name)
    # сводный лист: верхняя часть библиотеки каждого варианта
    cw, ch = 1072, 640
    sheet = Image.new("L", (cw * 3 // 2 * 2 // 2 + 0, 10), 255)
    crops = [t.crop((0, 60, 1072, 640)).resize((536, 290), Image.LANCZOS) for _, t in tiles]
    zoom = [t.crop((TILE[0] - 20, TILE[1] - 20, TILE[2] + 20, LABEL[3])).resize((330, 530), Image.LANCZOS)
            for _, t in tiles]
    sheet = Image.new("L", (5 * 350 + 20, 620), 255)
    d = ImageDraw.Draw(sheet)
    fn = f("Inter-Bold.ttf", 26)
    for i, ((name, _), z) in enumerate(zip(tiles, zoom)):
        x = 20 + i * 350
        sheet.paste(z, (x, 20))
        d.text((x, 565), f"{i + 1}. {name}", font=fn, fill=0)
    sheet.save(OUT / "folder-all.png")
    print(OUT / "folder-all.png")


if __name__ == "__main__":
    main()

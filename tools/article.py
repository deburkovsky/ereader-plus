#!/usr/bin/env python3
"""Лонгрид (одна статья в .md) -> epub с обложкой серии «Лонгрид» и меткой «не книга».

    python3 tools/article.py статья.md [--push] [--cover-only]

Из .md берётся: заголовок (# …), английский оригинал (*…* под заголовком), **Автор:**, **Дата:**,
**Оригинал:** (ссылка), первая картинка — для обложки. Время чтения — по словам (180 слов/мин).
Результат: output/articles/<Автор> - <Заголовок>.epub (+ обложка .jpg рядом).
--push: закинуть на Boox в /sdcard/Books/Статьи по Wi-Fi ADB.
"""
from __future__ import annotations

import argparse
import io
import re
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "output" / "articles"
FONTS = ROOT / "assets" / "fonts"
UI_FONT = Path.home() / "Library" / "Fonts"
TAG = "kindleplus:сборник"          # тот же признак «не книга», что у сборников (см. 2-boox-sync.lua)
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "host"))
import kpconfig  # noqa: E402
BOOX = kpconfig.get("BOOX_ADB")      # config.env; пусто — первое подключённое устройство


def adb(*args: str) -> list[str]:
    """Команда adb для Boox: по Wi-Fi-адресу из config.env или единственное подключённое устройство."""
    if BOOX and ":" in BOOX:
        return ["adb"] + (["-s", BOOX] if BOOX else []) + list(args)
W, H = 1600, 2400
MONTHS = "января февраля марта апреля мая июня июля августа сентября октября ноября декабря".split()


def parse(md: str) -> dict:
    meta = {"title": "", "orig": "", "author": "", "date": "", "url": "", "image": ""}
    m = re.search(r"^# (.+)$", md, re.M)
    meta["title"] = m.group(1).strip() if m else "Статья"
    m = re.search(r"^# .+\n+\*([^*\n]+)\*\s*$", md, re.M)
    meta["orig"] = m.group(1).strip().rstrip(".") if m else ""
    m = re.search(r"\*\*Автор:\*\*\s*([^(\n]+?)\s*(?:\(|\s{2,}|$)", md, re.M)
    meta["author"] = m.group(1).strip() if m else ""
    m = re.search(r"\*\*Дата:\*\*\s*(\d{1,2} \S+ \d{4})", md)
    meta["date"] = m.group(1) if m else ""
    m = re.search(r"\*\*Оригинал:\*\*\s*\[[^\]]*\]\((https?://[^)]+)\)", md)
    meta["url"] = m.group(1) if m else ""
    m = re.search(r"!\[[^\]]*\]\((https?://[^)\s]+)\)", md)
    meta["image"] = m.group(1) if m else ""
    body = re.sub(r"!\[[^\]]*\]\([^)]*\)|\[([^\]]*)\]\([^)]*\)|https?://\S+|[#*>_`|-]", r"\1", md)
    meta["minutes"] = max(1, round(len(re.findall(r"\w+", body)) / 180))
    return meta


def clean_body(md: str, meta: dict) -> str:
    """Шапку «Автор/Дата/Оригинал/X Article» -> одна строка-подпись; дубли подписей к картинкам — убрать."""
    lines = md.split("\n")
    out, byline_done = [], False
    for l in lines:
        if re.match(r"^\*\*(Автор|Дата|Оригинал|X Article):\*\*", l.strip()):
            if not byline_done:
                parts = [p for p in (meta["author"], meta["date"],
                                     re.sub(r"^https?://(www\.)?([^/]+).*", r"\2", meta["url"])) if p]
                out.append(f'<p class="byline">{" · ".join(parts)}</p>')
                byline_done = True
            continue
        if re.match(r"^\*Подпись: .*\*\s*$", l.strip()):
            continue
        out.append(l)
    return "\n".join(out)


# замены, если нет Bookerly/Inter (Bookerly — шрифт Amazon, в репозиторий не входит; Noto — OFL)
FALLBACK = {"Bookerly-Bold.ttf": "NotoSerif-Bold.ttf", "Bookerly-Display-Bold.ttf": "NotoSerif-Bold.ttf",
            "Bookerly.ttf": "NotoSerif-Regular.ttf", "Bookerly-Italic.ttf": "NotoSerif-Regular.ttf",
            "Inter-Bold.ttf": "NotoSans-Bold.ttf", "Inter-SemiBold.ttf": "NotoSans-Bold.ttf",
            "Inter-Regular.ttf": "NotoSans-Regular.ttf"}


def font(name: str, size: int) -> ImageFont.FreeTypeFont:
    for n in (name, FALLBACK.get(name, "")):
        for d in (FONTS, UI_FONT):
            p = d / n
            if n and p.exists():
                return ImageFont.truetype(str(p), size)
    raise SystemExit(f"нет шрифта {name} (положи его в assets/fonts)")


def wrap(draw: ImageDraw.ImageDraw, text: str, f, width: int) -> list[str]:
    text = re.sub(r" ([—–-]) ", "\u00a0\\1 ", text)          # тире не начинает строку
    words, lines, cur = [w for w in text.split(" ") if w], [], ""
    for w in words:
        t = (cur + " " + w).strip()
        if draw.textlength(t, font=f) <= width or not cur:
            cur = t
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines


def fetch(url: str) -> Image.Image | None:
    if not url:
        return None
    try:
        u = url + ("?name=large" if "pbs.twimg.com" in url and "?" not in url else "")
        data = urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": "Mozilla/5.0"}), timeout=20).read()
        return Image.open(io.BytesIO(data)).convert("RGB")
    except Exception as e:                                    # обложка и без картинки получится
        print(f"картинка для обложки не скачалась: {e}", file=sys.stderr)
        return None


def cover(meta: dict, path: Path) -> None:
    im = Image.new("L", (W, H), 255)
    d = ImageDraw.Draw(im)
    M = 120                                                   # поля
    # шапка: серия слева, время справа
    lab = font("Inter-SemiBold.ttf", 44) if (UI_FONT / "Inter-SemiBold.ttf").exists() else font("Inter-Bold.ttf", 44)
    d.text((M, 150), "Л О Н Г Р И Д", font=lab, fill=0)
    t = f"≈ {meta['minutes']} мин"
    d.text((W - M - d.textlength(t, font=lab), 150), t, font=lab, fill=0)
    d.rectangle((M, 232, W - M, 238), fill=0)
    # автор
    y = 300
    if meta["author"]:
        fa = font("Bookerly-Italic.ttf", 72)
        d.text((M, y), meta["author"], font=fa, fill=60)
        y += 130
    # заголовок: самый крупный кегль, при котором влезает в 5 строк
    for size in range(170, 80, -6):
        ft = font("Bookerly-Bold.ttf", size)   # в Display нет кириллицы
        lines = wrap(d, meta["title"], ft, W - 2 * M)
        if len(lines) <= 5:
            break
    lh = int(size * 1.12)
    for l in lines:
        d.text((M, y), l, font=ft, fill=0)
        y += lh
    # английский оригинал
    if meta["orig"]:
        fo = font("Bookerly-Italic.ttf", 50)
        y += 30
        for l in wrap(d, meta["orig"], fo, W - 2 * M)[:2]:
            d.text((M, y), l, font=fo, fill=90)
            y += 66
    # картинка статьи — во всю ширину внизу, ч/б
    foot = H - 190
    img = fetch(meta["image"])
    top = max(y + 80, int(H * 0.56))
    if img is not None and foot - top > 300:
        g = ImageOps.autocontrast(ImageOps.grayscale(img), cutoff=1)
        box_w, box_h = W, foot - 60 - top
        if g.width / g.height >= box_w / box_h:            # широкая — целиком по ширине, по центру области
            g = g.resize((box_w, round(g.height * box_w / g.width)), Image.LANCZOS)
            im.paste(g, (0, top + (box_h - g.height) // 2))
        else:                                              # высокая/квадратная — заполнить с обрезкой
            g = ImageOps.fit(g, (box_w, box_h), method=Image.LANCZOS, centering=(0.5, 0.2))  # лица обычно вверху
            im.paste(g, (0, top))
    else:                                                     # без картинки — крупная кавычка-орнамент
        fq = font("Bookerly-Bold.ttf", 900)
        d.text((M - 30, top - 200), "«", font=fq, fill=225)
    # подвал: источник и дата
    d.rectangle((M, foot, W - M, foot + 4), fill=0)
    src = re.sub(r"^https?://(www\.)?([^/]+).*", r"\2", meta["url"]) if meta["url"] else ""
    ff = font("Inter-Regular.ttf", 40)
    d.text((M, foot + 40), src, font=ff, fill=40)
    if meta["date"]:
        d.text((W - M - d.textlength(meta["date"], font=ff), foot + 40), meta["date"], font=ff, fill=40)
    im.convert("RGB").save(path, quality=92)


def safe(s: str) -> str:
    return re.sub(r'[\\/:*?"<>|]', "", s).strip()


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("md", type=Path)
    ap.add_argument("--push", action="store_true")
    ap.add_argument("--cover-only", action="store_true")
    a = ap.parse_args()
    md = a.md.read_text(errors="replace")
    meta = parse(md)
    OUT.mkdir(parents=True, exist_ok=True)
    name = safe(f"{meta['author']} - {meta['title']}" if meta["author"] else meta["title"])
    cov = OUT / f"{name}.jpg"
    cover(meta, cov)
    print(f"обложка: {cov}  (≈{meta['minutes']} мин)")
    if a.cover_only:
        return
    epub = OUT / f"{name}.epub"
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        body = tmp / "article.md"
        body.write_text(clean_body(md, meta))
        yaml = tmp / "meta.yaml"
        yaml.write_text("---\n" + f'title: "{meta["title"]}"\n' + f'creator: "{meta["author"]}"\n'
                        + 'lang: ru\n' + f'subject: "{TAG}"\n' + (f'source: "{meta["url"]}"\n' if meta["url"] else "")
                        + "---\n")
        css = ROOT / "output" / "books" / "book.css"
        cmd = ["pandoc", str(yaml), str(body), "-o", str(epub), "--split-level=2", "--toc", "--toc-depth=2",
               f"--epub-cover-image={cov}", "--resource-path", str(a.md.parent),
               "--request-header", "User-Agent:Mozilla/5.0 (KindlePlus article builder)"]   # Wikimedia и др. требуют UA
        if css.exists():
            cmd += ["--css", str(css)]
        subprocess.run(cmd, check=True)
    print(f"epub: {epub}")
    epub.with_suffix(".md").write_text(md)          # рядом с epub: время чтения для плитки папки
    if a.push:
        subprocess.run(adb("shell", "mkdir", "-p", "/sdcard/Books/Статьи"), check=True)
        subprocess.run(adb("push", str(epub), "/sdcard/Books/Статьи/"), check=True)
        print("на Boox: /sdcard/Books/Статьи/")
        import articles_folder                          # обновить плитку папки «Статьи»
        articles_folder.push(articles_folder.render())


if __name__ == "__main__":
    main()

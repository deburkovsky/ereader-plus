"""Статистика чтения как PDF-документ для библиотеки Kindle (1264x1680, 300 dpi, оттенки серого).

Стр. 1 — обложка-обзор (её Kindle покажет миниатюрой в библиотеке): цифры, текущая книга, 26 недель.
Стр. 2 — год чтения, часы, дни недели.   Стр. 3 — книги.   Стр. 4 — здоровье Kindle.
"""
from __future__ import annotations

from datetime import date, datetime, timedelta
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps

W, H, M = 1264, 1680, 96
ROOT = Path(__file__).resolve().parent.parent
FONTS = ROOT / "assets" / "fonts"
THUMBS = ROOT / "data" / "thumbs"
MONTHS = "январь февраль март апрель май июнь июль август сентябрь октябрь ноябрь декабрь".split()
LEVELS = [(1, 238), (15, 200), (30, 150), (60, 100), (90, 50)]


def font(size_pt: float, bold: bool = False, serif: bool = True) -> ImageFont.FreeTypeFont:
    fam = "NotoSerif" if serif else "NotoSans"
    return ImageFont.truetype(str(FONTS / f"{fam}-{'Bold' if bold else 'Regular'}.ttf"), round(size_pt * 300 / 72))


def level(minutes: int) -> int:
    return next((g for lim, g in LEVELS if minutes < lim), 0)


class Page:
    def __init__(self) -> None:
        self.img = Image.new("L", (W, H), 255)
        self.d = ImageDraw.Draw(self.img)

    def text(self, xy, s, size, bold=False, serif=True, fill=0, width=None) -> int:
        """Пишет с переносом по словам, возвращает y под текстом."""
        f = font(size, bold, serif)
        x, y = xy
        width = width or W - M - x
        line, lh = "", round(size * 300 / 72 * 1.28)
        for word in s.split(" "):
            test = (line + " " + word).strip()
            if self.d.textlength(test, font=f) > width and line:
                self.d.text((x, y), line, font=f, fill=fill)
                y, line = y + lh, word
            else:
                line = test
        self.d.text((x, y), line, font=f, fill=fill)
        return y + lh

    def rule(self, y: int) -> None:
        self.d.rectangle([M, y, W - M, y + 2], fill=200)

    def bar(self, x, y, w, h, frac) -> None:
        self.d.rectangle([x, y, x + w, y + h], fill=220)
        if frac > 0:
            self.d.rectangle([x, y, x + int(w * min(1, frac)), y + h], fill=0)


def hm(sec: int) -> str:
    m = round(sec / 60)
    return f"{m} мин" if m < 60 else f"{m // 60} ч {m % 60:02d} мин"


def hms(sec: int) -> str:
    m = round(sec / 60)
    return f"{m} мин" if m < 60 else f"{m // 60} ч {m % 60:02d} м"


def heat(p: Page, daily: dict[str, int], y: int, weeks: int, cell: int, gap: int = 6) -> int:
    today = date.today()
    start = today - timedelta(days=today.weekday() + (weeks - 1) * 7)
    lab = 60
    for r, n in ((0, "пн"), (2, "ср"), (4, "пт"), (6, "вс")):
        p.text((M, y + r * (cell + gap) - 4), n, 7, serif=False, fill=110)
    for i in range(weeks * 7):
        d = start + timedelta(days=i)
        if d > today:
            break
        col, row = divmod(i, 7)
        x0, y0 = M + lab + col * (cell + gap), y + row * (cell + gap)
        p.d.rectangle([x0, y0, x0 + cell, y0 + cell], fill=level(daily.get(d.isoformat(), 0)))
        if row == 0 and d.day <= 7 and weeks > 30:
            p.text((x0, y - 42), MONTHS[d.month - 1][:3], 7, serif=False, fill=110)
    y += 7 * (cell + gap) + 18
    p.text((M + lab, y), "меньше", 7, serif=False, fill=110)
    for i, (_, g) in enumerate(LEVELS + [(0, 0)]):
        x0 = M + lab + 150 + i * 34
        p.d.rectangle([x0, y + 8, x0 + 26, y + 34], fill=g)
    p.text((M + lab + 150 + 6 * 34 + 12, y), "больше", 7, serif=False, fill=110)
    return y + 60


def cover_for(book, cc_thumbs: dict[str, str]) -> Image.Image | None:
    path = cc_thumbs.get(book.key)
    if path and (THUMBS / Path(path).name).exists():
        return Image.open(THUMBS / Path(path).name).convert("L")
    return None


def cover(st) -> Page:
    """Обложка документа (миниатюра в библиотеке): чёрный фон, крупная белая сетка последних недель."""
    p = Page()
    p.d.rectangle([0, 0, W, H], fill=0)
    today = date.today()
    weeks, gap = 12, 14
    cell = (W - 2 * M - (weeks - 1) * gap) // weeks
    top = 300
    start = today - timedelta(days=today.weekday() + (weeks - 1) * 7)
    # на чёрном: не читал — тёмно-серый, чем больше читал — тем белее
    shades = [(1, 45), (15, 110), (30, 165), (60, 215), (90, 245)]
    for i in range(weeks * 7):
        d = start + timedelta(days=i)
        col, row = divmod(i, 7)
        x0, y0 = M + col * (cell + gap), top + row * (cell + gap)
        if d > today:
            p.d.rectangle([x0, y0, x0 + cell, y0 + cell], outline=45, width=3)
            continue
        m = st.daily.get(d.isoformat(), 0)
        p.d.rectangle([x0, y0, x0 + cell, y0 + cell], fill=next((g for lim, g in shades if m < lim), 255))
    p.text((M, 150), "KINDLEPLUS", 9, bold=True, serif=False, fill=150)
    y = top + 7 * (cell + gap) + 90
    y = p.text((M, y), "Статистика", 30, bold=True, fill=255)
    y = p.text((M, y - 30), "чтения", 30, bold=True, fill=255)
    streak = st.streak_current
    days = "день" if streak % 10 == 1 and streak % 100 != 11 else ("дня" if 2 <= streak % 10 <= 4 and not 12 <= streak % 100 <= 14 else "дней")
    p.text((M, y + 20), f"{streak} {days} подряд  ·  {hm(st.total_seconds)}", 13, serif=False, fill=200)
    return p


def build(st, sessions: dict, timer: dict, cc_thumbs: dict[str, str], out: Path) -> Path:
    today = date.today()
    pages = [cover(st)]

    # ---------- 1. Обзор ----------
    p = Page()
    p.text((M, M), "СТАТИСТИКА ЧТЕНИЯ", 9, bold=True, serif=False, fill=90)
    p.text((M, M + 50), f"{today.day} {['января','февраля','марта','апреля','мая','июня','июля','августа','сентября','октября','ноября','декабря'][today.month-1]} · KindlePlus", 8, serif=False, fill=130)
    week = sum(st.daily.get((today - timedelta(days=i)).isoformat(), 0) for i in range(7))
    cols = [(f"{st.daily.get(today.isoformat(), 0)} мин", "сегодня"), (hms(week * 60), "за 7 дней"),
            (f"{st.streak_current} дн.", f"серия · рекорд {st.streak_best}")]
    for i, (big, small) in enumerate(cols):
        x = M + i * (W - 2 * M) // 3
        p.text((x, M + 150), big, 15, bold=True)
        p.text((x, M + 255), small, 9, serif=False, fill=110)
    p.rule(M + 340)

    y = M + 390
    if st.books:
        b = st.books[0]
        img = cover_for(b, cc_thumbs)
        tx = M
        if img:
            img = ImageOps.fit(img, (300, 450), Image.LANCZOS)
            p.img.paste(img, (M, y))
            tx = M + 340
        t = timer.get(b.key, {})
        p.text((tx, y), "СЕЙЧАС ЧИТАЮ", 8, bold=True, serif=False, fill=110)
        yy = p.text((tx, y + 50), b.title, 15, bold=True)
        p.bar(tx, yy + 20, W - M - tx, 16, b.pct / 100)
        yy = p.text((tx, yy + 55), f"{b.pct:.0f} %  ·  {hm(max(t.get('total_s', 0), b.seconds))} в книге", 10, fill=50)
        if t.get("left_s"):
            yy = p.text((tx, yy), f"осталось {hm(t['left_s'])}", 10, fill=90)
        if t.get("wpm"):
            p.text((tx, yy), f"{t['wpm']} слов в минуту", 10, fill=90)
        y += 500
    p.rule(y)
    p.text((M, y + 40), "26 недель", 11, bold=True)
    p.text((W // 2, y + 48), f"всего {hms(st.total_seconds)} · {st.days_read} дн.", 8, serif=False, fill=110)
    heat(p, st.daily, y + 140, 26, 34)
    pages.append(p)

    # ---------- 2. Год, часы, дни недели ----------
    p = Page()
    p.text((M, M), "Год чтения", 15, bold=True)
    y = heat(p, st.daily, M + 150, 52, 13, 4)
    p.rule(y + 10)
    p.text((M, y + 50), "Когда читаю", 13, bold=True)
    hours = st.by_hour
    top = max(hours) or 1
    bw, base = (W - 2 * M - 23 * 8) // 24, y + 420
    for h, v in enumerate(hours):
        x = M + h * (bw + 8)
        hh = int(280 * v / top)
        p.d.rectangle([x, base - 2, x + bw, base], fill=200)
        if v:
            p.d.rectangle([x, base - hh, x + bw, base], fill=60)
        if h % 6 == 0:
            p.text((x, base + 10), f"{h}:00", 7, serif=False, fill=110)
    if any(hours):
        bh = hours.index(top)
        p.text((W // 2, y + 60), f"чаще всего {bh:02d}–{(bh + 1) % 24:02d} ч", 9, serif=False, fill=110)
    y = base + 90
    p.rule(y)
    p.text((M, y + 40), "Дни недели", 13, bold=True)
    wd, topw = st.by_weekday, max(st.by_weekday) or 1
    for i, (n, v) in enumerate(zip("пн вт ср чт пт сб вс".split(), wd)):
        yy = y + 150 + i * 62
        p.text((M, yy - 6), n, 9, serif=False, fill=90)
        p.bar(M + 90, yy, W - 2 * M - 340, 30, v / topw)
        p.text((W - M - 220, yy - 6), hms(v * 60), 9, serif=False, fill=90, width=230)
    pages.append(p)

    # ---------- 3. Книги ----------
    p = Page()
    p.text((M, M), "Книги", 15, bold=True)
    y = M + 140
    for b in st.books[:8]:
        t = timer.get(b.key, {})
        img = cover_for(b, cc_thumbs)
        if img:
            p.img.paste(ImageOps.fit(img, (120, 180), Image.LANCZOS), (M, y))
        tx = M + 150
        yy = p.text((tx, y), b.title, 11, bold=True)
        p.bar(tx, yy + 8, W - M - tx, 10, b.pct / 100)
        info = f"{b.pct:.0f} % · {hm(max(t.get('total_s', 0), b.seconds))} · сессий {b.sessions} · последний раз {b.last[8:10]}.{b.last[5:7]}"
        yy = p.text((tx, yy + 30), info, 8, serif=False, fill=90)
        if t.get("left_s") and b.pct < 99:
            p.text((tx, yy), f"осталось {hm(t['left_s'])} по оценке Kindle", 8, serif=False, fill=110)
        y += 210
        if y > H - M - 200:
            break
    pages.append(p)

    # ---------- 4. Здоровье Kindle ----------
    h = st.health or {}
    p = Page()
    p.text((M, M), "Здоровье Kindle", 15, bold=True)
    p.text((M, M + 110), f"за {h.get('days', 30)} дней", 9, serif=False, fill=110)
    up = h.get("uptime_days")
    up_s = "—" if up is None else ("меньше дня" if up < 1 else f"{up:.0f} дн.")
    cells = [(str(h.get("freezes", 0)), "зависаний"),
             (f"{h['longest_sec']:.0f} с" if h.get("longest_sec") else "—", "самое долгое"),
             (str(h.get("crashes", 0)), "падений читалки"), (up_s, "без перезагрузки")]
    for i, (big, small) in enumerate(cells):
        x, yy = M + (i % 2) * (W - 2 * M) // 2, M + 220 + (i // 2) * 220
        p.text((x, yy), big, 17, bold=True)
        p.text((x, yy + 105), small, 9, serif=False, fill=110)
    y = M + 700
    p.rule(y)
    p.text((M, y + 40), "Где зависало", 13, bold=True)
    y += 150
    for b in h.get("by_book", [])[:10]:
        y = p.text((M, y), f"{b['title']} — {b['count']} раз, всего {b['total']} с, падений {b['restarts']}", 9, serif=False, fill=60) + 10
    if not h.get("by_book"):
        p.text((M, y), "Зависаний не было.", 9, serif=False, fill=110)
    p.text((M, H - M), f"KindlePlus · обновлено {datetime.now():%d.%m %H:%M}", 7, serif=False, fill=150)
    pages.append(p)

    out.parent.mkdir(parents=True, exist_ok=True)
    # миниатюра для библиотеки Kindle (формат как у его собственных: 221x329, JPEG)
    pages[0].img.resize((221, 329), Image.LANCZOS).save(out.with_name("kindleplus-stats-cover.jpg"), quality=90)
    imgs = [pg.img for pg in pages]
    imgs[0].save(out, save_all=True, append_images=imgs[1:], resolution=300.0,
                 title="Статистика чтения", author="KindlePlus")
    return out

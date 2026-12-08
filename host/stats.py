#!/usr/bin/env python3
"""KindlePlus — статистика чтения с Kindle. Только стандартная библиотека.

Pipeline:  sync (Kindle -> data/raw)  ->  build (data/raw -> output/stats.json + output/dashboard.html)

    python3 host/stats.py sync     # скопировать сырые тики с подключённого Kindle
    python3 host/stats.py build    # посчитать и собрать дашборд
    python3 host/stats.py sample   # демо-данные в data/demo (без Kindle)
    python3 host/stats.py build --demo
"""
from __future__ import annotations

import argparse
import html
import json
import random
import shutil
import sys
from collections import defaultdict
from dataclasses import dataclass, field, asdict
from datetime import date, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data" / "raw"
DEMO = ROOT / "data" / "demo"
OUT = ROOT / "output"
KINDLE = Path("/Volumes/Kindle/kindleplus/data")
REMOTE = ROOT / "data" / "remote"          # клон приватного репозитория с данными Kindle
sys.path.insert(0, str(Path(__file__).resolve().parent))
import kpconfig  # noqa: E402
REPO = kpconfig.get("KINDLEPLUS_REPO")      # приватный репозиторий с данными (config.env)
SESSION_GAP = 300  # сек паузы, после которой начинается новая сессия


# ---------- модель ----------

@dataclass
class Tick:
    ts: int
    sec: int
    key: str
    pct: float


@dataclass
class Session:
    key: str
    start: int
    end: int
    seconds: int
    pct_start: float
    pct_end: float


@dataclass
class Book:
    key: str
    title: str
    seconds: int = 0
    sessions: int = 0
    first: str = ""
    last: str = ""
    pct: float = 0.0
    pct_gained: float = 0.0
    pct_per_hour: float | None = None
    hours_left: float | None = None


@dataclass
class Stats:
    generated: str
    total_seconds: int
    days_read: int
    sessions: int
    avg_session_min: float
    streak_current: int
    streak_best: int
    daily: dict[str, int] = field(default_factory=dict)       # дата -> минуты
    by_hour: list[int] = field(default_factory=list)          # 24 значения, минуты
    by_weekday: list[int] = field(default_factory=list)       # пн..вс, минуты
    books: list[Book] = field(default_factory=list)
    health: dict = field(default_factory=dict)


# ---------- чтение ----------

TS_MAX = int(datetime.now().timestamp()) + 86400      # отметки из «будущего» — мусор


def load_ticks(raw: Path) -> list[Tick]:
    seen: set[tuple[int, str]] = set()
    ticks: list[Tick] = []
    for f in sorted(raw.glob("ticks-*.csv")):
        for n, line in enumerate(f.read_text(errors="replace").splitlines(), 1):
            parts = line.strip().split(",")
            if len(parts) != 4:
                continue
            try:
                t = Tick(int(parts[0]), int(parts[1]), parts[2] or "unknown", float(parts[3] or 0))
            except ValueError:
                print(f"skip {f.name}:{n}: {line!r}", file=sys.stderr)
                continue
            if (t.ts, t.key) in seen or not (0 < t.sec <= 600) or not (1577836800 <= t.ts <= TS_MAX):
                continue
            seen.add((t.ts, t.key))
            ticks.append(t)
    ticks.sort(key=lambda t: t.ts)
    return drop_idle(ticks, raw)


def drop_idle(ticks: list[Tick], raw: Path, window: int = 90) -> list[Tick]:
    """Убрать минуты, когда книга была открыта, но страницы не переворачивались (отладка, забытый Kindle).
    Перелистывания — записи таймера Kindle (timer-*.csv). За день не больше, чем насчитал сам таймер Kindle."""
    import bisect
    rows = [r for f in sorted(raw.glob("timer-*.csv")) for r in
            (l.split(",") for l in f.read_text(errors="replace").splitlines()) if len(r) == 7 and r[0].isdigit()]
    if not rows:
        return ticks
    turns = sorted({int(r[0]) for r in rows})
    first = turns[0]
    # сколько насчитал таймер Kindle по дням и книгам (прирост TotalTime)
    limit: dict[tuple[str, str], int] = {}
    by = defaultdict(list)
    for r in rows:
        try:
            by[(datetime.fromtimestamp(int(r[0])).date().isoformat(), r[1])].append((int(r[0]), float(r[2])))
        except (ValueError, OverflowError, OSError):
            continue
    for k, v in by.items():
        v.sort()
        if len(v) > 1 and v[-1][1] > v[0][1]:
            limit[k] = int((v[-1][1] - v[0][1]) / 1000) + 120   # + запас на минуту до первого перелистывания
    kept: dict[tuple[str, str], list[tuple[int, Tick]]] = defaultdict(list)
    out = []
    for t in ticks:
        if t.ts < first:                          # до появления данных о перелистываниях — как есть
            out.append(t); continue
        i = bisect.bisect_right(turns, t.ts)
        since = t.ts - turns[i - 1] if i else 10**9
        if since <= window:
            kept[(datetime.fromtimestamp(t.ts).date().isoformat(), t.key)].append((since, t))
    for k, items in kept.items():
        cap = limit.get(k)
        if cap is not None:
            items.sort(key=lambda x: x[0])           # ближайшие к перелистыванию — самые достоверные
            total, sel = 0, []
            for since, t in items:
                if total + t.sec > cap:
                    break
                sel.append(t); total += t.sec
            out += sel
        else:
            out += [t for _, t in items]
    out.sort(key=lambda t: t.ts)
    return out


def load_titles(raw: Path) -> dict[str, str]:
    titles: dict[str, str] = {}
    fb = raw / "books-backfill.tsv"
    if fb.exists():
        for line in fb.read_text(errors="replace").splitlines():
            key, _, title = line.partition("\t")
            if key:
                titles[key] = title.strip()
    f = raw / "books.tsv"
    if f.exists():
        for line in f.read_text(errors="replace").splitlines():
            key, _, title = line.partition("\t")
            if key:
                titles[key] = title.strip() or key
    return titles


BOOX_PREFIX = "boox:"


def load_boox(raw: Path) -> tuple[list[Tick], dict[str, tuple[str, str, str]]]:
    """Boox (KOReader): data/raw/boox/stat-YYYY-MM.csv (начало,сек,md5,стр,страниц) и books.tsv
    (md5, название, автор, вид book|articles, id). Тики — по страницам, ключ boox:<md5>."""
    d = raw / "boox"
    books: dict[str, tuple[str, str, str]] = {}     # md5 -> (название, вид, автор)
    f = d / "books.tsv"
    if f.exists():
        for line in f.read_text(errors="replace").splitlines():   # по id: последняя строка md5 — свежее название
            p = line.split("\t")
            if len(p) >= 4 and p[0]:
                books[p[0]] = (p[1].strip() or p[0], p[3].strip() or "book", p[2].strip())
    ticks: list[Tick] = []
    seen: set[tuple[int, str]] = set()
    for f in sorted(d.glob("stat-*.csv")) if d.exists() else []:
        for line in f.read_text(errors="replace").splitlines():
            p = line.split(",")
            if len(p) != 5:
                continue
            try:
                start, sec, md5, page, total = int(p[0]), int(p[1]), p[2], int(p[3]), int(p[4])
            except ValueError:
                continue
            key = BOOX_PREFIX + md5
            if not md5 or (start, key) in seen or not (0 < sec <= 600) or not (1577836800 <= start <= TS_MAX):
                continue
            seen.add((start, key))
            ticks.append(Tick(start + sec, sec, key, round(100 * page / total, 2) if total > 0 else 0.0))
    ticks.sort(key=lambda t: t.ts)
    return ticks, books


def boox_kind(key: str, books: dict[str, tuple[str, str, str]]) -> str:
    return books.get(key[len(BOOX_PREFIX):], ("", "book", ""))[1]


def load_all(raw: Path) -> tuple[list[Tick], dict[str, str]]:
    """Тики Kindle + книги с Boox (сборники статей с Boox сюда не входят) и общий словарь названий."""
    ticks = load_ticks(raw)
    titles = load_titles(raw)
    bt, books = load_boox(raw)
    titles.update({BOOX_PREFIX + m: t for m, (t, _, _) in books.items()})
    ticks = sorted(ticks + [t for t in bt if boox_kind(t.key, books) != "articles"], key=lambda t: t.ts)
    return ticks, titles


def load_rows(raw: Path, prefix: str, cols: int) -> list[list[str]]:
    rows, seen = [], set()
    for f in sorted(raw.glob(f"{prefix}-*.csv")):
        for line in f.read_text(errors="replace").splitlines():
            parts = line.strip().split(",")
            if (len(parts) == cols and parts[0].isdigit() and 1577836800 <= int(parts[0]) <= TS_MAX
                    and line not in seen):
                seen.add(line)
                rows.append(parts)
    return rows


def load_ai(raw: Path) -> dict[str, list]:
    """Вопросы к ИИ с Kindle: cdeKey -> [(epoch, вопрос, ответ)]."""
    out: dict[str, list] = defaultdict(list)
    seen = set()
    for f in sorted(raw.glob("ai-*.tsv")):
        for line in f.read_text(errors="replace").splitlines():
            p = line.split("\t")
            if len(p) == 4 and p[0].isdigit() and line not in seen:
                seen.add(line)
                out[p[1]].append((int(p[0]), p[2], p[3]))
    return out


def load_timer(raw: Path) -> dict[str, dict]:
    """Таймер чтения самого Kindle: последняя запись по каждой книге."""
    out: dict[str, dict] = {}
    for ts, key, total_ms, words, left_s, pct_left, wpm in load_rows(raw, "timer", 7):
        try:
            out[key] = {"ts": int(ts), "total_s": int(float(total_ms)) // 1000, "words": int(float(words or 0)),
                        "left_s": int(float(left_s)), "pct_left": float(pct_left), "wpm": round(float(wpm or 0))}
        except ValueError:
            continue
    return out


def compute_health(raw: Path, titles: dict[str, str], days: int = 30) -> dict:
    """«Чёрный ящик»: зависания, падения, подвисания, перезагрузки и память."""
    since = datetime.now().timestamp() - days * 86400
    events = [r for r in load_rows(raw, "events", 4) if int(r[0]) >= since]
    health = [r for r in load_rows(raw, "health", 8) if int(r[0]) >= since]

    per_book: dict[str, dict] = defaultdict(lambda: {"count": 0, "total": 0.0, "max": 0.0, "restarts": 0})
    counts = defaultdict(int)
    longest = 0.0
    for ts, kind, value, key in events:
        if kind == "freeze" and not value.isdigit():
            continue
        if kind == "stall":
            try:
                float(value)
            except ValueError:
                continue
        counts[kind] += 1
        b = per_book[key or "—"]
        if kind == "freeze":
            sec = int(value) / 1000
            b["count"] += 1; b["total"] += sec; b["max"] = max(b["max"], sec)
            longest = max(longest, sec)
        elif kind == "stall":
            sec = float(value)
            b["count"] += 1; b["total"] += sec; b["max"] = max(b["max"], sec)
            longest = max(longest, sec)
        elif kind == "restart" and value == "KPPMainApp":
            b["restarts"] += 1

    by_book = sorted(
        ({"title": titles.get(k, "Библиотека / вне книги" if k == "—" else k), **v}
         for k, v in per_book.items() if v["count"] or v["restarts"]),
        key=lambda x: (x["restarts"], x["total"]), reverse=True)

    mem_day: dict[str, list[int]] = defaultdict(list)
    for ts, reading, free, avail, swap, kfx, up, load in health:
        mem_day[datetime.fromtimestamp(int(ts)).date().isoformat()].append(int(avail) // 1024)
    uptime_days = round(int(health[-1][6]) / 86400, 1) if health else None

    return {
        "days": days,
        "freezes": counts["freeze"] + counts["stall"],
        "longest_sec": round(longest, 1),
        "crashes": sum(1 for r in events if r[1] == "restart" and r[2] == "KPPMainApp"),
        "reboots": counts["reboot"],
        "uptime_days": uptime_days,
        "by_book": [{**b, "total": round(b["total"], 1), "max": round(b["max"], 1)} for b in by_book],
        "min_avail_mb": {d: min(v) for d, v in sorted(mem_day.items())},
    }


# ---------- расчёт ----------

def normalize_pct(ticks: list[Tick]) -> None:
    """cc.db может хранить прогресс как 0..1 или 0..100 — приводим к 0..100 по каждой книге."""
    by_key: dict[str, list[Tick]] = defaultdict(list)
    for t in ticks:
        by_key[t.key].append(t)
    for group in by_key.values():
        if max(t.pct for t in group) <= 1.0:
            for t in group:
                t.pct *= 100


def build_sessions(ticks: list[Tick]) -> list[Session]:
    sessions: list[Session] = []
    cur: Session | None = None
    for t in ticks:
        if cur and t.key == cur.key and t.ts - cur.end <= t.sec + SESSION_GAP:
            cur.end = t.ts
            cur.seconds += t.sec
            cur.pct_end = t.pct
        else:
            cur = Session(t.key, t.ts - t.sec, t.ts, t.sec, t.pct, t.pct)
            sessions.append(cur)
    return sessions


def streaks(days: set[date], today: date) -> tuple[int, int]:
    best = run = 0
    prev: date | None = None
    for d in sorted(days):
        run = run + 1 if prev and d - prev == timedelta(days=1) else 1
        best = max(best, run)
        prev = d
    cur = 0
    d = today if today in days else today - timedelta(days=1)
    while d in days:
        cur += 1
        d -= timedelta(days=1)
    return cur, best


def compute(ticks: list[Tick], titles: dict[str, str], today: date | None = None) -> Stats:
    today = today or date.today()
    sessions = build_sessions(ticks)

    daily: dict[date, int] = defaultdict(int)
    by_hour = [0] * 24
    by_weekday = [0] * 7
    for t in ticks:
        dt = datetime.fromtimestamp(t.ts)
        daily[dt.date()] += t.sec
        by_hour[dt.hour] += t.sec
        by_weekday[dt.weekday()] += t.sec

    books: dict[str, Book] = {}
    for s in sessions:
        b = books.setdefault(s.key, Book(s.key, titles.get(s.key, s.key)))
        b.seconds += s.seconds
        b.sessions += 1
        b.pct_gained += max(0.0, s.pct_end - s.pct_start)
        b.pct = s.pct_end
        d = datetime.fromtimestamp(s.start).date().isoformat()
        b.first = b.first or d
        b.last = d
    for b in books.values():
        hours = b.seconds / 3600
        if b.pct_gained > 0.5 and hours > 0.1:
            b.pct_per_hour = round(b.pct_gained / hours, 2)
            b.hours_left = round(max(0.0, 100 - b.pct) / b.pct_per_hour, 1)

    cur, best = streaks({d for d, s in daily.items() if s >= 60}, today)
    total = sum(t.sec for t in ticks)
    return Stats(
        generated=datetime.now().isoformat(timespec="seconds"),
        total_seconds=total,
        days_read=sum(1 for s in daily.values() if s >= 60),
        sessions=len(sessions),
        avg_session_min=round(total / 60 / len(sessions), 1) if sessions else 0.0,
        streak_current=cur,
        streak_best=best,
        daily={d.isoformat(): round(s / 60) for d, s in sorted(daily.items())},
        by_hour=[round(s / 60) for s in by_hour],
        by_weekday=[round(s / 60) for s in by_weekday],
        books=sorted(books.values(), key=lambda b: b.last, reverse=True),
    )


# ---------- HTML ----------

def fmt_h(sec: int) -> str:
    h, m = divmod(round(sec / 60), 60)
    return f"{h} ч {m:02d} мин" if h else f"{m} мин"


def svg_bars(values: list[int], labels: list[str], height: int = 140, every: int = 1, unit: str = "мин") -> str:
    w = max(1, len(values))
    peak = max(values) or 1
    bw = 100 / w
    bars, ticks = [], []
    for i, (v, lab) in enumerate(zip(values, labels)):
        h = v / peak * (height - 20)
        x = i * bw
        bars.append(f'<rect x="{x + bw * 0.1:.2f}%" y="{height - 20 - h:.1f}" width="{bw * 0.8:.2f}%" '
                    f'height="{h:.1f}" rx="2"><title>{html.escape(lab)}: {v} {unit}</title></rect>')
        if i % every == 0:
            ticks.append(f'<text x="{x + bw / 2:.2f}%" y="{height - 4}" text-anchor="middle">{html.escape(lab)}</text>')
    return f'<svg class="bars" width="100%" height="{height}">{"".join(bars)}{"".join(ticks)}</svg>'


def svg_heatmap(daily: dict[str, int], weeks: int = 53) -> str:
    """Тепловая карта как на GitHub: колонки — недели, строки — пн..вс."""
    today = date.today()
    start = today - timedelta(days=today.weekday() + (weeks - 1) * 7)
    cell, gap, lab, top = 13, 3, 26, 18
    levels = [(1, "var(--h0)"), (15, "var(--h1)"), (30, "var(--h2)"), (60, "var(--h3)"), (90, "var(--h4)")]
    rects, months = [], []
    for i in range(weeks * 7):
        d = start + timedelta(days=i)
        if d > today:
            break
        col, row = divmod(i, 7)
        m = daily.get(d.isoformat(), 0)
        fill = next((c for lim, c in levels if m < lim), "var(--h5)")
        x, y = lab + col * (cell + gap), top + row * (cell + gap)
        rects.append(f'<rect x="{x}" y="{y}" width="{cell}" height="{cell}" rx="2" fill="{fill}">'
                     f'<title>{d.strftime("%d.%m.%Y")}: {m} мин</title></rect>')
        if row == 0 and d.day <= 7:
            months.append(f'<text x="{x}" y="11">{["янв","фев","мар","апр","май","июн","июл","авг","сен","окт","ноя","дек"][d.month - 1]}</text>')
    days = "".join(f'<text x="0" y="{top + r * (cell + gap) + 10}">{n}</text>' for r, n in ((0, "пн"), (2, "ср"), (4, "пт")))
    w = lab + weeks * (cell + gap)
    return (f'<svg class="heat" viewBox="0 0 {w} {top + 7 * (cell + gap)}" width="100%">'
            f'{"".join(months)}{days}{"".join(rects)}</svg>')


def health_html(h: dict) -> str:
    if not h:
        return ""
    cards = [
        (f"Зависания за {h['days']} дн.", str(h["freezes"])),
        ("Самое долгое", f"{h['longest_sec']} с" if h["longest_sec"] else "—"),
        ("Падения читалки", str(h["crashes"])),
        ("Без перезагрузки", f"{h['uptime_days']} дн." if h["uptime_days"] is not None else "—"),
    ]
    m = "".join(f'<div class="m"><div class="l">{k}</div><div class="v">{v}</div></div>' for k, v in cards)
    rows = "".join(
        f"<tr><td>{html.escape(b['title'])}</td><td>{b['count']}</td><td>{b['total']} с</td>"
        f"<td>{b['max']} с</td><td>{b['restarts']}</td></tr>" for b in h["by_book"][:15])
    table = (f"<table><tr><th>Где</th><th>Зависаний</th><th>Всего</th><th>Самое долгое</th><th>Падений</th></tr>{rows}</table>"
             if rows else '<div class="sub">Зависаний не было.</div>')
    mem = h["min_avail_mb"]
    mem_svg = svg_bars(list(mem.values()), [d[5:] for d in mem], every=max(1, len(mem) // 8), unit="МБ") if mem else ""
    return (f'<h2>Здоровье Kindle</h2><div class="ms">{m}</div>'
            f'<h2>Зависания и падения по книгам</h2>{table}'
            + (f"<h2>Минимум свободной памяти за день</h2>{mem_svg}" if mem_svg else ""))


def render(st: Stats) -> str:
    end = date.today()
    days = [end - timedelta(days=i) for i in range(59, -1, -1)]
    daily_vals = [st.daily.get(d.isoformat(), 0) for d in days]
    daily_svg = svg_bars(daily_vals, [d.strftime("%d.%m") for d in days], every=7)
    hour_svg = svg_bars(st.by_hour, [f"{h}" for h in range(24)], every=3)
    wd_svg = svg_bars(st.by_weekday, ["пн", "вт", "ср", "чт", "пт", "сб", "вс"])

    rows = []
    for b in st.books:
        speed = f"{b.pct_per_hour} %/ч" if b.pct_per_hour else "—"
        left = f"≈ {b.hours_left} ч" if b.hours_left is not None else "—"
        rows.append(
            f"<tr><td>{html.escape(b.title)}</td><td>{fmt_h(b.seconds)}</td><td>{b.sessions}</td>"
            f'<td><div class="prog"><div style="width:{min(100, b.pct):.0f}%"></div></div>{b.pct:.0f}%</td>'
            f"<td>{speed}</td><td>{left}</td><td>{b.last}</td></tr>")

    metrics = [
        ("Всего", fmt_h(st.total_seconds)),
        ("Дней с чтением", str(st.days_read)),
        ("Серия сейчас / рекорд", f"{st.streak_current} / {st.streak_best}"),
        ("Сессий", f"{st.sessions} · ср. {st.avg_session_min} мин"),
    ]
    cards = "".join(f'<div class="m"><div class="l">{k}</div><div class="v">{v}</div></div>' for k, v in metrics)

    return f"""<!doctype html><html lang="ru"><meta charset="utf-8">
<title>Kindle — статистика чтения</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
:root{{--bg:#faf8f4;--fg:#22201c;--mut:#7a746a;--acc:#3d6b5a;--line:#e5e0d6;--h0:#ebe7df;--h1:#c6dccf;--h2:#93bfa6;--h3:#5f9a7d;--h4:#3d6b5a;--h5:#1f3d32}}
@media(prefers-color-scheme:dark){{:root{{--bg:#171614;--fg:#ece8e0;--mut:#9a9488;--acc:#7fb39d;--line:#2d2b27;--h0:#26241f;--h1:#2f4a3e;--h2:#3f6b57;--h3:#5a917a;--h4:#7fb39d;--h5:#b5dcc9}}}}
.heat text{{fill:var(--mut);font-size:9px}}
body{{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 -apple-system,system-ui,sans-serif}}
main{{max-width:980px;margin:0 auto;padding:32px 20px}}
h1{{font:600 26px Georgia,serif;margin:0 0 4px}} h2{{font:600 17px Georgia,serif;margin:32px 0 10px}}
.sub{{color:var(--mut);font-size:13px}}
.ms{{display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:12px;margin-top:20px}}
.m{{border:1px solid var(--line);border-radius:8px;padding:12px 14px}}
.l{{color:var(--mut);font-size:12px}} .v{{font-size:20px;font-weight:600}}
.bars rect{{fill:var(--acc)}} .bars text{{fill:var(--mut);font-size:10px}}
.two{{display:grid;grid-template-columns:2fr 1fr;gap:24px}} @media(max-width:700px){{.two{{grid-template-columns:1fr}}}}
table{{width:100%;border-collapse:collapse;font-size:14px}}
td,th{{text-align:left;padding:7px 6px;border-bottom:1px solid var(--line)}} th{{color:var(--mut);font-weight:500;font-size:12px}}
.prog{{display:inline-block;width:70px;height:6px;background:var(--line);border-radius:3px;margin-right:6px;vertical-align:middle}}
.prog div{{height:100%;background:var(--acc);border-radius:3px}}
</style>
<main>
<h1>Статистика чтения</h1>
<div class="sub">Kindle Oasis · обновлено {st.generated.replace("T", " ")}</div>
<div class="ms">{cards}</div>
<h2>Год чтения</h2>{svg_heatmap(st.daily)}
<h2>Последние 60 дней, минут в день</h2>{daily_svg}
<div class="two"><div><h2>Время суток</h2>{hour_svg}</div><div><h2>Дни недели</h2>{wd_svg}</div></div>
{health_html(st.health)}
<h2>Книги</h2>
<table><tr><th>Книга</th><th>Время</th><th>Сессий</th><th>Прогресс</th><th>Скорость</th><th>Осталось</th><th>Последний раз</th></tr>
{"".join(rows) or '<tr><td colspan="7">Пока пусто</td></tr>'}</table>
</main></html>"""


# ---------- команды ----------

def cmd_sync(_: argparse.Namespace) -> None:
    if not KINDLE.parent.exists():
        sys.exit(f"Kindle не подключён или нет {KINDLE.parent}. Подключи по USB и сделай just deploy.")
    n = merge_into_raw(KINDLE) if KINDLE.exists() else 0
    probe = KINDLE.parent / "probe"
    if probe.exists():
        dst = ROOT / "data" / "probe"
        dst.mkdir(parents=True, exist_ok=True)
        for f in probe.glob("*.txt"):
            shutil.copy2(f, dst / f.name)
    print(f"sync: {n} файлов -> {RAW}")


def merge_into_raw(src_dir: Path) -> int:
    """Возвращает число файлов с новыми данными (логи не считаются)."""
    """Объединить файлы данных (по строкам, без дублей) — USB и онлайн не затирают друг друга."""
    RAW.mkdir(parents=True, exist_ok=True)
    n = 0
    for f in src_dir.iterdir():
        if not f.is_file() or f.name.startswith(".") or "backfill" in f.name:
            continue                                   # история задним числом живёт только на Mac
        dst = RAW / f.name
        if f.suffix in (".csv", ".tsv") and dst.exists():   # ai-*.tsv тоже объединяется построчно
            old = dst.read_text(errors="replace").splitlines()
            seen = set(old)
            body = f.read_text(errors="replace")
            src_lines = body.splitlines()
            if body and not body.endswith("\n"):
                src_lines = src_lines[:-1]                # снимок посреди дописывания — хвост не берём
            new = [l for l in src_lines if l and l not in seen]
            if new:
                lines = old + new
                if f.suffix == ".csv":
                    lines.sort(key=lambda l: int(l.split(",", 1)[0]) if l.split(",", 1)[0].isdigit() else 0)
                tmp = dst.with_suffix(dst.suffix + ".tmp")
                tmp.write_text("\n".join(lines) + "\n")
                tmp.replace(dst)
                n += 1
        else:
            changed = not dst.exists() or dst.read_bytes() != f.read_bytes()
            shutil.copy2(f, dst)
            n += int(changed and f.suffix != ".log")
    return n


def cmd_pull(_: argparse.Namespace) -> int:
    """Забрать то, что Kindle отправил по Wi-Fi в приватный репозиторий."""
    import os
    import subprocess
    env = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}
    if (REMOTE / ".git").exists():
        # зеркало: всегда как на GitHub, даже если историю репозитория переписали
        subprocess.run(["git", "-C", str(REMOTE), "fetch", "-q", "--depth=1", "origin"], check=True, timeout=120, env=env)
        subprocess.run(["git", "-C", str(REMOTE), "reset", "-q", "--hard", "FETCH_HEAD"], check=True, timeout=60, env=env)
    else:
        REMOTE.parent.mkdir(parents=True, exist_ok=True)
        if not REPO or "your-github-user" in REPO:
            raise SystemExit("Задай KINDLEPLUS_REPO в config.env (см. config.example.env)")
        subprocess.run(["gh", "repo", "clone", REPO, str(REMOTE), "--", "-q", "--depth=1"],
                       check=True, timeout=180, env=env)
    (OUT / "online.pending").parent.mkdir(parents=True, exist_ok=True)
    (OUT / "online.pending").touch()              # до слияния: если упадём посередине — следующий запуск доделает
    src = REMOTE / "data"
    n = merge_into_raw(src) if src.exists() else 0
    boox = REMOTE / "boox"                       # Boox присылает полные снимки месяцев — просто копируем
    if boox.exists():
        dst = RAW / "boox"
        dst.mkdir(parents=True, exist_ok=True)
        for f in boox.iterdir():
            if f.is_file() and not f.name.startswith("."):
                if not (dst / f.name).exists() or (dst / f.name).read_bytes() != f.read_bytes():
                    shutil.copy2(f, dst / f.name)
                    n += 1
    thumbs = src / "thumbs"
    if thumbs.exists():
        dst = ROOT / "data" / "thumbs"
        dst.mkdir(parents=True, exist_ok=True)
        for f in thumbs.iterdir():
            if not (dst / f.name).exists():
                shutil.copy2(f, dst / f.name)
    print(f"pull: обновлено файлов {n}")
    return n


def cmd_obsidian(args: argparse.Namespace) -> None:
    import obsidian
    ticks = load_ticks(RAW)                  # только Kindle: сессии, заметки книг, « – 📖 » в журнале
    all_ticks, titles = load_all(RAW)        # Kindle + книги с Boox: чтение_мин, серия, тепловая карта
    st = compute(all_ticks, titles)
    # Boox по дням: книги и статьи отдельно — для строк «Boox: …» под пунктом «Почитать книгу»
    bt, bbooks = load_boox(RAW)
    boox: dict[str, dict[str, dict[str, int]]] = defaultdict(lambda: {"book": defaultdict(int), "articles": defaultdict(int)})
    for t in bt:
        kind = "articles" if boox_kind(t.key, bbooks) == "articles" else "book"
        name = titles.get(t.key, t.key)
        author = bbooks.get(t.key[len(BOOX_PREFIX):], ("", "", ""))[2]
        if kind == "articles" and author:
            name = f"{name} ({author})"          # «21 эссе» само по себе непонятно чьё
        boox[datetime.fromtimestamp(t.ts).date().isoformat()][kind][name] += t.sec
    st.health = compute_health(RAW, titles)
    first_pct: dict[str, float] = {}
    by_book: dict[str, list[Session]] = defaultdict(list)
    for sess in build_sessions(ticks):
        first_pct.setdefault(sess.key, sess.pct_start)
        by_book[sess.key].append(sess)
    # какие минуты — оценка (восстановлены по журналу), а не записаны трекером
    est: set[tuple[int, str]] = set()
    real_keys: set[str] = set()
    for f in RAW.glob("ticks-*.csv"):
        rows = [l.split(",") for l in f.read_text(errors="replace").splitlines() if l.count(",") == 3]
        if "backfill" in f.name:
            est |= {(int(r[0]), r[2]) for r in rows if r[0].isdigit()}
        else:
            real_keys |= {r[2] for r in rows}
    # сколько секунд по каждой книге в каждый день — для « – 📖 [[книга]] — N мин» в журнале
    per_book: dict[str, dict[str, list]] = defaultdict(lambda: defaultdict(lambda: [0, False]))
    for t in ticks:
        if t.key in ("obs:unknown", "unknown"):
            continue
        cell = per_book[datetime.fromtimestamp(t.ts).date().isoformat()][titles.get(t.key, t.key)]
        cell[0] += t.sec
        cell[1] = cell[1] or (t.ts, t.key) in est
    st.books = [b for b in st.books if b.key in real_keys]     # блоки «Чтение на Kindle» — только с настоящими данными
    changes = obsidian.run(st, first_pct, fmt_h, dry=args.dry_run, sessions=by_book, timer=load_timer(RAW),
                           ai=load_ai(RAW), per_book=per_book, boox=boox)
    log = OUT / "obsidian-changes.log"
    OUT.mkdir(parents=True, exist_ok=True)
    with log.open("a") as fh:
        for c in changes:
            fh.write(f"{datetime.now():%Y-%m-%d %H:%M} {'DRY ' if args.dry_run else ''}{c}\n")
    print(("obsidian (пробный прогон, ничего не записано):" if args.dry_run else "obsidian:") +
          ("\n  " + "\n  ".join(changes) if changes else " без изменений"))


def load_thumbs() -> dict[str, str]:
    """cdeKey -> путь миниатюры обложки на Kindle (из books-meta.tsv от Kindle или снимка cc.db)."""
    out: dict[str, str] = {}
    meta = RAW / "books-meta.tsv"
    if meta.exists():
        for line in meta.read_text(errors="replace").splitlines():
            p = line.split("\t")
            if len(p) >= 2 and p[1]:
                out[p[0]] = p[1]
    if not out:
        import sqlite3
        dbs = sorted((ROOT / "backups").glob("*/kindleplus/backup/*/cc.db")) + sorted((ROOT / "backups").glob("*/stockplus/backup/*/cc.db"))
        if dbs:
            con = sqlite3.connect(f"file:{dbs[-1]}?mode=ro", uri=True)
            out = {k: t for k, t in con.execute("SELECT p_cdeKey, p_thumbnail FROM Entries WHERE p_thumbnail != ''")}
    return out


def cmd_pdf(_: argparse.Namespace) -> Path:
    import pages
    ticks, titles = load_all(RAW)
    st = compute(ticks, titles)
    st.health = compute_health(RAW, titles)
    by_book: dict[str, list[Session]] = defaultdict(list)
    for sess in build_sessions(ticks):
        by_book[sess.key].append(sess)
    out = pages.build(st, by_book, load_timer(RAW), load_thumbs(), OUT / "kindleplus-stats.pdf")
    print(f"pdf: {out}")
    return out


STATS_ON_KINDLE_CMD = (
    'gh_get remote/files/kindleplus-stats.pdf /tmp/kp-stats.pdf && '
    'cp /tmp/kp-stats.pdf "/mnt/us/documents/Статистика чтения.pdf" && rm -f /tmp/kp-stats.pdf '
    '/mnt/us/documents/kindleplus-stats.pdf; rm -rf /mnt/us/documents/kindleplus-stats.sdr; '
    # своя обложка: Kindle не рисует обложки PDF, поэтому подменяем путь миниатюры в базе книг
    'TH=/mnt/us/system/thumbnails/thumbnail_kindleplus_stats.jpg; '
    'gh_get remote/files/kindleplus-stats-cover.jpg "$TH.tmp" && cp "$TH.tmp" "$TH" && rm -f "$TH.tmp"; '
    'for i in 1 2 3 4 5 6; do '
    '  n=$(sqlite3 /var/local/cc.db "SELECT count(*) FROM Entries WHERE p_location LIKE \'%Статистика чтения.pdf\';"); '
    '  [ "$n" -gt 0 ] && break; sleep 5; done; '
    'sqlite3 /var/local/cc.db "UPDATE Entries SET p_thumbnail=\'$TH\' WHERE p_location LIKE \'%Статистика чтения.pdf\';" && '
    'echo "обложка: $(sqlite3 /var/local/cc.db "SELECT p_thumbnail FROM Entries WHERE p_location LIKE \'%Статистика чтения.pdf\';")"')


def deliver_pdf(pdf: Path) -> None:
    """PDF -> GitHub; команда в очереди положит его в библиотеку Kindle, когда тот проснётся в Wi-Fi."""
    sys.path.insert(0, str(ROOT / "tools"))
    import kremote
    kremote.cleanup()
    kremote.put("remote/files/kindleplus-stats.pdf", pdf.read_bytes(), "stats pdf")
    kremote.put("remote/files/kindleplus-stats-cover.jpg", pdf.with_name("kindleplus-stats-cover.jpg").read_bytes(), "stats cover")
    if not kremote.pending("stats-"):
        kremote.queue("stats-", STATS_ON_KINDLE_CMD)
    print("pdf: отправлен, Kindle заберёт при пробуждении")


def cmd_online(args: argparse.Namespace) -> None:
    """Раз в час: если Kindle прислал новое — пересобрать дашборд, PDF для Kindle и Obsidian."""
    log = OUT / "online.log"                    # лог launchd: держим последние ~200 КБ
    if log.exists() and log.stat().st_size > 1_000_000:
        log.write_bytes(log.read_bytes()[-200_000:])
    pending = OUT / "online.pending"           # прошлый запуск не довёл дело до конца — повторяем
    had_pending = pending.exists()
    try:
        n = cmd_pull(args)
    except Exception as e:                     # нет сети/GitHub — Obsidian всё равно обновим по тому, что есть
        print(f"online: забрать данные не удалось ({e})")
        cmd_obsidian(argparse.Namespace(dry_run=False))
        return
    if not had_pending and n == 0:
        pending.unlink(missing_ok=True)
    if n == 0 and not args.force and not pending.exists():
        # данных нет, но заметка дня могла появиться позже — Obsidian обновляем всегда (без изменений файлы не трогаются)
        cmd_obsidian(argparse.Namespace(dry_run=False))
        return
    pending.touch()
    cmd_build(argparse.Namespace(demo=False))
    cmd_obsidian(argparse.Namespace(dry_run=False))     # главное — первым; сбой доставки PDF его не блокирует
    # PDF на Kindle — не чаще раза в сутки: каждая замена файла делает «Статистику» «последней открытой»
    # и отнимает у заставки обложку книги
    stamp = OUT / "pdf-delivered"
    if stamp.exists() and datetime.now().timestamp() - stamp.stat().st_mtime < 20 * 3600 and not args.force:
        pending.unlink(missing_ok=True)
        print("online: PDF уже отправлялся сегодня")
        return
    try:
        deliver_pdf(cmd_pdf(args))
        stamp.touch()
    except Exception as e:                              # сеть/GitHub: попробуем в следующий раз
        print(f"online: PDF не доставлен ({e}); повторю при следующем запуске")
        return
    pending.unlink(missing_ok=True)


def cmd_build(args: argparse.Namespace) -> None:
    raw, prefix = (DEMO, "demo-") if args.demo else (RAW, "")
    ticks, titles = load_all(raw)
    st = compute(ticks, titles)
    st.health = compute_health(raw, titles)
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / f"{prefix}stats.json").write_text(json.dumps(asdict(st), ensure_ascii=False, indent=2))
    page = OUT / f"{prefix}dashboard.html"
    page.write_text(render(st))
    print(f"build: {len(ticks)} тиков, {st.sessions} сессий, {fmt_h(st.total_seconds)} -> {page}")


def cmd_sample(_: argparse.Namespace) -> None:
    """Демо-данные в формате устройства, чтобы посмотреть дашборд без Kindle."""
    rnd = random.Random(42)
    RAW = DEMO  # демо никогда не смешивается с реальными данными
    RAW.mkdir(parents=True, exist_ok=True)
    books = [("B0SAMPLE01", "Мастер и Маргарита", 0.0), ("B0SAMPLE02", "Thinking, Fast and Slow", 12.0),
             ("B0SAMPLE03", "Дюна", 0.0)]
    pct = {k: p for k, _, p in books}
    lines: dict[str, list[str]] = defaultdict(list)
    start = datetime.now() - timedelta(days=45)
    for day in range(46):
        if rnd.random() < 0.18:
            continue
        for _ in range(rnd.choice([1, 1, 2, 3])):
            key = books[min(2, day // 18 + rnd.choice([0, 0, 1]))][0]
            t = start + timedelta(days=day, hours=rnd.choice([7, 8, 13, 21, 22, 23]), minutes=rnd.randint(0, 50))
            ts = int(t.timestamp())
            for _ in range(rnd.randint(8, 55)):
                ts += 60
                pct[key] = min(100.0, pct[key] + rnd.uniform(0.05, 0.12))
                lines[t.strftime("%Y-%m")].append(f"{ts},60,{key},{pct[key]:.2f}")
    for month, rows in lines.items():
        (RAW / f"ticks-{month}.csv").write_text("\n".join(rows) + "\n")
    (RAW / "books.tsv").write_text("".join(f"{k}\t{t}\n" for k, t, _ in books))
    ev, hl = [], []
    now = int(datetime.now().timestamp())
    for i in range(40):
        ts = now - rnd.randint(0, 29) * 86400 - rnd.randint(0, 80000)
        key = rnd.choice(["B0SAMPLE03", "B0SAMPLE03", "B0SAMPLE01", ""])
        ev.append(f"{ts},freeze,{rnd.randint(2000, 14000)},{key}")
    ev.append(f"{now - 5 * 86400},restart,KPPMainApp,B0SAMPLE03")
    ev.append(f"{now - 3 * 86400},reboot,3,")
    for h in range(0, 30 * 24, 2):
        ts = now - h * 3600
        hl.append(f"{ts},1,{rnd.randint(20000, 40000)},{rnd.randint(120000, 200000) - h * 40},{rnd.randint(30000, 90000)},0,{h * 3600},1.5")
    month = datetime.now().strftime("%Y-%m")
    (RAW / f"events-{month}.csv").write_text("\n".join(sorted(ev)) + "\n")
    (RAW / f"health-{month}.csv").write_text("\n".join(sorted(hl)) + "\n")
    print(f"sample: демо-данные в {RAW}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("sync").set_defaults(fn=cmd_sync)
    b = sub.add_parser("build")
    b.add_argument("--demo", action="store_true", help="собрать из data/demo в output/demo-*")
    b.set_defaults(fn=cmd_build)
    sub.add_parser("sample").set_defaults(fn=cmd_sample)
    sub.add_parser("pull").set_defaults(fn=cmd_pull)
    sub.add_parser("pdf").set_defaults(fn=cmd_pdf)
    on = sub.add_parser("online")
    on.add_argument("--force", action="store_true", help="пересобрать, даже если новых данных нет")
    on.set_defaults(fn=cmd_online)
    o = sub.add_parser("obsidian")
    o.add_argument("--dry-run", action="store_true", help="показать изменения, ничего не записывая")
    o.set_defaults(fn=cmd_obsidian)
    args = p.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()

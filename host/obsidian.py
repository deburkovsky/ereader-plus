"""KindlePlus -> Obsidian. Меняет только то, о чём договорились, и никогда не стирает ручные данные.

Папки и имена заметок — в config.env (OBSIDIAN_*), см. config.example.env.

1. <OBSIDIAN_JOURNAL>/<дата>.md — свойство `чтение_мин`; при >= GOAL_MIN (5) отмечает пункт-галочку <OBSIDIAN_HABIT>.
   Заметку дня не создаёт: если её нет, день пропускается.
2. <OBSIDIAN_BOOKS>/<книга>.md — блок «Чтение на Kindle» в начале текста заметки (между метками kindleplus),
   обновляется целиком; остальной текст не трогается;
   «Начал читать» — только если пусто и книга начата при работающем трекере (прогресс < 5 %);
   «Закончил» — только если пусто и прогресс >= 99 %.
3. <OBSIDIAN_STATS_NOTE> — генерируется целиком (тепловая карта, цифры, книги).
"""
from __future__ import annotations

import html
import os
import re
from collections import defaultdict
from datetime import date, datetime, timedelta
from pathlib import Path

import kpconfig  # noqa: E402

# всё про структуру хранилища — в config.env (образец: config.example.env)
VAULT = Path(os.path.expanduser(os.environ.get("KINDLEPLUS_VAULT") or kpconfig.get("OBSIDIAN_VAULT", "~/Documents/Obsidian Vault")))
JOURNAL = VAULT / kpconfig.get("OBSIDIAN_JOURNAL", "Journal")
JOURNAL_DATE = kpconfig.get("OBSIDIAN_JOURNAL_DATE", "%Y-%m-%d")
BOOKS = VAULT / kpconfig.get("OBSIDIAN_BOOKS", "Books")
STATS_NOTE = VAULT / kpconfig.get("OBSIDIAN_STATS_NOTE", "Reading stats.md")
HABIT = kpconfig.get("OBSIDIAN_HABIT", "Почитать книгу")
GOAL_MIN = 5          # галочка «Почитать книгу 15 минут» ставится уже от 5 минут
DAYS_BACK = 60


# ---------- frontmatter ----------
# «---» в начале файла (возможен BOM и \r\n), свойства, «---». Пустой блок «---\n---» тоже валиден.
FM_RE = re.compile(r"\A(\ufeff?)---(\r?\n)(?:---|(.*?)\r?\n---)[ \t]*(?=\r?\n|\Z)", re.S)


def _fm(text: str):
    m = FM_RE.match(text)
    if not m:
        return None
    nl = m.group(2)
    body = m.group(3)
    lines = body.split(nl) if body else []
    return m, nl, lines


def _fm_rebuild(text: str, m, nl: str, lines: list[str]) -> str:
    head = m.group(1) + "---" + nl + (nl.join(lines) + nl if lines else "") + "---"
    return head + text[m.end():]


def fm_end(text: str) -> int:
    """позиция сразу после закрывающей --- (или 0, если свойств нет)"""
    m = FM_RE.match(text)
    return m.end() if m else 0


def get_fm(text: str, key: str) -> str | None:
    parts = _fm(text)
    if not parts:
        return None
    for line in parts[2]:
        if line.split(":", 1)[0].strip() == key:
            return line.split(":", 1)[1].strip() if ":" in line else ""
    return None


def del_fm(text: str, key: str) -> str:
    parts = _fm(text)
    if not parts:
        return text
    m, nl, lines = parts
    kept = [l for l in lines if l.split(":", 1)[0].strip() != key]
    return text if kept == lines else _fm_rebuild(text, m, nl, kept)


def set_fm(text: str, key: str, value: str, only_if_empty: bool = False) -> str:
    parts = _fm(text)
    if not parts:
        return text                              # нет свойств — ничего не трогаем
    m, nl, lines = parts
    for i, line in enumerate(lines):
        if line.split(":", 1)[0].strip() == key:
            cur = line.split(":", 1)[1].strip() if ":" in line else ""
            if only_if_empty and cur:
                return text
            if cur == value:
                return text
            lines[i] = f"{key}: {value}"
            break
    else:
        lines.append(f"{key}: {value}")
    return _fm_rebuild(text, m, nl, lines)


# ---------- сопоставление книг ----------

def norm(s: str) -> str:
    import unicodedata
    s = unicodedata.normalize("NFC", s).lower().replace("ё", "е")
    s = re.sub(r"[^\w]+", " ", s, flags=re.U)
    return re.sub(r"\s+", " ", s).strip()


def book_index() -> list[tuple[str, Path]]:
    out = []
    for p in BOOKS.glob("*.md"):
        out.append((norm(p.stem), p))
        text = p.read_text(errors="replace")
        m = re.search(r"^aliases:\s*\n((?:\s+-\s*.+\n)+)", text, re.M)
        if m:
            for alias in re.findall(r"-\s*(.+)", m.group(1)):
                out.append((norm(alias), p))
    return [(k, p) for k, p in out if len(k) >= 5]


def match_book(title: str, index: list[tuple[str, Path]]) -> Path | None:
    """Заметка книги по названию с Kindle. Точное совпадение (название или alias) — сразу.
    Иначе название заметки целиком (словами, >= 8 знаков) внутри названия с Kindle — например,
    «Tolkien - The Hobbit» -> «The Hobbit». Если подходят разные заметки одинаково хорошо — None."""
    t = norm(title)
    exact = {p for k, p in index if k == t}
    if len(exact) == 1:
        return exact.pop()
    if len(exact) > 1:
        return None
    best_len, best = 0, set()
    for key, path in index:
        if len(key) >= 8 and f" {key} " in f" {t} ":
            if len(key) > best_len:
                best_len, best = len(key), {path}
            elif len(key) == best_len:
                best.add(path)
    if len(best) == 1:
        return best.pop()
    if best:
        return None
    return match_translit(t, index)


_CYR = dict(zip("абвгдеёжзийклмнопрстуфхцчшщъыьэюя",
                "a b v g d e e zh z i i k l m n o p r s t u f h c ch sh sh _ i _ e iu ia".split()))


def skeleton(s: str) -> list[str]:
    """Слова в «грубой латинице»: Преступление и -> prestuplenie i, и ii/iy -> ii.
    Kindle часто называет книгу по имени файла транслитом: fedor_dostoevskii_prestuplenie_i_nakazanie."""
    s = "".join(_CYR.get(ch, ch) for ch in norm(s.replace("_", " "))).replace("_", "")
    for a, b in (("shch", "sh"), ("kh", "h"), ("ts", "c"), ("yu", "iu"), ("ya", "ia"), ("ju", "iu"),
                 ("ja", "ia"), ("y", "i"), ("j", "i"), ("x", "ks"), ("w", "v")):
        s = s.replace(a, b)
    s = re.sub(r"(.)\1+", r"\1", s)                    # lennard -> lenard
    return s.split()


def match_translit(t: str, index: list[tuple[str, Path]]) -> Path | None:
    """Запасной путь: начало названия заметки встречается подряд в названии с Kindle (в транслите).
    Последнее слово на Kindle может быть обрезано. Нужно >= 2 слов и >= 10 букв, победитель — один."""
    kw = skeleton(t)
    best_len, best = 0, set()
    for key, path in index:
        nw = skeleton(key)
        for i in range(len(kw)):
            n = 0
            while (n < len(nw) and i + n < len(kw) and
                   (kw[i + n] == nw[n] or (i + n == len(kw) - 1 and len(kw[i + n]) >= 4 and nw[n].startswith(kw[i + n])))):
                n += 1
            size = sum(len(w) for w in nw[:n])
            if n >= 2 and size >= 10:
                if size > best_len:
                    best_len, best = size, {path}
                elif size == best_len:
                    best.add(path)
    return best.pop() if len(best) == 1 else None


# ---------- блок «Чтение на Kindle» в заметке книги ----------

MONTHS = "января февраля марта апреля мая июня июля августа сентября октября ноября декабря".split()


def ru_date(d: date) -> str:
    return f"{d.day} {MONTHS[d.month - 1]} {d.year}"


def when(d: date) -> str:
    delta = (date.today() - d).days
    rel = {0: "сегодня", 1: "вчера"}.get(delta, f"{delta} дн. назад" if delta < 30 else "")
    return ru_date(d) + (f" · {rel}" if rel else "")


def book_block(b, sessions: list, fmt_h, timer: dict | None = None, ai: list | None = None) -> str:
    pct = round(b.pct)
    if b.pct < 0.5 and timer and 0 < timer.get("pct_left", 1) < 1:
        pct = round((1 - timer["pct_left"]) * 100)          # Kindle не отдал процент — берём из его таймера
    first = datetime.fromtimestamp(sessions[0].start).date()
    last = datetime.fromtimestamp(sessions[-1].end).date()
    rows = []
    if timer and timer["total_s"] > 0:
        # Таймер самой читалки: вся история книги, в том числе до установки KindlePlus
        rows.append(("Время в книге", f"**{fmt_h(timer['total_s'])}** — по таймеру Kindle, за всю историю книги"))
        if pct < 100 and timer["left_s"] > 0:
            rows.append(("Осталось", f"{fmt_h(timer['left_s'])} — оценка Kindle по твоей скорости"))
            rows.append(("Вся книга", f"≈ {fmt_h(timer['total_s'] + timer['left_s'])}"))
        if timer["wpm"]:
            rows.append(("Скорость чтения", f"{timer['wpm']} слов в минуту"))
    rows += [
        ("Записано KindlePlus", f"{fmt_h(b.seconds)} за {b.sessions} {plural(b.sessions, 'сессию', 'сессии', 'сессий')}"),
        ("Средняя сессия", fmt_h(b.seconds // max(1, b.sessions))),
    ]
    if b.pct_per_hour:
        rows.append(("Скорость", f"{str(b.pct_per_hour).replace('.', ',')} % в час"))
    if b.hours_left is not None and pct < 100 and not (timer and timer["left_s"] > 0):
        # темп: сколько минут в день уходит на эту книгу за последние 14 дней
        since = datetime.now().timestamp() - 14 * 86400
        per_day = sum(x.seconds for x in sessions if x.end >= since) / 14 / 3600
        eta = f"≈ {str(b.hours_left).replace('.', ',')} ч чтения"
        if per_day > 0:
            eta += f" — примерно {max(1, round(b.hours_left / per_day))} дн. в нынешнем темпе"
        rows.append(("До конца", eta))
    rows.append(("Первая сессия на Kindle", ru_date(first)))
    rows.append(("Последний раз", ru_date(last)))

    out = [f"> [!info] Чтение на Kindle — {pct} %", f'> <progress value="{pct}" max="100"></progress>', ">",
           "> | | |", "> |---|---|"]
    out += [f"> | {k} | {v} |" for k, v in rows]
    out += [">", "> **Последние сессии**"]
    for x in reversed(sessions[-5:]):
        a, z = datetime.fromtimestamp(x.start), datetime.fromtimestamp(x.end)
        moved = f" · {x.pct_start:.0f} → {x.pct_end:.0f} %" if x.pct_end - x.pct_start >= 0.5 else ""
        out.append(f"> - {a:%d.%m} · {a:%H:%M}–{z:%H:%M} · {fmt_h(x.seconds)}{moved}")
    if ai:
        out += [">", "> **Спрашивал у ИИ**"]
        for ts, q, a in ai[-8:][::-1]:
            out.append(f"> - **{q}** ({datetime.fromtimestamp(ts):%d.%m}) — {a}")
    return "\n".join(out)


def plural(n: int, one: str, few: str, many: str) -> str:
    n = abs(n) % 100
    if 11 <= n <= 14:
        return many
    return {1: one, 2: few, 3: few, 4: few}.get(n % 10, many)


# Блок узнаём по заголовку выноски — без служебных меток в тексте заметки.
HEAD_RE = re.compile(r"^> \[!info\][+-]? Чтение на Kindle\b.*$", re.M)
MARK_RE = re.compile(r"^[ \t]*<!-- (?:kindle|stock)plus:(?:begin|end)\b.*?-->[ \t]*(?:\r?\n|\Z)", re.M)


def put_block(text: str, block: str) -> str | None:
    """Заменить выноску «Чтение на Kindle»; если её нет — вставить после свойств.
    Две выноски сразу -> None (не угадываем, какую трогать)."""
    text = MARK_RE.sub("", text)                      # старые метки <!-- kindleplus:… --> убираем
    nl = "\r\n" if "\r\n" in text else "\n"
    heads = list(HEAD_RE.finditer(text))
    if len(heads) > 1:
        return None
    if heads:
        start = heads[0].start()
        end = start
        while end < len(text):                        # выноска — подряд идущие строки на «>»
            stop = text.find("\n", end)
            stop = len(text) if stop < 0 else stop + 1
            if not text[end:stop].startswith(">"):
                break
            end = stop
        tail = nl if text[start:end].endswith("\n") else ""
        return text[:start] + block.replace("\n", nl) + tail + text[end:]
    end = fm_end(text)
    if end == 0:
        return block.replace("\n", nl) + nl + nl + text
    return text[:end] + nl + nl + block.replace("\n", nl) + text[end:]


# ---------- запись ----------

class Writer:
    def __init__(self, dry: bool):
        self.dry, self.changes = dry, []

    def write(self, path: Path, old: str, new: str, what: str) -> None:
        if old == new:
            return
        import time as _t
        try:
            if _t.time() - path.stat().st_mtime < 180:          # правится прямо сейчас — в следующий раз
                self.changes.append(f"{path.relative_to(VAULT)}: отложено (заметку только что меняли)")
                return
        except OSError:
            return
        self.changes.append(f"{path.relative_to(VAULT)}: {what}")
        if not self.dry:
            tmp = path.with_suffix(".kindleplus.tmp")
            tmp.write_text(new)
            tmp.replace(path)


MARK = "%%kindleplus%%"


SUFFIX = " – 📖 "     # всё после этого в пункте про чтение — наше (обновляется), до — твоё


CHECK_RE = re.compile(r"^((?:[ \t]*>)*[ \t]*[-*+][ \t]+)\[([ xX])\]([ \t]*" + re.escape(HABIT) + r"[^\r\n]*?)(\r?)$", re.M)
ITEM = r"(?:\[\[[^\]\r\n]+\]\]|[^,—\r\n]+?) — ≈?\d+ мин"
OURS_RE = re.compile(r" – 📖 " + ITEM + r"(?:, " + ITEM + r")*")


def journal_books(text: str, books: list[str], tick: bool = False) -> str:
    """В пункте-галочке «Почитать книгу…» (первом после свойств): наш хвост « – 📖 [[книга]] — N мин»
    заменить или дописать; всё, что пользователь дописал после, сохраняется. tick — отметить галочку."""
    text = "\n".join(l for l in text.split("\n") if MARK not in l)    # старый формат отдельными строками
    start = fm_end(text)
    m = CHECK_RE.search(text, start)
    if not m:
        return text
    lead, box, body, cr = m.group(1), m.group(2), m.group(3), m.group(4)
    new_suffix = (" – 📖 " + ", ".join(books)) if books else ""
    if OURS_RE.search(body):
        body = OURS_RE.sub(lambda _: new_suffix, body, count=1)
    elif new_suffix:
        bid = re.search(r"\s\^[\w-]+$", body)          # ^block-id должен остаться последним
        body = body[:bid.start()] + new_suffix + body[bid.start():] if bid else body + new_suffix
    if tick:
        box = "x" if box == " " else box
    return text[:m.start()] + f"{lead}[{box}]{body}{cr}" + text[m.end():]


BOOX_LINE_RE = re.compile(r"^(?:[ \t]*>)*[ \t]+[-*+][ \t]+Boox: [^\r\n]*\r?$")


def boox_lines(day: dict | None, titles_index: list) -> list[str]:
    """«Boox: [[книга]] — N мин» и отдельной строкой «Boox: статьи — 45 эссе — N мин»."""
    if not day:
        return []
    out = []
    books = sorted(day.get("book", {}).items(), key=lambda kv: -kv[1])
    items = [f"{book_link(t, titles_index)} — {round(sec / 60)} мин" for t, sec in books if sec >= 60]
    if items:
        out.append("Boox: " + ", ".join(items))
    arts = sorted(day.get("articles", {}).items(), key=lambda kv: -kv[1])
    items = [f"{t} — {round(sec / 60)} мин" for t, sec in arts if sec >= 60]
    if items:
        out.append("Boox: статьи — " + ", ".join(items))
    return out


def journal_boox(text: str, lines: list[str]) -> str:
    """Под пунктом-галочкой «Почитать книгу…»: наши подпункты «Boox: …» заменить/добавить/убрать."""
    start = fm_end(text)
    m = CHECK_RE.search(text, start)
    if not m:
        return text
    quote = re.match(r"^((?:[ \t]*>)*)", m.group(1)).group(1)
    indent = re.match(r"^(?:[ \t]*>)*([ \t]*)", m.group(1)).group(1)
    cr = m.group(4)
    pos = m.end()
    rest = text[pos:]
    # снять уже записанные нами подпункты сразу под пунктом
    parts = rest.split("\n")
    i = 1                                   # parts[0] — хвост строки галочки (пусто)
    while i < len(parts) and BOOX_LINE_RE.match(parts[i]):
        i += 1
    new = [f"{quote}{indent}\t- {l}{cr}" for l in lines]
    parts = parts[:1] + new + parts[i:]
    return text[:pos] + "\n".join(parts)


def update_journal(daily: dict[str, int], w: Writer, per_book: dict | None = None, titles_index: list | None = None,
                   boox: dict | None = None) -> None:
    """Все заметки дня за DAYS_BACK дней: есть чтение — пишем; чтения больше нет (пересчёт) — убираем своё."""
    today = date.today()
    for i in range(DAYS_BACK + 1):
        d = today - timedelta(days=i)
        iso = d.isoformat()
        note = JOURNAL / f"{d.strftime(JOURNAL_DATE)}.md"
        if not note.exists():
            continue
        try:
            old = note.read_text(errors="replace")
        except OSError:
            continue
        minutes = daily.get(iso, 0)
        parts = []
        if per_book is not None:
            books = sorted(per_book.get(iso, {}).items(), key=lambda kv: -kv[1][0])
            parts = [f"{book_link(title, titles_index or [])} — {'≈' if est else ''}{round(sec / 60)} мин"
                     for title, (sec, est) in books if sec >= 60]
        if minutes > 0:
            new = set_fm(old, "чтение_мин", str(minutes))
            new = journal_books(new, parts, tick=minutes >= GOAL_MIN)
            what = f"чтение_мин={minutes}" + (f", галочка (≥{GOAL_MIN} мин) ✓" if minutes >= GOAL_MIN else "")
        else:
            new = journal_books(del_fm(old, "чтение_мин"), [])   # галочку, поставленную тобой, не снимаем
            what = "чтение убрано (пересчёт)"
        bl = boox_lines((boox or {}).get(iso), titles_index or [])
        new = journal_boox(new, bl)
        if bl:
            what += "; " + "; ".join(bl)
        w.write(note, old, new, what)


def update_books(books: list, first_pct: dict[str, float], w: Writer,
                 sessions: dict | None = None, fmt_h=None, timer: dict | None = None,
                 ai: dict | None = None) -> list[str]:
    index = book_index()
    unmatched = []
    for b in books:
        if b.key == "unknown":
            continue
        note = match_book(b.title, index)
        if not note:
            unmatched.append(b.title)
            continue
        try:
            old = note.read_text(errors="replace")
        except OSError:
            continue
        new = old
        for legacy in ("Kindle прогресс", "Kindle минут", "Kindle дата", "Kindle время ч", "Kindle последний раз"):
            new = del_fm(new, legacy)                     # раньше писали в свойства — теперь в текст
        if sessions and sessions.get(b.key):
            blocked = put_block(new, book_block(b, sessions[b.key], fmt_h, (timer or {}).get(b.key), (ai or {}).get(b.key)))
            if blocked is None:
                w.changes.append(f"{note.relative_to(VAULT)}: пропущено — в заметке две выноски «Чтение на Kindle», оставь одну")
                continue
            new = blocked
        if first_pct.get(b.key, 100) < 5:
            new = set_fm(new, "Начал читать", b.first, only_if_empty=True)
        if b.pct >= 99:
            new = set_fm(new, "Закончил", b.last, only_if_empty=True)
        w.write(note, old, new, f"{b.pct:.0f}%, {round(b.seconds / 60)} мин")
    return unmatched


# ---------- заметка «Статистика чтения» ----------

def heatmap_svg(daily: dict[str, int], weeks: int = 53) -> str:
    today = date.today()
    start = today - timedelta(days=today.weekday() + (weeks - 1) * 7)
    cell, gap, lab, top = 11, 3, 22, 16
    palette = [(1, "#ebe7df"), (15, "#c6dccf"), (30, "#93bfa6"), (60, "#5f9a7d"), (90, "#3d6b5a")]
    out, months = [], []
    for i in range(weeks * 7):
        d = start + timedelta(days=i)
        if d > today:
            break
        col, row = divmod(i, 7)
        m = daily.get(d.isoformat(), 0)
        fill = next((c for lim, c in palette if m < lim), "#1f3d32")
        x, y = lab + col * (cell + gap), top + row * (cell + gap)
        out.append(f'<rect x="{x}" y="{y}" width="{cell}" height="{cell}" rx="2" fill="{fill}"><title>{d:%d.%m}: {m} мин</title></rect>')
        if row == 0 and d.day <= 7:
            months.append(f'<text x="{x}" y="10" font-size="9" fill="#888">{"янв фев мар апр май июн июл авг сен окт ноя дек".split()[d.month - 1]}</text>')
    labels = "".join(f'<text x="0" y="{top + r * (cell + gap) + 9}" font-size="9" fill="#888">{n}</text>' for r, n in ((0, "пн"), (2, "ср"), (4, "пт")))
    w = lab + weeks * (cell + gap)
    return f'<svg viewBox="0 0 {w} {top + 7 * (cell + gap)}" width="100%">{"".join(months)}{labels}{"".join(out)}</svg>'


def genre_stats(per_note_sec: dict[str, int]) -> list[tuple[str, int, float, float]]:
    """[(жанр, книг, % книг, % времени)] по data/genres.json; книги — заметки в OBSIDIAN_BOOKS."""
    import json
    gpath = Path(__file__).resolve().parent.parent / "data" / "genres.json"
    if not gpath.exists():
        return []
    genre_of = {norm(b): g for g, books in json.loads(gpath.read_text()).items() for b in books}
    notes = [p.stem for p in BOOKS.glob("*.md") if norm(p.stem) in genre_of]
    cnt, sec = defaultdict(int), defaultdict(int)
    for n in notes:
        g = genre_of[norm(n)]
        cnt[g] += 1
        sec[g] += per_note_sec.get(n, 0)
    tb, ts = sum(cnt.values()) or 1, sum(sec.values()) or 1
    rows = [(g, cnt[g], 100 * cnt[g] / tb, 100 * sec[g] / ts) for g in cnt]
    return sorted(rows, key=lambda r: (r[3], r[2]), reverse=True)


def genres_svg(rows) -> str:
    """Горизонтальные столбики как в Goodreads-графике: синий — доля книг, оранжевый — доля времени."""
    if not rows:
        return ""
    lab, bar, gap, top = 230, 11, 10, 34
    w = 760
    span = w - lab - 60
    mx = max(max(r[2], r[3]) for r in rows) or 1
    out = [f'<rect x="{lab}" y="6" width="12" height="12" fill="#4A9EB7"/><text x="{lab + 18}" y="16" font-size="12" fill="#888">доля книг</text>',
           f'<rect x="{lab + 120}" y="6" width="12" height="12" fill="#E8833A"/><text x="{lab + 138}" y="16" font-size="12" fill="#888">доля времени чтения</text>']
    for i, (g, n, pb, pt) in enumerate(rows):
        y = top + i * (2 * bar + gap)
        out.append(f'<text x="{lab - 8}" y="{y + bar + 4}" font-size="12" text-anchor="end" fill="currentColor">{html.escape(g)} ({n})</text>')
        out.append(f'<rect x="{lab}" y="{y}" width="{span * pb / mx:.1f}" height="{bar}" fill="#4A9EB7"><title>{pb:.0f}% книг</title></rect>')
        out.append(f'<rect x="{lab}" y="{y + bar}" width="{span * pt / mx:.1f}" height="{bar}" fill="#E8833A"><title>{pt:.0f}% времени</title></rect>')
        out.append(f'<text x="{lab + span * max(pb, pt) / mx + 6:.1f}" y="{y + bar + 4}" font-size="11" fill="#888">{pb:.0f}% · {pt:.0f}%</text>')
    h = top + len(rows) * (2 * bar + gap)
    return f'<svg viewBox="0 0 {w} {h}" width="100%">{"".join(out)}</svg>'


def book_link(title: str, index: list) -> str:
    """Ссылка на заметку книги в OBSIDIAN_BOOKS, если она есть; иначе просто название."""
    note = match_book(title, index)
    return f"[[{note.stem}]]" if note else title


def stats_note(st, fmt_h, timer: dict | None = None, genres: list | None = None) -> str:
    today = date.today()
    last14 = [(today - timedelta(days=i)) for i in range(13, -1, -1)]
    week = sum(st.daily.get(d.isoformat(), 0) for d in last14[-7:])
    rows14 = "\n".join(f"| {d:%d.%m} {'пн вт ср чт пт сб вс'.split()[d.weekday()]} | {st.daily.get(d.isoformat(), 0)} мин | "
                       f"{'✓' if st.daily.get(d.isoformat(), 0) >= GOAL_MIN else ''} |" for d in reversed(last14))
    index = book_index()
    timer = timer or {}

    def left(b) -> str:
        t = timer.get(b.key, {})
        if t.get("left_s") and b.pct < 99:
            return fmt_h(t["left_s"])
        return fmt_h(int(b.hours_left * 3600)) if b.hours_left is not None else "—"

    books = "\n".join(
        f"| {book_link(b.title, index)} | {b.pct:.0f}% | {fmt_h(max(timer.get(b.key, {}).get('total_s', 0), b.seconds))} | "
        f"{b.sessions} | {left(b)} | {b.last[8:10]}.{b.last[5:7]} |" for b in st.books[:20])
    h = st.health or {}
    return f"""---
tags:
  - чтение
обновлено: {datetime.now():%Y-%m-%dT%H:%M}
---
> Генерируется KindlePlus автоматически раз в день — правки вручную будут перезаписаны.

**Сегодня:** {st.daily.get(today.isoformat(), 0)} мин · **7 дней:** {week} мин · **Серия:** {st.streak_current} дн. (рекорд {st.streak_best}) · **Всего:** {fmt_h(st.total_seconds)}

### Год чтения
{heatmap_svg(st.daily)}

### Жанры
{genres_svg(genres or [])}

### Последние 14 дней
| День | Чтение | ≥{GOAL_MIN} мин |
|---|---|---|
{rows14}

### Книги
| Книга | Прогресс | Время | Сессий | Осталось | Последний раз |
|---|---|---|---|---|---|
{books}

### Здоровье Kindle (30 дней)
Зависаний: {h.get('freezes', 0)} · самое долгое: {h.get('longest_sec', 0)} с · падений читалки: {h.get('crashes', 0)} · без перезагрузки: {h.get('uptime_days', '—')} дн.
"""


def run(st, first_pct: dict[str, float], fmt_h, dry: bool = False, sessions: dict | None = None,
        timer: dict | None = None, ai: dict | None = None, per_book: dict | None = None,
        boox: dict | None = None) -> list[str]:
    # время по заметкам книг (для жанров): название из Kindle/истории -> заметка
    index = book_index()
    per_note: dict[str, int] = defaultdict(int)
    for day in (per_book or {}).values():
        for title, (sec, _) in day.items():
            note = match_book(title, index)
            if note:
                per_note[note.stem] += sec
    genres = genre_stats(per_note)
    if not VAULT.exists():
        raise SystemExit(f"Нет хранилища Obsidian: {VAULT}")
    w = Writer(dry)
    update_journal(st.daily, w, per_book, book_index(), boox)
    unmatched = update_books(st.books, first_pct, w, sessions, fmt_h, timer, ai)
    old = STATS_NOTE.read_text() if STATS_NOTE.exists() else ""
    new = stats_note(st, fmt_h, timer, genres)
    # не перезаписывать ради одной строки «обновлено»
    if re.sub(r"обновлено: .*", "", old) != re.sub(r"обновлено: .*", "", new):
        w.changes.append(f"{STATS_NOTE.relative_to(VAULT)}: пересобрана")
        if not dry:
            tmp = STATS_NOTE.with_suffix(".kindleplus.tmp")
            tmp.write_text(new)
            tmp.replace(STATS_NOTE)
    for t in unmatched:
        w.changes.append(f"(нет заметки для книги «{t}»)")
    return w.changes

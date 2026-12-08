import unittest
from datetime import date, datetime, timedelta

from stats import Tick, build_sessions, compute, streaks


def ts(day: int, hour: int, minute: int = 0) -> int:
    return int(datetime(2026, 11, day, hour, minute).timestamp())


class SessionsTest(unittest.TestCase):
    def test_gap_splits_session(self):
        ticks = [Tick(ts(1, 20, m), 60, "A", 10 + m * 0.1) for m in range(1, 11)]
        ticks += [Tick(ts(1, 22, m), 60, "A", 20) for m in range(1, 4)]
        s = build_sessions(ticks)
        self.assertEqual(len(s), 2)
        self.assertEqual(s[0].seconds, 600)

    def test_book_change_splits_session(self):
        ticks = [Tick(ts(1, 20, 1), 60, "A", 1), Tick(ts(1, 20, 2), 60, "B", 1)]
        self.assertEqual(len(build_sessions(ticks)), 2)


class StreakTest(unittest.TestCase):
    def test_streak_counts_from_yesterday_if_today_empty(self):
        today = date(2026, 11, 10)
        days = {today - timedelta(days=i) for i in (1, 2, 3, 5)}
        self.assertEqual(streaks(days, today), (3, 3))


class ComputeTest(unittest.TestCase):
    def test_small_pct_is_not_rescaled(self):
        # первая сессия новой книги < 1% — раньше это превращалось в 100% и «Закончил»
        ticks = [Tick(ts(2, 21, m), 60, "A", 0.10 + m * 0.002) for m in range(1, 31)]
        st = compute(ticks, {"A": "Book"}, today=date(2026, 11, 2))
        b = st.books[0]
        self.assertEqual(b.title, "Book")
        self.assertAlmostEqual(b.pct, 0.16, places=2)
        self.assertEqual(st.total_seconds, 1800)
        self.assertEqual(st.streak_current, 1)


class HealthTest(unittest.TestCase):
    def test_freezes_grouped_by_book(self):
        import tempfile, time
        from pathlib import Path
        from stats import compute_health
        now = int(time.time())
        with tempfile.TemporaryDirectory() as d:
            raw = Path(d)
            (raw / "events-2026-11.csv").write_text(
                f"{now},freeze,5050,A\n{now},freeze,11855,A\n{now},stall,30,\n{now},restart,KPPMainApp,A\n")
            (raw / "health-2026-11.csv").write_text(f"{now},1,30000,170000,50000,0,864000,2.1\n")
            h = compute_health(raw, {"A": "Book A"})
        self.assertEqual(h["freezes"], 3)
        self.assertEqual(h["crashes"], 1)
        self.assertEqual(h["longest_sec"], 30.0)
        self.assertEqual(h["uptime_days"], 10.0)
        self.assertEqual(h["by_book"][0]["title"], "Book A")
        self.assertEqual(h["by_book"][0]["count"], 2)


class ObsidianSafetyTest(unittest.TestCase):
    def setUp(self):
        import obsidian
        self.o = obsidian

    def test_crlf_and_bom_frontmatter(self):
        t = "\ufeff---\r\ntags: a\r\n---\r\nтекст\r\n"
        out = self.o.set_fm(t, "чтение_мин", "20")
        self.assertTrue(out.startswith("\ufeff---\r\ntags: a\r\nчтение_мин: 20\r\n---\r\n"))
        self.assertIn("текст", out)

    def test_empty_frontmatter_does_not_touch_body(self):
        t = "---\n---\nтело\n\n---\n##### Раздел\n"
        out = self.o.set_fm(t, "чтение_мин", "20")
        self.assertEqual(out, "---\nчтение_мин: 20\n---\nтело\n\n---\n##### Раздел\n")

    def test_no_frontmatter_untouched(self):
        self.assertEqual(self.o.set_fm("просто текст\n---\nещё", "x", "1"), "просто текст\n---\nещё")

    def test_suffix_only_on_checkbox_and_keeps_user_tail(self):
        t = ("---\na: 1\n---\nУтро. Почитать книгу хотел.\n"
             "- [ ] Почитать книгу 15 минут – 📖 [[A]] — 5 мин ✅ 2026-11-13 ^blk\n"
             "- [ ] Почитать книгу 15 минут\n")
        out = self.o.journal_books(t, ["[[B]] — 20 мин"], tick=True)
        lines = out.split("\n")
        self.assertEqual(lines[3], "Утро. Почитать книгу хотел.")
        self.assertEqual(lines[4], "- [x] Почитать книгу 15 минут – 📖 [[B]] — 20 мин ✅ 2026-11-13 ^blk")
        self.assertEqual(lines[5], "- [ ] Почитать книгу 15 минут")          # вторую не трогаем

    def test_suffix_in_callout_and_block_id_stays_last(self):
        out = self.o.journal_books("> - [ ] Почитать книгу 15 минут ^x1\n", ["[[B]] — 7 мин"])
        self.assertEqual(out, "> - [ ] Почитать книгу 15 минут – 📖 [[B]] — 7 мин ^x1\n")

    def test_block_without_markers(self):
        new = "> [!info] Чтение на Kindle — 50 %\n> | a | b |"
        # старый формат с метками — метки исчезают, выноска заменяется
        old = "---\na: 1\n---\n\n<!-- kindleplus:begin x -->\n> [!info] Чтение на Kindle — 10 %\n> old\n<!-- kindleplus:end -->\nмои заметки\n"
        self.assertEqual(self.o.put_block(old, new), "---\na: 1\n---\n\n" + new + "\nмои заметки\n")
        # метку стёрли вручную (осталась одна end) — всё равно обновляем
        half = "> [!info] Чтение на Kindle — 10 %\n> old\n<!-- kindleplus:end -->\n\nтекст"
        self.assertEqual(self.o.put_block(half, new), new + "\n\nтекст")
        # повторный прогон ничего не меняет
        once = self.o.put_block("---\na: 1\n---\nтекст", new)
        self.assertEqual(self.o.put_block(once, new), once)
        self.assertNotIn("<!--", once)
        # две выноски — не трогаем
        self.assertIsNone(self.o.put_block(new + "\n\n" + new, new))

    def test_match_book_is_strict(self):
        from pathlib import Path as P
        idx = [(self.o.norm("Сила привычки"), P("a.md")), (self.o.norm("Деньги и власть"), P("b.md")),
               (self.o.norm("The Hobbit"), P("c.md"))]
        self.assertIsNone(self.o.match_book("Сила", idx))
        self.assertIsNone(self.o.match_book("Деньги", idx))
        self.assertEqual(self.o.match_book("Tolkien - The Hobbit", idx), P("c.md"))

    def test_match_book_translit_filename(self):
        from pathlib import Path as P
        idx = [(self.o.norm("Преступление и наказание. Роман в шести частях"), P("g.md")),
               (self.o.norm("Наказание без вины"), P("r.md")), (self.o.norm("The Hobbit"), P("c.md"))]
        self.assertEqual(self.o.match_book("fedor_dostoevskii_prestuplenie_i_nakazanie", idx), P("g.md"))
        self.assertEqual(self.o.match_book("dostoevsky_prestuplenie_i_nakaz", idx), P("g.md"))
        self.assertIsNone(self.o.match_book("prestupnyi_mir_romana", idx))


if __name__ == "__main__":
    unittest.main()


class BooxTest(unittest.TestCase):
    def test_load_boox_splits_articles(self):
        import tempfile
        from pathlib import Path
        from stats import load_boox, load_all
        with tempfile.TemporaryDirectory() as d:
            raw = Path(d)
            (raw / "boox").mkdir()
            (raw / "boox" / "books.tsv").write_text(
                "aaa\tЭссе\tПол Грэм\tarticles\t2\naaa\t45 эссе\tПол Грэм\tarticles\t3\n"
                "bbb\tВойна и мир\tЛев Толстой\tbook\t4\n")
            t0 = ts(28, 20)
            (raw / "boox" / "stat-2026-11.csv").write_text(
                f"{t0},60,aaa,1,100\n{t0 + 60},60,bbb,10,200\n{t0 + 60},60,bbb,10,200\n{t0 + 120},900,bbb,11,200\n")
            ticks, books = load_boox(raw)
            self.assertEqual(len(ticks), 2)                       # дубль и 900 с отброшены
            self.assertEqual(books["aaa"], ("45 эссе", "articles", "Пол Грэм"))  # свежее название
            all_ticks, titles = load_all(raw)
            self.assertEqual([t.key for t in all_ticks], ["boox:bbb"])  # статьи в книги не идут
            self.assertEqual(titles["boox:bbb"], "Война и мир")


class JournalBooxTest(unittest.TestCase):
    NOTE = "---\nдата: x\n---\n##### Образование\n- [ ] Duolingo\n- [x] Почитать книгу 15 минут – 📖 [[A]] — 25 мин\n\n- \n"

    def test_add_replace_remove(self):
        from obsidian import journal_boox
        t = journal_boox(self.NOTE, ["Boox: [[B]] — 10 мин", "Boox: статьи — 45 эссе — 5 мин"])
        self.assertIn("— 25 мин\n\t- Boox: [[B]] — 10 мин\n\t- Boox: статьи — 45 эссе — 5 мин\n\n- \n", t)
        t2 = journal_boox(t, ["Boox: [[B]] — 12 мин"])
        self.assertIn("— 25 мин\n\t- Boox: [[B]] — 12 мин\n\n", t2)
        self.assertNotIn("статьи", t2)
        self.assertEqual(journal_boox(t2, []), self.NOTE)

    def test_lines(self):
        from obsidian import boox_lines
        day = {"book": {"Война и мир": 1500}, "articles": {"45 эссе": 900, "Эссе Монтеня": 30}}
        self.assertEqual(boox_lines(day, []), ["Boox: Война и мир — 25 мин", "Boox: статьи — 45 эссе — 15 мин"])

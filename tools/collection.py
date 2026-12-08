#!/usr/bin/env python3
"""Собрать сборник статей (папка .md) в epub с меткой «kindleplus:сборник».

Метка (dc:subject) говорит Boox, что это не книга: время на неё не идёт в чтение_мин,
а в Бортовом журнале пишется строкой «Boox: статьи — …».

    python3 tools/collection.py <папка с .md> <название> <автор> [обложка.jpg] [-o выход.epub]

Подписи под заголовком («*Пол Грэм, июль 2023…*» или «Май 2004 года») оформляются как byline,
номера сносок разводятся по статьям (иначе [^1] из разных файлов склеиваются).
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TAG = "kindleplus:сборник"
CSS = ROOT / "output" / "books" / "book.css"


def prepare(src: Path, dst: Path, k: int) -> bool:
    t = src.read_text(errors="replace")
    t = re.sub(r"\[\^([^\]]+)\]", lambda m: f"[^e{k}-{m.group(1)}]", t)
    lines = t.split("\n")
    byline = False
    for i, l in enumerate(lines[:8]):
        s = l.strip()
        if re.match(r"^\*[^*].*\*$", s) or re.match(r"^[А-ЯЁ][а-яё]+ \d{4} года\.?$", s):
            lines[i] = f'<p class="byline">{s.strip("*")}</p>'
            byline = True
            break
    dst.write_text("\n".join(lines))
    return byline


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("dir", type=Path)
    ap.add_argument("title")
    ap.add_argument("author")
    ap.add_argument("cover", nargs="?", default="")
    ap.add_argument("-o", "--out", type=Path)
    a = ap.parse_args()
    files = sorted(a.dir.glob("*.md"))
    if not files:
        sys.exit(f"нет .md в {a.dir}")
    out = a.out or ROOT / "output" / "books" / f"{a.author} - {a.title}.epub"
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        n = sum(prepare(f, tmp / f.name, k) for k, f in enumerate(files))
        meta = tmp / "meta.yaml"
        meta.write_text(f'---\ntitle: "{a.title}"\ncreator: "{a.author}"\nlang: ru\nsubject: "{TAG}"\n---\n')
        cmd = ["pandoc", str(meta), *[str(tmp / f.name) for f in files], "-o", str(out),
               "--toc", "--toc-depth=1", "--split-level=1"]
        if CSS.exists():
            cmd += ["--css", str(CSS)]
        if a.cover:
            cmd += [f"--epub-cover-image={a.cover}"]
        subprocess.run(cmd, check=True)
    print(f"{out}  ({len(files)} статей, подписей {n}, метка «{TAG}»)")


if __name__ == "__main__":
    main()

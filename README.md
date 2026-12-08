# eReader Plus — KindlePlus

**Reading statistics, sync and AI for a jailbroken Kindle — without replacing the Kindle software. And a Kindle-style KOReader for Onyx Boox.**

[Русская версия](README.ru.md)

| Kindle: stats in your library | Kindle: today / streak / heatmap | Boox: home screen | Boox: library |
|---|---|---|---|
| ![](docs/screenshots/kindle-stats-cover.png) | ![](docs/screenshots/kindle-stats-today.png) | ![](docs/screenshots/boox-home.png) | ![](docs/screenshots/boox-library.png) |

Two independent parts, one idea: **keep the reader you like, add what is missing.**

- **Kindle** (jailbroken, stock firmware). The stock Kindle reader, store, fonts and design stay exactly as they are. KindlePlus quietly runs next to them: it tracks how long you read, shows the statistics as a document in your Kindle library, explains selected words with AI and syncs everything to *your own* private GitHub repository.
- **Onyx Boox** (Android). A carefully tuned KOReader that looks and behaves like a Kindle: Kindle-style footer and top bar, a "shelf" home screen, working frontlight and warm light sliders, fast e-ink refresh, AI explanations with voice input, and the same statistics sync.

Both devices feed one dashboard on your Mac and (optionally) your Obsidian daily notes.

---

## Kindle

Tested on **Kindle Oasis 10th gen, firmware 5.17.1.0.3**, jailbroken, with KUAL used once for installation. No KOReader, no custom reader — the stock Kindle software does all the reading.

**What you get**

- **Reading tracker.** A tiny background service checks once a minute whether a book is open and on which page. Minutes when no page was turned are not counted.
- **Statistics in your library.** "Reading statistics" appears as a document next to your books: today, last 7 days, streak, current book with progress and time left, a 26-week heatmap, hours of day, days of week, per-book speed.
- **AI card.** Select a word or a phrase — a few seconds later an explanation appears at the bottom of the page (via [OpenRouter](https://openrouter.ai), your key). Answers are saved for your notes.
- **Online sync.** On Wi-Fi the Kindle pushes its data to a private GitHub repository you own (fine-grained token limited to that one repo). The Mac pulls it, rebuilds the dashboard and updates Obsidian.
- **Optional sleep screen** with statistics, crash/freeze "black box", OTA blocking, safe speed tweaks ([docs/speed.md](docs/speed.md)).
- **Remote control without cables** through the same repository: run a command, take a screenshot, push an update — `just k '<command>'`, `just snap`, `just push`.

| Today | Year, hours, weekdays |
|---|---|
| ![](docs/screenshots/kindle-stats-today.png) | ![](docs/screenshots/kindle-stats-year.png) |

*Screenshots are generated from demo data (`just demo`).*

**Install**

```sh
brew install just gh            # macOS; Python 3.11+ is used for the host part
cp config.example.env config.env            # your private repo, Obsidian paths, Boox address
mkdir -p .secrets && cp .secrets.example/kindle.env.example .secrets/kindle.env   # token + repo (+ OpenRouter key)
just check
just deploy                     # Kindle connected over USB
```

On the Kindle: **KUAL → KindlePlus → 1. Probe** (changes nothing, writes a device report), then `just sync && just probe` on the Mac. If `sqlite3`, `eips`, `lipc-*` are present and the probe sees your books — **KUAL → KindlePlus → 2. Install**. The service starts on every boot; KUAL is no longer needed.

```sh
just stats      # pull data from the Kindle (USB) and build output/dashboard.html
just online     # pull what the Kindle pushed over Wi-Fi, rebuild, update Obsidian
just schedule   # run `just online` automatically (launchd)
just demo       # demo dashboard, no Kindle needed
```

Emergency off switch: create an empty file `KINDLEPLUS_OFF` in the Kindle root and reboot. Uninstall: **KUAL → KindlePlus → Uninstall** (data is kept).

---

## Onyx Boox — "KOReader Kindle"

Tested on **Onyx Boox Go 6 (Gen II), Android 13, firmware 4.2**. Most patches are plain KOReader user patches and work on other Android e-readers too.

| Top bar on tap | Light panel | AI: explain | Ask by voice | Footnotes |
|---|---|---|---|---|
| ![](docs/screenshots/boox-topbar.png) | ![](docs/screenshots/boox-light.png) | ![](docs/screenshots/boox-ai-explain.png) | ![](docs/screenshots/boox-voice.png) | ![](docs/screenshots/boox-footnote.png) |

| Reading | Dictionary + AI button | Inside the Articles folder |
|---|---|---|
| ![](docs/screenshots/boox-reading.png) | ![](docs/screenshots/boox-dictionary.png) | ![](docs/screenshots/boox-articles.png) |

*Boox screenshots: public-domain books from [Standard Ebooks](https://standardebooks.org), essays by Emerson and Thoreau from [Project Gutenberg](https://www.gutenberg.org).*

**What you get**

- **Kindle-like reading:** Kindle-style footer ("12 min left in chapter · 42%", tap to cycle), top bar on tap with **‹ Library**, TOC, search, Aa, bookmark; one font/margins setting for all books (per-book override on long-press of Aa).
- **Home "showcase":** the book you are reading as a big 3D cover with progress, time left and today's stats; recent books on a small shelf with real spines.
- **Library** with large covers, and a special **Articles** folder drawn as a fan / card drawer / magazine tray (long-press to switch).
- **Working frontlight + warm light** on Go 6 Gen II (Onyx SDK), sliders you can drag without lifting the finger; no Android shade, no navigation bar.
- **Fast e-ink UI refresh** (DU waveform for menus, crisp refresh for pages), Kindle-like gray text selection that follows the finger and does not jump to the next line on release.
- **Drag-to-skim** the progress bar with chapter name and "back to where I was".
- **AI explain** (definition + meaning in this book) and **voice input** for questions to the assistant — microphone → OpenRouter speech-to-text.
- **Long reads:** `just article story.md` turns an article into an EPUB with a generated "Longread" cover and sends it to the Boox.
- **Statistics sync** to the same private repo; books count as reading time, articles/collections are tracked separately.
- **Footnote crash fix** for this KOReader build on Android (book font in the footnote popup).

**Install** — see **[boox/README.md](boox/README.md)**: build the APK from official KOReader with one patch (`boox/apk/build.sh`), install ZenOS + Assistant plugins, copy the patches.

---

## Mac side: dashboard and Obsidian

`host/stats.py` merges Kindle + Boox data into `output/dashboard.html` and a PDF that goes back to the Kindle library. With `OBSIDIAN_*` set in `config.env` it also:

- writes reading minutes into the daily note (property `чтение_мин`) and ticks your "read" habit checkbox,
- adds a "Reading on Kindle" callout with progress and sessions to each book note,
- regenerates a "Reading statistics" note.

It never deletes what you wrote, skips notes edited in the last 3 minutes and logs every change.

## Privacy

- Your reading data goes only to **your** private GitHub repository. Tokens live in git-ignored files (`.secrets/`, `config.env`, `kp-sync.env` on the Boox) and are never printed.
- AI features send only the selected text / your question / your recording to OpenRouter, with your key.
- This repository contains no personal data: `tools/make_release.py` builds it from an allow-list and scans the result.

## Layout

```
device/      Kindle: service, tracker, sync, AI card, sleep screen, KUAL menu
host/        Mac: statistics, dashboard, PDF for Kindle, Obsidian
tools/       remote control, covers, articles → EPUB, Boox helpers
boox/        KOReader patches, modified ZenOS files, APK patch + build script
docs/        notes and screenshots
```

## Credits and license

Built on the shoulders of [KOReader](https://github.com/koreader/koreader) (AGPL-3.0), [ZenOS / Zen UI](https://github.com/AnthonyGress/zen_ui.koplugin) (GPL-3.0), [Assistant for KOReader](https://github.com/omer-faruq/assistant.koplugin) (GPL-3.0), [FBInk](https://github.com/NiLuJe/FBInk), KUAL and the Kindle jailbreak community.

KindlePlus is licensed under **GPL-3.0** (see [LICENSE](LICENSE)). Not affiliated with Amazon or Onyx. Jailbreaking voids warranties; you do this at your own risk.

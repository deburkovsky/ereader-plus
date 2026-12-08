# eReader Plus

**Small, careful upgrades for e-readers you already own.**
Reading statistics and an AI dictionary for a jailbroken **Kindle** — without replacing the Kindle software.
A fast, Kindle-like reading app for **Onyx Boox** — so you never have to touch Android.

[Русская версия](README.ru.md) · License: GPL-3.0

| Kindle: your stats as a book in the library | Kindle: select a word → AI card | Boox: home screen | Boox: library |
|---|---|---|---|
| ![](docs/screenshots/kindle-stats-cover.png) | ![](docs/screenshots/kindle-ai-howto.png) | ![](docs/screenshots/boox-home.png) | ![](docs/screenshots/boox-library.png) |

---

## Two independent kits. Take only what you need.

This repository holds **two separate things** that live together because I use both devices.
You do **not** need both — a Kindle owner installs only the Kindle kit, a Boox owner only the Boox kit.

| | 📕 **Kindle kit** | 📗 **Boox kit** |
|---|---|---|
| **For** | a jailbroken Kindle you want to keep *stock* | an Onyx Boox (Android) that should feel like a Kindle |
| **Changes the reader?** | No. The Kindle reader, store and design stay exactly as Amazon made them | Yes. You read in a tuned copy of KOReader |
| **Adds** | reading statistics · AI explanation of any selected word | Kindle-like home, library, top bar, footer · working light & warm light · AI + voice questions · statistics |
| **Needs** | jailbreak + KUAL (once) · optional: OpenRouter key, a computer | ADB once to install · optional: OpenRouter key |
| **Start here** | [Kindle kit ↓](#-kindle-kit) | [Boox kit ↓](#-boox-kit) and [boox/README.md](boox/README.md) |

Both kits can send your reading time to **your own private GitHub repository** — then one dashboard (and, if you like, your Obsidian notes) shows everything you read, on any device. That part is optional too.

---

## Why this exists

**Kindle.** I like the stock Kindle: the typography, the speed, the store, the way it just works. The jailbreak world mostly offers to *replace* the reader (KOReader and friends) — on a Kindle that always felt like a step back to me. I could not find a single option that keeps the Kindle a Kindle. Two things were missing, though:

1. **Statistics.** How much did I read today, this week, this year? Which book, how fast, how much is left? The Kindle keeps none of that.
2. **A real explanation instead of a dictionary entry.** The built-in dictionary is fine for simple words, useless for names, idioms, archaic words, or a word in a language you don't have a dictionary for.

So the Kindle kit is literally that: **a tiny background tracker + an AI card**. Nothing else on the Kindle changes.

**Boox.** The Boox Go 6 is a wonderful piece of hardware — and Android makes it slow and noisy: a notification shade, a navigation bar, half a dozen readers that all feel unfinished, stock KOReader that looks like 2015. I wanted one place to read, and never leave it: library, statistics, light, dictionary, AI — all inside the reading app, nothing from Android. That's the Boox kit: KOReader tuned until it feels like a Kindle.

---

## 📕 Kindle kit

Tested on **Kindle Oasis 10th gen, firmware 5.17.1.0.3**, jailbroken. No custom reader — the stock Kindle software does all the reading.

### What you get

- 📊 **Reading tracker.** Once a minute a tiny service checks whether a book is open and which page you are on. Minutes without page turns don't count.
- 📄 **Statistics as a book in your library.** A document "Reading statistics" sits next to your books: today, last 7 days, streak, the current book with progress and time left, a 26-week heatmap, the hours you read, weekdays, speed per book.
- ✨ **AI card.** Select a word — a short explanation appears at the bottom of the page, *in the context of the book you are reading*: the meaning here, a translation for foreign words, a short note for people, places and events.
- 🔄 **Sync (optional).** On Wi-Fi the Kindle pushes its data to your private GitHub repository; your computer turns it into a dashboard and the statistics document.
- Extras: optional statistics sleep screen, freeze/crash "black box", OTA blocking, safe speed tweaks ([docs/speed.md](docs/speed.md)), remote control over the same repo.

| Today, streak, current book | Year, hours, weekdays |
|---|---|
| ![](docs/screenshots/kindle-stats-today.png) | ![](docs/screenshots/kindle-stats-year.png) |

*Statistics screenshots are generated from demo data (`just demo`).*

### ✨ How to ask the AI on a Kindle

![](docs/screenshots/kindle-ai-howto.png)

1. **Select a word** with your finger, as usual. The Kindle shows its selection menu.
2. **Tap the gray "Share" icon** in that menu. On a jailbroken Kindle it is inactive and gray — KindlePlus turns it into the **AI button**.
3. A card appears at the bottom of the page in 2–3 seconds. **Turn the page** to close it.

For a longer quote: highlight it and add a note with a single **`?`** — the answer arrives the same way.

All you need is an [OpenRouter](https://openrouter.ai) API key in `.secrets/kindle.env` (`OPENROUTER_API_KEY=…`). The model is set in `device/kindleplus/config.sh` (`AI_MODEL`); answers are short (about 45 words) and cost a fraction of a cent. Without a key the tracker still works, the AI button simply does nothing.

### Install

You need: a jailbroken Kindle with KUAL, a computer with `just`, `python3` and `gh` (macOS tested; Linux should work).

```sh
git clone https://github.com/deburkovsky/ereader-plus && cd ereader-plus
cp config.example.env config.env                    # your private data repo, Obsidian paths (optional)
mkdir -p .secrets && cp .secrets.example/kindle.env.example .secrets/kindle.env   # token + repo + OpenRouter key
just check
just deploy                                         # Kindle connected over USB
```

On the Kindle: **KUAL → KindlePlus → 1. Probe** (changes nothing, writes a device report). Back on the computer: `just sync && just probe`. If `sqlite3`, `eips`, `lipc-*` are found and the probe sees your books — **KUAL → KindlePlus → 2. Install**. From now on the service starts with the Kindle; KUAL is no longer needed.

```sh
just stats      # pull data over USB and build output/dashboard.html
just online     # pull what the Kindle pushed over Wi-Fi, rebuild, update Obsidian
just schedule   # do `just online` automatically
just demo       # see the dashboard with demo data, no Kindle needed
```

Off switch: an empty file `KINDLEPLUS_OFF` in the Kindle root + reboot. Uninstall: **KUAL → KindlePlus → Uninstall** (your data stays).

---

## 📗 Boox kit

Tested on **Onyx Boox Go 6 (Gen II)**, Android 13, firmware 4.2. Most patches are plain KOReader user patches and work on other Android e-readers too.

| Home | Top bar on tap | Light panel | AI: explain | Ask by voice |
|---|---|---|---|---|
| ![](docs/screenshots/boox-home.png) | ![](docs/screenshots/boox-topbar.png) | ![](docs/screenshots/boox-light.png) | ![](docs/screenshots/boox-ai-explain.png) | ![](docs/screenshots/boox-voice.png) |

| Reading | Dictionary + AI button | Articles folder | Footnotes |
|---|---|---|---|
| ![](docs/screenshots/boox-reading.png) | ![](docs/screenshots/boox-dictionary.png) | ![](docs/screenshots/boox-articles.png) | ![](docs/screenshots/boox-footnote.png) |

### What you get

- 🏠 **A home screen about your book:** the one you're reading as a big 3D cover with progress, time left and today's stats; recent books on a small shelf with real spines.
- 📚 **A Kindle-like library** with large covers, and an **Articles** folder drawn as a fan of magazines, a card drawer or a magazine tray (long-press to switch).
- 📖 **Kindle-style reading:** footer "12 min left in chapter · 42%" (tap to cycle), a thin top bar on tap with **‹ Library**, contents, search, Aa, bookmark. One font and margin setting for all books (long-press **Aa** for a per-book exception).
- 💡 **Light that works:** frontlight and warm light sliders you can drag without lifting your finger — no Android shade.
- ⚡ **Fast, calm e-ink:** quick refresh for menus, a clean refresh for pages, gray text selection that follows the finger and doesn't jump to the next line.
- ✨ **AI explain:** in the dictionary popup, one big button → *meaning* + *what it means in this book*.
- 🎙 **Voice questions:** "Ask another question" → **Say it** → speak → the text is in the field. Uses the Boox microphone and OpenRouter.
- 📰 **Long reads:** `just article story.md` turns an article into an EPUB with a generated "Longread" cover and sends it to the Boox.
- 🔄 **Statistics sync** to the same private repo; books count as reading time, articles are tracked separately.

Everything happens inside one app — you don't go back to Android at all.

**Install:** see **[boox/README.md](boox/README.md)** — build the APK from official KOReader with one patch (`boox/apk/build.sh`), add the ZenOS and Assistant plugins, copy the patches.

---

## 📈 Your reading, in one place (optional)

Both kits can push to one private GitHub repository you create. `host/stats.py` then builds:

- `output/dashboard.html` — days, hours, weekdays, books, speed;
- the "Reading statistics" PDF that goes back into the Kindle library;
- **Obsidian** (if you set `OBSIDIAN_*` in `config.env`): reading minutes in your daily note and a ticked "read" habit, a reading callout in each book note, and a statistics note. It never deletes what you wrote and skips notes you edited in the last 3 minutes.

## 🔒 Privacy

- Reading data goes only to **your** private repository. Tokens live in git-ignored files (`.secrets/`, `config.env`, `kp-sync.env` on the Boox).
- AI features send only the selected text, your question or your voice recording to OpenRouter, with your key.
- This repository contains no personal data — it is assembled from an allow-list and scanned before every release.

## ❓ FAQ

**Will the Kindle kit change how my Kindle looks?** No. It doesn't touch the reader, fonts or menus; it reads what the Kindle already records and adds a document to the library. The AI card is drawn over the page and disappears on the next page turn.

**Do I need a computer?** To install — yes. Day to day — no: the tracker and the AI card run on the device. The statistics document and dashboard are built on the computer from the synced data.

**Do I need a Boox Go 6?** The patches work in any KOReader on Android. The APK patch adds the Go 6 Gen II frontlight fix and a separate app copy; other Boox models may need their own device name in the patch.

**Is the AI expensive?** Explanations are a few hundred tokens; with small models on OpenRouter that's a fraction of a cent each.

## Layout

```
device/      Kindle: service, tracker, sync, AI card, sleep screen, KUAL menu
host/        computer: statistics, dashboard, PDF for Kindle, Obsidian
tools/       remote control, covers, articles → EPUB, Boox helpers
boox/        KOReader patches, modified ZenOS files, APK patch + build script
docs/        notes and screenshots
```

## Credits and license

Built on [KOReader](https://github.com/koreader/koreader) (AGPL-3.0), [ZenOS / Zen UI](https://github.com/AnthonyGress/zen_ui.koplugin) (GPL-3.0), [Assistant for KOReader](https://github.com/omer-faruq/assistant.koplugin) (GPL-3.0), [FBInk](https://github.com/NiLuJe/FBInk), KUAL and the Kindle jailbreak community. Demo books from [Standard Ebooks](https://standardebooks.org), essays from [Project Gutenberg](https://www.gutenberg.org).

**GPL-3.0** — see [LICENSE](LICENSE). Not affiliated with Amazon or Onyx. Jailbreaking voids warranties; you do it at your own risk.

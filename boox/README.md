# KOReader Kindle for Onyx Boox

A second copy of official KOReader, tuned to feel like a Kindle. Tested on **Onyx Boox Go 6 Gen II** (Android 13, firmware 4.2). Your stock KOReader stays untouched — the copy has its own package (`org.koreader.kindle`) and its own folder (`/sdcard/koreader-kindle`).

## 1. Enable ADB on the Boox

Boox hides developer options. What works on firmware 4.x: install **Activity Launcher** (F-Droid) → open `com.android.settings / Settings$MyDeviceInfoActivity` → tap **Build number** 7 times → Developer options → USB debugging (and Wireless debugging if you like). Then on the computer:

```sh
adb devices
adb shell settings put global hidden_api_policy 1     # lets KOReader use Onyx frontlight / e-ink APIs
```

Also turn off **app auto-freeze** (snowflake in the Boox app list) for KOReader Kindle, or Android will freeze it.

## 2. Build and install the APK

```sh
APKTOOL=~/apktool.jar BUILD_TOOLS=~/Library/Android/sdk/build-tools/35.0.0 sh boox/apk/build.sh
adb install -r boox/apk/work/koreader-kindle.apk
adb shell pm grant org.koreader.kindle android.permission.RECORD_AUDIO
```

[`koreader-kindle.patch`](apk/koreader-kindle.patch) changes 5 files of KOReader v2026.07.1: package name and label, `KO_HOME=/sdcard/koreader-kindle`, microphone permission, and Go 6 Gen II detection (Onyx e-ink device, frontlight + warm light through the Onyx SDK with the real 0..32 range).

## 3. Plugins

Copy into `/sdcard/koreader-kindle/plugins/`:

- **ZenOS 4.3.2** — https://github.com/AnthonyGress/zen_ui.koplugin (GPL-3.0). Then copy our modified files over it: [`zen/`](zen) keeps ZenOS paths (home "showcase" with 3D covers and spines, the Articles folder hook, a wider bottom-swipe zone, sliders that follow the finger).
- **Assistant** — https://github.com/omer-faruq/assistant.koplugin (GPL-3.0). Put your OpenRouter key into its `configuration.lua` (provider `openai_openrouter`). The voice input reads the key from there. Also set `features.default_folder_for_logs = "/storage/emulated/0/koreader-kindle/ai-notes/"` — otherwise saved AI answers land next to the book as `<book>.epub.md` and show up in your library.

ZenOS settings we use: home preset with only the `strip` widget; tabs Home · Stats · Continue · Library; `reader_top_status_bar = false`; `reader_footer.chapter_time_format = "koreader"`; `reader_bottom_swipe.mode = "reader_controls"`; quick settings with warm light; `context_menu.show_plugin_actions = true` (for the long-press buttons below); online metadata lookups and update checks off.

## 4. Patches

Copy [`patches/*.lua`](patches) into `/sdcard/koreader-kindle/patches/` and restart KOReader.

| Patch | What it does |
|---|---|
| `2-kindle-topbar.lua` | Tap at the top: thin Kindle bar — **‹ Library**, TOC, search, Aa, bookmark, menu. Long-press **Aa**: own font/margins for this book. |
| `2-library-scroll.lua` | Library scrolls vertically like a Kindle: swipe up — next screen of books, swipe down — previous. |
| `2-kindle-footer.lua` | Footer "N min left in chapter · X%", tap cycles modes. |
| `2-global-style.lua` | Font, size, margins, line spacing are shared by all books. |
| `2-frontlight-cache.lua` | Frontlight and warm light through Onyx `DeviceController` without the system HUD that steals the touch. |
| `2-onyx-fast-epd.lua` | Fast DU refresh for menus and dialogs, clean refresh after 0.7 s; create `epd-fast.off` in KO_HOME to disable. |
| `2-select-gray.lua` | Text selection follows the finger (30 Hz), sticky line, no jump to the next line on release. |
| `2-skim-drag.lua` | Drag the progress bar without lifting the finger; chapter name and "back to page N". |
| `2-dict-ai-button.lua` | Big **✦ Explain (AI)** button in the dictionary popup. |
| `2-voice-input.lua` | **Say it** button in multi-line inputs (assistant questions, notes): microphone → OpenRouter speech-to-text. |
| `2-boox-sync.lua` | Reading statistics → your private GitHub repo (on wake, on charge, on book close). Long-press a book → More → **Not a book (articles)**. |
| `2-articles-folder.lua` | The `Books/Статьи` folder drawn as a fan / drawer / magazine tray (images made by `tools/articles_folder.py`). |
| `3-one-theme.lua` | One consistent UI theme. |

For sync create `/sdcard/koreader-kindle/kp-sync.env`:

```
token=github_pat_xxx          # fine-grained, only your data repo, Contents: read/write
repo=your-github-user/your-reading-data
```

## 5. Recommended KOReader settings

`settings.reader.lua` values that make it feel like a Kindle on a 6" screen:

```lua
["start_with"] = "last",                       -- open the last book directly
["back_in_reader"] = "filebrowser",
["android_screen_timeout"] = -1,               -- keeps Onyx from freezing input after 20 s idle
["footnote_popup_use_book_font"] = false,      -- the book font in footnote popups crashes MuPDF here
["highlight_lighten_factor"] = 0.3,            -- Kindle-like gray highlight
["ges_hold_interval_ms"] = 350,
["copt_font_size"] = 26, ["copt_line_spacing"] = 115,
["copt_font_gamma"] = 36, ["copt_font_base_weight"] = 0.5,
```

Fonts: KOReader on Android reads fonts only from `/sdcard/koreader/fonts` (shared by both copies). Use any font you own; the screenshots use Bookerly, which is not included.

## 6. Optional

- `tools/boox-undo.sh` re-enables system apps if you disabled Onyx/Google extras with `pm disable-user` (keep `com.onyx`, `com.onyx.kreader`, `com.onyx.android.ksync`).
- `cmd statusbar send-disable-flag statusbar-expansion` hides the Android shade (resets on reboot).
- Boox gestures: bottom-edge swipes instead of the navigation bar (left = E-Ink settings, right = Back), side gestures off.
- `just article story.md` — article → EPUB with a "Longread" cover → `Books/Статьи` on the Boox; `just collection <dir> <title> <author>` for a collection of essays.

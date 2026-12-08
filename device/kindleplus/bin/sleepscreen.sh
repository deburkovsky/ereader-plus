#!/bin/sh
# Экран сна со статистикой: обложка текущей книги, прогресс, сегодня/неделя/серия,
# тепловая карта за 26 недель и чтение по часам. Рисуется FBInk поверх заставки
# одним кадром с полной перерисовкой, поэтому ничего не наслаивается.
#
# Pipeline:  ticks + cc.db  --awk-->  план рисования (plan.txt)  --sh+fbink-->  экран
#   R|top|left|width|height|COLOR                     прямоугольник
#   T|style|pt|top|left|right|COLOR|текст             текст (right = отступ от правого края)
#   I|file|top|left|width|height                      картинка

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config

FBINK=$VAR_DIR/bin/fbink
[ -x "$FBINK" ] || { log "sleepscreen: нет fbink"; exit 1; }

pick_font() {
    for f in "$@"; do [ -f "$f" ] && { echo "$f"; return; }; done
}
FONT_R=$(pick_font /usr/java/lib/fonts/Bookerly-Regular.ttf "$VAR_DIR/fonts/NotoSerif-Regular.ttf")
FONT_B=$(pick_font /usr/java/lib/fonts/Bookerly-Bold.ttf "$VAR_DIR/fonts/NotoSerif-Bold.ttf")
SANS_R=$(pick_font "$VAR_DIR/fonts/NotoSans-Regular.ttf" "$FONT_R")
SANS_B=$(pick_font "$VAR_DIR/fonts/NotoSans-Bold.ttf" "$FONT_B")

eval "$($FBINK -e 2>/dev/null)"
# Умеет ли эта сборка FBInk картинки (флаг 0x20); у KOReader — нет, тогда сразу eips
FB_IMG=$(( ${FBINK_FEATURES:-0} & 32 ))
W=${viewWidth:-1264}
H=${viewHeight:-1680}

PLAN=$VAR_DIR/plan.txt
if [ "$1" != "--reuse" ] || [ ! -f "$PLAN" ]; then
now=$(date +%s)
stamp=$(date '+%d.%m  %H:%M')
book=$(sqlite3 -separator '|' "$CC_DB" "$BOOK_QUERY_FULL" 2>/dev/null | head -n 1)
author=$(echo "$book" | sed -n 's/.*"display":"\([^"]*\)".*/\1/p' | head -n 1)

cat "$DATA_DIR"/timer-*.csv > "$VAR_DIR/timer.all" 2>/dev/null
# Сколько строк займёт название — точно считает сам FBInk (compute: без рисования)
title=$(echo "$book" | cut -d'|' -f3)
tl_px=$(( W * 7 / 100 + W * 24 / 100 + 50 ))
lc=$("$FBINK" -l -t regular="$FONT_B",px=62,top=0,left="$tl_px",right=$(( W * 7 / 100 )),compute "$title" 2>/dev/null)
tlines=$(echo "$lc" | tr ';' '\n' | sed -n 's/^ *lines= *\([0-9]*\).*/\1/p' | head -n 1)
[ "${DEBUG_SLEEPSCREEN:-0}" = "1" ] && { mkdir -p "$US_DIR/debug"; echo "linecount: $lc" > "$US_DIR/debug/linecount.txt"; }
cat "$DATA_DIR"/ticks-*.csv 2>/dev/null | awk -F, -v tf="$VAR_DIR/timer.all" -v tlines="${tlines:-0}" \
    -v now="$now" -v off="$TZ_OFFSET_MIN" -v W="$W" -v H="$H" \
    -v book="$book" -v author="$author" -v stamp="$stamp" '
function hm(sec,   m) {
    m = int(sec / 60)
    if (m < 60) return m " мин"
    return int(m / 60) " ч " (m % 60 ? (m % 60) " мин" : "")
}
function hms(sec,   m) {                        # компактно для крупных цифр
    m = int(sec / 60)
    if (m < 60) return m " мин"
    return int(m / 60) " ч " (m % 60 ? (m % 60) " м" : "")
}
function short(s, lim,   n, i, w, out) {          # обрезать по словам (длина в байтах)
    if (length(s) <= lim) return s
    n = split(s, w, " "); out = ""
    for (i = 1; i <= n; i++) { if (length(out " " w[i]) > lim) break; out = (out == "" ? w[i] : out " " w[i]) }
    return out "…"
}
function R(t, l, w, h, c) { printf "R|%d|%d|%d|%d|%s\n", t, l, w, h, c }
function T(st, pt, t, l, r, c, s) { printf "T|%s|%s|%d|%d|%d|%s|%s\n", st, pt, t, l, r, c, s }
function level(sec,   m) {
    m = sec / 60
    if (m < 1) return "GRAYE"; if (m < 15) return "GRAYB"; if (m < 30) return "GRAY8"
    if (m < 60) return "GRAY5"; if (m < 90) return "GRAY2"; return "BLACK"
}
{
    t = $1 + off * 60
    d = int(t / 86400); sec[d] += $2; bk[$3] += $2; total += $2
    if (t >= now + off * 60 - 30 * 86400) hour[int((t % 86400) / 3600)] += $2
}
END {
    today = int((now + off * 60) / 86400)
    for (i = 0; i < 7; i++) week += sec[today - i]
    s = 0; d = today; if (sec[d] < 60) d--
    while (sec[d] >= 60) { s++; d-- }
    best = 0
    for (d in sec) if (sec[d] >= 60 && sec[d - 1] < 60) { r = 0; e = d; while (sec[e] >= 60) { r++; e++ } if (r > best) best = r }
    nb = 0; for (k in bk) if (bk[k] >= 600) nb++

    M = int(W * 0.07); IW = W - 2 * M
    split(book, b, "|")       # key|pct|title|thumbnail|credits
    # таймер самой читалки по этой книге (вся история) — последняя запись
    kt = 0; kl = 0
    while ((getline ln < tf) > 0) { split(ln, tv, ","); if (tv[2] == b[1]) { kt = int(tv[3] / 1000); kl = tv[5] + 0 } }

    # --- Сейчас читаю ---
    T("BOLD", 8, M, M, M, "GRAY6", "СЕЙЧАС ЧИТАЮ")
    cw = int(W * 0.24); ch = int(cw * 1.49); ct = M + 60
    tl = M
    if (b[4] != "") { printf "I|%s|%d|%d|%d|%d\n", b[4], ct, M, cw, ch; tl = M + cw + 50 }
    tr = M; bw = W - tl - tr
    title = short(b[3] != "" ? b[3] : "—", 90)
    # сколько строк займёт название: ~0.55 высоты шрифта на букву (байты UTF-8 продолжения не считаем)
    tmp = title; nc = length(title) - gsub(/[\200-\277]/, "", tmp)
    lines = (tlines > 0) ? tlines : int(nc * 62 * 0.45 / bw) + 1
    if (lines > 3) lines = 3
    T("BOLD", 15, ct, tl, tr, "BLACK", title)
    y2 = ct + lines * 80 + 10
    if (author != "") { T("REGULAR", 11, y2, tl, tr, "GRAY5", short(author, 60)); y2 += 75 }
    pct = b[2] + 0
    R(y2 + 10, tl, bw, 16, "GRAYD")
    if (pct > 0) R(y2 + 10, tl, int(bw * pct / 100), 16, "BLACK")
    spent = (kt > bk[b[1]]) ? kt : bk[b[1]]
    T("REGULAR", 10, y2 + 45, tl, tr, "GRAY3", sprintf("%d%%  ·  %s в книге", pct, hm(spent)))
    if (kl > 0 && pct < 100) T("REGULAR", 10, y2 + 100, tl, tr, "GRAY5", "осталось " hm(kl))

    # --- Сегодня / неделя / серия ---
    y = ct + ch + 70; cwid = int(IW / 3)
    T("BOLD", 15, y, M, W - M - cwid, "BLACK", hms(sec[today]))
    T("REGULAR", 9, y + 85, M, W - M - cwid, "GRAY6", "сегодня")
    T("BOLD", 15, y, M + cwid, M + cwid, "BLACK", hms(week))
    T("REGULAR", 9, y + 85, M + cwid, M + cwid, "GRAY6", "за 7 дней")
    T("BOLD", 15, y, M + 2 * cwid, M, "BLACK", s " дн.")
    T("REGULAR", 9, y + 85, M + 2 * cwid, M, "GRAY6", "серия · рекорд " best)
    y += 175; R(y, M, IW, 2, "GRAYC")

    # --- Тепловая карта: 26 недель, колонки — недели, строки — пн..вс ---
    y += 35
    T("BOLD", 10, y, M, M, "BLACK", "26 недель чтения")
    T("REGULAR", 9, y + 5, M + int(IW / 2), M, "GRAY6", "всего " hm(total) " · книг " nb)
    y += 70
    lab = 55; gap = 6; cols = 26
    c = int((IW - lab - (cols - 1) * gap) / cols)
    wd = (today + 3) % 7                      # 0 = понедельник (01.01.1970 — четверг)
    start = today - wd - (cols - 1) * 7
    split("пн,,ср,,пт,,вс", rl, ",")
    for (r = 0; r < 7; r++) if (rl[r + 1] != "") T("REGULAR", 7, y + r * (c + gap) - 4, M, W - M - lab, "GRAY6", rl[r + 1])
    for (col = 0; col < cols; col++) for (r = 0; r < 7; r++) {
        dd = start + col * 7 + r
        if (dd > today) continue
        R(y + r * (c + gap), M + lab + col * (c + gap), c, c, level(sec[dd]))
    }
    y += 7 * (c + gap) + 15
    T("REGULAR", 7, y, M + lab, M, "GRAY6", "меньше")
    split("GRAYE GRAYB GRAY8 GRAY5 GRAY2 BLACK", lv, " ")
    for (i = 1; i <= 6; i++) R(y + 6, M + lab + 150 + (i - 1) * (c / 1.5 + 6), int(c / 1.5), int(c / 1.5), lv[i])
    T("REGULAR", 7, y, M + lab + 150 + 6 * (c / 1.5 + 6) + 8, M, "GRAY6", "больше")

    # --- Когда читаю: 30 дней по часам ---
    y += 75
    bh = 0; for (h = 0; h < 24; h++) if (hour[h] > bh) { bh = hour[h]; bhh = h }
    T("BOLD", 10, y, M, M, "BLACK", "Когда читаю · 30 дней")
    if (bh > 0) T("REGULAR", 9, y + 5, M + int(IW / 2), M, "GRAY6", sprintf("чаще всего %02d–%02d ч", bhh, (bhh + 1) % 24))
    y += 70; maxh = H - M - 60 - y; if (maxh > 170) maxh = 170
    bwid = int((IW - 23 * 8) / 24)
    for (h = 0; h < 24; h++) {
        x = M + h * (bwid + 8)
        R(y + maxh - 2, x, bwid, 2, "GRAYC")
        if (bh > 0 && hour[h] > 0) { hh = int(maxh * hour[h] / bh); if (hh < 4) hh = 4; R(y + maxh - hh, x, bwid, hh, "GRAY3") }
        if (h % 6 == 0) T("REGULAR", 7, y + maxh + 8, x, W - x - 80, "GRAY6", h ":00")
    }

    T("REGULAR", 7, H - M + 20, M, M, "GRAY8", "KindlePlus · " stamp)
}' > "$PLAN"
fi

# --- Рисуем план: всё без обновления экрана, в конце — одна полная перерисовка ---
# Размеры текста переводим в пиксели сами (300 dpi): вёрстка не зависит от того, как FBInk считает dpi.
DBG=$US_DIR/debug
[ "${DEBUG_SLEEPSCREEN:-0}" = "1" ] && { mkdir -p "$DBG"; : > "$DBG/errors.txt"; }
fb() {
    if "$FBINK" -q -b "$@" >/dev/null 2>"$VAR_DIR/fb.err"; then return 0; fi
    [ "${DEBUG_SLEEPSCREEN:-0}" = "1" ] && { echo "fbink $*"; cat "$VAR_DIR/fb.err"; } >> "$DBG/errors.txt"
    return 1
}
fb -k                                   # белый лист
errs=0
while IFS='|' read -r kind a b c d e f g; do
    case "$kind" in
        R) fb -B "$e" -k top="$a",left="$b",width="$c",height="$d" || errs=$((errs + 1)) ;;
        T) if [ "$a" = BOLD ]; then fr=$FONT_B; else fr=$FONT_R; fi
           [ "$b" -le 9 ] 2>/dev/null && { if [ "$a" = BOLD ]; then fr=$SANS_B; else fr=$SANS_R; fi; }
           px=$(( b * 25 / 6 ))
           fb -O -C "$f" -t regular="$fr",px="$px",top="$c",left="$d",right="$e" "$g" ||
               fb -O -C "$f" -t regular="$VAR_DIR/fonts/NotoSans-Regular.ttf",px="$px",top="$c",left="$d",right="$e" "$g" ||
               errs=$((errs + 1)) ;;
        I) # Обложка. FBInk из KOReader собран без картинок (FBINK_FEATURES без 0x20) —
           # тогда: готовая PNG от Mac (covers/<имя миниатюры>.png) или JPEG напрямую через eips.
           png="$US_DIR/covers/$(basename "$a" .jpg).png"
           if [ "$FB_IMG" -gt 0 ] && fb -g file="$a",x="$c",y="$b",w="$d",h="$e"; then :
           elif [ -f "$png" ] && /usr/sbin/eips -g "$png" -x "$c" -y "$b" >/dev/null 2>>"$VAR_DIR/eips.err"; then :
           elif /usr/sbin/eips -g "$a" -x "$c" -y "$b" >/dev/null 2>>"$VAR_DIR/eips.err"; then :
           else
               errs=$((errs + 1))
               [ "${DEBUG_SLEEPSCREEN:-0}" = "1" ] && { echo "cover: нет способа нарисовать $a"; cat "$VAR_DIR/eips.err"; } >> "$DBG/errors.txt"
               # рамка-заглушка вместо обложки
               fb -B GRAYD -k top="$b",left="$c",width="$d",height="$e"
           fi
           rm -f "$VAR_DIR/eips.err" ;;
    esac
done < "$PLAN"
"$FBINK" -q -f -W GC16 -s >/dev/null 2>&1
log "sleepscreen: $(wc -l < "$PLAN") элементов, ошибок $errs, шрифт $(basename "$FONT_R"), экран ${W}x${H}"

# Отладка: снимок экрана и всё, из чего он нарисован, — в /mnt/us/kindleplus/debug
if [ "${DEBUG_SLEEPSCREEN:-0}" = "1" ]; then
    cp "$PLAN" "$DBG/plan.txt"
    "$FBINK" -e > "$DBG/fbinfo.txt" 2>&1
    echo "FONT_R=$FONT_R FONT_B=$FONT_B SANS_R=$SANS_R" >> "$DBG/fbinfo.txt"
    echo "book=$book" >> "$DBG/fbinfo.txt"
    find /var/local /mnt/us/extensions /mnt/us/libkh /usr/bin /usr/sbin -maxdepth 4 -name 'fbink*' 2>/dev/null >> "$DBG/fbinfo.txt"
    /usr/sbin/eips -h 2>&1 | head -30 >> "$DBG/fbinfo.txt"
    cat /dev/fb0 > "$DBG/fb-${1:-draw}.raw" 2>/dev/null
fi

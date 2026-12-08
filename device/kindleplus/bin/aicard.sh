#!/bin/sh
# ИИ-карточка: выделил 1–AI_MAX_WORDS слов (или добавил к выделению заметку «?») —
# через пару секунд внизу страницы появляется объяснение от ИИ (OpenRouter).
# Карточка исчезает при перелистывании: страница перерисовывается целиком.
#
# Источник выделений — /mnt/us/documents/My Clippings.txt (Kindle дописывает туда каждое выделение).
# Ответы копятся в data/ai-YYYY-MM.tsv: epoch<TAB>cdeKey<TAB>вопрос<TAB>ответ — для Obsidian.

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config
[ "${AI_ENABLED:-1}" = "1" ] || exit 0
[ -f "$VAR_DIR/secret.env" ] && . "$VAR_DIR/secret.env"
[ -n "$OPENROUTER_API_KEY" ] || { log_throttled ai_nokey "aicard: нет OPENROUTER_API_KEY"; exit 0; }

pidlock "${KP_LOCK:-aicard}" || exit 0
# ключ OpenRouter — в файле настроек curl (права 600), не в командной строке
OR_AUTH=$VAR_DIR/curl-or.conf
if [ ! -f "$OR_AUTH" ] || [ "$VAR_DIR/secret.env" -nt "$OR_AUTH" ]; then
    ( umask 077; printf 'header = "Authorization: Bearer %s"\n' "$OPENROUTER_API_KEY" > "$OR_AUTH" )
fi

CLIP=${KP_CLIP:-"/mnt/us/documents/My Clippings.txt"}
FBINK=$VAR_DIR/bin/fbink
AI=/tmp/kindleplus-ai; mkdir -p "$AI"          # рабочие файлы — в оперативной памяти, не на флеше
FONT_R=/usr/java/lib/fonts/Bookerly-Regular.ttf; [ -f "$FONT_R" ] || FONT_R=$VAR_DIR/fonts/NotoSerif-Regular.ttf
FONT_B=/usr/java/lib/fonts/Bookerly-Bold.ttf;    [ -f "$FONT_B" ] || FONT_B=$VAR_DIR/fonts/NotoSerif-Bold.ttf
SANS=$VAR_DIR/fonts/NotoSans-Regular.ttf

# файла выделений нет (режим USB) — не начинать с нуля, иначе при появлении переберём всю историю
off=$(wc -c < "$CLIP" 2>/dev/null || echo -1)
last_hl=""; last_q=""; last_t=0
ctx=""; ctx_t=0     # последнее длинное выделение — контекст для слова из него

json_str() {  # экранирование строки для JSON
    printf '%s' "$1" | awk 'BEGIN{ORS=""} { gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); gsub(/\t/," "); if (NR>1) print "\\n"; print }'
}

card() {  # card <заголовок> <текст> [подпись]
    eval "$($FBINK -e 2>/dev/null)"
    W=${viewWidth:-1264}; H=${viewHeight:-1680}
    # высота по тексту: ~48 знаков в строке при 44px (кириллица — 2 байта на букву, считаем буквы)
    nc=$(printf '%s' "$2" | awk '{ t = $0; n += length($0) - gsub(/[\200-\277]/, "", t) + 1 } END { print n + 0 }')
    lines=$(( nc / 46 + 1 ))
    m=24; ch=$(( 115 + lines * 58 + 95 )); max=$((H * 45 / 100)); [ $ch -gt $max ] && ch=$max
    top=$((H - ch - 6))
    # если задана свободная полоса (рядом с окном словаря) — встаём в неё
    if [ -n "$CARD_BAND" ]; then
        b0=${CARD_BAND%,*}; b1=${CARD_BAND#*,}
        [ $ch -gt $((b1 - b0)) ] && ch=$((b1 - b0))
        if [ "$CARD_ALIGN" = "top" ]; then top=$b0; else top=$((b1 - ch)); fi
    fi
    "$FBINK" -q -b -B BLACK -k top=$top,left=$m,width=$((W - 2 * m)),height=$ch
    "$FBINK" -q -b -B WHITE -k top=$((top + 4)),left=$((m + 4)),width=$((W - 2 * m - 8)),height=$((ch - 8))
    "$FBINK" -q -b -O -t regular="$FONT_B",px=56,top=$((top + 30)),left=$((m + 40)),right=$((m + 40)) "$1"
    "$FBINK" -q -b -O -t regular="$FONT_R",px=44,top=$((top + 115)),left=$((m + 40)),right=$((m + 40)),bottom=$((H - top - ch + 60)) "$2"
    "$FBINK" -q -b -O -C GRAY8 -t regular="$SANS",px=26,top=$((top + ch - 50)),left=$((m + 40)),right=$((m + 40)) "${3:-ИИ · перелистни страницу, чтобы закрыть}"
    "$FBINK" -q -f -s top=$top,left=$m,width=$((W - 2 * m)),height=$ch
}

# Ответ — внутрь нижней карточки Kindle (словарь/Википедия), сохраняя её рамку
card_in() {  # card_in "x0,y0,x1,y1" <заголовок> <текст>
    r=$1; x0=${r%%,*}; r=${r#*,}; y0=${r%%,*}; r=${r#*,}; x1=${r%%,*}; y1=${r#*,}
    in=8
    "$FBINK" -q -b -B WHITE -k top=$((y0 + in)),left=$((x0 + in)),width=$((x1 - x0 - 2 * in)),height=$((y1 - y0 - 2 * in))
    "$FBINK" -q -b -O -t regular="$SANS",px=34,top=$((y0 + 32)),left=$((x0 + 28)),right=$((W - x1 + 28)) "ИИ"
    "$FBINK" -q -b -B BLACK -k top=$((y0 + 86)),left=$((x0 + 20)),width=$((x1 - x0 - 40)),height=2
    "$FBINK" -q -b -O -t regular="$FONT_B",px=52,top=$((y0 + 110)),left=$((x0 + 40)),right=$((W - x1 + 40)) "$2"
    "$FBINK" -q -b -O -t regular="$FONT_R",px=42,top=$((y0 + 190)),left=$((x0 + 40)),right=$((W - x1 + 40)),bottom=$((H - y1 + 70)) "$3"
    "$FBINK" -q -b -O -C GRAY8 -t regular="$SANS",px=24,top=$((y1 - 52)),left=$((x0 + 40)),right=$((W - x1 + 40)) "${AI_MODEL:-anthropic/claude-haiku-5.5} · коснись страницы, чтобы закрыть"
    "$FBINK" -q -f -s top=$y0,left=$x0,width=$((x1 - x0)),height=$((y1 - y0))
}

# показать ответ (или «Думаю…»), если пользователь нажал иконку ИИ
show_answer() {
    eval "$($FBINK -e 2>/dev/null)"; W=${viewWidth:-1264}; H=${viewHeight:-1680}
    rect=$(cat "$AI/card.rect" 2>/dev/null)
    t=$(cat "$AI/answer.title" 2>/dev/null); a=$(cat "$AI/answer.text" 2>/dev/null)
    [ -n "$a" ] || { t="…"; a="Думаю…"; }
    if [ -n "$rect" ]; then card_in "$rect" "$t" "$a"; else card "$t" "$a"; fi
}

# Свободная полоса экрана без окна словаря и выделенного слова -> CARD_BAND="верх,низ", CARD_ALIGN
find_band() {  # find_band <y выделения> <высота выделения>
    CARD_BAND=""; CARD_ALIGN=""
    eval "$($FBINK -e 2>/dev/null)"; H=${viewHeight:-1680}
    pop=$(cd "$VAR_DIR/bin" && ./luajit fbpopup.lua 2>/dev/null | sed -n 's/^popup=//p')
    [ -n "$pop" ] && [ "$pop" != "none" ] || return 1
    p0=${pop%,*}; p1=${pop#*,}; s0=$1; s1=$(($1 + $2))
    # занятые отрезки: окно и выделенная строка (с запасом); выбираем самую высокую свободную полосу
    best=0
    for cand in "6 $(( (p0 < s0 ? p0 : s0) - 20 ))" "$(( (p1 > s1 ? p1 : s1) + 20 )) $((H - 6))" \
                "$((s1 + 20)) $((p0 - 20))" "$((p1 + 20)) $((s0 - 20))"; do
        a=${cand% *}; b=${cand#* }
        # отрезок не должен пересекать ни окно, ни выделение
        [ $b -gt $a ] || continue
        [ $a -lt $p1 ] && [ $b -gt $p0 ] && continue
        [ $a -lt $s1 ] && [ $b -gt $s0 ] && continue
        [ $((b - a)) -gt $best ] && { best=$((b - a)); CARD_BAND="$a,$b"; [ $a -le 10 ] && CARD_ALIGN=top || CARD_ALIGN=bottom; }
    done
    log "aicard: окно словаря $p0–$p1, выделение $s0–$s1, свободно $CARD_BAND"
    [ $best -ge 330 ]
}

ask() {  # ask <выделенный текст> [png-снимок страницы] [где рамка]
    q=$1; img=$2; frame=$3
    now=$(date +%s)
    [ "$q" = "$last_q" ] && [ $((now - last_t)) -lt 120 ] && return   # уже спрашивали
    last_q=$q; last_t=$now

    book=$(sqlite3 -separator '|' "$CC_DB" "$BOOK_QUERY_FULL" 2>/dev/null | head -n 1)
    key=${book%%|*}; rest=${book#*|}; rest=${rest#*|}; title=${rest%%|*}
    author=$(echo "$book" | sed -n 's/.*"display":"\([^"]*\)".*/\1/p' | head -n 1)

    if [ -z "$img" ]; then
        sleep 1   # даём закрыться меню выделения
        card "$q" "Думаю…" "ИИ · ${AI_MODEL:-anthropic/claude-haiku-5.5}"
    fi

    sys="Ты — справочник внутри электронной читалки. Пользователь выделил слово или фразу в книге. Ответь по-русски, очень кратко (до 45 слов), простым текстом без Markdown, без вступлений и без комментариев о самом выделении. Для слова начни с него самого и его значения в контексте этой книги; для фразы — объясни её смысл в 2–3 предложениях; если слово многозначное — дай одно-два самых вероятных для этой книги значения, без оговорок про недостаток контекста. Иностранное слово — переведи. Человек, место, организация, событие, понятие — добавь 1–2 предложения энциклопедической справки с датами. Не выдумывай факты и не придумывай связь с сюжетом книги — если значение общее, просто дай его."
    c=""
    if [ -n "$ctx" ] && [ $((now - ctx_t)) -lt 600 ] &&
       echo "$ctx" | grep -q -i -F "$q"; then
        c="
Предложение из книги, где встретилось: «$ctx»"
    fi
    usr="Книга: «$title»${author:+, $author} (название не переводи и не пересказывай).
Выделено: «$q»$c"
    if [ -n "$img" ]; then
        usr="Книга: «$title»${author:+, $author} (название не переводи и не пересказывай).
На картинке — кусок страницы. Пользователь выделил слово или короткую фразу: она обведена чёрной рамкой ($frame: x,y,ширина,высота в пикселях картинки). Прочитай выделенное и используй окружающий текст как контекст.
Ответ строго в формате: первая строка — выделенное слово или фраза как в тексте, без кавычек; если выделено больше 6 слов — первые 4–5 слов с «…». Со второй строки — объяснение: для слова — значение в этом контексте и справка; для фрагмента — его смысл простыми словами, кто/что в нём упомянуто, до 60 слов."
    fi
    {
        printf '{"model":"%s","max_tokens":%s,"temperature":0.3,"reasoning":{"enabled":false},"messages":[' "${AI_MODEL:-anthropic/claude-haiku-5.5}" "${AI_MAX_TOKENS:-160}"
        printf '{"role":"system","content":"%s"},' "$(json_str "$sys")"
        if [ -n "$img" ]; then
            printf '{"role":"user","content":[{"type":"text","text":"%s"},{"type":"image_url","image_url":{"url":"data:image/png;base64,' "$(json_str "$usr")"
            base64 -w 0 "$img" 2>/dev/null || openssl base64 -A -in "$img"
            printf '"}}]}]}'
        else
            printf '{"role":"user","content":"%s"}]}' "$(json_str "$usr")"
        fi
    } > "$AI/req.json"
    code=$(curl -s -m 25 --connect-timeout 8 -o "$AI/resp.json" -w '%{http_code}' \
        -K "$OR_AUTH" -H 'Content-Type: application/json' \
        -H 'X-Title: KindlePlus' --data @"$AI/req.json" https://openrouter.ai/api/v1/chat/completions)
    if [ "$code" != "200" ]; then
        log "aicard: OpenRouter код $code: $(head -c 200 "$AI/resp.json")"
        card "$q" "Не получилось спросить ИИ (код $code). Проверь Wi-Fi."
        return
    fi
    # достаём choices[0].message.content: строка JSON после "content":"
    ans=$(awk 'BEGIN{RS="\001"} {
        if (!match($0, /"content": *"/)) exit
        s = substr($0, RSTART + RLENGTH); out = ""
        for (k = 1; k <= length(s); k++) {
            c = substr(s, k, 1)
            if (c == "\\") { k++; c = substr(s, k, 1)
                if (c == "n") out = out "\n"; else if (c == "t") out = out " ";
                else if (c == "u") { k += 4 } else out = out c
            } else if (c == "\"") break
            else out = out c
        }
        print out }' "$AI/resp.json")
    [ -n "$ans" ] || ans="ИИ ответил пустотой — попробуй ещё раз."
    if [ -n "$img" ]; then   # первая строка ответа — само выделенное слово
        q=$(echo "$ans" | head -n 1 | sed 's/^[«"]//; s/[»"]$//'); ans=$(echo "$ans" | sed '1d' | sed '/./,$!d')
        last_q=$q
        echo "$q" > "$AI/answer.title"; echo "$ans" > "$AI/answer.text"
        # уже нажали иконку ИИ и меню ещё открыто — показываем готовый ответ
        [ -f "$AI/want" ] && [ -f "$AI/pending" ] && show_answer
    else
        card "$q" "$ans"
    fi
    printf '%s\t%s\t%s\t%s\n' "$now" "$key" "$q" "$(echo "$ans" | tr '\n\t' '  ')" >> "$DATA_DIR/ai-$(date +%Y-%m).tsv"
    log "aicard: «$q» → ${#ans} симв."
}

handle() {  # одна запись My Clippings: $1 — строка с типом, $2 — текст
    meta=$1; text=$(echo "$2" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -n "$text" ] || return
    case "$meta" in
        *заметка*|*Note*)
            case "$text" in "?"|"？"|"ии"|"ai"|"AI") [ -n "$last_hl" ] && ask "$last_hl" ;; esac ;;
        *выделенный*|*Highlight*)
            last_hl=$text
            words=$(echo "$text" | awk "{print NF}")   # busybox wc -w не считает кириллицу
            if [ "$words" -le "${AI_MAX_WORDS:-4}" ] && [ "${AI_TRIGGER:-select}" = "highlight" ]; then ask "$text"
            else ctx=$text; ctx_t=$(date +%s); fi ;;
    esac
}

SYSLOG=/var/log/messages
soff=$(wc -c < "$SYSLOG" 2>/dev/null || echo 0)
LUAJIT=$VAR_DIR/bin/luajit

stop_watch() {   # остановить слежение за касаниями от прошлого выделения
    [ -f "$AI/watch.pid" ] && { kill "$(cat "$AI/watch.pid")" 2>/dev/null; rm -f "$AI/watch.pid"; }
    pkill -f "touchlog.lua 120" 2>/dev/null
}

# Выделение пальцем (без «Отрывка»): читалка пишет в журнал координаты выделения.
# stabilized -> снимаем кусок экрана и сразу спрашиваем ИИ; finalized (окно словаря закрыто) -> рисуем карточку.
scan_selection() {
    [ "${AI_TRIGGER:-select}" = "select" ] && [ -x "$LUAJIT" ] || return
    size=$(wc -c < "$SYSLOG" 2>/dev/null || echo 0)
    [ "$size" -lt "$soff" ] && soff=0
    [ "$size" -eq "$soff" ] && return
    tail -c +$((soff + 1)) "$SYSLOG" | grep 'invokeCAB called and JSON is' > "$AI/cab.txt"
    soff=$size
    while IFS= read -r l; do
        case "$l" in
            *'"action":"stabilized"'*)
                # прямоугольники выделения (по одному на строку) -> общий охватывающий прямоугольник
                rects=$(echo "$l" | sed 's/.*"rects":\[\(.*\)\].*/\1/')
                bbox=$(echo "$rects" | sed 's/},{/}\n{/g' | sed -n 's/.*"x":"\([0-9]*\)","y":"\([0-9]*\)","width":"\([0-9]*\)","height":"\([0-9]*\)".*/\1 \2 \3 \4/p' |
                    awk 'NR==1{x0=$1;y0=$2;x1=$1+$3;y1=$2+$4} {if($1<x0)x0=$1; if($2<y0)y0=$2; if($1+$3>x1)x1=$1+$3; if($2+$4>y1)y1=$2+$4; n++}
                         END{if(n) print x0, y0, x1-x0, y1-y0, n}')
                set -- $bbox; x=$1; y=$2; w=$3; h=$4; nsel=${5:-0}
                [ "$nsel" -le "${AI_MAX_LINES:-30}" ] || continue
                [ -n "$x" ] && [ -n "$w" ] || continue
                stop_watch
                rm -f "$AI/answer.title" "$AI/answer.text" "$AI/page.png" "$AI/want" "$AI/card.rect" "$AI/share.rect"
                frame=$(cd "$VAR_DIR/bin" && ./luajit fbcrop.lua "$x" "$y" "$w" "$h" "$AI/page.png" 2>>"$LOG" | sed -n 's/.*frame=//p')
                [ -s "$AI/page.png" ] || continue
                touch "$AI/pending"
                [ -f "$AI/ask.pid" ] && kill "$(cat "$AI/ask.pid")" 2>/dev/null   # прошлый запрос уже не нужен
                last_q=""; ( ask "…" "$AI/page.png" "$frame" ) &
                echo $! > "$AI/ask.pid"
                # меню Kindle появляется чуть позже — находим серую иконку «поделиться» и карточку
                ( sleep 1.5
                  out=$(cd "$VAR_DIR/bin" && ./luajit fbfind.lua 2>>"$LOG")
                  sh_r=$(echo "$out" | sed -n 's/^share=//p'); cd_r=$(echo "$out" | sed -n 's/^card=//p')
                  [ "$cd_r" != "none" ] && echo "$cd_r" > "$AI/card.rect"
                  [ -n "$sh_r" ] && [ "$sh_r" != "none" ] || { log "aicard: иконка ИИ не найдена"; exit 0; }
                  echo "$sh_r" > "$AI/share.rect"
                  log "aicard: выделение ($x,$y) — иконка ИИ $sh_r, карточка $cd_r"
                  # касание серой иконки = «спросить ИИ»
                  cd "$VAR_DIR/bin" && ./luajit touchlog.lua 120 2>/dev/null | while read -r kind tx ty _; do
                      [ "$kind" = tap ] || continue
                      [ -f "$AI/pending" ] || break
                      r=$sh_r; a0=${r%%,*}; r=${r#*,}; b0=${r%%,*}; r=${r#*,}; a1=${r%%,*}; b1=${r#*,}
                      if [ "$tx" -ge $((a0 - 25)) ] && [ "$tx" -le $((a1 + 25)) ] && [ "$ty" -ge $((b0 - 25)) ] && [ "$ty" -le $((b1 + 25)) ]; then
                          touch "$AI/want"; log "aicard: нажата иконка ИИ"; show_answer
                      fi
                  done ) &
                echo $! > "$AI/watch.pid"
                ;;
            *'"action":"finalized"'*)
                rm -f "$AI/pending"; stop_watch
                ;;
        esac
    done < "$AI/cab.txt"
}

log "aicard: жду выделений; ИИ — по серой иконке «поделиться» в меню; заметка «?» — для цитат"
n=0; reader=0
while true; do
    # часто (раз в секунду) — только когда открыта книга; иначе раз в 5 с: меньше пробуждений процессора
    n=$((n + 1))
    if [ $((n % 5)) = 1 ]; then
        case "$(lipc_get com.lab126.appmgrd activeApp)" in *reader*) reader=1 ;; *) reader=0 ;; esac
    fi
    if [ $reader = 1 ]; then sleep 1; else sleep 5; n=$((n + 4)); fi
    scan_selection
    [ -f "$CLIP" ] || continue
    size=$(wc -c < "$CLIP")
    if [ "$off" -lt 0 ]; then off=$size; continue; fi
    [ "$size" -lt "$off" ] && off=0
    [ "$size" -eq "$off" ] && continue
    tail -c +$((off + 1)) "$CLIP" > "$AI/new.txt"
    # Kindle мог ещё не дописать запись — берём, только когда кусок кончается разделителем
    tail -c 16 "$AI/new.txt" | grep -q '==========' || continue
    off=$size
    # записи разделены строкой ==========; внутри: название, строка-тип, пустая, текст
    awk 'BEGIN{RS="=========="} { n = split($0, L, "\n"); meta = ""; txt = ""; got = 0
           for (i = 1; i <= n; i++) { l = L[i]; sub(/\r$/, "", l)
               # строка-тип: «– Ваш выделенный отрывок…» / «– Ваша заметка…» (тире бывает разным)
               if (meta == "" && l ~ /(Ваш выделенный|Ваша заметка|Ваша закладка|Your Highlight|Your Note|Your Bookmark)/) { meta = l; continue }
               if (meta != "" && l != "") txt = txt (txt == "" ? "" : " ") l }
           if (meta != "") printf "%s|||%s\n", meta, txt }' "$AI/new.txt" > "$AI/entries.txt"
    while IFS= read -r line; do
        handle "${line%%|||*}" "${line#*|||}"
    done < "$AI/entries.txt"
done

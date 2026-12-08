#!/bin/sh
# Трекер чтения + «чёрный ящик» здоровья Kindle. Запускается upstart'ом, работает всегда.
#
# Pipeline: устройство пишет только сырые факты, всё умное считает host/stats.py.
#   data/ticks-YYYY-MM.csv   epoch,seconds,cdeKey,percent            — минута чтения
#   data/health-YYYY-MM.csv  epoch,reading,memfree,avail,swap,kfxcache,uptime,load
#   data/events-YYYY-MM.csv  epoch,type,value,cdeKey                  — freeze/restart/stall/reboot/start
#   data/timer-YYYY-MM.csv   epoch,cdeKey,totalMs,totalWords,timeLeftS,pctLeft,wpm — таймер чтения самого Kindle
#   data/books.tsv           cdeKey<TAB>title

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config

if [ -f /mnt/us/KINDLEPLUS_OFF ]; then
    log "kill switch найден, выхожу"
    exit 0
fi

log "старт, tick=${TICK_SECONDS}s tz=${TZ_OFFSET_MIN}m"
event start "$(uptime_s)" ""
sh "$BIN_DIR/tweaks.sh" apply
bg sh "$BIN_DIR/aicard.sh"

# Плановая перезагрузка была во сне — снова уснуть, а не висеть включённым до таймаута заставки
if [ -f "$VAR_DIR/planned-reboot" ]; then
    age=$(( $(date +%s) - $(stat -c %Y "$VAR_DIR/planned-reboot") ))
    rm -f "$VAR_DIR/planned-reboot"
    [ "$age" -lt 600 ] && { sleep 20; [ "$(lipc_get com.lab126.powerd state)" = "active" ] && lipc-set-prop com.lab126.powerd powerButton 1; }
fi

# --- Слушатель сна: статистика на заставке, обслуживание, плановая перезагрузка ---
(
    lipc-wait-event -m com.lab126.powerd goingToScreenSaver,outOfScreenSaver 2>/dev/null |
    while read -r ev _; do
        case "$ev" in
            goingToScreenSaver)
                touch "$VAR_DIR/slept"
                log "событие: уход в сон"
                # Автообновление: на /mnt/us лежит новая версия после `just deploy`
                # (неудачную версию не повторяем на каждом сне — раз в сутки)
                if [ -f "$US_DIR/VERSION" ] && ! cmp -s "$US_DIR/VERSION" "$VAR_DIR/VERSION" &&
                   ! { cmp -s "$US_DIR/VERSION" "$VAR_DIR/update-failed" &&
                       [ $(( $(date +%s) - $(stat -c %Y "$VAR_DIR/update-failed") )) -lt 86400 ]; }; then
                    log "найдена новая версия $(cat "$US_DIR/VERSION"), обновляюсь"
                    bg sh "$US_DIR/bin/install.sh"
                    continue
                fi
                sh "$BIN_DIR/coverfix.sh"                     # сам проверяет, включён ли и не идёт ли уже (по PID)
                [ "$OVERLAY_ENABLED" = "1" ] && sh "$BIN_DIR/overlay.sh"
                sh "$BIN_DIR/tweaks.sh" clean
                mirror_data
                sh "$BIN_DIR/maintenance.sh"                  # до синхронизации: пока Kindle точно ещё спит
                bg sh "$BIN_DIR/sync.sh" sleep
                ;;
            outOfScreenSaver)
                touch "$VAR_DIR/slept"
                sh "$BIN_DIR/tweaks.sh" governor
                ;;
        esac
    done
) &

# --- Слушатель сети: Wi-Fi подключился (или нажали «Синхронизировать») -> отправить данные ---
(
    lipc-wait-event -m com.lab126.cmd connectionAvailable 2>/dev/null |
    while read -r ev _; do
        sh "$BIN_DIR/remote.sh" start
        bg sh "$BIN_DIR/remote-gh.sh"
        sleep 5
        bg sh "$BIN_DIR/sync.sh"
    done
) &

has_sqlite=0
command -v sqlite3 >/dev/null 2>&1 && [ -f "$CC_DB" ] && has_sqlite=1
[ $has_sqlite = 1 ] || log "WARN: sqlite3 или $CC_DB не найдены — книги будут 'unknown'"

current_book() {   # заполняет $row = key|pct|title (без подоболочки — чтобы помнить прошлую книгу)
    if [ $has_sqlite = 1 ]; then
        # база может быть занята читалкой — ждём до 3 с; пусто — оставляем прошлую книгу
        r=$(printf '.timeout 3000\n%s\n' "$BOOK_QUERY" | sqlite3 -separator '|' "$CC_DB" 2>/dev/null | head -n 1)
        [ -n "$r" ] && last_row=$r
        row=${r:-$last_row}
    else
        row="unknown|0|unknown"
    fi
}

remember_book() {
    # $1 key, $2 title
    [ -n "$1" ] || return
    if ! grep -q "^$1	" "$DATA_DIR/books.tsv" 2>/dev/null; then
        printf '%s\t%s\n' "$1" "$2" >> "$DATA_DIR/books.tsv"
        log "новая книга: $2"
    fi
}

# Зависания: стандартная прошивка сама пишет в журнал
#   kui_unresponsive_input_event ... "event_response_time" : 5050
# Читаем только новые строки журнала с прошлого тика.
SYSLOG=/var/log/messages
[ -f "$SYSLOG" ] || log "WARN: нет $SYSLOG — зависания не отслеживаются"
log_off=$(wc -c < "$SYSLOG" 2>/dev/null || echo 0)

scan_freezes() {
    [ -f "$SYSLOG" ] || return
    size=$(wc -c < "$SYSLOG")
    [ "$size" -lt "$log_off" ] && log_off=0          # журнал прокрутили
    [ "$size" -eq "$log_off" ] && return
    tail -c +$((log_off + 1)) "$SYSLOG" 2>/dev/null > /tmp/kindleplus_syslog.new
    grep 'kui_unresponsive_input_event' /tmp/kindleplus_syslog.new |
        sed -n 's/.*"event_response_time" *: *\([0-9]*\).*/\1/p' |
        while read -r ms; do
            [ "$ms" -ge "$FREEZE_MIN_MS" ] && event freeze "$ms" "$book_key"
        done
    # Таймер чтения Kindle: при каждом перелистывании читалка пишет, сколько всего времени
    # потрачено на книгу (TotalTime, мс) и сколько осталось (NewTimeLeft, с). Берём последнюю запись.
    # перелистывание = запись таймера Kindle; без них открытая книга — не чтение
    grep -q 'TotalTime:' /tmp/kindleplus_syslog.new && last_turn=$now
    if [ -n "$book_key" ]; then
        grep 'TotalTime:' /tmp/kindleplus_syslog.new | grep 'NewTimeLeft:' | tail -n 1 | awk -F, -v now="$now" -v key="$book_key" '
            # В строке пары расчётов: для всей книги и для главы. Книга — пара с наибольшим %Left.
            { bp = -1
              for (i = 1; i <= NF; i++) {
                  split($i, kv, ":"); k = kv[1]; v = kv[2]
                  if (k == "%Left") pl = v
                  else if (k == "NewTimeLeft" && pl != "" && pl + 0 > bp) { bp = pl + 0; tl = v }
                  else if (k == "TotalTime") tt = v
                  else if (k == "TotalWords") tw = v
                  else if (k == "FinalWPM") w = v
              }
              if (tt != "" && bp >= 0) printf "%s,%s,%s,%s,%s,%s,%s\n", now, key, tt, tw, tl, bp, w }' \
            >> "$DATA_DIR/timer-$(date +%Y-%m).csv"
    fi
    rm -f /tmp/kindleplus_syslog.new
    log_off=$size
}

# Падения: у процесса читалки/фреймворка сменился PID
pid_KPPMainApp=""; pid_kfxreader=""; pid_cvm=""
scan_restarts() {
    for p in KPPMainApp kfxreader cvm; do
        cur=$(pidof "$p" 2>/dev/null | awk '{print $1}')
        eval prev=\$pid_$p
        if [ -n "$prev" ] && [ -n "$cur" ] && [ "$cur" != "$prev" ]; then
            event restart "$p" "$book_key"
            log "перезапуск процесса $p ($prev -> $cur), книга $book_key"
        fi
        [ -n "$cur" ] && eval pid_$p=\$cur
    done
}

health() {
    # $1 reading 0/1
    m=$(awk '/^MemFree:/{f=$2} /^Buffers:/{b=$2} /^Cached:/{c=$2} /^SwapTotal:/{st=$2} /^SwapFree:/{sf=$2}
             END{print f "," f+b+c "," st-sf}' /proc/meminfo)
    k=$(du -sk /mnt/kfxcache 2>/dev/null | cut -f1)
    l=$(cut -d' ' -f1 /proc/loadavg)
    echo "$now,$1,$m,${k:-0},$(uptime_s),$l" >> "$DATA_DIR/health-$(date +%Y-%m).csv"
}

book_key=""
last_row=""
last_turn=0
last=$(date +%s)
since_mirror=0

while true; do
    sleep "$TICK_SECONDS"
    now=$(date +%s)
    delta=$((now - last))
    last=$now

    slept=0
    [ -f "$VAR_DIR/slept" ] && { slept=1; rm -f "$VAR_DIR/slept"; }
    state=$(lipc_get com.lab126.powerd state)

    scan_freezes
    scan_restarts

    if [ "$delta" -gt $((TICK_SECONDS + 15)) ]; then
        last_turn=0          # перелистывания до сна не делают первую минуту после пробуждения «чтением»
        # Не спал, а тик опоздал — система подвисла так, что даже трекер не успел
        if [ $slept = 0 ] && [ "$state" = "active" ]; then
            event stall $((delta - TICK_SECONDS)) "$book_key"
        fi
        continue
    fi
    [ "$delta" -le 0 ] && continue
    [ "$state" = "active" ] || continue

    reading=0; in_reader=0
    app="$(lipc_get com.lab126.appmgrd activeApp)|$(lipc_get com.lab126.appmgrd activeView)"
    case "$app" in
        $READER_MATCH) reading=1; in_reader=1 ;;
    esac
    # книга открыта, но страницы не листались дольше IDLE_SECONDS — не считаем (отладка, забытый Kindle)
    if [ $reading = 1 ] && [ $((now - last_turn)) -gt "${IDLE_SECONDS:-90}" ]; then
        reading=0
        # ключ книги всё равно нужен — для привязки таймера и зависаний к книге
        current_book; book_key=${row%%|*}
    fi

    if [ $reading = 1 ]; then
        current_book
        key=${row%%|*}; rest=${row#*|}
        pct=${rest%%|*}; title=${rest#*|}
        [ -n "$key" ] || key=unknown
        book_key=$key
        echo "$now,$delta,$key,${pct:-0}" >> "$DATA_DIR/ticks-$(date +%Y-%m).csv"
        remember_book "$key" "$title"
    elif [ $in_reader = 0 ]; then
        book_key=""          # книга не открыта; если просто пауза в чтении — ключ нужен для таймера
    fi

    health $reading
    # заряд: epoch,уровень,заряжается,wifi(1/0) — чтобы считать расход по данным
    echo "$now,$(lipc_get com.lab126.powerd battLevel),$(lipc_get com.lab126.powerd isCharging),$([ -n "$(device_ip)" ] && echo 1 || echo 0)" >> "$DATA_DIR/battery-$(date +%Y-%m).csv"

    bg sh "$BIN_DIR/aicard.sh"   # ИИ-карточки: если упал — поднять (второй экземпляр сам выходит)

    # Сторож связи: пока есть Wi-Fi — приём команд должен работать, а данные уходить (sync сам решает, пора ли)
    if [ -n "$(device_ip)" ]; then
        bg sh "$BIN_DIR/remote-gh.sh"
        bg sh "$BIN_DIR/sync.sh"
    fi

    since_mirror=$((since_mirror + delta))
    if [ $since_mirror -ge 300 ]; then
        mirror_data
        since_mirror=0
    fi
done

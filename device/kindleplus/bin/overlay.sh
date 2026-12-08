#!/bin/sh
# Печатает поверх заставки: сколько читал сегодня, за 7 дней и серию дней подряд.
# eips умеет только латиницу встроенным шрифтом, поэтому текст на английском.

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config

# Полноэкранная статистика, если есть FBInk
if [ "$1" != "now" ] && [ "${SLEEP_SCREEN:-stats}" = "stats" ] && [ -x "$VAR_DIR/bin/fbink" ]; then
    lipc-set-prop com.lab126.powerd deferSuspend 40 2>/dev/null
    sleep "$OVERLAY_DELAY"
    if sh "$BIN_DIR/sleepscreen.sh"; then
        # Заставка Kindle может дорисоваться позже и лечь поверх — рисуем ещё раз, когда она точно готова
        sleep 5
        sh "$BIN_DIR/sleepscreen.sh" --reuse
        if [ "${DEBUG_SLEEPSCREEN:-0}" = "1" ]; then
            sleep 6; cat /dev/fb0 > "$US_DIR/debug/fb-final.raw" 2>/dev/null
        fi
        exit 0
    fi
    log "overlay: sleepscreen не удался, рисую строку"
fi
[ "${SLEEP_SCREEN:-stats}" = "off" ] && exit 0

now=$(date +%s)
line=$(cat "$DATA_DIR"/ticks-*.csv 2>/dev/null | awk -F, -v now="$now" -v off="$TZ_OFFSET_MIN" '
    { d = int(($1 + off * 60) / 86400); sec[d] += $2 }
    END {
        today = int((now + off * 60) / 86400)
        week = 0
        for (i = 0; i < 7; i++) week += sec[today - i]
        # серия: сегодня можно ещё не читать — тогда считаем со вчера
        s = 0; d = today
        if (sec[d] < 60) d--
        while (sec[d] >= 60) { s++; d-- }
        t = int(sec[today] / 60)
        w = int(week / 60)
        printf "Today %dm  |  7 days %dh%02dm  |  Streak %dd", t, int(w / 60), w % 60, s
    }')

[ -n "$line" ] || { log "overlay: пустая строка"; exit 0; }

if [ "$1" = "now" ]; then
    out=$(/usr/sbin/eips "$OVERLAY_COL" "$OVERLAY_ROW" " $line " 2>&1)
    log "overlay now: rc=$? $out | $line"
    exit 0
fi

# Заставка рисуется не мгновенно, а Kindle вскоре засыпает:
# откладываем сон и рисуем несколько раз, поверх уже готовой заставки.
lipc-set-prop com.lab126.powerd deferSuspend 15 2>/dev/null
for wait in $OVERLAY_DELAY 3 4; do
    sleep "$wait"
    out=$(/usr/sbin/eips "$OVERLAY_COL" "$OVERLAY_ROW" " $line " 2>&1)
    log "overlay: rc=$? state=$(lipc_get com.lab126.powerd state) $out"
done
log "overlay: $line"

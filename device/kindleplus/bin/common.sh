# Общие функции. Подключается через `. common.sh`. Только busybox sh.

US_DIR=/mnt/us/kindleplus            # видно с компьютера по USB, но пропадает в режиме USB-диска
VAR_DIR=/var/local/kindleplus        # внутренняя память: живёт всегда, переживает перезагрузку
DATA_DIR=$VAR_DIR/data
LOG=$VAR_DIR/kindleplus.log

mkdir -p "$DATA_DIR"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') [$(basename "$0")] $*" >> "$LOG"
    # Не даём логу разрастись
    if [ "$(wc -c < "$LOG")" -gt 200000 ]; then
        tail -n 500 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
    fi
}

userstore_mounted() {
    grep -q ' /mnt/us ' /proc/mounts
}

load_config() {
    # Свежий config с /mnt/us — во внутреннюю память, только если изменился, и атомарно
    # (иначе параллельный скрипт может прочитать обрезанный файл и уйти в значения по умолчанию)
    if userstore_mounted && [ -f "$US_DIR/config.sh" ] && ! cmp -s "$US_DIR/config.sh" "$VAR_DIR/config.sh"; then
        cp "$US_DIR/config.sh" "$VAR_DIR/config.sh.$$" 2>/dev/null && mv "$VAR_DIR/config.sh.$$" "$VAR_DIR/config.sh"
    fi
    # ключи не должны лежать на USB-диске
    if userstore_mounted && [ -f "$US_DIR/secret.env" ]; then
        mv "$US_DIR/secret.env" "$VAR_DIR/secret.env" 2>/dev/null && chmod 600 "$VAR_DIR/secret.env"
    fi
    [ -f "$VAR_DIR/config.sh" ] && . "$VAR_DIR/config.sh"
    if [ "${TZ_OFFSET_MIN:-auto}" = "auto" ]; then
        # разница локального и UTC времени в минутах, из системных часов
        TZ_OFFSET_MIN=$( (date +%H:%M; date -u +%H:%M) | awk -F: '
            NR==1 { l = $1 * 60 + $2 } NR==2 { u = $1 * 60 + $2 }
            END { d = l - u; if (d > 720) d -= 1440; if (d < -720) d += 1440; print d }')
    fi
    : "${TICK_SECONDS:=60}" "${TZ_OFFSET_MIN:=0}" "${READER_MATCH:=*reader*}" "${OVERLAY_ENABLED:=1}"
    : "${OVERLAY_DELAY:=2}" "${OVERLAY_COL:=2}" "${OVERLAY_ROW:=1}"
    : "${OTA_BLOCK:=1}" "${CPU_PERFORMANCE:=0}" "${CC_DB:=/var/local/cc.db}"
    : "${FREEZE_MIN_MS:=2000}" "${REBOOT_AFTER_DAYS:=3}" "${CLEAN_CORE_DUMPS:=1}"
    : "${COVER_FIX:=0}" "${SLEEP_SCREEN:=off}" "${IDLE_SECONDS:=90}"   # безопасные значения, если config не прочитался
}

uptime_s() {
    cut -d. -f1 /proc/uptime
}

# Событие «чёрного ящика»: event <type> <value> <cdeKey>
event() {
    echo "$(date +%s),$1,$2,$3" >> "$DATA_DIR/events-$(date +%Y-%m).csv"
}

# Зеркалим данные на /mnt/us, чтобы их было видно с компьютера
mirror_data() {
    userstore_mounted || return 0
    mkdir -p "$US_DIR/data" 2>/dev/null || return 0
    for f in "$DATA_DIR"/* "$LOG"; do                 # копируем только изменившееся
        [ -f "$f" ] || continue
        cmp -s "$f" "$US_DIR/data/$(basename "$f")" || cp "$f" "$US_DIR/data/" 2>/dev/null
    done
}

# Запуск в фоне, отдельной сессией: перезапуск сервиса (stop kindleplus) не убьёт его посреди работы
bg() {
    if command -v setsid >/dev/null 2>&1; then setsid "$@" >/dev/null 2>&1 &
    else "$@" >/dev/null 2>&1 &
    fi
}

# Один экземпляр скрипта: блокировка по PID (живой процесс), снимается и при SIGTERM
pidlock() {
    PIDF=/tmp/kindleplus_$1.pid
    if [ -f "$PIDF" ] && kill -0 "$(cat "$PIDF" 2>/dev/null)" 2>/dev/null; then return 1; fi
    echo $$ > "$PIDF"
    trap 'rm -f "$PIDF"' EXIT
    trap 'rm -f "$PIDF"; exit 143' INT TERM
    return 0
}

# Не чаще раза в час на одно и то же сообщение (чтобы повторяющаяся ошибка не вытесняла лог)
log_throttled() {
    st=/tmp/kindleplus_log_$1; shift
    if [ ! -f "$st" ] || [ $(( $(date +%s) - $(stat -c %Y "$st") )) -ge 3600 ]; then
        touch "$st"; log "$*"
    fi
}

device_ip() {
    ifconfig wlan0 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p' | head -n 1
}

lipc_get() {
    lipc-get-prop "$1" "$2" 2>/dev/null
}

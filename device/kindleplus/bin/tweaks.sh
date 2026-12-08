#!/bin/sh
# Твики скорости. Обратимые.
#   tweaks.sh apply     — применить всё по config.sh
#   tweaks.sh governor  — только переустановить governor (powerd иногда его сбрасывает)
#   tweaks.sh clean     — удалить аварийные дампы *.core
#   tweaks.sh revert    — вернуть как было

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config

GOV_ORIG=$VAR_DIR/governor.orig

set_governor() {
    [ "$CPU_PERFORMANCE" = "1" ] || return 0
    for c in /sys/devices/system/cpu/cpu*/cpufreq; do
        [ -w "$c/scaling_governor" ] || continue
        grep -q performance "$c/scaling_available_governors" 2>/dev/null || continue
        cur=$(cat "$c/scaling_governor")
        [ -f "$GOV_ORIG" ] || echo "$cur" > "$GOV_ORIG"
        [ "$cur" = "performance" ] || echo performance > "$c/scaling_governor"
    done
}

ota_block() {
    [ "$OTA_BLOCK" = "1" ] || return 0
    userstore_mounted || return 0
    p=/mnt/us/update.bin.tmp.partial
    # Папка с именем файла обновления — OTA не может его скачать
    if [ -f "$p" ]; then rm -f "$p"; fi
    [ -d "$p" ] || { mkdir "$p" && log "OTA заблокирован"; }
}

stop_services() {
    for s in $STOP_SERVICES; do
        stop "$s" >/dev/null 2>&1 && log "остановлен сервис $s"
    done
}

clean_cores() {
    [ "$CLEAN_CORE_DUMPS" = "1" ] || return 0
    userstore_mounted || return 0
    for f in /mnt/us/*.core; do
        [ -f "$f" ] || continue
        log "удалён дамп $(basename "$f") ($(($(wc -c < "$f") / 1048576)) МБ)"
        rm -f "$f"
    done
}

case "$1" in
    clean)
        clean_cores
        ;;
    apply)
        clean_cores
        ota_block
        set_governor
        stop_services
        ;;
    governor)
        set_governor
        ;;
    revert)
        if [ -f "$GOV_ORIG" ]; then
            g=$(cat "$GOV_ORIG")
            for c in /sys/devices/system/cpu/cpu*/cpufreq; do
                echo "$g" > "$c/scaling_governor" 2>/dev/null
            done
            rm -f "$GOV_ORIG"
        fi
        for s in $STOP_SERVICES; do start "$s" >/dev/null 2>&1; done
        rmdir /mnt/us/update.bin.tmp.partial 2>/dev/null
        log "твики откатены"
        ;;
    *)
        echo "usage: $0 apply|governor|clean|revert"; exit 1 ;;
esac

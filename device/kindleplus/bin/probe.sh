#!/bin/sh
# Диагностика: ничего не меняет, только собирает факты об устройстве в файл.
# Результат: /mnt/us/kindleplus/probe/probe-<время>.txt (видно по USB).
# Этот файл — основа для калибровки трекера под твою прошивку.

OUT_DIR=/mnt/us/kindleplus/probe
mkdir -p "$OUT_DIR"
OUT="$OUT_DIR/probe-$(date +%Y%m%d-%H%M%S).txt"

section() { echo; echo "===== $* ====="; }
run() { echo "\$ $*"; sh -c "$*" 2>&1 | head -n "${LIMIT:-80}"; }

{
    section "firmware"
    run "cat /etc/prettyversion.txt"
    run "uname -a"
    run "date; date -u; date +%s"

    section "hardware"
    run "grep -E 'Hardware|model name|processor|Features' /proc/cpuinfo"
    run "free"
    run "df -h"
    run "cat /proc/mounts"
    run "file /bin/busybox 2>/dev/null || readelf -h /bin/busybox 2>/dev/null | grep -i flags"

    section "cpufreq"
    for c in /sys/devices/system/cpu/cpu*/cpufreq; do
        [ -d "$c" ] || continue
        echo "$c: gov=$(cat $c/scaling_governor) avail=[$(cat $c/scaling_available_governors)] cur=$(cat $c/scaling_cur_freq) min=$(cat $c/scaling_min_freq) max=$(cat $c/scaling_max_freq)"
    done

    section "ota"
    run "ls -la /usr/bin/otaupd* /usr/bin/otav3* 2>&1"

    section "tools"
    for t in sqlite3 eips fbink lipc-get-prop lipc-set-prop lipc-wait-event lipc-probe initctl mntroot awk; do
        printf '%-16s %s\n' "$t" "$(command -v $t || echo MISSING)"
    done

    section "upstart jobs"
    LIMIT=300 run "initctl list"
    LIMIT=300 run "ls /etc/upstart"

    section "lipc: powerd / appmgrd"
    run "lipc-get-prop com.lab126.powerd state"
    run "lipc-get-prop com.lab126.powerd status"
    run "lipc-get-prop com.lab126.appmgrd activeApp"
    LIMIT=200 run "lipc-probe -v com.lab126.powerd"
    LIMIT=200 run "lipc-probe -v com.lab126.appmgrd"

    run "lipc-get-prop com.lab126.kaf timezoneId"
    run "lipc-get-prop com.lab126.kaf frameworkStarted"
    run "lipc-get-prop com.lab126.reader.readingtimer readingProgressType"
    run "lipc-get-prop com.lab126.powerd flIntensity"

    section "scriptlets / WAF (замена KUAL)"
    run "sqlite3 /var/local/appreg.db \"SELECT handlerId, name, value FROM properties WHERE handlerId LIKE '%shell_integration%' OR handlerId LIKE '%kpm%';\""
    run "ls /var/local/kmc/bin /var/local/mesquite /opt/var/local/mesquite 2>&1"
    run "ls /usr/local/bin/usbnetwork.sh 2>&1"

    section "lipc: services list"
    LIMIT=300 run "lipc-probe -l"

    section "cc.db"
    if command -v sqlite3 >/dev/null; then
        LIMIT=200 run "sqlite3 /var/local/cc.db '.schema Entries'"
        run "sqlite3 -header /var/local/cc.db \"SELECT p_cdeKey, p_cdeType, p_type, p_percentFinished, p_lastAccess, p_titles_0_nominal FROM Entries WHERE p_type='Entry:Item' ORDER BY p_lastAccess DESC LIMIT 5;\""
    else
        echo "sqlite3 не найден"
    fi

    section "top memory"
    LIMIT=40 run "ps -eo pid,rss,comm 2>/dev/null | sort -k2 -n -r || ps"

    section "kindleplus"
    run "cat /var/local/kindleplus/kindleplus.log | tail -n 40"
    run "initctl status kindleplus"
} > "$OUT" 2>&1

eips 1 1 "KindlePlus probe saved" >/dev/null 2>&1
echo "$OUT"

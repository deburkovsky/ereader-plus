#!/bin/sh
# Замер «что видит система, когда открыта книга».
# Запускается из KUAL и уходит в фон: у тебя 40 секунд вернуться в книгу.
# Потом 6 замеров раз в 10 секунд -> /mnt/us/kindleplus/probe/reader-<время>.txt

OUT=/mnt/us/kindleplus/probe/reader-$(date +%Y%m%d-%H%M%S).txt
mkdir -p /mnt/us/kindleplus/probe
eips 1 1 "KindlePlus: open a book now (40s)  " >/dev/null 2>&1
(
    sleep 40
    i=0
    while [ $i -lt 6 ]; do
        {
            echo "--- $(date) ---"
            for p in activeApp activeView activeContext peekAppHistory peekAppHistoryURI peekHistoryView; do
                echo "appmgrd.$p = $(lipc-get-prop com.lab126.appmgrd $p 2>&1)"
            done
            echo "powerd.state = $(lipc-get-prop com.lab126.powerd state 2>&1)"
            echo "readingtimer = $(lipc-probe -v com.lab126.reader.readingtimer 2>&1 | tr '\n' ' ')"
            sqlite3 -separator '|' /var/local/cc.db "SELECT p_cdeKey, p_percentFinished, p_lastAccess, p_location FROM Entries WHERE p_type='Entry:Item' ORDER BY p_lastAccess DESC LIMIT 2;" 2>&1
        } >> "$OUT"
        i=$((i + 1))
        sleep 10
    done
    echo "done" >> "$OUT"
) > /dev/null 2>&1 &

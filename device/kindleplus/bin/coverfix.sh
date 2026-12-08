#!/bin/sh
# Заставка показывает обложку того, что открывали последним. Если это «Статистика чтения»
# (у PDF нет обложки) — на пару секунд открываем текущую книгу, чтобы Kindle сам записал её
# последней открытой, и снова засыпаем. Дату в cc.db напрямую менять нельзя (индекс с ICU-сортировкой).

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config
[ "${COVER_FIX:-0}" = "1" ] || exit 0
pidlock coverfix || exit 0
[ -f "$VAR_DIR/coverfix.off" ] && exit 0
# защита от цикла: не чаще раза в 6 часов (после неудачи — раз в сутки)
LAST=$VAR_DIR/coverfix.last
if [ -f "$LAST" ]; then
    age=$(( $(date +%s) - $(stat -c %Y "$LAST") ))
    wait=21600; [ -f "$VAR_DIR/coverfix.failed" ] && wait=86400
    [ "$age" -lt "$wait" ] && exit 0
fi

STATS_TITLE="Статистика чтения"
top=$(printf ".timeout 3000\nSELECT p_titles_0_nominal FROM Entries WHERE p_type='Entry:Item' ORDER BY p_lastAccess DESC LIMIT 1;\n" | sqlite3 "$CC_DB" 2>/dev/null)
[ "$top" = "$STATS_TITLE" ] || exit 0

loc=$(sqlite3 "$CC_DB" "SELECT p_location FROM Entries WHERE p_type='Entry:Item' AND p_cdeType IN ('EBOK','PDOC') AND p_titles_0_nominal!='$STATS_TITLE' AND p_location NOT LIKE '%.kual' AND p_location NOT LIKE '%.sh' ORDER BY p_lastAccess DESC LIMIT 1;" 2>/dev/null)
[ -n "$loc" ] || exit 0

touch "$LAST"
log "coverfix: последней была статистика — переоткрываю $(basename "$loc") для обложки на заставке"
lipc-set-prop com.lab126.powerd wakeUp 1; sleep 2
# сначала на главный экран: если документ ещё открыт, «открыть книгу» поверх него даёт «Ошибка приложения»
if [ "$(lipc_get com.lab126.appmgrd activeApp)" != "com.lab126.KPPMainApp" ]; then
    lipc-set-prop com.lab126.appmgrd start "app://com.lab126.KPPMainApp?view=KPP_HOME"; sleep 4
fi
lipc-set-prop com.lab126.appmgrd start "app://com.lab126.booklet.reader$loc"; sleep 5
lipc-set-prop com.lab126.appmgrd start "app://com.lab126.KPPMainApp?view=KPP_HOME"; sleep 3
top=$(printf ".timeout 3000\nSELECT p_titles_0_nominal FROM Entries WHERE p_type='Entry:Item' ORDER BY p_lastAccess DESC LIMIT 1;\n" | sqlite3 "$CC_DB" 2>/dev/null)
if [ "$top" = "$STATS_TITLE" ]; then
    touch "$VAR_DIR/coverfix.failed"; log "coverfix: не помогло (книга не стала последней) — не повторяю до завтра"
else
    rm -f "$VAR_DIR/coverfix.failed"; log "coverfix: ок, последняя теперь «$top»"
fi
lipc-set-prop com.lab126.powerd powerButton 1

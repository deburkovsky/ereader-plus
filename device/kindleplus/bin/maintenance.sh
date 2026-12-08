#!/bin/sh
# Плановая перезагрузка. Вызывается в момент ухода в сон: ты Kindle отложил — он тихо
# перезагрузился. Без перезагрузок память и подкачка забиваются, читалка тормозит и падает.

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config

[ "${REBOOT_AFTER_DAYS:-0}" -gt 0 ] 2>/dev/null || exit 0
up=$(uptime_s)
limit=$((REBOOT_AFTER_DAYS * 86400))
[ "$up" -ge "$limit" ] || exit 0

# Не перезагружать на почти пустой батарее
batt=$(lipc_get com.lab126.powerd battLevel)
[ "${batt:-100}" -ge 10 ] || { log "перезагрузка отложена: батарея $batt%"; exit 0; }

# только если Kindle всё ещё спит: не перезагружать у тебя в руках
case "$(lipc_get com.lab126.powerd state)" in
    screenSaver|readyToSuspend|suspended) ;;
    *) exit 0 ;;
esac

days=$((up / 86400))
log "плановая перезагрузка: аптайм $days дн."
event reboot "$days" ""
mirror_data
touch "$VAR_DIR/planned-reboot"         # после загрузки трекер снова усыпит Kindle
sync
/usr/sbin/eips 2 3 " KindlePlus: restart for speed (${days}d uptime) " >/dev/null 2>&1
sleep 2
lipc-set-prop com.lab126.powerd deviceRestart 1 2>/dev/null || reboot

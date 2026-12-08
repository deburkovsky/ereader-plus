#!/bin/sh
# Полное удаление сервиса. Собранные данные остаются в /mnt/us/kindleplus/data.

OUT=/mnt/us/kindleplus/uninstall.log
exec > "$OUT" 2>&1
echo "== KindlePlus uninstall $(date) =="

[ -f /tmp/kindleplus_remote_gh.pid ] && kill "$(cat /tmp/kindleplus_remote_gh.pid)" 2>/dev/null
[ -f /tmp/kindleplus_aicard.pid ] && kill "$(cat /tmp/kindleplus_aicard.pid)" 2>/dev/null
[ -f /var/local/kindleplus/bin/remote.sh ] && sh /var/local/kindleplus/bin/remote.sh stop
stop kindleplus
[ -f /var/local/kindleplus/bin/tweaks.sh ] && sh /var/local/kindleplus/bin/tweaks.sh revert
# мирроринг данных перед удалением
mkdir -p /mnt/us/kindleplus/data
cp /var/local/kindleplus/data/* /mnt/us/kindleplus/data/ 2>/dev/null

mntroot rw
rm -f /etc/upstart/kindleplus.conf
mntroot ro
initctl reload-configuration 2>/dev/null
rm -rf /var/local/kindleplus

eips 1 2 "KindlePlus removed " >/dev/null 2>&1
echo done

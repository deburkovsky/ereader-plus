#!/bin/sh
# Установка: копирует скрипты во внутреннюю память и регистрирует upstart-сервис.
# После этого KUAL больше не нужен — трекер стартует сам при каждой загрузке.

SRC=/mnt/us/kindleplus
DST=/var/local/kindleplus
JOB=/etc/upstart/kindleplus.conf
OUT=$SRC/install.log

# Отдельная сессия: «stop kindleplus» ниже не должен убить сам установщик (если он запущен изнутри сервиса)
if [ -z "$KP_DETACHED" ] && command -v setsid >/dev/null 2>&1; then
    KP_DETACHED=1 exec setsid sh "$0" "$@"
fi

exec > "$OUT" 2>&1
echo "== KindlePlus install $(date) =="

# На экран — только ошибки (успех пишется в install.log; при удалённой установке экран не трогаем)
say() { echo "$*"; case "$*" in ERR*) eips 1 2 "$* " >/dev/null 2>&1 ;; esac; }
NEWV=$(cat "$SRC/VERSION" 2>/dev/null)
# Ошибка: запомнить версию как неудачную (трекер не будет повторять её на каждом сне) и вернуть сервис
fail() {
    say "ERR: $*"
    echo "$NEWV" > "$DST/update-failed" 2>/dev/null
    start kindleplus >/dev/null 2>&1
    exit 1
}

[ -d /etc/upstart ] || fail "no /etc/upstart"
command -v mntroot >/dev/null || fail "no mntroot (jailbreak?)"

# Снимок «как было» — для отката и разбора. Не чаще раза в сутки, храним 3 последних (cc.db весит мегабайты)
last_bk=$(ls -1d "$SRC"/backup/*/ 2>/dev/null | sort | tail -n 1)
if [ -z "$last_bk" ] || [ $(( $(date +%s) - $(stat -c %Y "$last_bk") )) -ge 86400 ]; then
    BK=$SRC/backup/$(date +%Y%m%d-%H%M%S)
    mkdir -p "$BK"
    ls -la /etc/upstart > "$BK/etc-upstart.txt"
    cp /var/local/cc.db "$BK/cc.db" 2>/dev/null
    for c in /sys/devices/system/cpu/cpu*/cpufreq; do
        echo "$c $(cat $c/scaling_governor)" >> "$BK/governor.txt"
    done
    initctl list > "$BK/initctl.txt" 2>&1
    echo "backup: $BK"
    n=$(ls -1d "$SRC"/backup/*/ 2>/dev/null | wc -l)
    ls -1d "$SRC"/backup/*/ 2>/dev/null | sort | awk -v n="$n" 'NR <= n - 3' | while read -r d; do rm -rf "$d"; done
fi

# Миграция со старого имени StockPlus: сервис, данные, ключ, шрифты
if [ -f /etc/upstart/stockplus.conf ] || [ -d /var/local/stockplus ]; then
    echo "migrate: stockplus -> kindleplus"
    stop stockplus >/dev/null 2>&1
    mkdir -p "$DST"
    [ -d /var/local/stockplus ] && cp -a /var/local/stockplus/. "$DST/" 2>/dev/null
    mntroot rw; rm -f /etc/upstart/stockplus.conf; mntroot ro
    rm -rf /var/local/stockplus
fi

# Копия скриптов во внутреннюю память: /mnt/us пропадает, когда Kindle в режиме USB-диска
mkdir -p "$DST/bin" "$DST/data"
cp "$SRC"/bin/*.sh "$DST/bin/" || fail "copy failed"
cp "$SRC"/bin/*.lua "$DST/bin/" 2>/dev/null
# LuaJIT из KOReader — для снимков экрана в PNG (ИИ-карточки)
[ -f /mnt/us/koreader/luajit ] && cp /mnt/us/koreader/luajit "$DST/bin/luajit" && chmod 755 "$DST/bin/luajit"
cp "$SRC/config.sh" "$DST/config.sh.new" && mv "$DST/config.sh.new" "$DST/config.sh"

# Ключ GitHub: переносим во внутреннюю память и убираем с USB-диска
if [ -f "$SRC/secret.env" ]; then
    mv "$SRC/secret.env" "$DST/secret.env" && chmod 600 "$DST/secret.env"
    echo "secret: установлен"
fi
# Защита от обновлений прошивки: renameotabin переименовывает otaupd/otav3 в *.bck
if [ -e /usr/bin/otaupd ] || [ -e /usr/bin/otav3 ]; then
    echo "OTA: НЕ ЗАБЛОКИРОВАНО (есть /usr/bin/otaupd или otav3) — нажми KUAL → Rename OTA binaries → Rename"
else
    echo "OTA: заблокировано ($(ls /usr/bin/ota*.bck 2>/dev/null | tr '\n' ' '))"
fi
echo "curl: $(command -v curl || echo MISSING)  base64: $(command -v base64 || echo MISSING)  openssl: $(command -v openssl || echo MISSING)"

# FBInk (рисование экрана сна) и шрифты с кириллицей — берём из KOReader, держим у себя:
# /mnt/us пропадает в режиме USB, а KOReader могут удалить
if [ -x /mnt/us/koreader/fbink ] || [ -f /mnt/us/koreader/fbink ]; then
    cp /mnt/us/koreader/fbink "$DST/bin/fbink" && chmod 755 "$DST/bin/fbink"
fi
# SSH для Mac: dropbear из KOReader + ключ Mac
[ -f /mnt/us/koreader/dropbear ] && cp /mnt/us/koreader/dropbear "$DST/bin/dropbear" && chmod 755 "$DST/bin/dropbear"
if [ -f "$SRC/authorized_keys" ]; then
    mkdir -p "$DST/settings/SSH" && cp "$SRC/authorized_keys" "$DST/settings/SSH/authorized_keys" && chmod 600 "$DST/settings/SSH/authorized_keys"
fi
echo "dropbear: $(ls "$DST/bin/dropbear" 2>/dev/null || echo MISSING), ip: $(ifconfig wlan0 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p')"

mkdir -p "$DST/fonts"
for f in NotoSerif-Regular NotoSerif-Bold NotoSans-Regular NotoSans-Bold; do
    [ -f "$DST/fonts/$f.ttf" ] || cp "/mnt/us/koreader/fonts/noto/$f.ttf" "$DST/fonts/" 2>/dev/null
done
echo "fbink: $("$DST/bin/fbink" -e 2>/dev/null | tr '\n' ' ' | cut -c1-200)"
ls /usr/java/lib/fonts | grep -i -E 'bookerly|caecilia|ember' | head -5

# Ищем GUI-задачу, после которой стартовать (имя зависит от прошивки)
START_AFTER=""
for j in lab126_gui framework; do
    [ -f "/etc/upstart/$j.conf" ] && { START_AFTER=$j; break; }
done
[ -n "$START_AFTER" ] || fail "no lab126_gui/framework job, see probe"
echo "start after: $START_AFTER"

sed "s/@START_AFTER@/$START_AFTER/g" "$SRC/upstart/kindleplus.conf" > "$DST/kindleplus.conf"

# старый приём команд (отдельная сессия) — остановить, чтобы заработал новый код
[ -f /tmp/kindleplus_remote_gh.pid ] && kill "$(cat /tmp/kindleplus_remote_gh.pid)" 2>/dev/null
stop kindleplus >/dev/null 2>&1
if ! cmp -s "$DST/kindleplus.conf" "$JOB"; then
    mntroot rw
    cp "$DST/kindleplus.conf" "$JOB"
    rc=$?
    mntroot ro
    [ $rc = 0 ] || fail "cannot write $JOB"
fi

initctl reload-configuration 2>/dev/null
# версия записывается последней — только когда всё скопировано и стоит на месте
cp "$SRC/VERSION" "$DST/VERSION" 2>/dev/null
rm -f "$DST/update-failed"
start kindleplus
sleep 2
initctl status kindleplus
say "KindlePlus $(cat "$DST/VERSION" 2>/dev/null) installed: $(initctl status kindleplus 2>&1)"
sh "$DST/bin/remote.sh" start >/dev/null 2>&1
( setsid sh "$DST/bin/remote-gh.sh" || sh "$DST/bin/remote-gh.sh" ) >/dev/null 2>&1 &
( setsid sh "$DST/bin/sync.sh" force || sh "$DST/bin/sync.sh" force ) >/dev/null 2>&1 &

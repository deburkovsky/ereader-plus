#!/bin/sh
# Управление с Mac через приватный GitHub-репозиторий — работает в любой сети.
# Пока Kindle не спит и в Wi-Fi, раз в REMOTE_POLL секунд смотрит remote/commands/*.sh,
# выполняет новые и кладёт вывод в remote/results/<id>.out. Внутри команды доступны gh_put/gh_get.
#
# Надёжность:
#  - одна команда — не дольше REMOTE_CMD_TIMEOUT (иначе убиваем; зависшая команда не блокирует приём);
#  - результат сначала сохраняется в remote-done/<id>.out и досылается, пока GitHub его не примет;
#  - один экземпляр (блокировка по PID), запускается отдельной сессией — перезапуск сервиса его не рвёт.

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config
[ "${REMOTE_GH:-1}" = "1" ] || exit 0
[ -n "$GH_REPO" ] || exit 0
. "$BIN_DIR/ghlib.sh"
[ -n "$KINDLE_GITHUB_TOKEN" ] || { log_throttled nokey "remote-gh: нет ключа GitHub"; exit 0; }
pidlock remote_gh || exit 0

DONE=$VAR_DIR/remote-done; mkdir -p "$DONE"
# старые отметки выполненных команд (больше недели) — убираем
find "$DONE" -type f -mtime +7 -exec rm -f {} \; 2>/dev/null

send_pending() {   # дослать результаты, которые не ушли (сеть пропала, сервис перезапускали)
    for out in "$DONE"/*.out; do
        [ -f "$out" ] || continue
        id=$(basename "$out" .out)
        [ -f "$DONE/$id.sent" ] && continue
        gh_put "$out" "remote/results/$id.out" "result $id" && touch "$DONE/$id.sent"
    done
}

run_cmd() {   # run_cmd <id> <файл команды>: выполнить с ограничением по времени, результат — в $DONE/<id>.out
    ( cd "$VAR_DIR" && sh -c ". '$BIN_DIR/common.sh'; load_config; . '$BIN_DIR/ghlib.sh'; . '$2'" ) > "$DONE/$1.log" 2>&1 &
    cpid=$!
    waited=0; rc=""
    while kill -0 $cpid 2>/dev/null; do
        sleep 2; waited=$((waited + 2))
        if [ $waited -ge "${REMOTE_CMD_TIMEOUT:-300}" ]; then
            kill -9 $cpid 2>/dev/null; rc="timeout ${waited}s"
            log "remote-gh: команда $1 не уложилась в ${waited} с — остановлена"
            break
        fi
    done
    [ -n "$rc" ] || { wait $cpid; rc=$?; }
    { echo "rc=$rc"; tail -c 150000 "$DONE/$1.log"; } > "$DONE/$1.out"
    rm -f "$DONE/$1.log"
}

log "remote-gh: слушаю команды (каждые ${REMOTE_POLL:-120} с)"
offline=0
while true; do
    if [ -z "$(device_ip)" ]; then
        offline=$((offline + 1)); [ $offline -ge 6 ] && { log "remote-gh: нет сети, выхожу"; exit 0; }
        sleep 10; continue
    fi
    offline=0
    send_pending
    for name in $(gh_ls remote/commands | grep '\.sh$'); do
        id=${name%.sh}
        [ -f "$DONE/$id" ] && continue
        touch "$DONE/$id"                                # до выполнения: не повторять команду при сбое
        gh_get "remote/commands/$name" "$GH_TMP/cmd-$id.sh" || continue
        log "remote-gh: выполняю $id"
        touch "$VAR_DIR/remote-active"
        run_cmd "$id" "$GH_TMP/cmd-$id.sh"
        rm -f "$GH_TMP/cmd-$id.sh"
        send_pending
    done
    # экономим батарею: часто опрашиваем только 10 мин после последней команды (идёт работа), иначе редко
    if [ -f "$VAR_DIR/remote-active" ] && [ $(( $(date +%s) - $(stat -c %Y "$VAR_DIR/remote-active") )) -lt 600 ]; then
        sleep "${REMOTE_POLL_FAST:-15}"
    else
        sleep "${REMOTE_POLL:-120}"
    fi
done

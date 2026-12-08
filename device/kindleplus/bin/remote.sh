#!/bin/sh
# Удалённый доступ для Mac: SSH-сервер dropbear из KOReader на порту REMOTE_PORT, вход только по ключу.
#   remote.sh start | stop | status
# Ключ Mac: /var/local/kindleplus/settings/SSH/authorized_keys (патч KOReader читает этот относительный путь).

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config
[ "${REMOTE_SSH:-1}" = "1" ] || exit 0

PORT=${REMOTE_PORT:-2222}
PID=/tmp/kindleplus_dropbear.pid
DB=$VAR_DIR/bin/dropbear

running() { [ -f "$PID" ] && kill -0 "$(cat "$PID")" 2>/dev/null; }

case "$1" in
    start)
        running && exit 0
        # не получилось недавно — не долбить каждые 5 с (Kindle шлёт «сеть доступна» постоянно)
        [ -f /tmp/kindleplus_ssh.fail ] && [ $(( $(date +%s) - $(stat -c %Y /tmp/kindleplus_ssh.fail) )) -lt 3600 ] && exit 0
        [ -x "$DB" ] || { touch /tmp/kindleplus_ssh.fail; log_throttled ssh_nodb "remote: нет dropbear"; exit 1; }
        [ -s "$VAR_DIR/settings/SSH/authorized_keys" ] || { touch /tmp/kindleplus_ssh.fail; log_throttled ssh_nokey "remote: нет ключа Mac"; exit 1; }
        # дыра в файрволе Kindle только для этого порта
        iptables -C INPUT -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null ||
            iptables -I INPUT -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null
        iptables -C OUTPUT -p tcp --sport "$PORT" -j ACCEPT 2>/dev/null ||
            iptables -I OUTPUT -p tcp --sport "$PORT" -j ACCEPT 2>/dev/null
        mkdir -p "$VAR_DIR/hostkeys"
        cd "$VAR_DIR" && "$DB" -R -p "$PORT" -P "$PID" -s -g 2>>"$LOG"
        sleep 1
        if running; then log "remote: SSH на порту $PORT, ip $(device_ip)"; rm -f /tmp/kindleplus_ssh.fail
        else touch /tmp/kindleplus_ssh.fail; log_throttled ssh_fail "remote: не стартовал"; fi
        ;;
    stop)
        running && kill "$(cat "$PID")"; rm -f "$PID"
        iptables -D INPUT -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null
        iptables -D OUTPUT -p tcp --sport "$PORT" -j ACCEPT 2>/dev/null
        log "remote: остановлен"
        ;;
    status)
        running && echo "running on $(device_ip):$PORT" || echo "stopped"
        ;;
esac

#!/bin/sh
# Онлайн-синхронизация: изменившиеся файлы данных -> приватный GitHub-репозиторий.
# Вызывается при подключении к Wi-Fi (в т.ч. по кнопке «Синхронизировать») и при уходе в сон.
#   sync.sh          — отправить, если что-то изменилось
#   sync.sh sleep    — то же, но не чаще раза в SYNC_SLEEP_HOURS

BIN_DIR=$(dirname "$0")
. "$BIN_DIR/common.sh"
load_config

[ -n "$GH_REPO" ] || exit 0
[ -f "$VAR_DIR/secret.env" ] || { log_throttled sync_nokey "sync: нет ключа (secret.env)"; exit 0; }
command -v curl >/dev/null 2>&1 || { log_throttled sync_nocurl "sync: нет curl"; exit 0; }
. "$BIN_DIR/ghlib.sh"
[ -n "$KINDLE_GITHUB_TOKEN" ] || exit 0

STATE=$VAR_DIR/sync; mkdir -p "$STATE"
if [ "$1" = "sleep" ] && [ -f "$STATE/last_ok" ]; then
    age=$(( $(date +%s) - $(cat "$STATE/last_ok") ))
    [ "$age" -lt $(( ${SYNC_SLEEP_HOURS:-3} * 3600 )) ] && exit 0
fi

# Kindle шлёт «сеть доступна» каждые несколько секунд — пробуем не чаще раза в SYNC_MIN_MINUTES
if [ "$1" != "force" ] && [ -f "$STATE/last_try" ]; then
    age=$(( $(date +%s) - $(cat "$STATE/last_try") ))
    [ "$age" -lt $(( ${SYNC_MIN_MINUTES:-10} * 60 )) ] && exit 0
fi

# Адрес Kindle в сети — чтобы Mac мог подключиться по SSH
ip=$(device_ip)
[ -n "$ip" ] && printf 'ip=%s\nport=%s\nversion=%s\n' "$ip" "${REMOTE_PORT:-2222}" "$(cat "$VAR_DIR/VERSION" 2>/dev/null)" > "$DATA_DIR/device.txt.new" &&
    { cmp -s "$DATA_DIR/device.txt.new" "$DATA_DIR/device.txt" || mv "$DATA_DIR/device.txt.new" "$DATA_DIR/device.txt"; rm -f "$DATA_DIR/device.txt.new"; }

# Есть ли что отправлять (лог сам по себе — не повод)
changed=0
for f in "$DATA_DIR"/*; do
    [ -f "$f" ] || continue
    case "$f" in *.log|*backfill*) continue ;; esac
    [ "$(cat "$STATE/$(basename "$f").md5" 2>/dev/null)" = "$(md5sum "$f" | cut -d' ' -f1)" ] || { changed=1; break; }
done
[ $changed = 1 ] || exit 0

# Один запуск за раз — блокировка по PID: замороженный сном процесс не «зависает» навсегда,
# а его блокировку никто не отнимет, пока он жив
pidlock sync || exit 0

API=$GH_API
gh() { gh_req "$@"; }
b64() { gh_b64 "$1"; }

# Есть ли интернет вообще
code=$(gh GET "https://api.github.com/repos/$GH_REPO")
[ "$code" = "200" ] || { log_throttled sync_offline "sync: нет связи с GitHub (код $code)"; exit 0; }
date +%s > "$STATE/last_try"            # только после успешной связи: неудача перед сном не глушит следующую попытку

# лог — не чаще раза в час (он меняется постоянно и сам по себе не повод слать)
if [ ! -f "$DATA_DIR/kindleplus.log" ] || [ $(( $(date +%s) - $(stat -c %Y "$DATA_DIR/kindleplus.log") )) -ge 3600 ]; then
    cp "$LOG" "$DATA_DIR/kindleplus.log" 2>/dev/null
fi
rm -f "$DATA_DIR/stockplus.log"
sent=0; failed=0
for f in "$DATA_DIR"/*; do
    [ -f "$f" ] || continue
    case "$f" in *backfill*) continue ;; esac   # история задним числом приходит с Mac, обратно не шлём
    name=$(basename "$f")
    sum=$(md5sum "$f" | cut -d' ' -f1)
    [ "$(cat "$STATE/$name.md5" 2>/dev/null)" = "$sum" ] && continue

    sha=""
    [ "$(gh GET "$API/data/$name")" = "200" ] &&
        sha=$(sed -n 's/.*"sha": *"\([0-9a-f]*\)".*/\1/p' "$GH_TMP/resp" | head -n 1)
    {
        printf '{"message":"kindle: %s","content":"' "$name"
        b64 "$f"
        printf '"'
        [ -n "$sha" ] && printf ',"sha":"%s"' "$sha"
        printf '}'
    } > "$GH_TMP/body.json"
    code=$(gh PUT "$API/data/$name" "$GH_TMP/body.json")
    if [ "$code" = "200" ] || [ "$code" = "201" ]; then
        echo "$sum" > "$STATE/$name.md5"; sent=$((sent + 1))
    else
        failed=$((failed + 1)); log "sync: $name -> код $code"
    fi
done
# Обложки книг для статистики на Mac: миниатюра каждой книги отправляется один раз
mkdir -p "$STATE/thumbs"
cut -f1 "$DATA_DIR/books.tsv" 2>/dev/null | while read -r key; do
    [ -n "$key" ] && [ ! -f "$STATE/thumbs/$key" ] || continue
    th=$(sqlite3 "$CC_DB" "SELECT p_thumbnail FROM Entries WHERE p_cdeKey='$key' LIMIT 1;" 2>/dev/null)
    grep -q "^$key	" "$DATA_DIR/books-meta.tsv" 2>/dev/null || printf '%s\t%s\n' "$key" "$th" >> "$DATA_DIR/books-meta.tsv"
    [ -f "$th" ] || { touch "$STATE/thumbs/$key"; continue; }
    { printf '{"message":"kindle: cover","content":"'; b64 "$th"; printf '"}'; } > "$GH_TMP/body.json"
    code=$(gh PUT "$API/data/thumbs/$(basename "$th")" "$GH_TMP/body.json")
    case "$code" in 200|201|422) touch "$STATE/thumbs/$key" ;; esac
done
rm -rf "$GH_TMP"
[ $failed = 0 ] && date +%s > "$STATE/last_ok"
log "sync: отправлено $sent, ошибок $failed"

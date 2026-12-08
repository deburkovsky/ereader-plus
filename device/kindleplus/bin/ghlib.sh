# Общие функции GitHub Contents API. Подключается через `. ghlib.sh` после common.sh + load_config.
# Требует: GH_REPO, KINDLE_GITHUB_TOKEN (из $VAR_DIR/secret.env).

[ -f "$VAR_DIR/secret.env" ] && . "$VAR_DIR/secret.env"
GH_API=https://api.github.com/repos/$GH_REPO/contents
# временные файлы — в оперативной памяти и свои у каждого процесса (никаких общих resp/body между скриптами)
GH_TMP=/tmp/kindleplus-gh.$$; mkdir -p "$GH_TMP"
find /tmp -maxdepth 1 -name 'kindleplus-gh.*' -mmin +60 -exec rm -rf {} \; 2>/dev/null
# токен — в файле настроек curl (права 600), а не в командной строке, где его видно в списке процессов
GH_AUTH=$VAR_DIR/curl-gh.conf
if [ -n "$KINDLE_GITHUB_TOKEN" ] && { [ ! -f "$GH_AUTH" ] || [ "$VAR_DIR/secret.env" -nt "$GH_AUTH" ]; }; then
    ( umask 077; printf 'header = "Authorization: Bearer %s"\n' "$KINDLE_GITHUB_TOKEN" > "$GH_AUTH" )
fi

# gh_req METHOD URL [DATAFILE] [ACCEPT] -> тело в $GH_TMP/resp, печатает HTTP-код
gh_req() {
    set -- "$1" "$2" "${3:-}" "${4:-application/vnd.github+json}"
    if [ -n "$3" ]; then
        curl -s -m 120 --connect-timeout 8 -o "$GH_TMP/resp" -w '%{http_code}' -X "$1" \
            -K "$GH_AUTH" -H "Accept: $4" --data @"$3" "$2"
    else
        curl -s -m 120 --connect-timeout 8 -o "$GH_TMP/resp" -w '%{http_code}' -X "$1" \
            -K "$GH_AUTH" -H "Accept: $4" "$2"
    fi
}

gh_b64() { if base64 -w 0 "$1" 2>/dev/null; then :; else openssl base64 -A -in "$1"; fi | tr -d '\n'; }

gh_sha() {  # sha файла в репозитории или пусто
    [ "$(gh_req GET "$GH_API/$1")" = "200" ] && sed -n 's/.*"sha": *"\([0-9a-f]*\)".*/\1/p' "$GH_TMP/resp" | head -n 1
}

# gh_put <локальный файл> <путь в репо> [сообщение] -> 0 при успехе
gh_put() {
    sha=$(gh_sha "$2")
    {
        printf '{"message":"kindle: %s","content":"' "${3:-$2}"
        gh_b64 "$1"
        printf '"'
        [ -n "$sha" ] && printf ',"sha":"%s"' "$sha"
        printf '}'
    } > "$GH_TMP/body.json"
    code=$(gh_req PUT "$GH_API/$2" "$GH_TMP/body.json")
    rm -f "$GH_TMP/body.json"
    [ "$code" = "200" ] || [ "$code" = "201" ]
}

# gh_get <путь в репо> <локальный файл> -> 0 при успехе (сырые байты)
gh_get() {
    code=$(gh_req GET "$GH_API/$1" "" "application/vnd.github.raw")
    [ "$code" = "200" ] && mv "$GH_TMP/resp" "$2"
}

# gh_ls <папка в репо> -> имена файлов построчно
gh_ls() {
    [ "$(gh_req GET "$GH_API/$1")" = "200" ] && sed -n 's/.*"name": *"\([^"]*\)".*/\1/p' "$GH_TMP/resp"
}

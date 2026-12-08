# KindlePlus — единая точка входа. `just` без аргументов покажет команды.

set dotenv-load := true
set dotenv-filename := "config.env"

kindle := "/Volumes/Kindle"

default:
    @just --list

# Залить скрипты и пункт меню KUAL на подключённый Kindle
deploy: backup
    @test -d {{kindle}} || (echo "Kindle не подключён ({{kindle}})" && exit 1)
    # миграция со старого имени: данные, отчёты и снимки переносим, старое удаляем
    if [ -d {{kindle}}/stockplus ]; then mkdir -p {{kindle}}/kindleplus; for d in data probe backup; do [ -d {{kindle}}/stockplus/$d ] && rsync -rt {{kindle}}/stockplus/$d {{kindle}}/kindleplus/; done; rm -rf {{kindle}}/stockplus {{kindle}}/extensions/stockplus; echo "мигрировано: stockplus -> kindleplus"; fi
    cat device/kindleplus/bin/*.sh device/kindleplus/bin/*.lua device/kindleplus/config.sh device/kindleplus/upstart/* .secrets/kindle.env | shasum | cut -c1-10 > device/kindleplus/VERSION
    rsync -rt --delete --exclude data --exclude probe --exclude backup --exclude covers --exclude debug --exclude authorized_keys --exclude secret.env --exclude '*.log' device/kindleplus/ {{kindle}}/kindleplus/
    rsync -rt --delete device/extensions/kindleplus/ {{kindle}}/extensions/kindleplus/
    cp .secrets/kindle.env {{kindle}}/kindleplus/secret.env
    # SSH по Wi-Fi — необязательно: ssh-keygen -t ed25519 -f .secrets/kindle_ssh -N ''
    [ ! -f .secrets/kindle_ssh.pub ] || cp .secrets/kindle_ssh.pub {{kindle}}/kindleplus/authorized_keys
    python3 tools/covers.py {{kindle}}
    rm -f "{{kindle}}/documents/"*"Plus - "*.sh "{{kindle}}/documents/._"*"Plus - "*.sh
    find {{kindle}}/kindleplus {{kindle}}/extensions/kindleplus -name '._*' -delete
    @echo "Готово ($(cat device/kindleplus/VERSION)). Извлеки Kindle и отложи его кнопкой питания — обновится сам."

# Резервная копия всего, что видно по USB (книги, заметки, настройки) -> backups/
backup:
    @test -d {{kindle}} || (echo "Kindle не подключён ({{kindle}})" && exit 1)
    mkdir -p backups/kindle-$(date +%Y%m%d)
    rsync -rt --exclude '*.core' --exclude '._*' --exclude secret.env --exclude '.Spotlight-V100' --exclude '.Trashes' --exclude '.fseventsd' {{kindle}}/ backups/kindle-$(date +%Y%m%d)/ || [ $? = 23 ] && echo "(часть файлов не читается с Kindle — пропущены, см. вывод выше)"
    @du -sh backups/kindle-$(date +%Y%m%d)

# Главное: забрать данные с Kindle и пересобрать дашборд
stats: sync build
    @echo "Открой: output/dashboard.html"

# Скопировать сырые тики и отчёты probe с Kindle в data/
sync:
    python3 host/stats.py sync

# Посчитать статистику и собрать output/dashboard.html
build:
    python3 host/stats.py build

# Онлайн: забрать то, что Kindle отправил по Wi-Fi, пересобрать дашборд и обновить Obsidian
online:
    python3 host/stats.py online

# Запускать online раз в 15 минут через launchd, работает только при новых данных (выключить: just unschedule)
schedule:
    launchctl bootout gui/$(id -u)/com.stockplus.online 2>/dev/null || true
    rm -f ~/Library/LaunchAgents/com.stockplus.online.plist
    sed "s#@PROJECT@#{{justfile_directory()}}#g" tools/com.kindleplus.online.plist > ~/Library/LaunchAgents/com.kindleplus.online.plist
    launchctl bootout gui/$(id -u)/com.kindleplus.online 2>/dev/null || true
    launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.kindleplus.online.plist
    @echo "Расписание включено, лог: output/online.log"

unschedule:
    launchctl bootout gui/$(id -u)/com.stockplus.online 2>/dev/null || true
    rm -f ~/Library/LaunchAgents/com.stockplus.online.plist
    launchctl bootout gui/$(id -u)/com.kindleplus.online 2>/dev/null || true
    rm -f ~/Library/LaunchAgents/com.kindleplus.online.plist

# Демо-дашборд без Kindle
demo:
    python3 host/stats.py sample
    python3 host/stats.py build --demo
    @echo "Открой: output/demo-dashboard.html"

# Проверки: синтаксис sh-скриптов, JSON меню KUAL, юнит-тесты
check:
    for f in device/kindleplus/bin/*.sh device/kindleplus/config.sh ; do sh -n "$f" || exit 1; done
    python3 -m json.tool device/extensions/kindleplus/menu.json > /dev/null
    cd host && python3 -m unittest -q
    @echo "check: ok"

# Снимок экрана сна с Kindle -> output/kindle-screen.png (нужен DEBUG_SLEEPSCREEN=1)
screen:
    python3 tools/fb2png.py {{kindle}}/kindleplus/debug output/kindle-screen-drawn.png fb---reuse.raw
    python3 tools/fb2png.py {{kindle}}/kindleplus/debug output/kindle-screen.png fb-final.raw
    @cat {{kindle}}/kindleplus/debug/errors.txt 2>/dev/null | head -20

# --- Управление Kindle без кабеля (через GitHub, работает в любой сети) ---
# Kindle должен не спать и быть в Wi-Fi; отвечает за ~20 секунд.

# Выполнить команду на Kindle: just k 'tail /var/local/kindleplus/kindleplus.log'
k +cmd:
    python3 tools/kremote.py run '{{cmd}}'

# Залить KindlePlus и переустановить
push:
    cat device/kindleplus/bin/*.sh device/kindleplus/bin/*.lua device/kindleplus/config.sh device/kindleplus/upstart/* .secrets/kindle.env | shasum | cut -c1-10 > device/kindleplus/VERSION
    python3 tools/kremote.py push

# Нарисовать экран сна сейчас и забрать снимок -> output/kindle-screen.png
draw:
    python3 tools/kremote.py screen

# Снимок того, что сейчас на экране Kindle -> output/kindle-now.png
snap:
    python3 tools/kremote.py snap

# Не давать Kindle уснуть (on) / вернуть как было (off)
awake state="on":
    python3 tools/kremote.py awake {{state}}

# SSH напрямую, если Mac и Kindle в одной сети: just ssh 'команда'
kip := `sed -n 's/^ip=//p' data/raw/device.txt 2>/dev/null || true`
ssh +cmd="sh /var/local/kindleplus/bin/remote.sh status":
    ssh -i .secrets/kindle_ssh -p 2222 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=.secrets/known_hosts -o ConnectTimeout=8 root@{{kip}} '{{cmd}}'

# Показать последний отчёт probe
probe:
    @ls -t data/probe/*.txt 2>/dev/null | head -1 | xargs cat

# --- Boox (KOReader) ---
# Собрать сборник статей из папки .md в epub с меткой «сборник» (на Boox не считается книгой):
# just collection "<папка>" "45 эссе" "Пол Грэм" [обложка.jpg]
collection dir title author cover="":
    python3 tools/collection.py "{{dir}}" "{{title}}" "{{author}}" "{{cover}}"

# Закинуть книгу на Boox по Wi-Fi ADB: just boox-push "output/books/файл.epub"
boox-push file:
    [ -z "$BOOX_ADB" ] || adb connect "$BOOX_ADB" >/dev/null; adb ${BOOX_ADB:+-s "$BOOX_ADB"} push "{{file}}" /sdcard/Books/

# Лонгрид (одна статья .md) -> epub с обложкой «Лонгрид» и меткой «статьи», сразу на Boox в Books/Статьи:
# just article "путь/статья.md"
article file:
    python3 tools/article.py "{{file}}" --push

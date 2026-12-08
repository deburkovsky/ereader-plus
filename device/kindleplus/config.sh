# KindlePlus — настройки. Файл читается на Kindle (busybox sh).
# Правишь здесь -> `just deploy` -> перезагрузка Kindle (или Install в KUAL ещё раз).

# --- Трекер чтения ---
TICK_SECONDS=60            # как часто проверять «читаю ли я сейчас»
IDLE_SECONDS=90            # минута считается чтением, только если за это время переворачивали страницу
TZ_OFFSET_MIN=auto         # смещение от UTC в минутах; auto = взять из системы Kindle 

# Запрос «какая книга открыта последней». Если probe покажет другую схему cc.db — правь тут.
CC_DB=/var/local/cc.db
# KUAL и скриптлеты (.kual, .sh) база тоже считает «книгами» — исключаем.
BOOK_QUERY="SELECT p_cdeKey, p_percentFinished, p_titles_0_nominal FROM Entries WHERE p_type='Entry:Item' AND p_location NOT LIKE '%.kual' AND p_location NOT LIKE '%.sh' AND p_location NOT LIKE '%kindleplus-stats%' AND p_location NOT LIKE '%Статистика чтения.pdf' ORDER BY p_lastAccess DESC LIMIT 1;"

# То же + обложка и авторы — для экрана сна
BOOK_QUERY_FULL="SELECT p_cdeKey, p_percentFinished, p_titles_0_nominal, p_thumbnail, j_credits FROM Entries WHERE p_type='Entry:Item' AND p_location NOT LIKE '%.kual' AND p_location NOT LIKE '%.sh' AND p_location NOT LIKE '%kindleplus-stats%' AND p_location NOT LIKE '%Статистика чтения.pdf' ORDER BY p_lastAccess DESC LIMIT 1;"

# Как понять, что открыта книга. Калибруется по замеру probe-reader.
READER_MATCH="*reader*"

# --- Экран сна ---
SLEEP_SCREEN=off           # off = обычная заставка Kindle с большой обложкой (статистика — документом в библиотеке)
                           # stats = полноэкранная статистика вместо заставки
                           # line  = одна строка поверх обычной заставки;  off = обычная заставка
DEBUG_SLEEPSCREEN=0        # 1 = сохранять снимок экрана сна в /mnt/us/kindleplus/debug (на время настройки)
OVERLAY_ENABLED=1          # устарело: SLEEP_SCREEN=off выключает всё
OVERLAY_DELAY=2            # сек ждать, пока Kindle нарисует заставку, потом печатать поверх
OVERLAY_COL=2              # координаты текста в сетке eips (столбец, строка)
OVERLAY_ROW=1

# --- Онлайн-синхронизация (GitHub) ---
GH_REPO=your-github-user/your-reading-data  # заглушка: настоящий адрес — строка GH_REPO=… в .secrets/kindle.env (попадает на Kindle как secret.env)
SYNC_MIN_MINUTES=10         # не чаще раза в N минут (Kindle сообщает о сети каждые несколько секунд)
SYNC_SLEEP_HOURS=3          # при уходе в сон отправлять не чаще, чем раз в N часов (при Wi-Fi — всегда)

# --- Удалённый доступ с Mac (SSH по Wi-Fi, только по ключу) ---
REMOTE_GH=1                # команды с Mac через GitHub-репозиторий (работает в любой сети)
REMOTE_POLL=120            # как часто проверять новые команды (сек), пока Kindle не спит и в Wi-Fi
REMOTE_POLL_FAST=15        # то же, но первые 10 минут после выполненной команды (когда идёт работа)
REMOTE_SSH=1
REMOTE_PORT=2222

COVER_FIX=0                # после «Статистики чтения» вернуть на заставку обложку книги

# --- ИИ-карточки (OpenRouter; ключ OPENROUTER_API_KEY кладёт `just deploy`/`push` из .secrets/kindle.env) ---
AI_ENABLED=1
AI_MODEL=anthropic/claude-haiku-5.5
AI_TRIGGER=select          # select = выделил пальцем слово (без «Отрывка») → карточка после закрытия словаря
                           # highlight = только через «Отрывок» до AI_MAX_WORDS слов; заметка «?» работает всегда
AI_MAX_WORDS=4             # (режим highlight) до скольких слов «Отрывок» вызывает ИИ
AI_MAX_LINES=30            # (режим select) выделение до N строк можно отправить ИИ иконкой
AI_MAX_TOKENS=220

# --- Здоровье и обслуживание ---
FREEZE_MIN_MS=2000         # зависание короче этого (мс) не записываем
REBOOT_AFTER_DAYS=3        # перезагружать Kindle в момент ухода в сон, если он не перезагружался N дней.
                           # 0 = выключено. Без перезагрузок память забивается — перед падением было 118 дней
CLEAN_CORE_DUMPS=1         # удалять аварийные дампы *.core (по ~500 МБ) из корня Kindle

# --- Скорость ---
OTA_BLOCK=1                # не дать Amazon обновить прошивку (обновление убьёт джейлбрейк)
CPU_PERFORMANCE=0          # 1 = governor "performance". На Oasis почти бесполезно: частота и так 792–996 МГц
STOP_SERVICES=""           # фоновые upstart-задачи, которые глушить (через пробел).
                           # Кандидатов смотри в отчёте probe (initctl list). Пусто = ничего не трогаем.

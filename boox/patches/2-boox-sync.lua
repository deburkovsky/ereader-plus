-- KindlePlus: статистика чтения с Boox -> приватный репозиторий GitHub (папка boox/).
-- Источник — база плагина «Статистика» KOReader (settings/statistics.sqlite3).
-- Отправляет: boox/stat-YYYY-MM.csv (начало,секунды,md5,страница,страниц) и boox/books.tsv
-- (md5, название, автор, вид: book|articles). Вид «articles» — сборники статей:
--   * метка при сборке: в epub dc:subject = "kindleplus:сборник" (doc_props.keywords);
--   * отметка на Boox: долгое нажатие на книгу в библиотеке -> «Не книга (статьи)».
-- Когда (только при Wi-Fi; без сети ничего не теряется — всё лежит в базе KOReader до следующего раза):
--   (при засыпании отправить нельзя: Boox выключает Wi-Fi в ту же миллисекунду, что и экран)
--   * при подключении зарядки;
--   * через 25 с после пробуждения и после закрытия книги — если с прошлой отправки прошло ≥10 мин;
--   * через 20 с после запуска KOReader.
-- Настройки: koreader-kindle/kp-sync.env — строки token=<fine-grained токен GitHub> и repo=<user>/<private-repo>.
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local TAG = "kindleplus:сборник"
local MIN_GAP = 600
local DIR = DataStorage:getDataDir()

local API
local function read_token()
    local f = io.open(DIR .. "/kp-sync.env", "r")
    if not f then return nil end
    local s = f:read("*a"); f:close()
    local repo = s:match("repo=([%w%._%-]+/[%w%._%-]+)")
    if not repo then return nil end
    API = "https://api.github.com/repos/" .. repo .. "/contents/"
    return s:match("token=([%w_]+)")
end

-- ---------- вид книги ----------
local function kind_of_settings(ds)
    local k = ds:readSetting("kp_kind")
    if k == "articles" or k == "book" then return k end
    local props = ds:readSetting("doc_props")
    local kw = props and props.keywords
    if type(kw) == "string" and kw:find(TAG, 1, true) then return "articles" end
    return nil
end

local function known_kinds()
    -- md5 -> вид; запоминаем навсегда (файл могли пересобрать, а старые минуты остались под старым md5)
    local kinds = G_reader_settings:readSetting("kp_kinds") or {}
    local ok, ReadHistory = pcall(require, "readhistory")
    if ok and ReadHistory then
        if ReadHistory.reload then pcall(ReadHistory.reload, ReadHistory) end
        for _, item in ipairs(ReadHistory.hist or {}) do
            local file = item.file
            if file and DocSettings:hasSidecarFile(file) then
                local ds = DocSettings:open(file)
                local md5 = ds:readSetting("partial_md5_checksum")
                local k = kind_of_settings(ds)
                if md5 and k then kinds[md5] = k end
            end
        end
    end
    G_reader_settings:saveSetting("kp_kinds", kinds)
    return kinds
end

-- ---------- данные ----------
local function month_start(y, m) return os.time{ year = y, month = m, day = 1, hour = 0 } end

local function collect()
    local SQ3 = require("lua-ljsqlite3/init")
    local path = DIR .. "/settings/statistics.sqlite3"
    if not require("libs/libkoreader-lfs").attributes(path, "mode") then return nil end
    local conn = SQ3.open(path)
    local files = {}
    local ok, err = pcall(function()
        local kinds = known_kinds()
        local books = {}
        local res = conn:exec("SELECT id, title, authors, md5 FROM book")
        local lines = {}
        if res then
            for i = 1, #res[1] do
                local id = tonumber(res[1][i])
                local md5 = res[4][i] or ""
                local title = tostring(res[2][i] or ""):gsub("[\t\r\n]", " ")
                local authors = tostring(res[3][i] or ""):gsub("[\t\r\n]", " ")
                books[id] = md5
                table.insert(lines, { id, table.concat({ md5, title, authors, kinds[md5] or "book", tostring(id) }, "\t") })
            end
        end
        table.sort(lines, function(x, y) return x[1] < y[1] end)   -- по id: последняя строка md5 — свежее название
        local tsv = {}
        for _, l in ipairs(lines) do tsv[#tsv + 1] = l[2] end
        files["boox/books.tsv"] = table.concat(tsv, "\n") .. "\n"
        -- текущий и прошлый месяц
        local now = os.date("*t")
        local months = {}
        local py, pm = now.year, now.month - 1
        if pm == 0 then py, pm = py - 1, 12 end
        table.insert(months, { py, pm })
        table.insert(months, { now.year, now.month })
        for _, ym in ipairs(months) do
            local y, m = ym[1], ym[2]
            local ny, nm = y, m + 1
            if nm == 13 then ny, nm = y + 1, 1 end
            local a, b = month_start(y, m), month_start(ny, nm)
            local r = conn:exec(string.format(
                "SELECT start_time, duration, id_book, page, total_pages FROM page_stat_data "
                .. "WHERE start_time >= %d AND start_time < %d ORDER BY start_time", a, b))
            local out = {}
            if r then
                for i = 1, #r[1] do
                    out[#out + 1] = string.format("%d,%d,%s,%d,%d",
                        tonumber(r[1][i]), tonumber(r[2][i]), books[tonumber(r[3][i])] or "",
                        tonumber(r[4][i]) or 0, tonumber(r[5][i]) or 0)
                end
            end
            if #out > 0 then
                files[string.format("boox/stat-%04d-%02d.csv", y, m)] = table.concat(out, "\n") .. "\n"
            end
        end
    end)
    conn:close()
    if not ok then logger.warn("KP-sync: сбор данных:", err) return nil end
    return files
end

-- ---------- GitHub ----------
local function request(token, method, url, body)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local sink = {}
    socketutil:set_timeout(8, 20)
    local headers = {
        ["Authorization"] = "Bearer " .. token,
        ["Accept"] = "application/vnd.github+json",
        ["User-Agent"] = "kindleplus-boox",
    }
    if body then
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = tostring(#body)
    end
    local code = socket.skip(1, http.request{
        url = url, method = method, headers = headers,
        source = body and ltn12.source.string(body) or nil,
        sink = ltn12.sink.table(sink),
    })
    socketutil:reset_timeout()
    return tonumber(code), table.concat(sink)
end

local function put(token, path, content)
    local json = require("json")
    local mime = require("mime")
    local shas = G_reader_settings:readSetting("kp_sync_sha") or {}
    local function try(sha)
        local body = json.encode({
            message = "boox: " .. path,
            content = (mime.b64(content)),
            sha = sha,
        })
        return request(token, "PUT", API .. path, body)
    end
    local code, resp = try(shas[path])
    if code == 409 or code == 422 then
        local c2, r2 = request(token, "GET", API .. path)
        local sha = c2 == 200 and r2:match('"sha"%s*:%s*"(%x+)"') or nil
        code, resp = try(sha)
    end
    if code == 200 or code == 201 then
        shas[path] = resp:match('"content"%s*:%s*{.-"sha"%s*:%s*"(%x+)"')
        G_reader_settings:saveSetting("kp_sync_sha", shas)
        return true
    end
    logger.warn("KP-sync: PUT", path, "->", code)
    return false
end

local busy = false
local function sync(force)
    if busy then return end
    local last = G_reader_settings:readSetting("kp_sync_last") or 0
    if not force and os.time() - last < MIN_GAP then return end
    local NetworkMgr = require("ui/network/manager")
    if not NetworkMgr:isConnected() then return end
    local token = read_token()
    if not token then logger.warn("KP-sync: нет token=/repo= в kp-sync.env") return end
    busy = true
    local t0 = require("ui/time").now()
    local ok, err = pcall(function()
        -- KOReader держит последние страницы в памяти (пишет в базу раз в 50 перелистываний,
        -- при закрытии книги и сне) — сбросить их в базу, иначе уйдёт неполное время
        local RUI = package.loaded["apps/reader/readerui"]
        local st = RUI and RUI.instance and RUI.instance.statistics
        if st and st.insertDB then pcall(st.insertDB, st) end
        local files = collect()
        if not files then return end
        local sha2 = require("ffi/sha2")
        local function md5(c) local u = sha2.md5(); u(c); return u() end
        local hashes = G_reader_settings:readSetting("kp_sync_hash") or {}
        local sent, failed = 0, 0
        for path, content in pairs(files) do
            local h = md5(content)
            if hashes[path] ~= h then
                if put(token, path, content) then
                    hashes[path] = h
                    sent = sent + 1
                else
                    failed = failed + 1
                end
            end
        end
        G_reader_settings:saveSetting("kp_sync_hash", hashes)
        if failed == 0 then G_reader_settings:saveSetting("kp_sync_last", os.time()) end
        logger.info("KP-sync: отправлено файлов", sent, "ошибок", failed, "за",
            string.format("%.1f с", require("ui/time").to_s(require("ui/time").since(t0))))
    end)
    busy = false
    if not ok then logger.warn("KP-sync:", err) end
end
_G.__KP_BOOX_SYNC = sync

local function later(sec, force)
    UIManager:scheduleIn(sec, function() pcall(sync, force) end)
end
later(20)

-- сон / пробуждение / зарядка (события Android, см. frontend/device/android/device.lua)
local orig_bc = UIManager.broadcastEvent
UIManager.broadcastEvent = function(self, ev, ...)
    local h = ev and ev.handler
    if h == "onResume" then
        later(25)
    elseif h == "onCharging" then
        later(10, true)
    end
    return orig_bc(self, ev, ...)
end

-- после закрытия книги (в библиотеке, когда читать уже не мешает)
local ReaderUI = require("apps/reader/readerui")
local orig_close = ReaderUI.onClose
ReaderUI.onClose = function(self, ...)
    local r = orig_close(self, ...)
    later(3)
    return r
end

-- отметка «Не книга (статьи)» в меню долгого нажатия на книгу
local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
if ok_fm and FileManager and FileManager.addFileDialogButtons then
    local orig_init = FileManager.init
    FileManager.init = function(fm, ...)
        local r = orig_init(fm, ...)
        pcall(function()
            fm:addFileDialogButtons("kp_kind", function(file, is_file)
                if not is_file then return nil end
                local ds = DocSettings:open(file)
                local is_articles = kind_of_settings(ds) == "articles"
                return {
                    {
                        text = is_articles and "✓ Не книга (статьи) — вернуть в книги" or "Не книга (статьи)",
                        callback = function()
                            local d = DocSettings:open(file)
                            d:saveSetting("kp_kind", is_articles and "book" or "articles")
                            d:flush()
                            local md5 = d:readSetting("partial_md5_checksum")
                            if md5 then
                                local kinds = G_reader_settings:readSetting("kp_kinds") or {}
                                kinds[md5] = is_articles and "book" or "articles"
                                G_reader_settings:saveSetting("kp_kinds", kinds)
                            end
                            if fm.file_dialog then UIManager:close(fm.file_dialog) end
                            require("ui/widget/notification"):notify(is_articles
                                and "Снова считается книгой" or "Теперь это статьи — в книги не идёт")
                            later(2, true)
                        end,
                    },
                }
            end)
        end)
        return r
    end
end

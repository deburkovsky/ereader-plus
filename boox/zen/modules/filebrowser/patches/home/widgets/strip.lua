-- Modified copy of ZenOS 4.3.2 (zenos.koplugin) file modules/filebrowser/patches/home/widgets/strip.lua
-- ZenOS: https://github.com/AnthonyGress/zen_ui.koplugin — GPL-3.0. Changes by KindlePlus, GPL-3.0.
-- Install: copy over <KO_HOME>/plugins/zenos.koplugin/modules/filebrowser/patches/home/widgets/strip.lua
-- KindlePlus: книжная полка на главной вместо ряда обложек Zen.
-- Первая книга стоит обложкой (с толщиной блока), остальные недавние — корешками.
-- Тон корешка берётся из обложки книги, ширина — из числа страниц. Тап по книге открывает её.
local shared = require("modules/filebrowser/patches/home/widgets/strip_common")
local _ = require("gettext")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderImage = require("ui/renderimage")
local TextWidget = require("ui/widget/textwidget")
local logger = require("logger")
local Screen = Device.screen

local function C(v) return Blitbuffer.Color8(v) end

local function recent_files(limit)
    local out = {}
    local ok, ReadHistory = pcall(require, "readhistory")
    if not ok or not ReadHistory or type(ReadHistory.hist) ~= "table" then return out end
    for _i, item in ipairs(ReadHistory.hist) do
        if item.file and not item.dim and #out < limit and not item.file:find("/koreader[^/]*/help/", 1) then out[#out + 1] = item.file end
    end
    return out
end

local kp_covers = {}
local function book_info(file, allow_extract)
    local info = { file = file, title = file:match("([^/]+)%.[^.]+$") or file }
    pcall(function()
        local BIM = require("bookinfomanager")
        local bi = BIM:getBookInfo(file, true)
        if allow_extract and (not bi or not bi.cover_fetched) then
            -- фоновое извлечение обложек на этом Boox не срабатывает — главную книгу достаём сразу
            pcall(BIM.extractBookInfo, BIM, file, { max_cover_w = 600, max_cover_h = 900 })
            bi = BIM:getBookInfo(file, true)
        end
        if bi then
            if bi.title and bi.title ~= "" then info.title = bi.title end
            if bi.authors and bi.authors ~= "" then info.authors = bi.authors:gsub("\n", ", ") end
            info.pages = tonumber(bi.pages)
            if bi.has_cover and bi.cover_bb and not bi.ignore_cover then
                info.cover = bi.cover_bb
                kp_covers[#kp_covers + 1] = bi.cover_bb
            elseif bi.cover_bb then
                kp_covers[#kp_covers + 1] = bi.cover_bb
            end
        end
    end)
    pcall(function()
        local ds = require("docsettings"):open(file)
        local p = ds:readSetting("percent_finished")
        if p then info.pct = math.floor(p * 100 + 0.5) end
    end)
    return info
end

local function avg_gray(cover)
    local sum, n = 0, 0
    pcall(function()
        local w, h = cover:getWidth(), cover:getHeight()
        for iy = 1, 6 do for ix = 1, 3 do
            local px = cover:getPixel(math.floor(w * ix / 16), math.floor(h * iy / 7))
            sum = sum + px:getColor8().a; n = n + 1
        end end
    end)
    if n == 0 then return nil end
    return sum / n
end

local function hash(s)
    local h = 7
    for i = 1, #s do h = (h * 31 + s:byte(i)) % 100003 end
    return h
end

local function paint_plank(bb, x, y, w)
    local face = { 0xE8, 0xDE, 0xD2, 0xC6, 0xBA, 0xB0, 0xA8, 0xA0 }
    for i = 0, 7 do
        local inset = (7 - i) * 4
        bb:paintRect(x + inset, y + i, w - 2 * inset, 1, C(face[i + 1]))
    end
    bb:paintRect(x, y + 8, w, 16, C(0x26))
    bb:paintRect(x, y + 8, w, 1, C(0x6E))
    local sh = { 0x78, 0xA0, 0xC3, 0xE1 }
    for i = 0, 3 do bb:paintRect(x + 10 + i * 6, y + 24 + i, w - 20 - i * 12, 1, C(sh[i + 1])) end
end
local PLANK_H = 30

local function paint_spine(bb, x, base, w, h, title, tone)
    local bg, fg
    if tone < 95 then bg, fg = 0x1E, 0xF5 elseif tone < 175 then bg, fg = 0x78, 0xFA else bg, fg = 0xEE, 0x14 end
    local top = base - h
    bb:paintRect(x, top, w, h, C(0x14))
    bb:paintRect(x + 1, top + 1, w - 2, h - 2, C(bg))
    bb:paintRect(x + 3, top + 1, 1, h - 2, C(bg < 0x80 and bg + 0x28 or 0xC8))        -- блик вдоль края
    bb:paintRect(x + 4, top + 24, w - 8, 1, C(fg))
    bb:paintRect(x + 4, base - 25, w - 8, 1, C(fg))
    local len = h - 64
    if len < 40 then return end
    local size = math.max(11, math.min(17, math.floor((w - 14) / Screen:scaleBySize(1) * 0.62)))
    local tw = TextWidget:new{
        text = title, face = Font:getFace("ffont", size), bold = true,
        fgcolor = C(fg), bgcolor = C(bg), max_width = len, padding = 0,
    }
    local ts = tw:getSize()
    local tmp = Blitbuffer.new(len, w - 2, bb:getType())
    tmp:fill(C(bg))
    tw:paintTo(tmp, math.floor((len - ts.w) / 2), math.max(0, math.floor((w - 2 - ts.h) / 2)))
    local rot = tmp:rotatedCopy(90)
    bb:blitFrom(rot, x + 1, top + 32, 0, 0, rot:getWidth(), rot:getHeight())
    tw:free(); tmp:free(); rot:free()
end

local function paint_cover(bb, x, base, h, info)
    local w = math.floor(h * 0.68)
    local scaled
    if info.cover then
        local cw, ch = info.cover:getWidth(), info.cover:getHeight()
        w = math.floor(cw * h / ch)
        local ok, res = pcall(function() return RenderImage:scaleBlitBuffer(info.cover, w, h, false) end)
        if ok then scaled = res end
    end
    local top = base - h
    local depth = math.floor(h * 0.06)
    -- блок страниц справа: светлая грань со штрихами
    for i = 0, depth - 1 do
        local dy = math.floor(i * 0.6) + 6
        bb:paintRect(x + w + i, top + dy, 1, h - dy, C(i % 4 == 3 and 0xA8 or 0xEC))
    end
    bb:paintRect(x + w + depth, top + math.floor(depth * 0.6) + 6, 1, h - math.floor(depth * 0.6) - 6, C(0x28))
    if scaled then
        bb:blitFrom(scaled, x, top, 0, 0, w, h)
        scaled:free()
    else
        bb:paintRect(x, top, w, h, C(0x30))
    end
    bb:paintRect(x, top, w, 2, C(0x14)); bb:paintRect(x, base - 2, w, 2, C(0x14))
    bb:paintRect(x, top, 2, h, C(0x14)); bb:paintRect(x + w - 2, top, 2, h, C(0x14))
    if info.pct then
        local tw = TextWidget:new{ text = info.pct .. "%", face = Font:getFace("ffont", 15), bold = true,
            fgcolor = C(0xFA), bgcolor = C(0x14), padding = 0 }
        local ts = tw:getSize()
        bb:paintRect(x + w - ts.w - 16, top, ts.w + 16, ts.h + 8, C(0x14))
        tw:paintTo(bb, x + w - ts.w - 8, top + 4)
        tw:free()
    end
    return w + depth + 1
end


-- ---------- данные: статистика за сегодня и время до конца ----------
local function stats_db()
    local ok, SQ3 = pcall(require, "lua-ljsqlite3/init")
    if not ok then return nil end
    local path = require("datastorage"):getSettingsDir() .. "/statistics.sqlite3"
    local ok2, conn = pcall(SQ3.open, path, SQ3.OPEN_READONLY)
    if not ok2 then ok2, conn = pcall(SQ3.open, path) end
    if not ok2 then return nil end
    return conn
end

local function today_stats()
    local res = { pages = 0, secs = 0, streak = 0 }
    local conn = stats_db()
    if not conn then return res end
    pcall(function()
        local now = os.date("*t")
        local start = os.time{ year = now.year, month = now.month, day = now.day, hour = 0 }
        local n, total = conn:rowexec(string.format(
            "SELECT count(*), sum(d) FROM (SELECT sum(duration) AS d FROM page_stat WHERE start_time >= %d GROUP BY id_book, page)", start))
        res.pages = tonumber(n) or 0; res.secs = tonumber(total) or 0
        local days = conn:exec("SELECT DISTINCT date(start_time, 'unixepoch', 'localtime') FROM page_stat_data ORDER BY 1 DESC LIMIT 400")
        if days and days[1] then
            local t = os.time{ year = now.year, month = now.month, day = now.day, hour = 12 }
            local i = 1
            if days[1][1] ~= os.date("%Y-%m-%d", t) then t = t - 86400 end   -- сегодня ещё не читал — серия считается со вчера
            while days[1][i] and days[1][i] == os.date("%Y-%m-%d", t) do
                res.streak = res.streak + 1; i = i + 1; t = t - 86400
            end
        end
    end)
    pcall(function() conn:close() end)
    return res
end

local function time_left(info)
    if not info.pct or not info.title then return nil end
    local conn = stats_db()
    if not conn then return nil end
    local secs
    pcall(function()
        local stmt = conn:prepare("SELECT id, pages FROM book WHERE title = ? ORDER BY last_open DESC LIMIT 1")
        local row = stmt:reset():bind(info.title):step()
        stmt:close()
        if row then
            local id, pages = tonumber(row[1]), tonumber(row[2]) or 0
            -- page_stat — представление KOReader, пересчитанное под текущую разбивку на страницы
            local read, total = conn:rowexec(string.format(
                "SELECT count(DISTINCT page), sum(duration) FROM page_stat WHERE id_book = %d", id))
            read, total = tonumber(read) or 0, tonumber(total) or 0
            if pages > 0 and read >= 3 and total > 0 then
                secs = pages * (1 - info.pct / 100) * (total / read)
            end
        end
    end)
    pcall(function() conn:close() end)
    return secs
end

local function human(sec)
    if not sec then return nil end
    local m = math.max(1, math.floor(sec / 60 + 0.5))
    if m < 60 then return m .. " мин" end
    local h, mm = math.floor(m / 60), m % 60
    return mm == 0 and (h .. " ч") or (h .. " ч " .. mm .. " мин")
end
local function plural(n, one, few, many)
    local a, b = n % 10, n % 100
    if a == 1 and b ~= 11 then return one end
    if a >= 2 and a <= 4 and (b < 12 or b > 14) then return few end
    return many
end

local function face(serif, size)
    if serif then
        local ok, f = pcall(Font.getFace, Font, "NotoSerif-Bold.ttf", size)
        if ok and f then return f end
    end
    return Font:getFace("ffont", size)
end
local function text(bb, str, x, y, size, opts)
    opts = opts or {}
    local tw = TextWidget:new{ text = str, face = face(opts.serif, size), bold = opts.bold,
        fgcolor = C(opts.gray or 0x0A), max_width = opts.max_width, padding = 0 }
    local ts = tw:getSize()
    if opts.center then x = x - math.floor(ts.w / 2) end
    tw:paintTo(bb, x, y)
    tw:free()
    return ts.w, ts.h
end
local function bar(bb, x, y, w, pct)
    bb:paintRect(x, y, w, 12, C(0xD2))
    bb:paintRect(x, y, math.max(12, math.floor(w * (pct or 0) / 100)), 12, C(0x14))
end

-- ---------- сам экран ----------
local Shelf = InputContainer:extend{ width = 0, height = 0, ctx = nil }

function Shelf:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.hits = {}
    self.ges_events = {
        KPShelfTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
        KPShelfHold = { GestureRange:new{ ges = "hold", range = function() return self.dimen end } },
    }
end

function Shelf:getSize() return Geom:new{ w = self.width, h = self.height } end

local function small_shelf(self, bb, files, top, base, with_cover)
    local W = self.width
    local pad = math.floor(W * 0.02)
    text(bb, "Недавние", pad + 20, top, 14, { gray = 0x6E })
    local area = base - top - Screen:scaleBySize(26)
    local x, limit = pad + 20, W - pad - 20
    for i, file in ipairs(files) do
        local info = book_info(file)
        if i == 1 and with_cover then
            local used = paint_cover(bb, x, base, area, info)
            self.hits[#self.hits + 1] = { x0 = x, x1 = x + used, y0 = base - area, y1 = base, file = file }
            x = x + used + 12
        else
            local hs = hash(file)
            local pages = info.pages or (180 + hs % 420)
            local w = math.floor(math.max(40, math.min(72, 30 + pages / 12)))
            local h = math.floor(area * (0.80 + (hs % 17) / 100))
            if x + w > limit then break end
            local tone = info.cover and avg_gray(info.cover) or ({ 40, 130, 230 })[hs % 3 + 1]
            paint_spine(bb, x, base, w, h, info.title, tone)
            self.hits[#self.hits + 1] = { x0 = x, x1 = x + w, y0 = base - h, y1 = base, file = file }
            x = x + w + 2
        end
    end
    paint_plank(bb, pad, base, W - 2 * pad)
end

-- Обложки для остальных книг достаём по одной в фоне между перерисовками:
-- если делать все разом, экран замирает и Android показывает «приложение не отвечает».
local warm_queue, warm_running
local function warm_library_covers(widget)
    if warm_running then return end
    pcall(function()
        local BIM = require("bookinfomanager")
        local lfs = require("libs/libkoreader-lfs")
        local dir = G_reader_settings:readSetting("home_dir")
        if not dir then return end
        warm_queue = {}
        for name in lfs.dir(dir) do
            local low = name:lower()
            if low:match("%.epub$") or low:match("%.fb2$") or low:match("%.fb2%.zip$") or low:match("%.mobi$") or low:match("%.azw3$") then
                local file = dir .. "/" .. name
                local bi = BIM:getBookInfo(file, false)
                if not bi or not bi.cover_fetched then warm_queue[#warm_queue + 1] = file end
            end
        end
        if #warm_queue == 0 then return end
        warm_running = true
        local UIManager = require("ui/uimanager")
        local function step()
            local file = table.remove(warm_queue, 1)
            if not file then
                warm_running = false
                if widget and widget._cache then widget._cache:free(); widget._cache = nil end
                if widget and widget.dimen then UIManager:setDirty(nil, "ui", widget.dimen) end
                return
            end
            pcall(BIM.extractBookInfo, BIM, file, { max_cover_w = 600, max_cover_h = 900 })
            UIManager:scheduleIn(0.4, step)
        end
        UIManager:scheduleIn(1.5, step)
    end)
end

local function now_ms() local t = require("ffi/util").gettime and require("ffi/util").gettime() or os.clock(); return math.floor(t * 1000) end
function Shelf:render()
    local T0 = now_ms()
    warm_library_covers(self)
    local W, H = self.width, self.height
    local bb = Blitbuffer.new(W, H, Screen.bb and Screen.bb:getType() or nil)
    bb:fill(Blitbuffer.COLOR_WHITE)
    self.hits = {}
    local files = recent_files(26)
    local cur = files[1] and book_info(files[1], true) or nil
    local rest = {}
    for i = 2, #files do rest[#rest + 1] = files[i] end
    local T1 = now_ms()
    local st = today_stats()
    local T2 = now_ms()
    local left = cur and human(time_left(cur)) or nil
    local T3 = now_ms()
    logger.info("KP-home timing ms: книги", T1 - T0, "статистика дня", T2 - T1, "время до конца", T3 - T2)
    local variant = "vitrina"
    local pad = math.floor(W * 0.04)
    local pages_s = st.pages .. " " .. plural(st.pages, "страница", "страницы", "страниц")
    local streak_s = st.streak .. " " .. plural(st.streak, "день", "дня", "дней")

    if variant == "vitrina" then
        -- большая книга слева на своей полке, справа сведения и цифры за сегодня
        local base = math.floor(H * 0.585)
        local ch = base - math.floor(H * 0.035)
        local x = pad
        if cur then
            local used = paint_cover(bb, x, base, ch, { cover = cur.cover })
            self.hits[#self.hits + 1] = { x0 = x, x1 = x + used, y0 = base - ch, y1 = base, file = cur.file }
            local tx = x + used + math.floor(W * 0.035)
            local tw = W - pad - tx
            local y = base - ch + math.floor(H * 0.02)
            local _w, h1 = text(bb, cur.title, tx, y, 30, { serif = true, bold = true, max_width = tw })
            y = y + h1 + 8
            if cur.authors then local _a, h2 = text(bb, cur.authors, tx, y, 17, { gray = 0x46, max_width = tw }); y = y + h2 end
            y = y + math.floor(H * 0.03)
            bar(bb, tx, y, tw, cur.pct); y = y + 22
            local pw = text(bb, (cur.pct or 0) .. "%", tx, y, 17, { bold = true })
            if left then text(bb, left .. " до конца", tx + pw + 18, y + 2, 15, { gray = 0x46, max_width = tw - pw - 18 }) end
            y = y + math.floor(H * 0.06)
            bb:paintRect(tx, y, tw, 1, C(0xD2)); y = y + math.floor(H * 0.022)
            local gap = math.floor((base - y) / 3)
            for _i, row in ipairs({ { tostring(st.pages), plural(st.pages, "страница сегодня", "страницы сегодня", "страниц сегодня") },
                                    { human(st.secs) or "0 мин", "чтения сегодня" }, { streak_s, "подряд" } }) do
                local _n, hn = text(bb, row[1], tx, y, 26, { bold = true, max_width = tw })
                text(bb, row[2], tx, y + hn + 2, 14, { gray = 0x6E, max_width = tw })
                y = y + gap
            end
        end
        if self.hits[1] then
            local sx, sw = self.hits[1].x0, self.hits[1].x1 - self.hits[1].x0
            local sh = { 0x9A, 0xB8, 0xD0, 0xE4, 0xF2 }
            for i = 0, 4 do bb:paintRect(sx + 6 + i * 5, base + i, sw - 12 - i * 10, 1, C(sh[i + 1])) end
        end
        small_shelf(self, bb, rest, base + math.floor(H * 0.045), H - PLANK_H - 6, true)
    else
        -- «Афиша»: книга по центру на короткой полке, подпись под ней, строка «сегодня», низкая полка корешков
        local base = math.floor(H * 0.52)
        local ch = base - math.floor(H * 0.02)
        if cur then
            local cw = math.floor(ch * 0.68)
            if cur.cover then cw = math.floor(cur.cover:getWidth() * ch / cur.cover:getHeight()) end
            local x = math.floor((W - cw) / 2) - 10
            local used = paint_cover(bb, x, base, ch, { cover = cur.cover })
            self.hits[#self.hits + 1] = { x0 = x, x1 = x + used, y0 = base - ch, y1 = base, file = cur.file }
            paint_plank(bb, x - math.floor(W * 0.08), base, cw + math.floor(W * 0.19))
            local y = base + PLANK_H + math.floor(H * 0.012)
            local _w, h1 = text(bb, cur.title, W / 2, y, 28, { serif = true, bold = true, center = true, max_width = W - 2 * pad })
            y = y + h1 + 4
            if cur.authors then local _a, h2 = text(bb, cur.authors, W / 2, y, 16, { gray = 0x46, center = true, max_width = W - 2 * pad }); y = y + h2 end
            y = y + math.floor(H * 0.018)
            local bw = math.floor(W * 0.62)
            bar(bb, math.floor((W - bw) / 2), y, bw, cur.pct); y = y + 22
            local line = (cur.pct or 0) .. "%"
            if left then line = line .. "  ·  " .. left .. " до конца" end
            local _l, h3 = text(bb, line, W / 2, y, 15, { gray = 0x46, center = true }); y = y + h3 + math.floor(H * 0.012)
            text(bb, "Сегодня: " .. pages_s .. "  ·  " .. (human(st.secs) or "0 мин") .. "  ·  " .. streak_s .. " подряд",
                W / 2, y, 15, { gray = 0x1E, center = true, max_width = W - 2 * pad })
        end
        small_shelf(self, bb, rest, math.floor(H * 0.775), H - PLANK_H - 6, false)
    end
    self.toggle = nil
    return bb
end

function Shelf:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    if not self._cache then
        local ok, res = pcall(self.render, self)
        for _i, c in ipairs(kp_covers) do pcall(function() c:free() end) end
        kp_covers = {}
        if ok then self._cache = res else logger.warn("KP-shelf: не нарисовалась:", res) end
    end
    if self._cache then
        bb:blitFrom(self._cache, x, y, 0, 0, self.width, self.height)
    end
end

function Shelf:onKPShelfTap(arg, ges)
    if not ges or not ges.pos then return end
    local lx, ly = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
    local t = self.toggle
    if t and lx >= t.x0 and lx <= t.x1 and ly >= t.y0 and ly <= t.y1 then
        return self:onKPShelfHold()
    end
    for _i, hit in ipairs(self.hits) do
        if lx >= hit.x0 and lx <= hit.x1 and ly >= hit.y0 - 10 and ly <= hit.y1 + PLANK_H then
            if self.ctx and type(self.ctx.openBook) == "function" then
                self.ctx.openBook(hit.file)
            else
                require("apps/reader/readerui"):showReader(hit.file)
            end
            return true
        end
    end
end

-- долгое нажатие на пустом месте переключает оформление: «Афиша» <-> «Витрина»
function Shelf:onKPShelfHold(arg, ges)
    local cur = G_reader_settings:readSetting("kp_home_variant") or "vitrina"
    G_reader_settings:saveSetting("kp_home_variant", cur == "vitrina" and "afisha" or "vitrina")
    if self._cache then self._cache:free(); self._cache = nil end
    require("ui/uimanager"):setDirty(nil, "ui", self.dimen)
    return true
end

function Shelf:onCloseWidget() if self._cache then self._cache:free(); self._cache = nil end end
function Shelf:free() if self._cache then self._cache:free(); self._cache = nil end end

local SHELF_H = math.floor(Screen:getHeight() * 0.88)

return {
    id = "strip",
    label = _("Book strip"),
    size = shared.SIZE,
    preferredHeight = function(ctx)
        return math.max(SHELF_H, shared.preferred_height(ctx.width, ctx.module_cfg))
    end,
    build = function(ctx)
        local ok, w = pcall(function()
            return Shelf:new{ width = ctx.width, height = ctx.height or SHELF_H, ctx = ctx }
        end)
        if ok and w then return w end
        logger.warn("KP-shelf: откат на ряд обложек Zen:", w)
        return shared.build_strip(ctx)
    end,
}

-- KindlePlus: нижняя строка как на Kindle. Тап по строке переключает режим.
local ReaderFooter = require("apps/reader/modules/readerfooter")
local map = ReaderFooter.textGeneratorMap
if type(map) ~= "table" then return end

local function secs_left(footer, pages)
    local st = footer.ui.statistics
    local avg = st and tonumber(st.avg_time)
    if not avg or avg <= 0 or not pages then return nil end
    return pages * avg
end
local function human(sec)
    if not sec then return nil end
    local m = math.max(1, math.floor(sec / 60 + 0.5))
    if m < 60 then return m .. " мин" end
    local h, mm = math.floor(m / 60), m % 60
    if mm == 0 then return h .. " ч" end
    return h .. " ч " .. mm .. " мин"
end
local function pct(footer)
    return string.format("%d%%", math.floor((footer.percent_finished or 0) * 100 + 0.5))
end

map.chapter_time_to_read = function(footer)
    local left = footer.ui.toc:getChapterPagesLeft(footer.pageno, true) or footer.ui.document:getTotalPagesLeft(footer.pageno)
    local t = human(secs_left(footer, left))
    return (t and (t .. " до конца главы") or "время до конца главы считается…") .. "  ·  " .. pct(footer)
end
map.book_time_to_read = function(footer)
    local left = footer.ui.document:getTotalPagesLeft(footer.pageno)
    local t = human(secs_left(footer, left))
    return (t and (t .. " до конца книги") or "время до конца книги считается…") .. "  ·  " .. pct(footer)
end
map.page_progress = function(footer)
    return ("Страница %d из %d  ·  %s"):format(footer.pageno or 0, footer.pages or 0, pct(footer))
end
map.percentage = function(footer)
    return pct(footer)
end

-- Тап по нижней строке переключает режим (Zen по умолчанию по тапу прячет строку)
local orig_init = ReaderFooter.init
ReaderFooter.init = function(self, ...)
    local r = orig_init(self, ...)
    self.TapFooter = function(this, ges)
        if this.view and this.view.flipping_visible and ges then return true end
        return ReaderFooter.onToggleFooterMode(this)
    end
    return r
end

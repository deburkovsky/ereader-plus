-- KindlePlus: в окне перемотки полосу можно тянуть пальцем, не отпуская.
-- Пока тянешь, меняются только полоса и номер страницы (быстро); сама страница открывается, когда отпустишь.
local SkimToWidget = require("ui/widget/skimtowidget")
local GestureRange = require("ui/gesturerange")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen

local function page_at(self, x)
    local d = self.progress_bar and self.progress_bar.dimen
    if not d or d.w <= 0 then return nil end
    local frac = (x - d.x) / d.w
    if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
    local page = math.floor(frac * self.page_count + 0.5)
    if page < 1 then page = 1 end
    return page
end
local function on_bar(self, pos)
    local d = self.progress_bar and self.progress_bar.dimen
    if not d then return false end
    local slack = Screen:scaleBySize(30)
    return pos.x >= d.x - slack and pos.x <= d.x + d.w + slack and pos.y >= d.y - slack and pos.y <= d.y + d.h + slack
end
local preview
preview = function(self, page)
    if not page or page == self.curr_page then return end
    self.curr_page = page
    self.progress_bar.percentage = self.curr_page / self.page_count
    self.current_page_text:setText(self.current_page_text:text_func(), self.current_page_text.width)
    UIManager:setDirty(self, function() return "fast", self.skimto_frame.dimen end)
end

local orig_init = SkimToWidget.init
function SkimToWidget:init(...)
    local r = orig_init(self, ...)
    local full = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events.KPSkimPan = { GestureRange:new{ ges = "pan", range = full } }
    self.ges_events.KPSkimHoldPan = { GestureRange:new{ ges = "hold_pan", range = full } }
    self.ges_events.KPSkimRelease = { GestureRange:new{ ges = "pan_release", range = full } }
    self.ges_events.KPSkimHoldRelease = { GestureRange:new{ ges = "hold_release", range = full } }
    self.ges_events.KPSkimSwipe = { GestureRange:new{ ges = "swipe", range = full } }
    return r
end

function SkimToWidget:onKPSkimPan(arg, ges)
    if not self._kp_drag then
        if not on_bar(self, ges.pos) then return true end
        self._kp_drag = true
    end
    preview(self, page_at(self, ges.pos.x))
    return true
end
SkimToWidget.onKPSkimHoldPan = SkimToWidget.onKPSkimPan

function SkimToWidget:onKPSkimRelease(arg, ges)
    if not self._kp_drag then return true end
    self._kp_drag = false
    if ges and ges.pos then preview(self, page_at(self, ges.pos.x)) end
    self:goToPage(self.curr_page)
    return true
end
SkimToWidget.onKPSkimHoldRelease = SkimToWidget.onKPSkimRelease

function SkimToWidget:onKPSkimSwipe(arg, ges)
    -- быстрый «бросок» по полосе: KOReader сообщает начало и длину жеста
    local dragging = self._kp_drag
    self._kp_drag = false
    if not dragging and not (ges and ges.pos and on_bar(self, ges.pos)) then return true end
    if ges and ges.pos and not dragging then
        local dx = ges.distance or 0
        local dir = ges.direction or ""
        local sign = (dir:find("west") and -1) or (dir:find("east") and 1) or 0
        preview(self, page_at(self, ges.pos.x + sign * dx))
    end
    self:goToPage(self.curr_page)
    return true
end

-- ---------- полоска над окном перемотки: название главы и «вернуться, где был» ----------
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")

local function info_box(self)
    local f = self.skimto_frame and self.skimto_frame.dimen
    if not f or f.w <= 0 then return nil end
    local h = Screen:scaleBySize(44)
    return Geom:new{ x = f.x, y = f.y - h - Screen:scaleBySize(4), w = f.w, h = h }
end
local function full_region(self)
    local f = self.skimto_frame.dimen
    local b = info_box(self)
    if not b then return f end
    return Geom:new{ x = f.x, y = b.y, w = f.w, h = f.y + f.h - b.y }
end
local function chapter_of(self, page)
    local ok, title = pcall(function() return self.ui.toc:getTocTitleByPage(page) end)
    if ok and title and title ~= "" then return title end
    return ""
end

local orig_init2 = SkimToWidget.init
function SkimToWidget:init(...)
    local r = orig_init2(self, ...)
    self._kp_orig = self.curr_page
    return r
end

local orig_paint = SkimToWidget.paintTo
function SkimToWidget:paintTo(bb, x, y)
    orig_paint(self, bb, x, y)
    local b = info_box(self)
    if not b then return end
    bb:paintRect(b.x, b.y, b.w, b.h, Blitbuffer.COLOR_BLACK)
    bb:paintRect(b.x + 2, b.y + 2, b.w - 4, b.h - 4, Blitbuffer.COLOR_WHITE)
    local pad = Screen:scaleBySize(10)
    local back_w = 0
    self._kp_back = nil
    if self._kp_orig and self._kp_orig ~= self.curr_page then
        local tw = TextWidget:new{ text = "\u{21BA} " .. self._kp_orig, face = Font:getFace("ffont", 17), bold = true, padding = 0 }
        local ts = tw:getSize()
        back_w = ts.w + 2 * pad
        local bx = b.x + b.w - back_w
        bb:paintRect(bx, b.y, 2, b.h, Blitbuffer.COLOR_BLACK)
        tw:paintTo(bb, bx + pad, b.y + math.floor((b.h - ts.h) / 2))
        tw:free()
        self._kp_back = Geom:new{ x = bx - pad, y = b.y - pad, w = back_w + 2 * pad, h = b.h + 2 * pad }
    end
    local title = chapter_of(self, self.curr_page)
    if title ~= "" then
        local tw = TextWidget:new{ text = title, face = Font:getFace("ffont", 16), padding = 0,
            max_width = b.w - back_w - 2 * pad }
        local ts = tw:getSize()
        tw:paintTo(bb, b.x + pad, b.y + math.floor((b.h - ts.h) / 2))
        tw:free()
    end
end

-- перерисовывать вместе с полоской
preview = function(self, page)
    if not page or page == self.curr_page then return end
    self.curr_page = page
    self.progress_bar.percentage = self.curr_page / self.page_count
    self.current_page_text:setText(self.current_page_text:text_func(), self.current_page_text.width)
    UIManager:setDirty(self, function() return "fast", full_region(self) end)
end
local orig_update = SkimToWidget.update
function SkimToWidget:update(...)
    local r = orig_update(self, ...)
    UIManager:setDirty(self, function() return "ui", full_region(self) end)
    return r
end
local orig_show = SkimToWidget.onShow
function SkimToWidget:onShow(...)
    UIManager:setDirty(self, function() return "ui", full_region(self) end)
    return true
end
local orig_close = SkimToWidget.onCloseWidget
function SkimToWidget:onCloseWidget(...)
    local region = self.skimto_frame and self.skimto_frame.dimen and full_region(self)
    local r = orig_close(self, ...)
    if region then UIManager:setDirty(nil, "ui", region) end
    return r
end
local orig_tap = SkimToWidget.onTapProgress
function SkimToWidget:onTapProgress(arg, ges_ev)
    if self._kp_back and ges_ev.pos:intersectWith(self._kp_back) then
        self:goToPage(self._kp_orig)
        return true
    end
    local b = info_box(self)
    if b and ges_ev.pos:intersectWith(b) then return true end      -- тап по названию главы окно не закрывает
    return orig_tap(self, arg, ges_ev)
end

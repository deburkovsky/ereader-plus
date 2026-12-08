-- KindlePlus: выделение как на Kindle.
-- 1) KOReader на e-ink обрабатывает движение пальца 5 раз/с -> 30 раз/с.
-- 2) Пока идёт выделение, экран обновляется обычным режимом Boox (с серым)
--    (флаг KP_NO_FAST читает 2-onyx-fast-epd.lua).
-- 3) «Липкая строка»: конец выделения не перескакивает на соседнюю строку от
--    дрожания пальца — нужно увести палец почти на целую строку.
-- 4) Отрыв пальца: если в последние ~0.18 с перед отпусканием конец выделения
--    прыгнул на другую строку, это смазанный отрыв — возвращаем предыдущий конец.
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")

if G_reader_settings:readSetting("hold_pan_rate") == nil then
    G_reader_settings:saveSetting("hold_pan_rate", 30)
end

local STICK = 0.8        -- доля высоты строки, на которую надо сдвинуть палец, чтобы сменить строку
local LIFT_S = 0.18      -- окно «смазанного отрыва», секунды

local RH = require("apps/reader/modules/readerhighlight")
local function off() _G.KP_NO_FAST = nil end
local function on()
    _G.KP_NO_FAST = true
    UIManager:unschedule(off)
end
local function off_later()
    UIManager:unschedule(off)
    UIManager:scheduleIn(1.5, off)
end

-- строка (бокс) конца выделения
local function end_box(st)
    local b = st and st.sboxes
    return b and b[#b]
end

local orig_hold = RH.onHold
RH.onHold = function(self, arg, ges)
    pcall(on)
    self._kp_y, self._kp_line_h, self._kp_hist = nil, nil, {}
    local r = orig_hold(self, arg, ges)
    pcall(function()
        local b = end_box(self.selected_text)
        if b and b.h and b.h > 0 then
            self._kp_y = b.y + b.h / 2
            self._kp_line_h = b.h
        end
    end)
    return r
end

local orig_pan = RH.onHoldPan
RH.onHoldPan = function(self, arg, ges)
    pcall(on)
    if not (self.ui and self.ui.rolling) or not ges or not ges.pos then
        return orig_pan(self, arg, ges)
    end
    local lh = self._kp_line_h
    if self._kp_y and lh then
        local dy = ges.pos.y - self._kp_y
        if math.abs(dy) < lh * STICK then
            -- палец ещё «на той же строке»: держим y по центру строки
            ges = setmetatable({}, { __index = ges })
            ges.pos = ges.pos:copy()
            ges.pos.y = math.floor(self._kp_y)
        end
    end
    local before = self.selected_text
    local before_pos = self.holdpan_pos
    local r = orig_pan(self, arg, ges)
    pcall(function()
        local b = end_box(self.selected_text)
        if b and b.h and b.h > 0 then
            local cy = b.y + b.h / 2
            if not self._kp_y or math.abs(cy - self._kp_y) > b.h / 2 then
                -- конец ушёл на другую строку: запоминаем, когда
                self._kp_hist = self._kp_hist or {}
                table.insert(self._kp_hist, {
                    t = time.now(), st = before, pos = before_pos,
                })
                if #self._kp_hist > 8 then table.remove(self._kp_hist, 1) end
            end
            self._kp_y = cy
            self._kp_line_h = b.h
        end
    end)
    return r
end

local orig_release = RH.onHoldRelease
RH.onHoldRelease = function(self, ...)
    pcall(off_later)
    pcall(function()
        local h = self._kp_hist
        local last = h and h[#h]
        if last and last.st and last.st.text and self.selected_text and self.hold_pos
            and time.to_s(time.since(last.t)) < LIFT_S then
            -- смазанный отрыв: откатываем конец на строку, где палец был до этого
            logger.info("KP-select: откат смазанного отрыва")
            self.selected_text = self.ui.document:getTextFromPositions(self.hold_pos, last.pos or self.hold_pos)
                or last.st
            self.holdpan_pos = last.pos or self.hold_pos
            UIManager:setDirty(self.dialog, "ui")
        end
    end)
    self._kp_hist = nil
    return orig_release(self, ...)
end

local orig_clear = RH.clear
RH.clear = function(self, ...)
    pcall(off_later)
    self._kp_hist, self._kp_y, self._kp_line_h = nil, nil, nil
    return orig_clear(self, ...)
end

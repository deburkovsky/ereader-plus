-- KindlePlus: тап в верхней части книги -> тонкая полоса как в Kindle
-- («< Библиотека» слева, иконки справа). Шторка с яркостью остаётся на свайп вниз.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local Bar = InputContainer:extend{ reader = nil }

function Bar:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.bar_h = math.floor(sw * 0.105)
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    local isz = math.floor(self.bar_h * 0.46)
    local pad = math.floor(sw * 0.035)
    self.items = {}
    -- назад
    local chev = IconWidget:new{ icon = "chevron.left", width = isz, height = isz }
    local label = TextWidget:new{
        text = "Библиотека", face = Font:getFace("cfont", 22), bold = true,
    }
    local lw = label:getSize().w
    table.insert(self.items, {
        id = "back", x = 0, w = pad + isz + lw + pad,
        paint = function(bb)
            chev:paintTo(bb, pad - math.floor(isz * 0.25), math.floor((self.bar_h - isz) / 2))
            label:paintTo(bb, pad + math.floor(isz * 0.8),
                math.floor((self.bar_h - label:getSize().h) / 2))
        end,
        free = function() chev:free() label:free() end,
    })
    -- иконки справа
    local icons = {
        { "toc", "appbar.navigation" },
        { "search", "appbar.search" },
        { "font", "appbar.textsize" },
        { "bookmark", "bookmark" },
        { "menu", "appbar.menu" },
    }
    local cw = math.floor(self.bar_h * 1.05)
    local x = sw - cw * #icons - math.floor(pad / 3)
    for _, it in ipairs(icons) do
        local ok, w = pcall(IconWidget.new, IconWidget, { icon = it[2], width = isz, height = isz })
        local cx = x
        table.insert(self.items, {
            id = it[1], x = cx, w = cw,
            paint = function(bb)
                if ok then
                    w:paintTo(bb, cx + math.floor((cw - isz) / 2), math.floor((self.bar_h - isz) / 2))
                end
            end,
            free = function() if ok then w:free() end end,
        })
        x = x + cw
    end
end

function Bar:paintTo(bb, x, y)
    local sw = Screen:getWidth()
    bb:paintRect(0, 0, sw, self.bar_h, Blitbuffer.COLOR_WHITE)
    bb:paintRect(0, self.bar_h, sw, 3, Blitbuffer.COLOR_BLACK)
    for _, it in ipairs(self.items) do it.paint(bb) end
end

function Bar:hide()
    UIManager:close(self)
    UIManager:setDirty(self.reader.dialog or "all", "ui",
        Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = self.bar_h + 4 })
end

function Bar:onCloseWidget()
    for _, it in ipairs(self.items) do it.free() end
end

function Bar:act(id)
    local ui = self.reader
    self:hide()
    UIManager:nextTick(function()
        if id == "back" then
            local ok = pcall(function()
                local nav = require("common/library_navigation")
                assert(nav.showFromReader(ui, rawget(_G, "__ZEN_UI_PLUGIN"), { target_tab = "books" }) ~= false)
            end)
            if not ok then ui:handleEvent(Event:new("Home")) end
        elseif id == "toc" then
            ui:handleEvent(Event:new("ShowToc"))
        elseif id == "search" then
            ui:handleEvent(Event:new("ShowFulltextSearchInput"))
        elseif id == "font" then
            ui.config:onShowConfigMenu(true)
        elseif id == "bookmark" then
            ui:handleEvent(Event:new("ToggleBookmark"))
        elseif id == "menu" then
            ui.menu:onShowMenu()
        end
    end)
end

function Bar:onTap(_, ges)
    if ges.pos.y <= self.bar_h + 10 then
        for _, it in ipairs(self.items) do
            if ges.pos.x >= it.x and ges.pos.x < it.x + it.w then
                self:act(it.id)
                return true
            end
        end
    end
    self:hide()
    return true
end

function Bar:onHold(_, ges)
    -- долгое нажатие на «Аа»: свои шрифт и поля для этой книги (вкл/выкл)
    local ui = self.reader
    if ges and ges.pos.y <= self.bar_h + 10 then
        for _, it in ipairs(self.items) do
            if it.id == "font" and ges.pos.x >= it.x and ges.pos.x < it.x + it.w then
                self:hide()
                local mk = rawget(_G, "__KP_OWN_STYLE_ITEM")
                if mk then
                    UIManager:nextTick(function()
                        local item = mk(ui)
                        local was_own = item.checked_func()
                        item.callback()
                        if was_own then
                            require("ui/widget/notification"):notify("Книга снова с общими шрифтом и полями")
                        end
                    end)
                end
                return true
            end
        end
    end
    self:hide()
    return true
end

function Bar:onSwipe(_, ges)
    -- свайп вниз от верха: шторка с яркостью, как в Kindle
    if ges.direction == "south" and ges.pos.y < Screen:getHeight() * 0.25 then
        self:act("menu")
    else
        self:hide()
    end
    return true
end

local ReaderMenu = require("apps/reader/modules/readermenu")
ReaderMenu.onTapShowMenu = function(self, ges)
    local bar = Bar:new{ reader = self.ui }
    UIManager:show(bar, "ui", Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = bar.bar_h + 4 })
    return true
end

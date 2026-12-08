-- KindlePlus: шрифт, размер, поля и межстрочный — общие для всех книг.
-- Меняешь в одной книге -> так же во всех. Для отдельной книги можно включить
-- «Свой шрифт и поля для этой книги» (Меню -> Документ/Шрифт или верхняя полоса -> ☰).
local Event = require("ui/event")
local logger = require("logger")

local KEYS = {
    "font_size", "h_page_margins", "t_page_margin", "b_page_margin",
    "sync_t_b_page_margins", "line_spacing", "font_gamma", "font_base_weight",
    "font_hinting", "font_kerning", "word_spacing", "word_expansion",
}
local OWN = "kp_own_style"

local function copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = copy(x) end
    return t
end

local function is_cre(ui) return ui and ui.rolling ~= nil end

-- общие -> в книгу
local function global_to_doc(ds)
    for _, k in ipairs(KEYS) do
        local g = G_reader_settings:readSetting("copt_" .. k)
        if g ~= nil then ds:saveSetting("copt_" .. k, copy(g)) end
    end
    local f = G_reader_settings:readSetting("cre_font")
    if f then ds:saveSetting("font_face", f) end
end

-- книга -> в общие
local function doc_to_global(ds)
    for _, k in ipairs(KEYS) do
        local v = ds:readSetting("copt_" .. k)
        if v ~= nil then G_reader_settings:saveSetting("copt_" .. k, copy(v)) end
    end
    local f = ds:readSetting("font_face")
    if f then G_reader_settings:saveSetting("cre_font", f) end
end

local function apply(ui, ds)
    if not is_cre(ui) or ds:isTrue(OWN) or ui._kp_style_applied then return end
    ui._kp_style_applied = true
    if not G_reader_settings:isTrue("kp_style_seeded") then
        -- первый запуск: общими становятся настройки книги, которую сейчас настраивали
        doc_to_global(ds)
        G_reader_settings:makeTrue("kp_style_seeded")
        logger.info("KP-style: общие настройки взяты из", ui.document and ui.document.file)
        return
    end
    global_to_doc(ds)
    logger.info("KP-style: общие применены, size", ds:readSetting("copt_font_size"))
end

local ReaderConfig = require("apps/reader/modules/readerconfig")
local orig_read = ReaderConfig.onReadSettings
ReaderConfig.onReadSettings = function(self, config)
    if self.options and self.options.prefix == "copt" then pcall(apply, self.ui, config) end
    return orig_read(self, config)
end

local orig_save = ReaderConfig.onSaveSettings
ReaderConfig.onSaveSettings = function(self, ...)
    local r = orig_save(self, ...)
    local ui = self.ui
    if self.options and self.options.prefix == "copt" and is_cre(ui) then
        pcall(function()
            local ds = ui.doc_settings
            if ds:isTrue(OWN) then return end
            if ui._kp_style_to_global == false then
                global_to_doc(ds) -- только что выключили «свой стиль»: книга берёт общий
            else
                doc_to_global(ds)
            end
        end)
    end
    return r
end

local ReaderFont = require("apps/reader/modules/readerfont")
local orig_fread = ReaderFont.onReadSettings
ReaderFont.onReadSettings = function(self, config)
    pcall(apply, self.ui, config)
    return orig_fread(self, config)
end

-- переключатель «свой стиль для этой книги»
local function own_item(ui)
    return {
        text = "Свой шрифт и поля для этой книги",
        help_text = "Выключено: шрифт, размер и поля общие для всех книг.",
        checked_func = function() return ui.doc_settings:isTrue(OWN) end,
        callback = function()
            local ds = ui.doc_settings
            if ds:isTrue(OWN) then
                ds:delSetting(OWN)
                ui._kp_style_to_global = false
                ui:reloadDocument(nil, true)
            else
                ds:makeTrue(OWN)
                local Notification = require("ui/widget/notification")
                Notification:notify("Теперь у этой книги свои шрифт и поля")
            end
        end,
    }
end
_G.__KP_OWN_STYLE_ITEM = own_item

local orig_menu = ReaderFont.addToMainMenu
ReaderFont.addToMainMenu = function(self, menu_items)
    orig_menu(self, menu_items)
    if is_cre(self.ui) then
        menu_items.kp_own_style = own_item(self.ui)
        local order = require("ui/elements/reader_menu_order")
        if order.typeset then
            local found = false
            for _, id in ipairs(order.typeset) do if id == "kp_own_style" then found = true end end
            if not found then
                for i, id in ipairs(order.typeset) do
                    if id == "change_font" then table.insert(order.typeset, i, "kp_own_style") break end
                end
            end
        end
    end
end

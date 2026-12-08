-- KindlePlus: одна тема оформления для всех книг.
-- При открытии книги её личные настройки шрифта/полей игнорируются — берутся общие.
-- Что поменял в книге (размер, шрифт, поля, контраст) — при закрытии становится общим для всех.
local DocSettings = require("docsettings")
local KEYS = {
    "copt_font_size", "copt_font_gamma", "copt_font_base_weight", "copt_font_hinting",
    "copt_font_kerning", "copt_line_spacing", "copt_h_page_margins", "copt_t_page_margin",
    "copt_b_page_margin", "copt_word_expansion", "copt_word_spacing", "copt_embedded_fonts",
}
local function is_epubish(path)
    return type(path) == "string" and not path:lower():match("%.pdf$") and not path:lower():match("%.djvu$") and not path:lower():match("%.cbz$")
end
local orig_open = DocSettings.open
DocSettings.open = function(self, path, ...)
    local ds = orig_open(self, path, ...)
    if ds and is_epubish(path) then
        for _, k in ipairs(KEYS) do ds:delSetting(k) end
        ds:delSetting("font_face")
        ds:delSetting("highlight_color")
        ds:delSetting("highlight_drawer")
        ds._kp_theme = true
    end
    return ds
end
local orig_flush = DocSettings.flush
DocSettings.flush = function(self, ...)
    if self._kp_theme and G_reader_settings then
        for _, k in ipairs(KEYS) do
            local v = self:readSetting(k)
            if v ~= nil then G_reader_settings:saveSetting(k, v) end
        end
        local ff = self:readSetting("font_face")
        if ff then G_reader_settings:saveSetting("cre_font", ff) end
    end
    return orig_flush(self, ...)
end

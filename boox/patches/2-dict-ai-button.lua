-- KindlePlus: крупная кнопка «✦ Объяснить» — и в окне словаря, и в меню выделения
local Screen = require("device").screen
local function enlarge(b)
    local t = b and (b.text or (b.text_func and b.text_func()))
    if type(t) == "string" and t:find("Объяснить", 1, true) then
        b.font_size = 26
        b.height = Screen:scaleBySize(84)
    end
end
local ButtonTable = require("ui/widget/buttontable")
local orig_init = ButtonTable.init
local HIDE = { ["Просмотр HTML"] = true, ["Генерировать QR-код"] = true, ["Поделиться текстом"] = true }
ButtonTable.init = function(self, ...)
    if type(self.buttons) == "table" then
        local rows = {}
        for _, row in ipairs(self.buttons) do
            if type(row) == "table" then
                local keep = {}
                for _, b in ipairs(row) do
                    pcall(enlarge, b)
                    if not (type(b) == "table" and HIDE[b.text or ""]) then table.insert(keep, b) end
                end
                if #keep > 0 then table.insert(rows, keep) end
            else
                table.insert(rows, row)
            end
        end
        self.buttons = rows
    end
    return orig_init(self, ...)
end

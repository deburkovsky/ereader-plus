-- KindlePlus: папка «Статьи» в библиотеке рисуется своей плиткой (веер / выдвинутый ящик / журнальный лоток).
-- Картинки плиток рисует Mac (tools/articles_folder.py) и кладёт в папку как скрытые .kp-folder-<стиль>.png.
-- Стиль: долгое нажатие на папку -> «Более» -> «Вид папки: …».
-- Нужна правка Zen modules/filebrowser/patches/zen_renderer.lua (хук __KP_FOLDER_TILE, копия в output/boox).
local ImageWidget = require("ui/widget/imagewidget")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

local STYLES = {
    { id = "fan", text = "веер" },
    { id = "drawer", text = "выдвинутый ящик" },
    { id = "tray", text = "журнальный лоток" },
}

local function articles_dir(path)
    if type(path) ~= "string" then return nil end
    local p = path:gsub("/+$", "")
    if p:match("/Статьи$") then return p end
    return nil
end

local function style()
    return G_reader_settings:readSetting("kp_folder_style") or "fan"
end

_G.__KP_FOLDER_TILE = function(item, max_w, max_h)
    local dir = articles_dir(item and item.entry and item.entry.path)
    if not dir then return nil end
    local file = dir .. "/.kp-folder-" .. style() .. ".png"
    if lfs.attributes(file, "mode") ~= "file" then return nil end
    return ImageWidget:new{
        file = file,
        file_do_cache = false,        -- Mac перерисовывает картинку при каждой новой статье
        width = max_w,
        height = max_h,
        scale_factor = 0,             -- вписать целиком, без искажений
    }
end

local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
if ok_fm and FileManager and FileManager.addFileDialogButtons then
    local orig_init = FileManager.init
    FileManager.init = function(fm, ...)
        local r = orig_init(fm, ...)
        pcall(function()
            fm:addFileDialogButtons("kp_folder_style", function(file, is_file)
                if is_file or not articles_dir(file) then return nil end
                local row = {}
                local cur = style()
                for _, s in ipairs(STYLES) do
                    table.insert(row, {
                        text = (s.id == cur and "✓ " or "") .. "Вид папки: " .. s.text,
                        callback = function()
                            G_reader_settings:saveSetting("kp_folder_style", s.id)
                            -- закрыть всё поверх библиотеки (меню Zen — свои окна, не fm.file_dialog)
                            local inst = FileManager.instance
                            for _ = 1, 4 do
                                local top = UIManager:getTopmostVisibleWidget()
                                if not top or top == inst then break end
                                UIManager:close(top)
                            end
                            UIManager:nextTick(function()
                                local m = FileManager.instance
                                if m and m.file_chooser then m.file_chooser:refreshPath() end
                                -- меню Zen закрывается само, но участок под ним не перерисовывается
                                UIManager:setDirty("all", "ui")
                            end)
                        end,
                    })
                end
                return row
            end)
        end)
        return r
    end
end

-- KindlePlus: библиотека листается вертикально, как на Kindle.
-- Свайп вверх — следующий экран книг, свайп вниз — предыдущий; влево/вправо работают как раньше.
-- В библиотеке свайпы ловит FileManager:onSwipeFM (а не сам список), поэтому дополняем его.
-- Свайпы, начатые у верхнего края (меню Zen) и у нижнего (жесты Boox, вкладки), не трогаем.
local FileManager = require("apps/filemanager/filemanager")
local BD = require("ui/bidi")
local Screen = require("device").screen

local orig = FileManager.onSwipeFM
FileManager.onSwipeFM = function(self, ges)
    local dir = ges and BD.flipDirectionIfMirroredUILayout(ges.direction)
    local y = ges and ges.pos and ges.pos.y
    local h = Screen:getHeight()
    if (dir == "north" or dir == "south") and y and y > h * 0.12 and y < h * 0.88 and self.file_chooser then
        if dir == "north" then
            self.file_chooser:onNextPage()
        else
            self.file_chooser:onPrevPage()
        end
        return true
    end
    return orig(self, ges)
end

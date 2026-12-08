-- Ищет на экране меню выделения Kindle:
--   share=<x0>,<y0>,<x1>,<y1>  — серая (неактивная) иконка «поделиться» — наша кнопка ИИ
--   card=<x0>,<y0>,<x1>,<y1>   — нижняя карточка словаря/Википедии (сюда рисуем ответ ИИ)
-- luajit fbfind.lua
local W, H, STRIDE = tonumber(os.getenv("FB_W") or 1264), tonumber(os.getenv("FB_H") or 1680), tonumber(os.getenv("FB_STRIDE") or 1280)
local f = assert(io.open(os.getenv("FB_FILE") or "/dev/fb0", "rb"))
local fb = f:read(STRIDE * H)
f:close()
local function px(x, y) return fb:byte(y * STRIDE + x + 1) end

-- 1) серая иконка: СПЛОШНОЙ серый квадрат 60–100px без текста внутри.
--    (закрашенный серым выделенный текст тоже серый, но в нём есть чёрные буквы — он отсеивается)
local function solid(x0, x1, y)
  local gray, n = 0, 0
  for x = x0, x1, 2 do
    local v = px(x, y); n = n + 1
    if v < 60 then return false end            -- чёрное = буквы текста, не иконка
    if v > 130 and v < 205 then gray = gray + 1 end
  end
  return gray >= n * 0.7                      -- серая в основном (внутри — тёмно-серый значок)
end
local best
for y = 0, H - 1, 2 do
  local run, start = 0, 0
  for x = 0, W - 1, 2 do
    local v = px(x, y)
    if v > 130 and v < 205 then
      if run == 0 then start = x end
      run = run + 2
    else
      if run >= 60 and run <= 100 then
        -- вниз от этой строки: сколько строк подряд тот же сплошной отрезок
        local hgt = 0
        while y + hgt < H and solid(start + 2, start + run - 4, y + hgt) do hgt = hgt + 2 end
        if hgt >= 56 and math.abs(hgt - run) <= 24 and (not best or math.abs(hgt - run) < best.d) then
          best = { x0 = start, y0 = y, x1 = start + run, y1 = y + hgt, d = math.abs(hgt - run) }
        end
      end
      run = 0
    end
  end
end
if best then
  print(string.format("share=%d,%d,%d,%d", best.x0, best.y0, best.x1, best.y1))
else
  print("share=none")
end

-- 2) карточка: две горизонтальные рамки (сплошные тёмные линии > 70% ширины) с промежутком >= 300px
local rows = {}
for y = 0, H - 1, 2 do
  local run, best, bs, s = 0, 0, 0, 0
  for x = 0, W - 1, 2 do
    if px(x, y) < 90 then if run == 0 then s = x end; run = run + 2; if run > best then best, bs = run, s end else run = 0 end
  end
  if best > W * 0.7 then rows[#rows + 1] = { y = y, x0 = bs, x1 = bs + best } end
end
-- группируем соседние строки в линии и считаем толщину: у карточки рамка жирная (>= 4px), у меню и разделителей тонкая
local lines = {}
for _, r in ipairs(rows) do
  local last = lines[#lines]
  if last and r.y - last.y1 <= 2 and math.abs(r.x0 - last.x0) < 20 then last.y1 = r.y; last.n = last.n + 1
  else lines[#lines + 1] = { y0 = r.y, y1 = r.y, x0 = r.x0, x1 = r.x1, n = 1 } end
end
local thick = {}
for _, l in ipairs(lines) do if l.n >= 2 then thick[#thick + 1] = l end end
local card
for i = 1, #thick - 1 do
  local a, b = thick[i], thick[i + 1]
  if b.y0 - a.y1 >= 300 and math.abs(a.x0 - b.x0) < 20 then
    card = { x0 = a.x0, y0 = a.y0, x1 = a.x1, y1 = b.y1 }
  end
end
if card then
  print(string.format("card=%d,%d,%d,%d", card.x0, card.y0, card.x1, card.y1))
else
  print("card=none")
end

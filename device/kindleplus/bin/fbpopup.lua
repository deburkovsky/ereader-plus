-- Где на экране окно словаря? Ищем строки с длинной сплошной тёмной линией (рамка окна):
-- у текста таких линий во всю ширину не бывает.
-- luajit fbpopup.lua  ->  "popup=<верх>,<низ>" или "popup=none"
local W, H, STRIDE = tonumber(os.getenv("FB_W") or 1264), tonumber(os.getenv("FB_H") or 1680), tonumber(os.getenv("FB_STRIDE") or 1280)
local f = assert(io.open("/dev/fb0", "rb"))
local fb = f:read(STRIDE * H)
f:close()

local border = {}
for y = 0, H - 1, 2 do
  local run, best, base = 0, 0, y * STRIDE
  for x = 0, W - 1, 2 do
    if fb:byte(base + x + 1) < 90 then run = run + 2; if run > best then best = run end else run = 0 end
  end
  if best > W * 0.6 then border[#border + 1] = y end
end

if #border == 0 then print("popup=none") return end
-- группируем соседние строки рамки; окно — от первой до последней группы
local top, bot = border[1], border[#border]
if bot - top < 120 then
  -- одна линия: окно тянется от неё к ближнему краю экрана
  if top > H / 2 then bot = H - 1 else top = 0 end
end
print(string.format("popup=%d,%d", top, bot))

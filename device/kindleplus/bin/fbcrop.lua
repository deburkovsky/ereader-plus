-- Кусок экрана Kindle -> PNG (оттенки серого), с рамкой вокруг выделенного слова.
-- luajit fbcrop.lua <x> <y> <w> <h> <out.png>
--   x,y,w,h — прямоугольник выделения на экране (из журнала читалки).
-- Берём полосу страницы во всю ширину: ~6 строк выше и ниже слова, уменьшаем вдвое.
-- Печатает: размеры картинки и где в ней рамка (для подсказки ИИ).
local ffi = require("ffi")
ffi.cdef [[
unsigned long crc32(unsigned long crc, const unsigned char *buf, unsigned int len);
int compress2(unsigned char *dest, unsigned long *destLen, const unsigned char *src, unsigned long srcLen, int level);
unsigned long compressBound(unsigned long sourceLen);
]]
local z = ffi.load("z")

local sx, sy, sw, sh, out = tonumber(arg[1]), tonumber(arg[2]), tonumber(arg[3]), tonumber(arg[4]), arg[5]
local W, H, STRIDE = tonumber(os.getenv("FB_W") or 1264), tonumber(os.getenv("FB_H") or 1680), tonumber(os.getenv("FB_STRIDE") or 1280)
local SCALE = 2

local f = assert(io.open("/dev/fb0", "rb"))
local fb = f:read(STRIDE * H)
f:close()

local top = math.max(0, sy - 360)
local bot = math.min(H, sy + sh + 360)
local cw, ch = math.floor(W / SCALE), math.floor((bot - top) / SCALE)

-- рамка вокруг слова (в координатах экрана), толщина 4px
local function in_frame(x, y)
  local x0, y0, x1, y1 = sx - 10, sy - 6, sx + sw + 10, sy + sh + 6
  if x < x0 - 4 or x > x1 + 4 or y < y0 - 4 or y > y1 + 4 then return false end
  return x < x0 or x > x1 or y < y0 or y > y1
end

local rowlen = cw + 1
local raw = ffi.new("unsigned char[?]", rowlen * ch)
for r = 0, ch - 1 do
  raw[r * rowlen] = 0 -- фильтр PNG: нет
  local y = top + r * SCALE
  for c = 0, cw - 1 do
    local x = c * SCALE
    local v
    if in_frame(x, y) then v = 0 else
      -- среднее 2x2 — читаемее, чем просто прореживание
      local i = y * STRIDE + x
      v = math.floor((fb:byte(i + 1) + fb:byte(i + 2) + fb:byte(i + STRIDE + 1) + fb:byte(i + STRIDE + 2)) / 4)
    end
    raw[r * rowlen + 1 + c] = v
  end
end

local bound = z.compressBound(rowlen * ch)
local zbuf = ffi.new("unsigned char[?]", bound)
local zlen = ffi.new("unsigned long[1]", bound)
assert(z.compress2(zbuf, zlen, raw, rowlen * ch, 9) == 0)

local function be32(n) return string.char(bit.band(bit.rshift(n, 24), 255), bit.band(bit.rshift(n, 16), 255), bit.band(bit.rshift(n, 8), 255), bit.band(n, 255)) end
local function chunk(kind, data)
  local crc = z.crc32(0, kind .. data, #kind + #data)
  return be32(#data) .. kind .. data .. be32(tonumber(crc))
end

local png = "\137PNG\r\n\26\n"
  .. chunk("IHDR", be32(cw) .. be32(ch) .. string.char(8, 0, 0, 0, 0))
  .. chunk("IDAT", ffi.string(zbuf, zlen[0]))
  .. chunk("IEND", "")
local o = assert(io.open(out, "wb"))
o:write(png)
o:close()
print(string.format("%dx%d frame=%d,%d,%d,%d", cw, ch, math.floor((sx - 10) / SCALE), math.floor((sy - 6 - top) / SCALE),
  math.floor((sw + 20) / SCALE), math.floor((sh + 12) / SCALE)))

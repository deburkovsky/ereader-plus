-- Касания экрана Kindle (cyttsp5_mt). Печатает "tap <x> <y> <мс>" в координатах экрана на каждое отпускание пальца.
-- luajit touchlog.lua [секунд]        (0 = бесконечно)
local ffi = require("ffi")
ffi.cdef [[
int open(const char *path, int flags);
long read(int fd, void *buf, unsigned long n);
int ioctl(int fd, unsigned long req, void *arg);
int poll(void *fds, unsigned long nfds, int timeout);
struct input_event { long sec; long usec; unsigned short type; unsigned short code; int value; };
struct absinfo { int value, minimum, maximum, fuzz, flat, resolution; };
struct pollfd { int fd; short events; short revents; };
]]
local C = ffi.C
local DEV = os.getenv("TOUCH_DEV") or "/dev/input/event8"
local W, H = tonumber(os.getenv("FB_W") or 1264), tonumber(os.getenv("FB_H") or 1680)
local fd = C.open(DEV, 0)
assert(fd >= 0, "не открыть " .. DEV)

local function absmax(code)
  local ai = ffi.new("struct absinfo")
  local req = bit.bor(bit.lshift(2, 30), bit.lshift(ffi.sizeof(ai), 16), bit.lshift(string.byte("E"), 8), 0x40 + code)
  if C.ioctl(fd, req, ai) == 0 then return ai.maximum end
end
local XMAX, YMAX = absmax(0x35) or (W - 1), absmax(0x36) or (H - 1)
io.stdout:setvbuf("line")
print(string.format("touch %s max=%d,%d screen=%dx%d", DEV, XMAX, YMAX, W, H))

local secs = tonumber(arg[1] or 0)
local deadline = secs > 0 and os.time() + secs or math.huge
local ev = ffi.new("struct input_event")
local pfd = ffi.new("struct pollfd[1]"); pfd[0].fd = fd; pfd[0].events = 1
local x, y, down, t0 = 0, 0, false, 0
while os.time() < deadline do
  if C.poll(pfd, 1, 1000) > 0 and C.read(fd, ev, ffi.sizeof(ev)) == ffi.sizeof(ev) then
    local ms = tonumber(ev.sec) * 1000 + math.floor(tonumber(ev.usec) / 1000)
    if ev.type == 3 and ev.code == 0x35 then x = ev.value
    elseif ev.type == 3 and ev.code == 0x36 then y = ev.value
    elseif ev.type == 3 and ev.code == 0x39 then -- ABS_MT_TRACKING_ID: -1 = палец убран
      if ev.value >= 0 then down, t0 = true, ms
      elseif down then
        down = false
        print(string.format("tap %d %d %d", math.floor(x * (W - 1) / XMAX), math.floor(y * (H - 1) / YMAX), ms - t0))
      end
    end
  end
end

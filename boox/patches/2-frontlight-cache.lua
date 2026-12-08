-- KindlePlus: Boox отдаёт KOReader неверную «текущую яркость», из-за этого ползунок прыгал.
-- Читаем настоящее значение один раз при запуске, дальше помним то, что выставили сами.
local ffi = require("ffi")
local logger = require("logger")
local ok, android = pcall(require, "android")
if not ok or not android or not android.app then return end
local Device = require("device")
local powerd = Device:getPowerDevice()
if not powerd then return end

local function read_light(kind) -- 7 = яркость, 6 = тёплый свет, шкала 0..32
    local v
    pcall(function()
        local vm = android.app.activity.vm
        local penv = ffi.new("JNIEnv*[1]")
        if vm[0].GetEnv(vm, ffi.cast("void**", penv), 0x00010006) ~= 0 then
            if vm[0].AttachCurrentThread(vm, penv, nil) ~= 0 then return end
        end
        local e = penv[0]
        local c = e[0].FindClass(e, "android/onyx/hardware/DeviceController")
        if e[0].ExceptionCheck(e) ~= 0 or c == nil then e[0].ExceptionClear(e); return end
        local m = e[0].GetStaticMethodID(e, c, "getLightValue", "(I)I")
        if e[0].ExceptionCheck(e) ~= 0 then e[0].ExceptionClear(e); return end
        local r = e[0].CallStaticIntMethod(e, c, m, ffi.new("int32_t", kind))
        if e[0].ExceptionCheck(e) ~= 0 then e[0].ExceptionClear(e); return end
        v = tonumber(r)
    end)
    return v
end

local b, w = read_light(7), read_light(6)
local fl_max = powerd.fl_max or 100
if b and b >= 0 and b <= 32 then powerd.fl_intensity = math.floor(b / 32 * fl_max + 0.5) end
if w and w >= 0 and w <= 32 and powerd.fl_warmth_max then
    powerd.fl_warmth = math.floor(w / 32 * 100 + 0.5)
end
logger.info("KP-light: старт яркость", b, "тёплый", w)
powerd.frontlightIntensityHW = function(self) return self.fl_intensity or 0 end
powerd.frontlightWarmthHW = function(self) return self.fl_warmth or 0 end

-- Ставим подсветку напрямую через DeviceController.setLightValue(тип, значение, 0):
-- флаг 0 = без системного всплывающего регулятора Boox (он появлялся справа и перехватывал палец,
-- из-за чего ползунок «залипал» посреди движения).
local g_class, g_set
local function env_now()
    local vm = android.app.activity.vm
    local penv = ffi.new("JNIEnv*[1]")
    if vm[0].GetEnv(vm, ffi.cast("void**", penv), 0x00010006) ~= 0 then
        if vm[0].AttachCurrentThread(vm, penv, nil) ~= 0 then return nil end
    end
    return penv[0]
end
local function set_light(kind, value)
    local e = env_now()
    if e == nil then return false end
    if not g_class then
        local c = e[0].FindClass(e, "android/onyx/hardware/DeviceController")
        if e[0].ExceptionCheck(e) ~= 0 or c == nil then e[0].ExceptionClear(e); return false end
        g_class = e[0].NewGlobalRef(e, c)
        g_set = e[0].GetStaticMethodID(e, g_class, "setLightValue", "(III)V")
        if e[0].ExceptionCheck(e) ~= 0 then e[0].ExceptionClear(e); g_set = nil; return false end
    end
    if g_set == nil then return false end
    value = math.max(0, math.min(32, math.floor(value + 0.5)))
    e[0].CallStaticVoidMethod(e, g_class, g_set, ffi.new("int32_t", kind), ffi.new("int32_t", value), ffi.new("int32_t", 0))
    if e[0].ExceptionCheck(e) ~= 0 then e[0].ExceptionClear(e); return false end
    return true
end
local orig_b, orig_w = android.setScreenBrightness, android.setScreenWarmth
android.setScreenBrightness = function(v)
    if not set_light(7, v) and orig_b then return orig_b(v) end
end
android.setScreenWarmth = function(v)
    if not set_light(6, v) and orig_w then return orig_w(v) end
end

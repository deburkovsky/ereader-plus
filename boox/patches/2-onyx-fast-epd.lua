-- KindlePlus: быстрый режим e-ink для интерфейса на Boox (прошивка 4.x).
-- Меню, выделение, кнопки рисуются быстрым режимом (DU), страницы текста — обычным режимом Boox.
-- Через 0.7 с покоя экран дочищается чётким режимом. Выключить: создать файл koreader-kindle/epd-fast.off
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local DataStorage = require("datastorage")
if lfs.attributes(DataStorage:getDataDir() .. "/epd-fast.off", "mode") then
    logger.info("KP-EPD: выключено файлом epd-fast.off")
    return
end
local ok, android = pcall(require, "android")
if not ok or not android or not android.app then return end

local DU, GC16 = 1, 2
local clazz, m_apply, m_clear, m_refresh
local ready, dead = false, false

-- JNIEnv нельзя кэшировать: KOReader отсоединяет поток после каждого своего вызова Java
local function get_env()
    local vm = android.app.activity.vm
    local penv = ffi.new("JNIEnv*[1]")
    if vm[0].GetEnv(vm, ffi.cast("void**", penv), 0x00010006) ~= 0 then
        if vm[0].AttachCurrentThread(vm, penv, nil) ~= 0 then return nil end
    end
    return penv[0]
end

local function jni_init()
    if ready or dead then return ready end
    local okk, err = pcall(function()
        local e = get_env()
        if e == nil then error("нет JNIEnv") end
        local c = e[0].FindClass(e, "android/onyx/ViewUpdateHelper")
        if e[0].ExceptionCheck(e) ~= 0 or c == nil then e[0].ExceptionClear(e); error("нет ViewUpdateHelper") end
        clazz = e[0].NewGlobalRef(e, c)
        m_apply = e[0].GetStaticMethodID(e, clazz, "applyTransientUpdate", "(I)V")
        if e[0].ExceptionCheck(e) ~= 0 then e[0].ExceptionClear(e); error("нет applyTransientUpdate") end
        m_clear = e[0].GetStaticMethodID(e, clazz, "clearTransientUpdate", "(I)V")
        if e[0].ExceptionCheck(e) ~= 0 then e[0].ExceptionClear(e); error("нет clearTransientUpdate") end
        m_refresh = e[0].GetStaticMethodID(e, clazz, "refreshScreen", "(IIIII)V")
        if e[0].ExceptionCheck(e) ~= 0 then e[0].ExceptionClear(e); m_refresh = nil end
        ready = true
    end)
    if not okk then dead = true; logger.warn("KP-EPD: не запустился:", err); return false end
    logger.info("KP-EPD: быстрый режим интерфейса включён")
    return true
end

local function call(mid, ...)
    if not ready or dead or mid == nil then return end
    local e = get_env()
    if e == nil then return end
    e[0].CallStaticVoidMethod(e, clazz, mid, ...)
    if e[0].ExceptionCheck(e) ~= 0 then
        e[0].ExceptionClear(e); dead = true
        logger.warn("KP-EPD: вызов отклонён системой, отключаюсь")
    end
end

local fast_on = false
local Device = require("device")
local fb = Device.screen
local UIManager
local function clean()
    if not fast_on then return end
    fast_on = false
    call(m_clear, ffi.new("int32_t", 1))
    if m_refresh then
        call(m_refresh, ffi.new("int32_t", 0), ffi.new("int32_t", 0),
             ffi.new("int32_t", fb:getWidth()), ffi.new("int32_t", fb:getHeight()), ffi.new("int32_t", GC16))
    end
end
local go_quality
local function go_fast()
    -- пока выделяют текст: обычный режим Boox (видны оттенки серого), а не ч/б DU
    if rawget(_G, "KP_NO_FAST") then return go_quality() end
    local RUI = package.loaded["apps/reader/readerui"]
    local h = RUI and RUI.instance and RUI.instance.highlight
    if h and (h.hold_pos ~= nil or h.selected_text ~= nil) then return go_quality() end
    if dead or not jni_init() then return end
    if not fast_on then
        fast_on = true
        call(m_apply, ffi.new("int32_t", DU))
    end
    UIManager = UIManager or require("ui/uimanager")
    UIManager:unschedule(clean)
    UIManager:scheduleIn(0.7, clean)
end
go_quality = function()
    if fast_on then
        UIManager = UIManager or require("ui/uimanager")
        UIManager:unschedule(clean)
        fast_on = false
        call(m_clear, ffi.new("int32_t", 1))
    end
end

local function wrap(name, before)
    local orig = fb[name]
    if type(orig) ~= "function" then return end
    fb[name] = function(self, ...)
        pcall(before)
        return orig(self, ...)
    end
end
wrap("refreshFastImp", go_fast)
wrap("refreshUIImp", go_fast)
wrap("refreshA2Imp", go_fast)
wrap("refreshFlashUIImp", go_quality)
wrap("refreshPartialImp", go_quality)
wrap("refreshFlashPartialImp", go_quality)
wrap("refreshFullImp", go_quality)

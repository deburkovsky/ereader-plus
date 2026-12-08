-- KindlePlus: голосовой ввод в многострочных полях (вопрос ассистенту, «Задать другой вопрос», заметки).
-- Кнопка «🎤 Сказать голосом» -> запись с микрофона Boox (Android MediaRecorder через JNI, AAC 16 кГц моно)
-- -> распознавание через OpenRouter (ключ берётся из настроек плагина Assistant) -> текст в поле.
-- Нужно: APK KOReader Kindle с разрешением RECORD_AUDIO (pm grant org.koreader.kindle android.permission.RECORD_AUDIO).
local ffi = require("ffi")
local logger = require("logger")
local ok_android, android = pcall(require, "android")
if not ok_android or not android or not android.app then return end

local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")

local MODEL = "google/gemini-3.5-flash-lite"   -- распознаёт русский дословно, ~2 с, доли цента
local MAX_SEC = 90
local AUDIO = DataStorage:getDataDir() .. "/kp-voice.aac"

-- ---------- запись (MediaRecorder) ----------
local rec_ref, rec_cls        -- global refs между стартом и стопом

local function with_env(fn)
    return android.jni:context(android.app.activity.vm, function(jni) return fn(jni.env) end)
end

local function exc(env)
    if env[0].ExceptionCheck(env) ~= 0 then
        env[0].ExceptionDescribe(env)
        env[0].ExceptionClear(env)
        return true
    end
    return false
end

local function call0(env, obj, cls, name)
    local m = env[0].GetMethodID(env, cls, name, "()V")
    if exc(env) or m == nil then return false end
    env[0].CallVoidMethod(env, obj, m)
    return not exc(env)
end

local function callI(env, obj, cls, name, v)
    local m = env[0].GetMethodID(env, cls, name, "(I)V")
    if exc(env) or m == nil then return false end
    env[0].CallVoidMethod(env, obj, m, ffi.new("int32_t", v))
    return not exc(env)
end

local function release(env)
    if rec_ref ~= nil then
        call0(env, rec_ref, rec_cls, "release")
        env[0].DeleteGlobalRef(env, rec_ref)
        env[0].DeleteGlobalRef(env, rec_cls)
    end
    rec_ref, rec_cls = nil, nil
end

local function start_recording()
    os.remove(AUDIO)
    return with_env(function(env)
        local cls = env[0].FindClass(env, "android/media/MediaRecorder")
        if exc(env) or cls == nil then return false, "нет MediaRecorder" end
        local ctor = env[0].GetMethodID(env, cls, "<init>", "()V")
        local obj = env[0].NewObject(env, cls, ctor)
        if exc(env) or obj == nil then return false, "MediaRecorder не создался" end
        local okk = (callI(env, obj, cls, "setAudioSource", 6)          -- VOICE_RECOGNITION
                     or callI(env, obj, cls, "setAudioSource", 1))       -- MIC
            and callI(env, obj, cls, "setOutputFormat", 6)               -- AAC_ADTS
            and callI(env, obj, cls, "setAudioEncoder", 3)               -- AAC
            and callI(env, obj, cls, "setAudioSamplingRate", 16000)
            and callI(env, obj, cls, "setAudioChannels", 1)
            and callI(env, obj, cls, "setAudioEncodingBitRate", 32000)
        if okk then
            local m = env[0].GetMethodID(env, cls, "setOutputFile", "(Ljava/lang/String;)V")
            local js = env[0].NewStringUTF(env, AUDIO)
            env[0].CallVoidMethod(env, obj, m, js)
            okk = not exc(env) and call0(env, obj, cls, "prepare") and call0(env, obj, cls, "start")
        end
        rec_ref = env[0].NewGlobalRef(env, obj)
        rec_cls = env[0].NewGlobalRef(env, cls)
        if not okk then
            release(env)
            return false, "микрофон недоступен (нет разрешения?)"
        end
        return true
    end)
end

local function stop_recording()
    if rec_ref == nil then return false end
    return with_env(function(env)
        local okk = call0(env, rec_ref, rec_cls, "stop")   -- бросает исключение, если записи почти нет
        release(env)
        return okk
    end)
end

-- ---------- распознавание (OpenRouter) ----------
local function api_key()
    local f = io.open(DataStorage:getDataDir() .. "/plugins/assistant.koplugin/configuration.lua", "r")
    if not f then return nil end
    local s = f:read("*a"); f:close()
    return s:match('openai_openrouter%s*=%s*{.-api_key%s*=%s*"([^"]+)"')
end

local function transcribe()
    local f = io.open(AUDIO, "rb")
    if not f then return nil, "запись не найдена" end
    local data = f:read("*a"); f:close()
    if #data < 2000 then return nil, "слишком коротко" end
    local key = api_key()
    if not key then return nil, "нет ключа OpenRouter в настройках ассистента" end
    local json = require("json")
    local mime = require("mime")
    local body = json.encode({
        model = MODEL,
        messages = { { role = "user", content = {
            { type = "text", text = "Transcribe this audio verbatim in its original language (usually Russian). "
                .. "Fix obvious speech disfluencies only. Output only the transcript, no quotes or comments." },
            { type = "input_audio", input_audio = { data = (mime.b64(data)), format = "aac" } },
        } } },
    })
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local sink = {}
    socketutil:set_timeout(10, 45)
    local code = socket.skip(1, http.request{
        url = "https://openrouter.ai/api/v1/chat/completions",
        method = "POST",
        headers = {
            ["Authorization"] = "Bearer " .. key,
            ["Content-Type"] = "application/json",
            ["Content-Length"] = tostring(#body),
            ["X-Title"] = "KOReader Kindle voice",
        },
        source = ltn12.source.string(body),
        sink = ltn12.sink.table(sink),
    })
    socketutil:reset_timeout()
    local resp = table.concat(sink)
    if tonumber(code) ~= 200 then
        logger.warn("KP-voice: HTTP", code, resp:sub(1, 300))
        return nil, "ошибка распознавания (" .. tostring(code) .. ")"
    end
    local okj, d = pcall(json.decode, resp)
    local text = okj and d and d.choices and d.choices[1] and d.choices[1].message and d.choices[1].message.content
    if type(text) ~= "string" or text == "" then return nil, "пустой ответ" end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- ---------- интерфейс ----------
local function insert_text(dialog, text)
    if dialog.addTextToInput then
        dialog:addTextToInput(text)
    elseif dialog._input_widget then
        dialog._input_widget:addChars(text)
    end
end

local function listen(dialog)
    local ConfirmBox = require("ui/widget/confirmbox")
    local InfoMessage = require("ui/widget/infomessage")
    if dialog.onCloseKeyboard then pcall(dialog.onCloseKeyboard, dialog) end
    local ok, err = start_recording()
    if not ok then
        UIManager:show(InfoMessage:new{ text = "Голосовой ввод: " .. tostring(err), timeout = 4 })
        return
    end
    local box
    local function finish(use)
        UIManager:unschedule(box._kp_timeout)
        local stopped = stop_recording()
        if not use then os.remove(AUDIO) return end
        if not stopped then
            UIManager:show(InfoMessage:new{ text = "Голосовой ввод: ничего не записалось", timeout = 3 })
            return
        end
        local wait = InfoMessage:new{ text = "Распознаю…" }
        UIManager:show(wait)
        UIManager:forceRePaint()
        local text, e = transcribe()
        UIManager:close(wait)
        os.remove(AUDIO)
        if text then
            insert_text(dialog, (dialog.getInputText and dialog:getInputText() ~= "" and " " or "") .. text)
        else
            UIManager:show(InfoMessage:new{ text = "Голосовой ввод: " .. tostring(e), timeout = 4 })
        end
    end
    box = ConfirmBox:new{
        text = "Слушаю… Говорите.\n\nНажмите «Готово», когда закончите.",
        ok_text = "Готово",
        cancel_text = "Отмена",
        ok_callback = function() finish(true) end,
        cancel_callback = function() finish(false) end,
    }
    box._kp_timeout = function() UIManager:close(box); finish(true) end
    UIManager:scheduleIn(MAX_SEC, box._kp_timeout)
    UIManager:show(box)
end

local InputDialog = require("ui/widget/inputdialog")
local orig_init = InputDialog.init
InputDialog.init = function(self, ...)
    if self.input_multiline and type(self.buttons) == "table" and not self._kp_voice then
        self._kp_voice = true
        local dialog = self
        table.insert(self.buttons, 1, { {
            text = "Сказать голосом",
            callback = function() listen(dialog) end,
        } })
    end
    return orig_init(self, ...)
end

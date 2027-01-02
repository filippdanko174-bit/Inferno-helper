
local okEv, ev = pcall(require, 'samp.events')
if not okEv then ev = require 'lib.samp.events' end

local encOk, encoding = pcall(require, 'encoding')
local enc8
if encOk and encoding then
    encoding.default = 'CP1251'
    enc8 = encoding.UTF8
end
local GUI_ENCODING_OK = true
local function toUi(s) return s end
local function fromUi(s) return s end
local function toGame(s) if enc8 then return enc8:decode(s) end return s end
local function fromGame(s) if enc8 then return enc8:encode(s) end return s end

local VERSION = "1 release" -- Amethyst UI edition
local MAX_CHAT_LEN = 128
local SEND_GAP = 1100
local MAX_REPORTS = 15

local watchedId = nil
local reports = {}

local function lowerCyr(c)
    local b2 = c:byte(2)
    if c:byte(1) == 208 then
        if b2 == 129 then return "\209\145" end
        if b2 >= 144 and b2 <= 159 then return "\208" .. string.char(b2 + 32) end
        if b2 >= 160 and b2 <= 175 then return "\209" .. string.char(b2 - 32) end
    end
    return c
end
local function lower1251(s) return (s:lower():gsub("\208[\129\144-\175]", lowerCyr)) end

local function trim(s) return s:match("^%s*(.-)%s*$") end

local SENDQ = { items = {}, head = 1, tail = 0, busy = false, dispatching = false, limit = 12 }
local sendSeq

local function safeSend(text)
    local rawText = tostring(text or "")
    if rawText == "" then return false end
    if SENDQ.busy and not SENDQ.dispatching and type(sendSeq) == "function" then
        return sendSeq({ rawText }, 0)
    end
    text = toGame(rawText):gsub("%c", " ")
    if #text > MAX_CHAT_LEN then text = text:sub(1, MAX_CHAT_LEN) end
    if type(sampSendChat) ~= "function" then return false end
    if type(isSampAvailable) == "function" then
        local okReady, ready = pcall(isSampAvailable)
        if not okReady or not ready then return false end
    end
    local ok, err = pcall(sampSendChat, text)
    if not ok then
        if FH_CTRL and FH_CTRL.captureError then pcall(FH_CTRL.captureError, "sampSendChat", err) else print("[FH] sampSendChat error: " .. tostring(err)) end
        return false
    end
    if FH_CTRL and FH_CTRL.record then pcall(FH_CTRL.record, "Command", text) end
    return true
end

SENDQ.pump = function()
    if SENDQ.busy then return true end
    if SENDQ.head > SENDQ.tail then
        SENDQ.items = {}
        SENDQ.head, SENDQ.tail = 1, 0
        return true
    end
    local job = SENDQ.items[SENDQ.head]
    SENDQ.items[SENDQ.head] = nil
    SENDQ.head = SENDQ.head + 1
    SENDQ.busy = true

    local thread
    local okCreate, createErr = pcall(function()
        thread = lua_thread.create(function()
            local sent = 0
            local okRun, runErr = pcall(function()
                if job.startDelay > 0 then wait(job.startDelay) end
                for i = 1, #job.lines do
                    SENDQ.dispatching = true
                    local okSend, didSend = pcall(safeSend, job.lines[i])
                    SENDQ.dispatching = false
                    if not okSend or not didSend then error("chat dispatch failed at line " .. tostring(i)) end
                    sent = sent + 1
                    if (i < #job.lines or job.onDone) and job.gap > 0 then wait(job.gap) end
                end
            end)
            if not okRun then pcall(FH_CTRL.captureError, "Send queue", runErr) end
            if job.onDone then pcall(job.onDone, okRun and sent == #job.lines, sent, #job.lines) end
            SENDQ.busy = false
            SENDQ.pump()
        end)
    end)
    if not okCreate or not thread then
        pcall(FH_CTRL.captureError, "Send thread", createErr)
        if job.onDone then pcall(job.onDone, false, 0, #job.lines) end
        SENDQ.busy = false
        SENDQ.pump()
        return false
    end
    return true
end

sendSeq = function(lines, gap, onDone, startDelay)
    if type(lines) ~= "table" then
        if onDone then pcall(onDone, false, 0, 0) end
        return false
    end
    local safeLines = {}
    for i = 1, #lines do
        local line = tostring(lines[i] or "")
        if line ~= "" then
            -- safeSend applies the limit after platform-specific encoding.
            safeLines[#safeLines + 1] = line
        end
    end
    if #safeLines == 0 then
        if onDone then pcall(onDone, true, 0, 0) end
        return true
    end
    local pending = SENDQ.tail - SENDQ.head + 1
    if pending >= SENDQ.limit then
        print("[FH] send queue full; sequence rejected")
        if onDone then pcall(onDone, false, 0, #safeLines) end
        return false
    end
    SENDQ.tail = SENDQ.tail + 1
    SENDQ.items[SENDQ.tail] = {
        lines = safeLines,
        gap = math.max(0, math.min(10000, math.floor(tonumber(gap) or SEND_GAP))),
        startDelay = math.max(0, math.min(60000, math.floor(tonumber(startDelay) or 0))),
        onDone = type(onDone) == "function" and onDone or nil
    }
    return SENDQ.pump()
end

FH_CTRL = { secret = "", data = { activity = {}, notifications = {}, favorites = {}, errors = {}, toasts = {}, errorCount = 0, unread = 0, reports = 0, replies = 0, started = os.time() }, max = 120, prefs = { notifications = true, smart = true, binder = true, ai = true, toast = true, toastDuration = 4, toastPosition = 1, autoHp = true, uiScale = 1.0, fontScale = 1.0, animations = true, searchHotkey = 1, dashReports = true, dashAutomp = true, dashChecks = true, dashNotifications = true, dashQuickActions = true, dashActivity = true } }
FH_CTRL.watchedId = nil
FH_CTRL.spectateKeyState = { updated = 0, mode = nil, playerId = nil }
FH_CTRL.specUi = { tab = 3, command = nil }
FH_CTRL.specLastIp = nil
FH_CTRL.specAwaitIpUntil = 0
FH_CTRL.specAwaitIpPlayerId = nil

function FH_CTRL.specSendCommand(line)
    line = tostring(line or "")
    if line == "" or #line > 128 then return false end
    return safeSend(line)
end

function FH_CTRL.resetSpectateKeyState()
    FH_CTRL.spectateKeyState = { updated = 0, mode = nil, playerId = nil }
    FH_CTRL.specLastIp = nil
    FH_CTRL.specAwaitIpUntil = 0
    FH_CTRL.specAwaitIpPlayerId = nil
end

function FH_CTRL.spectateKeyFlag(value, flag)
    value = tonumber(value)
    if not value or value < 0 then return false end
    return math.floor(value / flag) % 2 == 1
end

function FH_CTRL.spectateDirectionPressed(value, negative)
    value = tonumber(value)
    if not value then return false end
    value = math.floor(value) % 65536
    if negative then return value == 65408 end
    return value == 128
end

function FH_CTRL.updateSpectateKeyState(playerId, data, mode, vehicleId)
    local targetId = tonumber(watchedId)
    if not targetId or tonumber(playerId) ~= targetId or type(data) ~= "table" then
        return false
    end

    local keys = tonumber(data.keysData) or 0
    local nextState = {
        playerId = targetId,
        mode = mode,
        updated = os.clock(),
        health = tonumber(data.health or data.playerHealth),
        armor = tonumber(data.armor or data.armour),
        vehicleId = tonumber(vehicleId),
        weaponId = tonumber(data.weaponId),
        w = FH_CTRL.spectateDirectionPressed(data.upDownKeys, true),
        s = FH_CTRL.spectateDirectionPressed(data.upDownKeys, false),
        a = FH_CTRL.spectateDirectionPressed(data.leftRightKeys, true),
        d = FH_CTRL.spectateDirectionPressed(data.leftRightKeys, false)
    }

    if mode == "foot" then
        -- SA-MP keysData: sprint=8, jump=32, fire=4, secondary attack=16, crouch=2.
        nextState.shift = FH_CTRL.spectateKeyFlag(keys, 8)
        nextState.space = FH_CTRL.spectateKeyFlag(keys, 32)
        nextState.lmb = FH_CTRL.spectateKeyFlag(keys, 4)
        nextState.rmb = FH_CTRL.spectateKeyFlag(keys, 16)
        nextState.ctrl = FH_CTRL.spectateKeyFlag(keys, 2)
    else
        -- In vehicles key 128 is handbrake; fire/action/look flags retain SA-MP bit values.
        nextState.space = FH_CTRL.spectateKeyFlag(keys, 128)
        nextState.horn = FH_CTRL.spectateKeyFlag(keys, 4)
        nextState.action = FH_CTRL.spectateKeyFlag(keys, 1)
        nextState.lookLeft = FH_CTRL.spectateKeyFlag(keys, 256)
        nextState.lookRight = FH_CTRL.spectateKeyFlag(keys, 64)
    end

    FH_CTRL.spectateKeyState = nextState
    return true
end

function FH_CTRL.toast(title, message, kind)
    if not FH_CTRL.prefs.toast then return false end
    local now = os.clock()
    local duration = math.max(2, math.min(8, tonumber(FH_CTRL.prefs.toastDuration) or 4))
    local item = { title = FH_CTRL.cleanText(title or "ByFilippHelper"), message = FH_CTRL.cleanText(message or ""), kind = kind or "info", created = now, expires = now + duration }
    if item.message == "" then return false end
    local queue = FH_CTRL.data.toasts
    table.insert(queue, 1, item)
    while #queue > 4 do table.remove(queue) end
    return true
end

function FH_CTRL.captureError(source, err)
    local stamp = os.date("%Y-%m-%d %H:%M:%S")
    local where = FH_CTRL.cleanText(source or "Unknown")
    local message = FH_CTRL.cleanText(err or "Unknown error")
    local secret = FH_CTRL.secret
    if type(secret) == "string" and secret ~= "" then
        local at = message:find(secret, 1, true)
        while at do
            message = message:sub(1, at - 1) .. "[REDACTED]" .. message:sub(at + #secret)
            at = message:find(secret, at + 10, true)
        end
    end
    FH_CTRL.data.errorCount = (FH_CTRL.data.errorCount or 0) + 1
    table.insert(FH_CTRL.data.errors, 1, { time = stamp, source = where, message = message })
    while #FH_CTRL.data.errors > 30 do table.remove(FH_CTRL.data.errors) end
    pcall(FH_CTRL.append, "FilippHelper_errors.log", stamp .. "\t" .. where .. "\t" .. message)
    pcall(FH_CTRL.toast, "ByFilippHelper / Error", where .. ": " .. message, "error")
    print("[ByFilippHelper] " .. where .. ": " .. message)
end

local function createThread(label, fn)
    if type(lua_thread) ~= "table" or type(lua_thread.create) ~= "function" then
        pcall(FH_CTRL.captureError, label or "Thread", "lua_thread.create is unavailable")
        return nil
    end
    local ok, thread = pcall(lua_thread.create, fn)
    if not ok or not thread then
        pcall(FH_CTRL.captureError, label or "Thread", ok and "lua_thread.create returned nil" or thread)
        return nil
    end
    return thread
end

function FH_CTRL.writeDiagnosticReport(checks, version)
    local ok, success, resultPath = pcall(function()
        local stamp = os.date("%Y%m%d_%H%M%S")
        local path = FH_CTRL.dataDir() .. "/ByFilippHelper_diagnostic_" .. stamp .. ".txt"
        local temp = path .. ".tmp"
        local rows = {
            "ByFilippHelper diagnostic report",
            "Date: " .. os.date("%Y-%m-%d %H:%M:%S"),
            "Version: " .. tostring(version or "unknown"),
            "Lua: " .. tostring(_VERSION),
            "Platform: " .. "Android / MonetLoader",
            "Session seconds: " .. tostring(math.max(0, os.time() - (FH_CTRL.data.started or os.time()))),
            "Reports: " .. tostring(FH_CTRL.data.reports or 0),
            "Replies: " .. tostring(FH_CTRL.data.replies or 0),
            "Captured errors: " .. tostring(FH_CTRL.data.errorCount or 0),
            "Send queue pending: " .. tostring(math.max(0, SENDQ.tail - SENDQ.head + 1)),
            "Send queue busy: " .. tostring(SENDQ.busy and true or false),
            "Binder running: " .. tostring(FH_CTRL.isBinderRunning and FH_CTRL.isBinderRunning() or false),
            "", "Environment checks:"
        }
        for _, check in ipairs(checks or {}) do
            rows[#rows + 1] = (check[2] and "[OK] " or "[MISSING] ") .. tostring(check[1])
        end
        rows[#rows + 1] = ""
        rows[#rows + 1] = "Recent captured errors:"
        for i = 1, math.min(15, #(FH_CTRL.data.errors or {})) do
            local e = FH_CTRL.data.errors[i]
            rows[#rows + 1] = tostring(e.time) .. " [" .. tostring(e.source) .. "] " .. tostring(e.message)
        end
        local data = table.concat(rows, "\r\n") .. "\r\n"
        local f = io.open(temp, "wb")
        if not f then return false, path end
        local writeOk, writeResult = pcall(function()
            local a = f:write(data)
            local b = f:close()
            return a ~= nil and b ~= nil
        end)
        if not writeOk or not writeResult then
            pcall(os.remove, temp)
            return false, path
        end
        local verify = io.open(temp, "rb")
        local verified = verify and verify:read("*a") or nil
        if verify then verify:close() end
        if verified ~= data then
            pcall(os.remove, temp)
            return false, path
        end
        local movedOk, moved = pcall(os.rename, temp, path)
        if not movedOk or not moved then
            local src = io.open(temp, "rb")
            local copyData = src and src:read("*a") or nil
            if src then src:close() end
            local dst = io.open(path, "wb")
            if not copyData or not dst then
                if dst then dst:close() end
                pcall(os.remove, temp)
                return false, path
            end
            local copiedOk, copied = pcall(function()
                local a = dst:write(copyData)
                local b = dst:close()
                return a ~= nil and b ~= nil
            end)
            pcall(os.remove, temp)
            if not copiedOk or not copied then return false, path end
        end
        local final = io.open(path, "rb")
        local finalData = final and final:read("*a") or nil
        if final then final:close() end
        return finalData == data, path
    end)
    if not ok then
        pcall(FH_CTRL.captureError, "Diagnostic report", success)
        return false, tostring(success)
    end
    return success, resultPath
end

function FH_CTRL.loadPrefs()
    pcall(function()
        local f = FH_CTRL.openWithBackup(FH_CTRL.dataDir() .. "/FilippHelper_control.txt")
        if not f then return end
        for line in f:lines() do
            local k, v = line:match("^(%w+)=([^\r\n]+)$")
            if k and FH_CTRL.prefs[k] ~= nil then
                if type(FH_CTRL.prefs[k]) == "boolean" then
                    FH_CTRL.prefs[k] = v == "1"
                elseif k == "toastDuration" then
                    FH_CTRL.prefs[k] = math.max(2, math.min(8, tonumber(v) or 4))
                elseif k == "toastPosition" then
                    FH_CTRL.prefs[k] = math.max(1, math.min(3, math.floor(tonumber(v) or 1)))
                elseif k == "uiScale" then
                    FH_CTRL.prefs[k] = math.max(0.80, math.min(1.25, tonumber(v) or 1.0))
                elseif k == "fontScale" then
                    FH_CTRL.prefs[k] = math.max(0.80, math.min(1.35, tonumber(v) or 1.0))
                elseif k == "searchHotkey" then
                    FH_CTRL.prefs[k] = math.max(1, math.min(3, math.floor(tonumber(v) or 1)))
                end
            end
        end
        f:close()
    end)
end
function FH_CTRL.savePrefs()
    local rows = {}
    for k, v in pairs(FH_CTRL.prefs) do
        local value = type(v) == "boolean" and (v and "1" or "0") or tostring(v)
        rows[#rows + 1] = k .. "=" .. value
    end
    table.sort(rows)
    local path = FH_CTRL.dataDir() .. "/FilippHelper_control.txt"
    local ok, err = FH_CTRL.writeAtomic(path, table.concat(rows, "\r\n") .. "\r\n", true)
    if not ok then pcall(FH_CTRL.captureError, "Control settings save", err) end
    return ok
end
function FH_CTRL.dataDir()
    local d = getWorkingDirectory() .. "/config"
    pcall(createDirectory, d)
    return d
end
function FH_CTRL.backupFile(path)
    local src = io.open(path, "rb")
    if not src then return false end
    local okRead, data = pcall(function() return src:read("*a") end)
    local okClose = pcall(function() return src:close() end)
    if not okRead or type(data) ~= "string" or not okClose then
        return false
    end
    local ok, err = FH_CTRL.writeAtomic(path .. ".bak", data, false)
    if not ok then
        print("[FH] backup creation failed: " .. tostring(err))
        return false
    end
    return true
end
function FH_CTRL.writeAtomic(path, data, keepBackup)
    local temp = path .. ".tmp"
    local oldPath = path .. ".replace-old"
    local ok, err = pcall(function()
        local f = io.open(temp, "wb")
        if not f then error("cannot open temporary file: " .. temp) end
        local writeOk, writeResult = pcall(function() return f:write(data) end)
        local closeOk, closeResult = pcall(function() return f:close() end)
        if not writeOk or writeResult == nil or not closeOk or closeResult == nil then
            pcall(os.remove, temp)
            error("cannot write temporary file: " .. temp)
        end

        local verify = io.open(temp, "rb")
        local written = verify and verify:read("*a") or nil
        if verify then verify:close() end
        if written ~= data then
            pcall(os.remove, temp)
            error("temporary file verification failed: " .. temp)
        end

        if keepBackup then FH_CTRL.backupFile(path) end
        local renameOk, renamed = pcall(os.rename, temp, path)
        if renameOk and renamed then return true end

        pcall(os.remove, oldPath)
        local existing = io.open(path, "rb")
        if existing then
            existing:close()
            local moveOk, moved = pcall(os.rename, path, oldPath)
            if not moveOk or not moved then
                pcall(os.remove, temp)
                error("cannot preserve existing file: " .. path)
            end
        end

        local finalOk, finalMoved = pcall(os.rename, temp, path)
        if finalOk and finalMoved then
            pcall(os.remove, oldPath)
            return true
        end
        if existing then pcall(os.rename, oldPath, path) end
        pcall(os.remove, temp)
        error("cannot replace destination file: " .. path)
    end)
    if not ok then
        pcall(os.remove, temp)
        return false, tostring(err)
    end
    return true
end
function FH_CTRL.openWithBackup(path)
    local f = io.open(path, "rb")
    if f then
        pcall(os.remove, path .. ".replace-old")
        pcall(os.remove, path .. ".tmp")
        return f, false
    end

    local interruptedPath = path .. ".replace-old"
    local interrupted = io.open(interruptedPath, "rb")
    if interrupted then
        local data = interrupted:read("*a") or ""
        interrupted:close()
        local restored = FH_CTRL.writeAtomic(path, data, false)
        if restored then
            pcall(os.remove, interruptedPath)
            pcall(os.remove, path .. ".tmp")
            return io.open(path, "rb"), true
        end
        return io.open(interruptedPath, "rb"), true
    end

    local backup = io.open(path .. ".bak", "rb")
    if backup then
        return backup, true
    end
    pcall(os.remove, path .. ".tmp")
    return nil, false
end
FH_CTRL.loadPrefs()



function FH_CTRL.saveUnread()
    local count = math.max(0, math.floor(tonumber(FH_CTRL.data.unread) or 0))
    local path = FH_CTRL.dataDir() .. "/FilippHelper_notifications_state.txt"
    local ok, err = FH_CTRL.writeAtomic(path, tostring(count) .. "\r\n", false)
    if not ok then pcall(FH_CTRL.captureError, "Unread state save", err) end
    return ok
end


function FH_CTRL.loadUnread(fallback)
    local f = FH_CTRL.openWithBackup(FH_CTRL.dataDir() .. "/FilippHelper_notifications_state.txt")
    if f then
        local value = tonumber(f:read("*l") or "")
        f:close()
        if value then
            FH_CTRL.data.unread = math.max(0, math.floor(value))
            return
        end
    end
    FH_CTRL.data.unread = math.max(0, math.floor(tonumber(fallback) or 0))
    FH_CTRL.saveUnread()
end
function FH_CTRL.append(fileName, line)
    pcall(function()
        local path = FH_CTRL.dataDir() .. "/" .. fileName
        local f = io.open(path, "ab")
        if not f then return end
        local size = f:seek("end") or 0
        if size > 524288 then
            f:close()
            local oldPath = path .. ".old"
            pcall(os.remove, oldPath)
            local okRename, renamed = pcall(os.rename, path, oldPath)
            if not okRename or not renamed then
                -- Keep the original log intact when rotation is blocked.
                print("[FH] log rotation skipped; retaining the active log")
            end
            f = io.open(path, "ab")
        end
        if f then
            f:write(tostring(line or ""), "\r\n")
            f:close()
        end
    end)
end
function FH_CTRL.cleanText(value)
    local text = tostring(value or "")
    text = text:gsub("{%x%x%x%x%x%x}", "")
    text = text:gsub("{%x%x%x%x%x%x%x%x}", "")
    text = text:gsub("[%c]", " ")
    text = text:gsub("%s+", " ")
    return (text:match("^%s*(.-)%s*$") or "")
end

function FH_CTRL.record(kind, message)
    local stamp = os.date("%Y-%m-%d %H:%M:%S")
    local eventKind, eventText = FH_CTRL.cleanText(kind or "Событие"), FH_CTRL.cleanText(message or "")
    local prev = FH_CTRL.data.activity[1]
    if FH_CTRL.prefs.smart and prev and prev.kind == eventKind and prev.text == eventText
       and os.time() - (FH_CTRL.data.lastEventAt or 0) <= 5 then
        prev.count = (prev.count or 1) + 1
        FH_CTRL.data.lastEventAt = os.time()
        return
    end
    FH_CTRL.data.lastEventAt = os.time()
    local entry = { time = stamp, kind = eventKind, text = eventText, count = 1 }
    table.insert(FH_CTRL.data.activity, 1, entry)
    if #FH_CTRL.data.activity > FH_CTRL.max then table.remove(FH_CTRL.data.activity) end
    if FH_CTRL.prefs.notifications then
        table.insert(FH_CTRL.data.notifications, 1, entry)
        if #FH_CTRL.data.notifications > FH_CTRL.max then table.remove(FH_CTRL.data.notifications) end
        FH_CTRL.data.unread = FH_CTRL.data.unread + 1
        FH_CTRL.saveUnread()
        FH_CTRL.append("FilippHelper_notifications.log", stamp .. "\t" .. entry.kind .. "\t" .. entry.text)
    end
    FH_CTRL.append("FilippHelper_activity.log", stamp .. "\t" .. entry.kind .. "\t" .. entry.text)
end
function FH_CTRL.loadHistory()
    pcall(function()
        local function readRows(fileName)
            local rows = {}
            -- Read the rotated log first, then the active log so newest entries stay last.
            for _, candidate in ipairs({ fileName .. ".old", fileName }) do
                local f = io.open(FH_CTRL.dataDir() .. "/" .. candidate, "rb")
                if f then
                    local size = f:seek("end") or 0
                    local startAt = math.max(0, size - 524288)
                    if startAt > 0 then
                        f:seek("set", startAt)
                        f:read("*l") -- discard the partial first row
                    else
                        f:seek("set", 0)
                    end
                    for line in f:lines() do
                        local t, k, v = line:match("^([^\t]+)\t([^\t]+)\t(.*)$")
                        if t then
                            rows[#rows + 1] = { time = t, kind = FH_CTRL.cleanText(k), text = FH_CTRL.cleanText(v) }
                            if #rows > FH_CTRL.max then table.remove(rows, 1) end
                        end
                    end
                    f:close()
                end
            end
            return rows
        end
        local activity = readRows("FilippHelper_activity.log")
        FH_CTRL.data.activity = {}
        for i = #activity, 1, -1 do
            table.insert(FH_CTRL.data.activity, activity[i])
        end
        local notices = readRows("FilippHelper_notifications.log")
        FH_CTRL.data.notifications = {}
        for i = #notices, 1, -1 do
            table.insert(FH_CTRL.data.notifications, notices[i])
        end
        FH_CTRL.loadUnread(#notices)
    end)
end
FH_CTRL.loadHistory()

function FH_CTRL.loadFavorites()
    local favorites, seen = {}, {}
    pcall(function()
        local f = FH_CTRL.openWithBackup(FH_CTRL.dataDir() .. "/FilippHelper_favorites.txt")
        if not f then return end
        for line in f:lines() do
            local id = tonumber(line:match("^(%d+)$"))
            if id and id >= 1 and id <= 18 and not seen[id] then
                seen[id] = true
                favorites[#favorites + 1] = id
            end
        end
        f:close()
    end)
    table.sort(favorites)
    FH_CTRL.data.favorites = favorites
end

function FH_CTRL.saveFavorites()
    local rows = {}
    for _, id in ipairs(FH_CTRL.data.favorites or {}) do
        rows[#rows + 1] = tostring(id)
    end
    local data = #rows > 0 and (table.concat(rows, "\r\n") .. "\r\n") or ""
    local path = FH_CTRL.dataDir() .. "/FilippHelper_favorites.txt"
    local ok, err = FH_CTRL.writeAtomic(path, data, true)
    if not ok then pcall(FH_CTRL.captureError, "Favorites save", err) end
    return ok
end


function FH_CTRL.isFavorite(index)
    for _, id in ipairs(FH_CTRL.data.favorites or {}) do
        if id == index then return true end
    end
    return false
end

function FH_CTRL.toggleFavorite(index)
    index = math.floor(tonumber(index) or 0)
    if index < 1 or index > 18 then return false end
    FH_CTRL.data.favorites = FH_CTRL.data.favorites or {}
    for i, id in ipairs(FH_CTRL.data.favorites) do
        if id == index then
            table.remove(FH_CTRL.data.favorites, i)
            FH_CTRL.saveFavorites()
            return false
        end
    end
    FH_CTRL.data.favorites[#FH_CTRL.data.favorites + 1] = index
    table.sort(FH_CTRL.data.favorites)
    FH_CTRL.saveFavorites()
    return true
end

FH_CTRL.loadFavorites()

local function fmsg(text)
    FH_CTRL.record("Помощник", text)
    FH_CTRL.toast("ByFilippHelper", text, "info")
    sampAddChatMessage("{66CCFF}[FH] {FFFFFF}" .. text, -1)
end

local BIND_MAX, BIND_LINES = 50, 20
local binds = {}
local bindFile
local bindBuiltin, bindReg = {}, nil
local bindRunning = false

local BIND_RESERVED = {}
for n in ("a o aad pm re rep report me do b s w g c pay mp setstat ban kick jail mute warn q quit save rcon login register"):gmatch("%S+") do BIND_RESERVED[n] = true end

local function bmsg(text)
    FH_CTRL.record("Биндер", text)
    FH_CTRL.toast("ByFilippHelper / Automation", text, "info")
    sampAddChatMessage("{66CCFF}[Binder] {FFFFFF}" .. text, -1)
end

local function bindPath()
    if not bindFile then
        local dir = getWorkingDirectory() .. "/config"
        pcall(createDirectory, dir)
        bindFile = dir .. "/FilippHelper_binds.txt"
    end
    return bindFile
end

local function sortedBindNames()
    local names = {}
    for n in pairs(binds) do names[#names + 1] = n end
    table.sort(names)
    return names
end

local function saveBinds()
    local rows = {}
    for _, n in ipairs(sortedBindNames()) do
        rows[#rows + 1] = "[" .. n .. "]"
        rows[#rows + 1] = "#delay " .. tostring(binds[n].delay)
        for _, line in ipairs(binds[n].lines) do
            rows[#rows + 1] = "> " .. line
        end
    end
    local data = #rows > 0 and (table.concat(rows, "\r\n") .. "\r\n") or ""
    local ok, err = FH_CTRL.writeAtomic(bindPath(), data, true)
    if not ok then
        bmsg(fromUi("Не удалось безопасно сохранить биндер: ") .. tostring(err))
        return false
    end
    return true
end



local bindStop = false

function FH_CTRL.stopBind()
    bindStop = true
end

function FH_CTRL.isBinderRunning()
    return bindRunning
end


local function bindTags(line, arg, param)
    local myId, myNick = "", ""
    local okI, id = pcall(function() local _, i = sampGetPlayerIdByCharHandle(PLAYER_PED) return i end)
    if okI and id then
        myId = tostring(id)
        local okN, nick = pcall(sampGetPlayerNickname, id)
        if okN and nick then myNick = nick end
    end
    line = line:gsub("{id}", function() return param end)
    line = line:gsub("{arg}", function() return arg end)
    line = line:gsub("{myid}", function() return myId end)
    line = line:gsub("{mynick}", function() return myNick end)
    return line
end

local function runBind(name, arg)
    if not FH_CTRL.prefs.binder then bmsg("Модуль биндера отключён в центре модулей.") return false end
    local b = binds[name]
    if not b then return end
    if bindRunning then bmsg(fromUi("Дождитесь окончания предыдущего сценария или остановите его кнопкой в Биндере.")) return end
    arg = arg or ""
    local param = tostring((arg ~= "") and arg or (watchedId or ""))
    local src, delay = b.lines, b.delay
    bindRunning, bindStop = true, false
    local bindThread = createThread("Binder automation", function()
        local ok, err = pcall(function()
            local function waitInterruptible(milliseconds)
                local remaining = math.max(0, math.floor(tonumber(milliseconds) or 0))
                while remaining > 0 and not bindStop do
                    local slice = math.min(100, remaining)
                    wait(slice)
                    remaining = remaining - slice
                end
            end
            local n = #src
            for i = 1, n do
                if bindStop then break end
                local line = bindTags(src[i], arg, param)
                local w = line:match("{wait%((%d+)%)}")
                line = trim((line:gsub("{wait%(%d+%)}", "")))
                if w then waitInterruptible(math.min(30000, tonumber(w) or 0)) end
                if bindStop then break end
                if line ~= "" then
                    if not safeSend(line) then
                        error("chat dispatch rejected at automation step " .. tostring(i))
                    end
                    if i < n then waitInterruptible(delay) end
                end
            end
        end)
        bindRunning = false
        if not ok then pcall(FH_CTRL.captureError, "Automation", err) end
    end)
    if not bindThread then
        bindRunning = false
        bmsg("Could not start Binder automation.")
        return false
    end
    return true
end

local function registerBind(name)
    bindReg(name, function(arg) runBind(name, arg) end)
end

local function loadBindsUnsafe()
    local f = FH_CTRL.openWithBackup(bindPath())
    if not f then return end
    local cur, count = nil, 0
    for line in f:lines() do
        line = line:gsub("\r$", "")
        local n = line:match("^%[([%w_]+)%]$")
        if n then
            if not bindBuiltin[n] and not binds[n] and #n <= 20 and count < BIND_MAX then
                count = count + 1
                binds[n] = { delay = SEND_GAP, lines = {} }
                cur = binds[n]
                registerBind(n)
            else cur = nil end
        elseif cur then
            local d = line:match("^#delay (%d+)$")
            if d then cur.delay = math.min(10000, math.max(300, tonumber(d) or SEND_GAP))
            elseif line:sub(1, 2) == "> " and #cur.lines < BIND_LINES then cur.lines[#cur.lines + 1] = line:sub(3) end
        end
    end
    f:close()
end

local function loadBinds()
    local ok, err = pcall(loadBindsUnsafe)
    if not ok then print("[FH] binder load error: " .. tostring(err)) end
end

local function bindHelp()
    local text = "{66CCFF}[ БИНДЕР / СЦЕНАРИИ ]\n\n"
        .. fromUi("Все сценарии создаются, редактируются и запускаются в разделе «Биндер» внутри /fh.\n\n")
        .. fromUi("Для запуска выберите сценарий и нажмите «Запустить сценарий». Во время выполнения доступна кнопка «Остановить выполнение».\n\n")
        .. "{FFFF00}{id}{FFFFFF} - ID из команды или /re.\n"
        .. "{FFFF00}{arg}{FFFFFF} - аргументы запуска.\n"
        .. "{FFFF00}{myid}{FFFFFF} / {FFFF00}{mynick}{FFFFFF} - ваш ID и ник.\n"
        .. fromUi("{wait(мс)} - пауза между шагами. Остановка проверяется во время паузы.\n\n")
        .. fromUi("Сценарий может содержать до ") .. tostring(BIND_LINES) .. fromUi(" строк. Максимум сценариев: ") .. tostring(BIND_MAX) .. "."
    sampShowDialog(4109, "FH | " .. fromUi("Биндер"), text, fromUi("Закрыть"), "", 0)
end
local function bindAdd(name, text)
    if not name:match("^[%w_]+$") or #name > 20 then return false, "Имя: латиница, цифры и _ (до 20 символов)." end
    name = name:lower()
    if bindBuiltin[name] or BIND_RESERVED[name] then return false, "Имя /" .. name .. " занято командой хелпера." end
    local b = binds[name]
    if not b then
        if #sortedBindNames() >= BIND_MAX then return false, "Достигнут лимит биндов: " .. BIND_MAX end
        b = { delay = SEND_GAP, lines = {} }
    end
    local added = 0
    for piece in ((text:gsub("%s*&%s*", ";;")) .. ";;"):gmatch("(.-);;") do
        piece = trim(piece)
        if piece ~= "" then
            if #b.lines >= BIND_LINES then break end
            b.lines[#b.lines + 1] = piece
            added = added + 1
        end
    end
    if added == 0 then return false, "Ничего не добавлено (пустой текст или лимит строк " .. BIND_LINES .. ")." end
    if not binds[name] then binds[name] = b registerBind(name) end
    saveBinds()
    return true, string.format("Бинд /%s: добавлено строк %d (всего %d).", name, added, #b.lines), name
end

local function bindDelete(name)
    binds[name] = nil
    saveBinds()
end

local D_MAIN, D_NAME, D_ADD, D_BIND, D_LINES, D_DELAY, D_CONF, D_SHOW = 4110, 4111, 4112, 4113, 4114, 4115, 4116, 4117
local ui = { open = nil, names = {}, sel = nil }
local uiHandlers = {}

local function uiShow(id, title, text, b1, b2, style)
    sampShowDialog(id, title, text, b1, b2, style)
    ui.open = id
end

local function uiMain()
    ui.names = sortedBindNames()
    local t = { "{33CC33}[+] Создать новый бинд" }
    for _, n in ipairs(ui.names) do
        t[#t + 1] = string.format("{FFFFFF}/%s {A9A9A9}- строк: %d, пауза %d мс", n, #binds[n].lines, binds[n].delay)
    end
    uiShow(D_MAIN, "FH | Биндер", table.concat(t, "\n"), "Выбрать", "Закрыть", 2)
end

local function uiBind()
    if not binds[ui.sel] then return uiMain() end
    uiShow(D_BIND, "Бинд /" .. ui.sel,
        "Запустить\nПоказать строки\nДобавить строки\nУдалить строку\nИзменить паузу\n{FF3333}Удалить бинд\nНазад",
        "Выбрать", "Закрыть", 2)
end

local function uiAddPrompt()
    uiShow(D_ADD, "Бинд /" .. ui.sel .. " | Добавить строки",
        "Введите текст строки (команда или сообщение).\nНесколько строк сразу разделяйте {FFFF00};;\n{A9A9A9}Подстановки: {id} - ID, {arg} - текст после команды.",
        "Добавить", "Назад", 1)
end

uiHandlers[D_MAIN] = function(button, list)
    if button == 0 then return end
    if list == 0 then
        uiShow(D_NAME, "Новый бинд", "Введите имя команды (латиница, цифры, _):", "Далее", "Назад", 1)
    else
        ui.sel = ui.names[list]
        uiBind()
    end
end

uiHandlers[D_NAME] = function(button, _, input)
    if button == 0 then return uiMain() end
    local name = trim(input):lower()
    if not name:match("^[%w_]+$") or #name > 20 then
        bmsg("Имя: латиница, цифры и _ (до 20 символов).")
        return uiShow(D_NAME, "Новый бинд", "{FF3333}Неверное имя!\n{FFFFFF}Латиница, цифры, _ (до 20 символов):", "Далее", "Назад", 1)
    end
    if bindBuiltin[name] or BIND_RESERVED[name] then
        bmsg("Имя /" .. name .. " занято командой хелпера.")
        return uiShow(D_NAME, "Новый бинд", "{FF3333}Имя занято командой хелпера!\n{FFFFFF}Введите другое:", "Далее", "Назад", 1)
    end
    ui.sel = name
    uiAddPrompt()
end

uiHandlers[D_ADD] = function(button, _, input)
    if button == 0 then return binds[ui.sel] and uiBind() or uiMain() end
    local ok, msg, name = bindAdd(ui.sel, input)
    bmsg(msg)
    if ok then ui.sel = name uiBind() else uiAddPrompt() end
end

uiHandlers[D_BIND] = function(button, list)
    if button == 0 then return end
    local b = binds[ui.sel]
    if not b then return uiMain() end
    if list == 0 then
        runBind(ui.sel, "")
    elseif list == 1 then
        local t = {}
        for i, l in ipairs(b.lines) do t[i] = string.format("{FFFF00}%d. {FFFFFF}%s", i, l) end
        uiShow(D_SHOW, "Бинд /" .. ui.sel .. " | Строки", table.concat(t, "\n"), "Назад", "", 0)
    elseif list == 2 then uiAddPrompt()
    elseif list == 3 then
        local t = {}
        for i, l in ipairs(b.lines) do t[i] = i .. ". " .. l end
        uiShow(D_LINES, "Бинд /" .. ui.sel .. " | Какую строку удалить?", table.concat(t, "\n"), "Удалить", "Назад", 2)
    elseif list == 4 then
        uiShow(D_DELAY, "Бинд /" .. ui.sel .. " | Пауза",
            string.format("Пауза между строками в мс (300-10000).\nСейчас: %d", b.delay), "Готово", "Назад", 1)
    elseif list == 5 then
        uiShow(D_CONF, "Удаление бинда", "Удалить бинд /" .. ui.sel .. " целиком?", "Да", "Нет", 0)
    else uiMain() end
end

uiHandlers[D_SHOW] = function() uiBind() end

uiHandlers[D_LINES] = function(button, list)
    local b = binds[ui.sel]
    if button == 1 and b and b.lines[list + 1] then
        table.remove(b.lines, list + 1)
        if #b.lines == 0 then
            bindDelete(ui.sel)
            bmsg("Строк не осталось, бинд удалён.")
            return uiMain()
        end
        saveBinds()
        bmsg("Строка удалена.")
    end
    uiBind()
end

uiHandlers[D_DELAY] = function(button, _, input)
    local ms = tonumber(trim(input))
    if button == 1 and binds[ui.sel] then
        if ms and ms >= 300 and ms <= 10000 then
            binds[ui.sel].delay = math.floor(ms)
            saveBinds()
            bmsg(string.format("Пауза бинда /%s: %d мс.", ui.sel, ms))
        else bmsg("Нужно число от 300 до 10000.") end
    end
    uiBind()
end

uiHandlers[D_CONF] = function(button)
    if button == 1 and binds[ui.sel] then
        bindDelete(ui.sel)
        bmsg("Бинд /" .. ui.sel .. " удалён.")
        return uiMain()
    end
    uiBind()
end

local function uiTick()
    local id = ui.open
    if id and sampHasDialogRespond(id) then
        ui.open = nil
        local button, list, input = sampGetDialogResponse(id)
        input = fromGame(input or "")
        local h = uiHandlers[id]
        local ok, err = true, nil
        if h then ok, err = pcall(h, button, list, input or "") end
        if not ok then print("[FH] binder UI error: " .. tostring(err)) end
    end
end

local LITE_DEFAULT = false
local cfg = {
    automp = true,
    accent = { 0.72, 0.31, 0.94 },
    bg = { 0.035, 0.042, 0.075 },
    alpha = 0.97,
    lite = LITE_DEFAULT,
    compactUi = false,
    aiUrl = "https://api.openai.com/v1/chat/completions",
    aiKey = "",
    aiModel = "gpt-4o-mini",
    aiPrompt = "Ты помощник администратора SA-MP сервера. Ответь игроку на репорт вежливо и по делу одним коротким сообщением (до 100 символов), без markdown. Если данных мало - попроси уточнить ID нарушителя. Не выдумывай правила и не обещай наказаний.",
}

local function configDir()
    local dir = getWorkingDirectory() .. "/config"
    pcall(createDirectory, dir)
    return dir
end

local function clamp01(v, default)
    v = tonumber(v)
    if not v then return default end
    return math.max(0, math.min(1, v))
end

local function saveCfg()
    FH_CTRL.secret = cfg.aiKey or ""
    local rows = {
        "automp=" .. (cfg.automp and "1" or "0"),
        string.format("accent=%.3f,%.3f,%.3f", cfg.accent[1], cfg.accent[2], cfg.accent[3]),
        string.format("bg=%.3f,%.3f,%.3f", cfg.bg[1], cfg.bg[2], cfg.bg[3]),
        string.format("alpha=%.3f", cfg.alpha),
        "lite=" .. (cfg.lite and "1" or "0"),
        "compact=" .. (cfg.compactUi and "1" or "0"),
        "aiurl=" .. tostring(cfg.aiUrl or ""),
        "aikey=" .. tostring(cfg.aiKey or ""),
        "aimodel=" .. tostring(cfg.aiModel or ""),
        "aiprompt=" .. tostring(cfg.aiPrompt or ""):gsub("[\r\n]+", " ")
    }
    local path = configDir() .. "/FilippHelper_settings.txt"
    local ok, err = FH_CTRL.writeAtomic(path, table.concat(rows, "\r\n") .. "\r\n", true)
    if not ok then pcall(FH_CTRL.captureError, "Settings save", err) end
    return ok
end

local function loadCfg()
    local ok, err = pcall(function()
        local f = FH_CTRL.openWithBackup(configDir() .. "/FilippHelper_settings.txt")
        if not f then return end
        for line in f:lines() do
            line = line:gsub("\r$", "")
            local k, v = line:match("^(%w+)=(.*)$")
            if k == "automp" then cfg.automp = (v == "1")
            elseif k == "lite" then cfg.lite = (v == "1")
            elseif k == "compact" then cfg.compactUi = (v == "1")
            elseif k == "aiurl" then cfg.aiUrl = v
            elseif k == "aikey" then cfg.aiKey = v
            elseif k == "aimodel" then cfg.aiModel = v
            elseif k == "aiprompt" then cfg.aiPrompt = v
            elseif k == "alpha" then cfg.alpha = math.max(0.15, clamp01(v, cfg.alpha))
            elseif k == "accent" or k == "bg" then
                local r, g, b = v:match("^([%d%.]+),([%d%.]+),([%d%.]+)$")
                if r then cfg[k] = { clamp01(r, cfg[k][1]), clamp01(g, cfg[k][2]), clamp01(b, cfg[k][3]) } end
            end
        end
        f:close()
    end)
    if not ok then print("[FH] settings load error: " .. tostring(err)) end
end

local templates = {}
local TPL_MAX, TPL_LEN = 30, 120
local DEFAULT_TEMPLATES = {
    "Здравствуйте! Ваша жалоба принята, разбираемся.",
    "Передано на рассмотрение старшей администрации.",
    "Уточните, пожалуйста: ID нарушителя и что произошло.",
    "Нарушений не обнаружено.",
    "Игрок наказан, спасибо за обращение!",
    "С таким вопросом обратитесь на форум проекта.",
    "Приятной игры на нашем сервере!",
}

local function saveTemplates()
    local rows = {}
    for _, template in ipairs(templates) do
        rows[#rows + 1] = "> " .. template
    end
    local data = #rows > 0 and (table.concat(rows, "\r\n") .. "\r\n") or ""
    local path = configDir() .. "/FilippHelper_templates.txt"
    local ok, err = FH_CTRL.writeAtomic(path, data, true)
    if not ok then pcall(FH_CTRL.captureError, "Templates save", err) end
    return ok
end



local function loadTemplates()
    local ok, err = pcall(function()
        local f = FH_CTRL.openWithBackup(configDir() .. "/FilippHelper_templates.txt")
        if f then
            for line in f:lines() do
                line = line:gsub("\r$", "")
                if line:sub(1, 2) == "> " and #templates < TPL_MAX then templates[#templates + 1] = line:sub(3, TPL_LEN + 2) end
            end
            f:close()
        end
    end)
    if not ok then print("[FH] templates load error: " .. tostring(err)) end
    if #templates == 0 then
        for i, t in ipairs(DEFAULT_TEMPLATES) do templates[i] = t end
    end
end

local function tplAdd(text)
    text = trim((text or ""):gsub("%c", " "))
    if text == "" then return false, "Пустой шаблон." end
    if #templates >= TPL_MAX then return false, "Лимит шаблонов: " .. TPL_MAX end
    templates[#templates + 1] = text:sub(1, TPL_LEN)
    saveTemplates()
    return true, "Шаблон добавлен (всего " .. #templates .. ")."
end

local autoMp = { armed = false, t0 = 0 }
local function armAutoMp(force)
    if not force and not cfg.automp then return end
    autoMp.armed, autoMp.t0 = true, os.clock()
    if not safeSend("/mp") then
        autoMp.armed = false
        fmsg(fromUi("Не удалось отправить /mp."))
        return false
    end
    return true
end

local AD
local LD = { expect = nil, got = false, busy = false, status = "", all = {}, online = {}, rows = {}, raw = {}, rawMiss = {},
    norm = { ghetto = 120, mafia = 120, gov = 120 }, pageIdx = 14 }

function ev.onShowDialog(id, style, title, b1, b2, text)
    if AD and AD.expect then
        local okA, swA = pcall(AD.dialog, id, style, title, text)
        if okA and swA then return false end
    end
    if LD.expect and LD.capture then
        local okC, swallow = pcall(LD.capture, id, style, title, text)
        if okC and swallow then return false end
    end
    if not autoMp.armed then return end
    if os.clock() - autoMp.t0 > 6 then autoMp.armed = false return end
    if style ~= 2 and style ~= 4 and style ~= 5 then return end
    autoMp.armed = false
    local dialogThread = createThread("Automatic MP dialog response", function()
        wait(150)
        pcall(sampSendDialogResponse, id, 1, 0, "")
    end)
    if dialogThread then return false end
    return
end

loadCfg()
FH_CTRL.secret = cfg.aiKey or ""
if cfg.accent[1] > 0.90 and cfg.accent[2] < 0.45 and cfg.accent[3] < 0.25 then
    cfg.accent = { 0.72, 0.31, 0.94 }
end
loadTemplates()

local D_RLIST, D_RREPLY, D_GWSTART = 4121, 4122, 4123

local function replyTo(id, text)
    text = trim(text or "")
    if text == "" then return false end
    if not safeSend(string.format("/pm %s %s", id, text)) then return false end
    FH_CTRL.data.replies = FH_CTRL.data.replies + 1
    FH_CTRL.record("Ответ на репорт", "ID " .. tostring(id))
    return true
end

local AI = { busy = false, status = "", result = nil }

local function validApiUrl(value)
    value = trim(tostring(value or ""))
    if value:find("[%c%s]") then return false end
    local host = value:match("^https://([^/%?#]+)")
    if not host or host == "" or not host:match("^[%w%.%-]+$") then return false end
    if host:sub(1, 1) == "." or host:sub(-1) == "." or host:find("%.%.") then return false end
    return true
end

function AI.ready()
    return FH_CTRL.prefs.ai and trim(cfg.aiKey or "") ~= "" and validApiUrl(cfg.aiUrl)
end

local function aiClean(text)
    text = tostring(text or ""):gsub("[\r\n]+", " "):gsub("%s+", " ")
    return trim(text)
end

local function u8char(cp)
    if type(cp) ~= "number" or cp < 0 or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then error("invalid Unicode code point") end
    if cp < 0x80 then return string.char(cp)
    elseif cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
    elseif cp < 0x10000 then return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
    end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64, 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local JSON_NULL = {}
local JSON_ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

function AI.jsonEncode(v)
    local t = type(v)
    if v == JSON_NULL then return "null"
    elseif t == "string" then
        return '"' .. (v:gsub('[%c"\\]', function(c) return JSON_ESC[c] or string.format("\\u%04x", c:byte()) end)) .. '"'
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "null" end
        return tostring(v)
    elseif t == "boolean" then return tostring(v)
    elseif t == "table" then
        local out = {}
        if #v > 0 then
            for i = 1, #v do out[i] = AI.jsonEncode(v[i]) end
            return "[" .. table.concat(out, ",") .. "]"
        end
        for k, x in pairs(v) do out[#out + 1] = AI.jsonEncode(tostring(k)) .. ":" .. AI.jsonEncode(x) end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return "null"
end

function AI.jsonDecode(s)
    if type(s) ~= "string" then error("JSON input must be a string") end
    local pos, size = 1, #s
    local function skipSpace()
        while pos <= size do
            local c = s:sub(pos, pos)
            if c == " " or c == "\t" or c == "\r" or c == "\n" then pos = pos + 1 else break end
        end
    end
    local function parseString()
        if s:sub(pos, pos) ~= '"' then error("expected JSON string") end
        pos = pos + 1
        local out = {}
        while pos <= size do
            local c, byte = s:sub(pos, pos), s:byte(pos)
            if c == '"' then pos = pos + 1 return table.concat(out)
            elseif c == "\\" then
                pos = pos + 1
                local e = s:sub(pos, pos)
                local escapes = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
                if escapes[e] then
                    out[#out + 1] = escapes[e]
                    pos = pos + 1
                elseif e == "u" then
                    local hex = s:sub(pos + 1, pos + 4)
                    if #hex ~= 4 or not hex:match("^%x%x%x%x$") then error("invalid JSON unicode escape") end
                    local cp = tonumber(hex, 16)
                    pos = pos + 5
                    if cp >= 0xD800 and cp <= 0xDBFF then
                        if s:sub(pos, pos + 1) ~= "\\u" then error("missing low surrogate") end
                        local lowHex = s:sub(pos + 2, pos + 5)
                        if #lowHex ~= 4 or not lowHex:match("^%x%x%x%x$") then error("invalid low surrogate") end
                        local low = tonumber(lowHex, 16)
                        if low < 0xDC00 or low > 0xDFFF then error("invalid low surrogate") end
                        cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                        pos = pos + 6
                    elseif cp >= 0xDC00 and cp <= 0xDFFF then
                        error("unexpected low surrogate")
                    end
                    out[#out + 1] = u8char(cp)
                else
                    error("invalid JSON escape")
                end
            else
                if byte < 32 then error("unescaped control character in JSON string") end
                out[#out + 1] = c
                pos = pos + 1
            end
        end
        error("unterminated JSON string")
    end
    local parseValue
    local function parseNumber()
        local start = pos
        if s:sub(pos, pos) == "-" then pos = pos + 1 end
        local first = s:sub(pos, pos)
        if first == "0" then
            pos = pos + 1
            if s:sub(pos, pos):match("%d") then error("leading zero in JSON number") end
        elseif first:match("%d") then
            repeat pos = pos + 1 until not s:sub(pos, pos):match("%d")
        else
            error("invalid JSON number")
        end
        if s:sub(pos, pos) == "." then
            pos = pos + 1
            if not s:sub(pos, pos):match("%d") then error("invalid JSON fraction") end
            repeat pos = pos + 1 until not s:sub(pos, pos):match("%d")
        end
        local exp = s:sub(pos, pos)
        if exp == "e" or exp == "E" then
            pos = pos + 1
            local sign = s:sub(pos, pos)
            if sign == "+" or sign == "-" then pos = pos + 1 end
            if not s:sub(pos, pos):match("%d") then error("invalid JSON exponent") end
            repeat pos = pos + 1 until not s:sub(pos, pos):match("%d")
        end
        local value = tonumber(s:sub(start, pos - 1))
        if not value or value ~= value or value == math.huge or value == -math.huge then
            error("invalid or non-finite JSON number")
        end
        return value
    end
    local MAX_JSON_DEPTH = 64
    parseValue = function(depth)
        depth = (depth or 0) + 1
        if depth > MAX_JSON_DEPTH then error("maximum JSON nesting depth exceeded") end
        skipSpace()
        local c = s:sub(pos, pos)
        if c == '"' then return parseString()
        elseif c == "{" then
            pos = pos + 1
            skipSpace()
            local object = {}
            if s:sub(pos, pos) == "}" then pos = pos + 1 return object end
            while true do
                skipSpace()
                if s:sub(pos, pos) ~= '"' then error("JSON object key must be a string") end
                local key = parseString()
                skipSpace()
                if s:sub(pos, pos) ~= ":" then error("expected colon in JSON object") end
                pos = pos + 1
                object[key] = parseValue(depth)
                skipSpace()
                local delimiter = s:sub(pos, pos)
                if delimiter == "}" then pos = pos + 1 return object end
                if delimiter ~= "," then error("invalid JSON object delimiter") end
                pos = pos + 1
            end
        elseif c == "[" then
            pos = pos + 1
            skipSpace()
            local array = {}
            if s:sub(pos, pos) == "]" then pos = pos + 1 return array end
            while true do
                array[#array + 1] = parseValue(depth)
                skipSpace()
                local delimiter = s:sub(pos, pos)
                if delimiter == "]" then pos = pos + 1 return array end
                if delimiter ~= "," then error("invalid JSON array delimiter") end
                pos = pos + 1
            end
        elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
        elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
        elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4 return JSON_NULL
        elseif c == "-" or c:match("%d") then return parseNumber()
        end
        error("invalid JSON value")
    end
    local value = parseValue()
    skipSpace()
    if pos <= size then error("trailing data after JSON value") end
    return value
end

function AI.http(url, key, body, method)
    method = method or "POST"
    body = body or ""
    if method ~= "GET" and method ~= "POST" then return nil, "Unsupported AI request method." end
    url = trim(tostring(url or ""))
    key = tostring(key or "")
    body = tostring(body or "")
    if not validApiUrl(url) then return nil, "AI endpoint must use HTTPS and a valid host." end
    if key:find("[%c]") then return nil, "AI key contains invalid control characters." end

    local okE, effil = pcall(require, "effil")
    if not okE or type(effil) ~= "table" or type(effil.thread) ~= "function" then
        return nil, "AI needs effil and requests for background HTTPS."
    end
    local okR, requests = pcall(require, "requests")
    if not okR or type(requests) ~= "table" or type(requests.request) ~= "function" then
        return nil, "AI needs the requests module for HTTPS."
    end

    local okFactory, runner = pcall(function()
        return effil.thread(function(u, token, payload, verb)
            local requestsLib = require "requests"
            local headers = { ["Accept"] = "application/json" }
            if verb ~= "GET" then headers["Content-Type"] = "application/json" end
            if token ~= "" then headers["Authorization"] = "Bearer " .. token end
            local options = { headers = headers }
            if payload ~= "" then options.data = payload end
            local okRequest, response = pcall(requestsLib.request, verb, u, options)
            if not okRequest then return 0, tostring(response) end
            if type(response) ~= "table" then return 0, "Invalid HTTP response." end
            local responseText = tostring(response.text or "")
            if #responseText > 524288 then return 0, "AI response exceeds the 512 KB limit." end
            return tonumber(response.status_code) or 0, responseText
        end)
    end)
    if not okFactory or type(runner) ~= "function" then return nil, "Could not create the AI background worker." end

    local okLaunch, handle = pcall(runner, url, key, body, method)
    if not okLaunch or not handle then return nil, "Could not start the AI background request." end

    local started = os.time()
    while true do
        local okStatus, state = pcall(function() return handle:status() end)
        if not okStatus then return nil, "AI worker status check failed: " .. tostring(state) end
        if state == "completed" then break end
        if state == "failed" or state == "canceled" then return nil, "AI background request failed." end
        if os.difftime(os.time(), started) >= 40 then
            pcall(function() handle:cancel() end)
            return nil, "AI request timed out after 40 seconds."
        end
        wait(100)
    end

    local okResult, statusCode, responseText = pcall(function() return handle:get() end)
    if not okResult then return nil, "Could not read the AI response: " .. tostring(statusCode) end
    return tonumber(statusCode) or 0, tostring(responseText or "")
end

function AI.ask(system, user, cb)
    if AI.busy then cb(false, "предыдущий запрос ещё идёт") return end
    if not AI.ready() then cb(false, "не заполнены адрес API и ключ (/fh - Настройки или /aiset)") return end
    AI.busy = true
    local requestThread = createThread("AI request", function()
        local ok, a, b = pcall(function()
            local enc, dec = encodeJson or AI.jsonEncode, decodeJson or AI.jsonDecode
            local body = enc({
                model = toUi(cfg.aiModel), temperature = 0.3, max_tokens = 220,
                messages = {
                    { role = "system", content = toUi(system) },
                    { role = "user", content = toUi(user) },
                },
            })
            local url = trim(cfg.aiUrl):gsub("/+$", "")
            if url:match("/v1$") then url = url .. "/chat/completions" end
            local code, text = AI.http(url, trim(cfg.aiKey), body)
            if not code then return false, text end
            if code == 0 then return false, "нет связи: " .. tostring(text):sub(1, 80) end
            local okJ, data = pcall(dec, text)
            if not okJ or type(data) ~= "table" then return false, "ответ не JSON (код " .. tostring(code) .. ")" end
            if type(data.error) == "table" and data.error.message then return false, "API: " .. tostring(data.error.message):sub(1, 100) end
            local msg = data.choices and data.choices[1] and data.choices[1].message
            local content = msg and msg.content
            if type(content) ~= "string" or content == "" then return false, "пустой ответ (код " .. tostring(code) .. ")" end
            return true, aiClean(fromUi(content))
        end)
        AI.busy = false
        if not ok then a, b = false, tostring(a) end
        pcall(cb, a, b)
    end)
    if not requestThread then
        AI.busy = false
        pcall(cb, false, "Could not start AI request thread.")
        return false
    end
    return true
end

function AI.diag()
    local names = { "effil", "requests", "cjson", "dkjson" }
    local have, miss = {}, {}
    for _, n in ipairs(names) do
        if pcall(require, n) then have[#have + 1] = n else miss[#miss + 1] = n end
    end
    fmsg("Есть: " .. (#have > 0 and table.concat(have, ", ") or "ничего"))
    fmsg("Нет: " .. table.concat(miss, ", "))
    fmsg("AI transport: background HTTPS (effil + requests).")
end

function AI.suggest(r, cb)
    AI.status = "ИИ думает..."
    AI.ask(cfg.aiPrompt, "Репорт от игрока " .. r.name .. ": " .. r.text, function(ok, text)
        AI.status = ok and "Ответ готов, проверьте и отправьте." or ("Ошибка: " .. tostring(text))
        if ok then AI.result = { id = r.id, text = text } end
        cb(ok, text)
    end)
end

function AI.test()
    AI.status = "Проверяю связь..."
    AI.ask(cfg.aiPrompt, "Привет! Ответь одним коротким предложением.", function(ok, text)
        AI.status = ok and ("Работает: " .. text) or ("Ошибка: " .. tostring(text))
    end)
end

function AI.cmdAsk(p)
    local id = (p or ""):match("^(%d+)")
    local r
    for _, x in ipairs(reports) do
        if not id or x.id == id then r = x break end
    end
    if not r then fmsg("Репорт не найден. Список: /reports") return end
    fmsg("Спрашиваю ИИ про репорт от " .. r.name .. "...")
    AI.suggest(r, function(ok, text)
        fmsg("ИИ: " .. tostring(text))
        if ok then
            sampSetChatInputText("/rr " .. r.id .. " " .. text)
            sampSetChatInputEnabled(true)
        end
    end)
end

local AI_FIELDS = { url = "aiUrl", key = "aiKey", model = "aiModel", prompt = "aiPrompt" }
function AI.cmdSet(p)
    local k, v = (p or ""):match("^(%S+)%s*(.*)$")
    local f = k and AI_FIELDS[lower1251(k)]
    v = trim(v or "")
    if not f or v == "" then
        fmsg("/aiset url|key|model|prompt значение. Сейчас: ключ " .. (trim(cfg.aiKey) ~= "" and "задан" or "не задан") ..
            ", модель " .. cfg.aiModel .. ". Проверка: /ai ID")
        return
    end
    cfg[f] = v:gsub("[\r\n]+", " ")
    saveCfg()
    fmsg("ИИ: " .. k .. " сохранено.")
end

local function uiReports()
    if #reports == 0 then
        fmsg("Репортов пока нет.")
        return
    end
    local t = {}
    for i, r in ipairs(reports) do
        t[i] = string.format("{FFFF00}[%s] {FFFFFF}%s: {A9A9A9}%s", r.id, r.name, r.text)
    end
    uiShow(D_RLIST, "FH | Последние репорты", table.concat(t, "\n"), "Ответить", "Закрыть", 2)
end

local D_RTPL = 4147
local function findReport(id)
    for _, r in ipairs(reports) do if r.id == id then return r end end
end

local function uiTemplatesFor(r)
    local t = { "{33CC33}Написать свой ответ" }
    for _, x in ipairs(templates) do t[#t + 1] = "{FFFFFF}" .. x end
    uiShow(D_RTPL, "Ответ: " .. r.name .. "[" .. r.id .. "]", table.concat(t, "\n"), "Отправить", "Назад", 2)
end

uiHandlers[D_RLIST] = function(button, list)
    if button == 0 then return end
    local r = reports[list + 1]
    if not r then return uiReports() end
    ui.replyId = r.id
    uiTemplatesFor(r)
end

uiHandlers[D_RTPL] = function(button, list)
    local r = ui.replyId and findReport(ui.replyId)
    if button == 0 or not r then return uiReports() end
    if list == 0 then
        uiShow(D_RREPLY, "Ответ игроку " .. r.name .. "[" .. r.id .. "]",
            "Жалоба: " .. r.text .. "\n\nВведите ответ (уйдёт через /pm):", "Отправить", "Назад", 1)
    elseif templates[list] then
        replyTo(r.id, templates[list])
    end
end

uiHandlers[D_RREPLY] = function(button, _, input)
    if button == 1 and ui.replyId and replyTo(ui.replyId, input) then return end
    uiReports()
end

local gw = { active = false, last = false, word = "", prize = "", stat = nil, amount = nil, t0 = 0 }
local GW_TAG = "[Раздача]"
local GW_IGNORE_NAMES = { Admin = true, Utka_News = true }

local PRIZE_TYPES = {
    { 7,  "bank", "банк", "деньги", "money", "руб" },
    { 1,  "lvl", "лвл", "уровень", "level" },
    { 3,  "mat", "мат" },
    { 6,  "exp", "опыт" },
    { 2,  "закон" },
    { 5,  "sim", "сим", "номер" },
    { 12, "box", "бокс" },
    { 13, "kung", "кунг" },
    { 14, "kick", "кик" },
}

local function parsePrize(spec)
    local low = lower1251(spec)
    local word, rest = low:match("^(%S+)%s*(.*)$")
    if not word then return nil end
    local stat
    local raw = word:match("^#(%d+)$")
    if raw then stat = tonumber(raw)
    else
        for _, t in ipairs(PRIZE_TYPES) do
            for k = 2, #t do
                if word:find(t[k], 1, true) == 1 then stat = t[1] break end
            end
            if stat then break end
        end
    end
    local num = rest:match("^%d[%d%.,]*%d") or rest:match("^%d+")
    if not stat or not num then return nil end
    return stat, (num:gsub("[%.,]", ""))
end

local function gwFinish(name, id)
    gw.active = false
    local isLast = gw.last
    gw.last = false
    local sec = math.max(1, math.floor(os.clock() - gw.t0 + 0.5))
    local lines = { string.format("/aad %s Победитель - %s! Время: %d сек.", GW_TAG, name, sec) }
    if gw.stat then
        lines[#lines + 1] = string.format("/pm %s Поздравляю, вы первый! Приз сейчас будет выдан.", id)
        lines[#lines + 1] = string.format("/setstat %s %d %s", id, gw.stat, gw.amount)
        lines[#lines + 1] = string.format("/pm %s Приз выдан, приятной игры!", id)
    else
        fmsg(string.format("{FFFF00}Выдайте приз вручную: %s [%s] -> %s", name, id, gw.prize))
        lines[#lines + 1] = string.format("/pm %s Поздравляю, вы первый! Приз выдам в ближайшее время.", id)
    end
    if isLast then lines[#lines + 1] = "/aad " .. GW_TAG .. " Раздача завершена, спасибо всем за участие!" end
    sendSeq(lines, SEND_GAP, nil, SEND_GAP)
end

local function gwParse(param)
    local word, prize = (param or ""):match("^(.-)%s*|%s*(.+)$")
    if not word then return nil end
    word, prize = trim(word), trim(prize)
    if word == "" or prize == "" then return nil end
    return word, prize
end

local function gwStart(param, isLast)
    local word, prize = gwParse(param)
    if not word then
        fmsg("Открой раздел «Мероприятия» и укажи слово и приз.")
        return
    end
    gw.word, gw.prize, gw.last = lower1251(word), prize, isLast
    gw.stat, gw.amount = parsePrize(prize)
    gw.t0 = os.clock()
    gw.runId = (gw.runId or 0) + 1
    local runId = gw.runId
    gw.active = true
    local head = isLast and "ФИНАЛ! " or ""
    local queued = sendSeq({
        string.format("/aad %s %sПриз: %s", GW_TAG, head, prize),
        string.format("/aad %s Кто первым отправит в /rep слово «%s» - тот победил!", GW_TAG, word),
    }, SEND_GAP, function(success)
        if not success and gw.runId == runId then
            gw.active = false
            gw.last = false
            fmsg("Giveaway announcement failed; the giveaway was stopped.")
        end
    end)
    if not queued then
        gw.active = false
        gw.last = false
        fmsg("Could not queue giveaway announcement.")
        return false
    end
    if gw.stat then
        fmsg(string.format("Раздача запущена. Слово: {FFFF00}%s{FFFFFF}. Приз выдастся сам (стата %d, кол-во %s).", word, gw.stat, gw.amount))
    else
        fmsg(string.format("Раздача запущена. Слово: {FFFF00}%s{FFFFFF}. Тип приза не распознан - выдавать придётся вручную.", word))
    end
end

uiHandlers[D_GWSTART] = function(button, _, input)
    if button == 1 then gwStart(input, false) end
end

local D_Z = 4148
local CLAIM_COUNT = 3

local CLAIMS = {
    { "ao", "aad otbor" }, { "oo", "o otbor" }, { "am", "aad mp" }, { "ar", "aad razdacha" },
    { "sp", "spawn" }, { "on", "o nabor" },
}

local function claim(text, count)
    text = trim(text or "")
    if text == "" then return end
    count = math.max(1, math.min(5, tonumber(count) or CLAIM_COUNT))
    local lines = {}
    for i = 1, count do lines[i] = "/a z " .. text end
    sendSeq(lines, SEND_GAP)
end

local function uiClaims()
    local t = {}
    for i, c in ipairs(CLAIMS) do t[i] = string.format("{FFFF00}z %s {A9A9A9}(/z %s)", c[2], c[1]) end
    uiShow(D_Z, "FH | Занять", table.concat(t, "\n"), "Занять", "Закрыть", 2)
end

uiHandlers[D_Z] = function(button, list)
    if button == 0 then return end
    local c = CLAIMS[list + 1]
    if c then claim(c[2]) end
end

local D_EV, D_FR, D_FRACT, D_NOTES, D_NOTE, D_NOTEADD = 4140, 4141, 4142, 4144, 4145, 4146
local D_EVPRIZE = 4149

local EVENTS = {
    { "svet", "Светофор", "Бежим к финишу на «Зелёный» и замираем на «Красный».", "Кто двинулся на красный - вылетает. Побеждает первый на финише." },
    { "poliv", "Поливалка", "Нужно удержаться на крыше, пока вас поливают из БТР.", "Оружие и толчки запрещены. Побеждает последний оставшийся." },
    { "derbi", "Дерби", "Садимся в машины и таранитесь на арене.", "Побеждает тот, чья машина осталась на ходу последней." },
    { "pryat", "Прятки", "Прячьтесь от ведущего где угодно на локации.", "По команде можно пользоваться масками и анимациями." },
    { "parkur", "Паркур", "Кто быстрее всех доберётся до вершины паркур-зоны?", "Без оружия, помех другим и багов." },
    { "rulet", "Русская рулетка", "Встаём в строй и по очереди пытаем удачу.", "Строй не нарушать, оружие и анимации не использовать." },
    { "kovsh", "Гонки от Ковша", "Игроки на квадроциклах уворачиваются от Гелика с ковшом.", "Баги, ремонт машин и сторонний софт запрещены. Выживает последний." },
    { "myaso", "Мясорубка", "Бегаем по локации и уходим от бензопилы ведущего.", "Без оружия, брони и масок. Побеждает последний выживший." },
    { "dogon", "Догонялки", "Ведущий гонится за игроками.", "Кого ударили кулаком - тот выбыл. Анимации и баги запрещены." },
    { "car", "Царь горы", "Заберитесь на вершину горы из объектов и держитесь.", "Только кулаки, без оружия и масок. Побеждает тот, кто остался наверху." },
    { "parash", "Прыжки с парашютом", "Все получают парашюты и приземляются на метку ведущего.", "Промазал или разбился - выбыл. Важна точность." },
    { "digl", "Король Дигла", "Каждому выдаётся Deagle.", "Нужно убрать всех соперников. Побеждает последний живой." },
    { "sultan", "Увернись от Султана", "Игроки в строю, ведущий едет на машине.", "Кого задели - тот выбыл. Нужно вовремя подпрыгнуть." },
    { "paint", "Пейнтбол", "Каждый сам за себя, считаются убийства.", "Побеждает тот, у кого в конце больше фрагментов." },
    { "krug", "Круг Смерти", "Игроки встают кругом, ведущий выдаёт Deagle с одним патроном.", "Задача - выстрелить в оппонента." },
    { "infern", "Догони Инфернус", "Найдите на карте ЧЁРНЫЙ INFERNUS ведущего и передайте ему 1 рубль: /pay {id} 1.", "Читы и помехи запрещены. Побеждает первый, кто передал." },
}

local function eventByKey(key)
    key = lower1251(key or "")
    for i, e in ipairs(EVENTS) do if e[1] == key then return e, i end end
end

local function announceEvent(e, arg)
    arg = trim(arg or "")
    local needId = false
    for k = 3, #e do if e[k]:find("{id}", 1, true) then needId = true end end
    local id, prize = nil, arg
    if needId then
        local a, b = arg:match("^(%d+)%s*(.*)$")
        if a then id, prize = a, b else id, prize = watchedId, arg end
        if not id then fmsg("Нужен ID ведущего: /ev " .. e[1] .. " ID [приз]") return end
    end
    prize = trim(prize or "")
    local lines = {
        string.format("/aad [МП] Внимание, игроки! Скоро стартует мероприятие «%s».", e[2]),
    }
    for k = 3, #e do
        lines[#lines + 1] = "/aad [МП] " .. e[k]:gsub("{id}", id or "")
    end
    if prize ~= "" then lines[#lines + 1] = "/aad [МП] Приз победителю: " .. prize .. "." end
    lines[#lines + 1] = "/aad [МП] Участие свободное для всех. Ждите открытия телепорта."
    lines[#lines + 1] = "/aad [МП] Нарушители правил МП будут удалены без права на приз."
    sendSeq(lines, SEND_GAP, cfg.automp and function(success) if success then armAutoMp() end end or nil)
end


function FH_CTRL.announceMpWinner(name, prize)
    name = trim(tostring(name or ""))
    prize = trim(tostring(prize or "")):gsub("[%c]", " "):gsub("%s+", " ")
    if not name:match("^[%w_]+$") or #name > 24 then
        fmsg("Укажи ник победителя: латиница, цифры и _.")
        return false
    end
    prize = prize:sub(1, 80)
    local lines = { string.format("/aad [МП] Победитель: %s! Поздравляем!", name) }
    if prize ~= "" then lines[#lines + 1] = "/aad [МП] Приз победителю: " .. prize .. "." end
    return sendSeq(lines, SEND_GAP, function(success)
        if success then
            FH_CTRL.record("Мероприятия", "Объявлен победитель МП: " .. name)
        else
            fmsg("[FH] Winner announcement could not be sent.")
        end
    end)
end

function FH_CTRL.announceCustomMp(text)
    text = trim(tostring(text or "")):gsub("[%c]", " "):gsub("%s+", " ")
    if text == "" then
        fmsg(fromUi("Введи текст объявления МП."))
        return false
    end

    local lines = {}
    for part in (text .. ";;"):gmatch("(.-);;") do
        part = trim(part)
        if part ~= "" then
            local command = "/aad [МП] " .. part
            if #toGame(command) > MAX_CHAT_LEN then
                fmsg(fromUi("Одна из строк слишком длинная для чата. Раздели текст на более короткие строки через ;;."))
                return false
            end
            lines[#lines + 1] = command
            if #lines > 5 then
                fmsg(fromUi("За одно нажатие можно отправить не больше пяти строк МП."))
                return false
            end
        end
    end

    if #lines == 0 then
        fmsg(fromUi("Введи текст объявления МП."))
        return false
    end

    return sendSeq(lines, SEND_GAP, function(success, sent, total)
        if success then
            FH_CTRL.record("Мероприятия", "Отправлен собственный текст МП (" .. tostring(sent) .. " строк)")
            fmsg(fromUi("Текст МП отправлен."))
        else
            fmsg(fromUi("Не удалось отправить текст МП: " .. tostring(sent) .. "/" .. tostring(total) .. " строк."))
        end
    end)
end

local function uiEvents()
    local t = {}
    for i, e in ipairs(EVENTS) do t[i] = string.format("{FFFFFF}%s {A9A9A9}(/ev %s)", e[2], e[1]) end
    uiShow(D_EV, "FH | Мероприятия", table.concat(t, "\n"), "Объявить", "Закрыть", 2)
end

uiHandlers[D_EV] = function(button, list)
    if button == 0 then return end
    local e = EVENTS[list + 1]
    if not e then return end
    ui.evPick = e
    uiShow(D_EVPRIZE, "FH | Приз для МП «" .. e[2] .. "»",
        "{FFFFFF}Введите приз (можно оставить пустым).\n" ..
        (e[1] == "infern" and "{FFCC00}Для этого МП: ID ведущего, затем приз. Пример: 55 5кк\n" or "{A9A9A9}Пример: 5кк"),
        "Объявить", "Назад", 1)
end

uiHandlers[D_EVPRIZE] = function(button, _, input)
    local e = ui.evPick
    ui.evPick = nil
    if button == 0 or not e then return uiEvents() end
    announceEvent(e, input or "")
end

local FRACTIONS = {
    { "rus", "Русская мафия", 14, "mafia" }, { "jap", "Японская мафия", 6, "mafia" }, { "ita", "Итальянская мафия", 5, "mafia" },
    { "fun", "Похоронное бюро", 23, "mafia" }, { "out", "Outlaws MC", 28, "mafia" },
    { "rif", "Rifa Gang", 18, "gang" }, { "bal", "Ballas Gang", 12, "gang" }, { "azt", "Aztec Gang", 17, "gang" },
    { "gro", "Grove Street", 15, "gang" }, { "vag", "LS Vagos", 13, "gang" },
    { "arm", "Армия ЛС", 3, "gov" }, { "hos", "Больница ЛС", 4, "gov" }, { "mer", "Мэрия", 7, "gov" },
    { "rad", "Радиоцентр", 16, "gov" }, { "swt", "S.W.A.T", 25, "gov" }, { "gov", "Правительство", 26, "gov" },
    { "lsp", "LSPD", 1, "gov" }, { "fbi", "FBI", 2, "gov" }, { "rcp", "RCPD", 27, "gov" }, { "sud", "Верховный суд", 29, "gov" },
}
local RULES_BY_KIND = { mafia = "правил бизваров", gang = "правил каптов", gov = "общих правил лидеров" }

local function fractionByKey(key)
    key = lower1251(key or "")
    for _, f in ipairs(FRACTIONS) do if f[1] == key then return f end end
end

local function recruit(f)
    sendSeq({
        "/o [Набор] Внимание! Открыт набор в «" .. f[2] .. "».",
        "/o [Набор] Подайте заявку через /rep +.",
    }, 2500)
end

local function tryoutAad(f)
    sendSeq({
        "/aad [Отбор] Внимание! Проходит отбор на пост лидера: " .. f[2] .. ".",
        "/aad [Отбор] Требования: возраст 13+, связь ВК, знание " .. RULES_BY_KIND[f[4]] .. ".",
        "/aad [Отбор] Ждите открытия телепорта.",
    }, SEND_GAP, function(success)
        if not success then return end
        if cfg.automp then armAutoMp() else sampSetChatInputText("/mp ") sampSetChatInputEnabled(true) end
    end)
end

local function tryoutO(f)
    sendSeq({
        "/o [Отбор] Идёт отбор на пост лидера: " .. f[2] .. ".",
        "/o [Отбор] Нужно: 13+, связь ВК, знание " .. RULES_BY_KIND[f[4]] .. ".",
        "/o [Отбор] Желающие - пишите /gomp.",
    }, 2500, function(success)
        if not success then return end
        if cfg.automp then armAutoMp() else sampSetChatInputText("/mp ") sampSetChatInputEnabled(true) end
    end)
end

local function tempLeader(f)
    local cmd = "/templeader " .. f[3]
    if not safeSend(cmd) then fmsg(fromUi("Не удалось отправить команду назначения лидера.")) end
end

local function uiFractions()
    local t = {}
    for i, f in ipairs(FRACTIONS) do t[i] = string.format("{FFFFFF}%s {A9A9A9}(%s)", f[2], f[1]) end
    uiShow(D_FR, "FH | Фракции", table.concat(t, "\n"), "Выбрать", "Закрыть", 2)
end

uiHandlers[D_FR] = function(button, list)
    if button == 0 then return end
    local f = FRACTIONS[list + 1]
    if not f then return uiFractions() end
    ui.fr = list + 1
    uiShow(D_FRACT, f[2],
        "Набор (в общий чат /o)\nОтбор на лидера (/aad)\nОтбор на лидера (общий чат /o)\nВзять временную лидерку себе\nНазад",
        "Выбрать", "Закрыть", 2)
end

uiHandlers[D_FRACT] = function(button, list)
    if button == 0 then return end
    local f = FRACTIONS[ui.fr or 0]
    if not f then return uiFractions() end
    if list == 0 then recruit(f)
    elseif list == 1 then tryoutAad(f)
    elseif list == 2 then tryoutO(f)
    elseif list == 3 then tempLeader(f)
    else uiFractions() end
end

local notes = {}
local NOTE_MAX, NOTE_LINES = 40, 30
local notesFile

local function notesPath()
    if not notesFile then
        local dir = getWorkingDirectory() .. "/config"
        pcall(createDirectory, dir)
        notesFile = dir .. "/FilippHelper_notes.txt"
    end
    return notesFile
end

local function saveNotes()
    local rows = {}
    for _, note in ipairs(notes) do
        rows[#rows + 1] = "[" .. note.title .. "]"
        for _, line in ipairs(note.lines) do
            rows[#rows + 1] = "> " .. line
        end
    end
    local data = #rows > 0 and (table.concat(rows, "\r\n") .. "\r\n") or ""
    local ok, err = FH_CTRL.writeAtomic(notesPath(), data, true)
    if not ok then
        fmsg(fromUi("Не удалось безопасно сохранить заметки: ") .. tostring(err))
        return false
    end
    return true
end



local function loadNotes()
    local ok, err = pcall(function()
        local f = FH_CTRL.openWithBackup(notesPath())
        if not f then return end
        local cur
        for line in f:lines() do
            line = line:gsub("\r$", "")
            local t = line:match("^%[(.+)%]$")
            if t then
                if #notes < NOTE_MAX then cur = { title = t:sub(1, 40), lines = {} } notes[#notes + 1] = cur else cur = nil end
            elseif cur and line:sub(1, 2) == "> " and #cur.lines < NOTE_LINES then
                cur.lines[#cur.lines + 1] = line:sub(3)
            end
        end
        f:close()
    end)
    if not ok then print("[FH] notes load error: " .. tostring(err)) end
end

pcall(loadNotes)

local function findNote(title)
    title = lower1251(trim(title or ""))
    for i, n in ipairs(notes) do if lower1251(n.title) == title then return n, i end end
end

local function noteAdd(title, text)
    title = trim(title:gsub("[%[%]]", ""))
    if title == "" or #title > 40 then return false, "Название: до 40 символов." end
    local n = findNote(title)
    local created = n == nil
    if not n then
        if #notes >= NOTE_MAX then return false, "Лимит заметок: " .. NOTE_MAX end
        n = { title = title, lines = {} }
        notes[#notes + 1] = n
    end
    local added = 0
    for piece in (text .. ";;"):gmatch("(.-);;") do
        piece = trim(piece)
        if piece ~= "" and #n.lines < NOTE_LINES then n.lines[#n.lines + 1] = piece added = added + 1 end
    end
    if added == 0 then
        if created and #n.lines == 0 then table.remove(notes, #notes) end
        return false, "Пустой текст, ничего не добавлено."
    end
    saveNotes()
    return true, string.format("Заметка «%s»: добавлено строк %d (всего %d).", n.title, added, #n.lines)
end

local function uiNotes()
    local t = { "{33CC33}[+] Новая заметка" }
    for _, n in ipairs(notes) do t[#t + 1] = string.format("{FFFFFF}%s {A9A9A9}- строк: %d", n.title, #n.lines) end
    uiShow(D_NOTES, "FH | Шпаргалки", table.concat(t, "\n"), "Открыть", "Закрыть", 2)
end

uiHandlers[D_NOTES] = function(button, list)
    if button == 0 then return end
    if list == 0 then
        uiShow(D_NOTEADD, "Новая заметка",
            "Формат: название | текст\nНесколько строк разделяйте {FFFF00};;\n{A9A9A9}Пример: Нормы | Будни - 1 час ;; Выходные - 1.5 часа",
            "Сохранить", "Назад", 1)
    else
        local n = notes[list]
        if not n then return uiNotes() end
        ui.note = list
        uiShow(D_NOTE, n.title, table.concat(n.lines, "\n"), "Назад", "Удалить", 0)
    end
end

uiHandlers[D_NOTEADD] = function(button, _, input)
    if button == 0 then return uiNotes() end
    local title, text = input:match("^(.-)%s*|%s*(.+)$")
    if not title then fmsg("Формат: название | текст") return uiNotes() end
    local _, msg = noteAdd(title, text)
    fmsg(msg)
    uiNotes()
end

uiHandlers[D_NOTE] = function(button)
    if button == 0 and ui.note and notes[ui.note] then
        fmsg("Заметка «" .. notes[ui.note].title .. "» удалена.")
        table.remove(notes, ui.note)
        saveNotes()
    end
    uiNotes()
end

local ALIASES = {
    { "jj", "jail", "idin" }, { "mut", "mute", "idin" }, { "ww", "warn", "idin" }, { "bb", "ban", "args" },
    { "uw", "unwarn", "args" }, { "uj", "unjail", "args" }, { "unm", "unmute", "args" }, { "ub", "unban", "args" },
    { "ib", "iban", "args" }, { "ip", "pgetip", "args" }, { "bip", "banip", "args" },
    { "ofl", "offleader", "args" }, { "mkl", "makeleader", "args" },
    { "fuel", "fuelcars", "none" }, { "fc", "fuelcars", "none" }, { "spc", "spawncars", "none" }, { "gh", "ghetto", "none" }, { "gzc", "gzcolor", "args" },
    { "wh", "warehouse", "optargs" }, { "gs", "getstats", "idopt" }, { "inv", "checkinv", "idopt" },
    { "bp", "setbizprod", "args" },
}

local function regAlias(reg, a)
    local short, full, mode = a[1], a[2], a[3]
    reg(short, function(p)
        if mode == "none" then safeSend("/" .. full) return end
        if mode == "optargs" then safeSend(p == "" and ("/" .. full) or ("/" .. full .. " " .. p)) return end
        if mode == "idin" or mode == "idopt" then
            local id = p:match("^(%d+)") or watchedId
            if not id then fmsg("Укажите ID: /" .. short .. " ID") return end
            if mode == "idin" then
                sampSetChatInputText(string.format("/%s %s ", full, id)) sampSetChatInputEnabled(true)
            else safeSend(string.format("/%s %s", full, id)) end
            return
        end
        if p == "" then fmsg("Укажите параметры: /" .. short .. " ...") return end
        safeSend("/" .. full .. " " .. p)
    end)
end

local function cmdAr(id)
    if not id then fmsg("Использование: /ar ID") return end
    local text
    local name = "ID " .. id
    for _, r in ipairs(reports) do
        if r.id == id then text = r.text name = r.name .. "[" .. id .. "]" break end
    end
    sendSeq({
        string.format("/pm %s Здравствуйте, ваша жалоба принята, передаю её администрации.", id),
        "/a Коллеги, отвечаем на репорт!",
        string.format("/a %s | Жалоба: %s", name, text or "текст не найден, смотрите /report"),
    }, SEND_GAP)
end

local D_RULES = 4150

local D_CHK, D_CHKRES = 4151, 4152
local ROLES = {
    { "io", "ИО", "И.О. Основателя" }, { "zo", "ЗО", "Заместитель Основателя" }, { "po", "ПО", "Помощник Основателя" },
    { "ks", "КС", "Куратор сервера" }, { "zks", "ЗКС", "Заместитель Куратора сервера" },
    { "ga", "ГА", "Главный администратор" }, { "zga", "ЗГА", "Заместитель Главного администратора" },
    { "gsg", "ГС госс", "Главный следящий за госс. структурами" }, { "gsgh", "ГС гетто", "Главный следящий за гетто" },
    { "gsm", "ГС мафии", "Главный следящий за мафиями" },
    { "zgsg", "ЗГС госс", "Заместитель Главного следящего за госс. структурами" },
    { "zgsgh", "ЗГС гетто", "Заместитель Главного следящего за гетто" },
    { "zgsm", "ЗГС мафии", "Заместитель Главного следящего за мафиями" },
    { "pgsg", "ПГС госс", "Помощник Главного следящего за госс. структурами" },
    { "pgsgh", "ПГС гетто", "Помощник Главного следящего за гетто" },
    { "pgsm", "ПГС мафии", "Помощник Главного следящего за мафиями" },
}

local CHK_PRESETS = {
    { "Руководство", { "io", "zo", "po", "ks", "zks" } },
    { "Следящие", { "gsg", "gsgh", "gsm", "zgsg", "zgsgh", "zgsm", "pgsg", "pgsgh", "pgsm" } },
    { "ГА и ЗГА", { "ga", "zga" } },
    { "Главные следящие", { "gsg", "gsgh", "gsm" } },
    { "ЗГС", { "zgsg", "zgsgh", "zgsm" } },
    { "ПГС", { "pgsg", "pgsgh", "pgsm" } },
    { "Все", { "io", "zo", "po", "ks", "zks", "ga", "zga", "gsg", "gsgh", "gsm", "zgsg", "zgsgh", "zgsm", "pgsg", "pgsgh", "pgsm" } },
}

local CHK = { active = false, list = {}, seen = {}, word = "1", t0 = 0, total = 0, secs = 0, thread = nil, token = 0 }

local function chkNames(keys)
    local out = {}
    for _, k in ipairs(keys) do
        for _, r in ipairs(ROLES) do if r[1] == k then out[#out + 1] = r[3] end end
    end
    return out
end

local function chkLines(sel, word, secs)
    word = trim(word or "")
    if word == "" then word = "1" end
    secs = tonumber(secs) or 0
    local answer = (word == "1") and "цифру 1" or ("слово «" .. word .. "»")
    local tail = secs > 0 and (" Время: " .. math.floor(secs) .. " сек.") or ""
    local lines = { "/a Проверка активности администрации!" }
    if sel and #sel > 0 then

        local function clen(x)
            if #"я" == 2 then return #x - select(2, x:gsub("[\128-\191]", "")) end
            return #x
        end
        local cur, first = {}, true
        local function flush(last)
            if #cur == 0 then return end
            lines[#lines + 1] = "/a " .. (first and "Отзываются: " or "") .. table.concat(cur, ", ") .. (last and "." or ",")
            first, cur = false, {}
        end
        local used = 0
        for _, name in ipairs(sel) do
            if #cur > 0 and used + 2 + clen(name) > 95 then flush(false) used = 0 end
            used = used + (#cur > 0 and 2 or 0) + clen(name)
            cur[#cur + 1] = name
        end
        flush(true)
        lines[#lines + 1] = "/a Поставьте свой тег и напишите в /a " .. answer .. "." .. tail
    else
        lines[#lines + 1] = "/a Главные и заместители главных следящих - поставьте свой тег."
        lines[#lines + 1] = "/a Подтвердите присутствие: напишите в /a " .. answer .. "." .. tail
    end
    return lines, word, secs
end

local function chkResultText()
    local t = { string.format("{FFFFFF}Отметились: {33CC33}%d", #CHK.list) }
    t[#t + 1] = "{A9A9A9}Ответ: " .. CHK.word .. ((CHK and CHK.active) and "   (проверка идёт)" or "   (проверка закончена)")
    t[#t + 1] = ""
    if #CHK.list == 0 then t[#t + 1] = "{A9A9A9}Пока никто не ответил." end
    for i, e in ipairs(CHK.list) do
        t[#t + 1] = string.format("{FFFFFF}%d. %s{A9A9A9}%s  - через %d сек.", i, e.name, e.id and ("[" .. e.id .. "]") or "", e.sec)
    end
    return table.concat(t, "\n")
end

local function chkShow()
    uiShow(D_CHKRES, "FH | Итог проверки активности", chkResultText(), "Закрыть", "", 0)
end
uiHandlers[D_CHKRES] = function() end

local function chkEnd(announce)
    if not CHK.active then fmsg("Проверка не запущена.") return end
    CHK.active = false
    CHK.token = CHK.token + 1
    if CHK.thread then pcall(function() CHK.thread:terminate() end) CHK.thread = nil end
    fmsg(string.format("Проверка закончена. Отметились: %d (список: /chkres).", #CHK.list))
    if announce then safeSend(string.format("/a Проверка активности завершена. Отметились: %d.", #CHK.list)) end
end

local function chkCollect(text)
    if not CHK.active then return end
    local clean = text:gsub("{%x%x%x%x%x%x%x%x}", ""):gsub("{%x%x%x%x%x%x}", ""):gsub("%c", "")
    local name, id, msg = clean:match("([%w_%.]+)%[(%d+)%]%s*:%s*(.-)%s*$")
    if not name then name, msg = clean:match("([%w_%.]+)%s*:%s*(.-)%s*$") end
    if not name or lower1251(msg) ~= lower1251(CHK.word) then return end
    if CHK.seen[name] then return end
    CHK.seen[name] = true
    CHK.list[#CHK.list + 1] = { name = name, id = id, sec = math.floor(os.clock() - CHK.t0) }
end

local function sayA1(sel, opts)
    opts = opts or {}
    local lines, word, secs = chkLines(sel, opts.word, opts.seconds)
    CHK.active, CHK.list, CHK.seen, CHK.word, CHK.secs = false, {}, {}, word, secs
    if CHK.thread then pcall(function() CHK.thread:terminate() end) CHK.thread = nil end
    CHK.token = CHK.token + 1
    local my = CHK.token
    sendSeq(lines, SEND_GAP, function(success)
        if CHK.token ~= my then return end
        if not success then
            CHK.active = false
            fmsg("[FH] Activity check announcement failed; check the game chat.")
            return
        end
        CHK.active, CHK.t0 = true, os.clock()
        if secs > 0 then
            local timerThread = createThread("Activity check timer", function()
                wait(secs * 1000)
                if CHK.token == my and CHK.active then
                    pcall(function() chkEnd(false) chkShow() end)
                end
            end)
            CHK.thread = timerThread
            if not timerThread then
                CHK.active = false
                fmsg("Could not start activity-check timer.")
            end
        end
    end)
end

local function roleByToken(tok)
    tok = lower1251(tok):gsub("[%s,]", "")
    for _, r in ipairs(ROLES) do
        if r[1] == tok or lower1251(r[2]):gsub("%s", "") == tok then return r[3] end
    end
end

local function sayA1Args(p)
    local sel, bad, opts = {}, {}, {}
    for tok in (p or ""):gmatch("[^%s,]+") do
        local secs = tok:match("^t=(%d+)$")
        local word = tok:match("^w=(.+)$")
        if secs then opts.seconds = tonumber(secs)
        elseif word then opts.word = word
        else
            local r = roleByToken(tok)
            if r then sel[#sel + 1] = r else bad[#bad + 1] = tok end
        end
    end
    if #bad > 0 then
        local keys = {}
        for _, r in ipairs(ROLES) do keys[#keys + 1] = r[1] end
        fmsg("Не знаю: " .. table.concat(bad, ", ") .. ". Ключи: " .. table.concat(keys, " ") .. " | t=60 w=слово")
        return
    end
    sayA1(sel, opts)
end

local function uiChk()
    local t = { "{33CC33}Общая проверка (без должностей)" }
    for _, p in ipairs(CHK_PRESETS) do t[#t + 1] = "{66CCFF}Набор: {FFFFFF}" .. p[1] end
    for _, r in ipairs(ROLES) do t[#t + 1] = "{FFFFFF}" .. r[2] end
    uiShow(D_CHK, "FH | Проверка активности", table.concat(t, "\n"), "Проверить", "Закрыть", 2)
end

uiHandlers[D_CHK] = function(button, list)
    if button == 0 then return end
    if list == 0 then sayA1(nil) return end
    local p = CHK_PRESETS[list]
    if p then sayA1(chkNames(p[2])) return end
    local r = ROLES[list - #CHK_PRESETS]
    sayA1(r and { r[3] } or nil)
end

local function sayRules()
    sendSeq({
        "Норма онлайна лидера: в будни 1 час, в выходные 1 час 30 минут.",
        "Не отыграли норму - получаете выговор.",
        "3/3 выговоров - снятие с поста лидера и ЧСЛ.",
        "Час пик в будни: с 17:00 до 20:00.",
        "Час пик в выходные: с 16:00 до 19:00.",
        "Отсутствие в час пик тоже карается выговором.",
        "Вопросы - к следящим вашей структуры.",
    }, 3500)
end

local function sayInfo()
    sendSeq({
        "/aad [INFO] Уважаемые игроки, администрация всегда на связи!",
        "/aad [INFO] Нашли баг или нарушение - пишите в /rep.",
        "/aad [INFO] Формулируйте вопрос или жалобу коротко и понятно.",
        "/aad [INFO] За флуд, оффтоп и оскорбления в репорте выдаётся наказание.",
        "/aad [INFO] Приятной игры!",
    }, SEND_GAP)
end

local function sayTimeInfo()
    sendSeq({
        "/aad [INFO] Игроки, напоминаем об акции за онлайн!",
        "/aad [INFO] Отыграйте час на сервере и получите приз.",
        "/aad [INFO] Награду можно получать до 5 раз в день.",
        "/aad [INFO] Проверить время и забрать приз: /rep time",
        "/aad [INFO] С уважением, администрация проекта.",
    }, SEND_GAP)
end

local function sayGwIntro(prize)
    prize = trim(prize or "")
    local lines = {
        "/aad [Раздача] Внимание, игроки! Сейчас пройдёт быстрая раздача призов.",
        "/aad [Раздача] Приготовьтесь писать кодовое слово в чат!",
    }
    if prize ~= "" then lines[#lines + 1] = "/aad [Раздача] Приз: " .. prize .. "." end
    sendSeq(lines, SEND_GAP)
end

local RULES_TEXT = {
    capt = {
        "FH | Правила каптов",
        "{66CCFF}Разрешено\n" ..
        "{FFFFFF}- слайды, полуслайды, +C, сбив переката\n" ..
        "- крыши, на которые попадают в 2 прыжка или по лестнице\n" ..
        "- слив вне квадрата после 5 минут капта\n" ..
        "- капт куском или обрезом, машины для баррикад\n\n" ..
        "{FF6666}Нельзя (1/3, спавн, джейл или варн)\n" ..
        "{FFFFFF}- убийство или запрет входа в квадрат до 5 минут\n" ..
        "- крыши выше 2 прыжков\n" ..
        "- заходить в интерьер в бою, СК в интерьере банды\n" ..
        "- обстрел респавна соперника\n" ..
        "- маска, броня, аптечки, наркотики в бою\n" ..
        "- чужой скин, если клист банды не совпадает со скином фракции\n\n" ..
        "{FF6666}Тяжёлые нарушения\n" ..
        "{FFFFFF}- ДНК, джетпак, дом на колёсах в квадрате: 1/3\n" ..
        "- антифраг (суицид, релог, подстав под госников): 1/3\n" ..
        "- отказ дать опру следящим или скрытие читов: варн и минус квадрат\n" ..
        "- багоюз Double Kill, стрельба по колёсам: 2/3\n" ..
        "- провокация на слив или СК у респавна: джейл 10 минут\n\n" ..
        "{FFCC00}Лидерам банд\n" ..
        "{FFFFFF}- в капте 1-3 ранги фракции или помеха третьей банды: 1/3 лидеру\n" ..
        "- капт респы любой банды: выговор, отмена капта, минус 3 квадрата\n" ..
        "- игнор капта или неприезд состава на забив: 1/3 лидеру",
    },
    biz = {
        "FH | Правила бизваров",
        "{66CCFF}Общее\n" ..
        "{FFFFFF}- забивать стрелу могут только лидер или заместитель, за 30+ минут через ВК\n" ..
        "- время стрел: с 12:00 до 22:00 по Москве, минимум 2 на 2\n" ..
        "- длительность 10 минут, нужна опра от лидера и зама, если нет следящих\n" ..
        "- 3/3 у мафии: фракция теряет 1 бизнес\n\n" ..
        "{FF6666}Нельзя (1/3)\n" ..
        "{FFFFFF}- крыши и горы, стрельба по машине при въезде врага\n" ..
        "- тянуть время вне квадрата, кататься в квадрате на машине дольше 10 секунд (1/3 и спавн)\n" ..
        "- чужой скин, помощь посторонних (мафии сразу 3/3)\n" ..
        "- АФК больше 30 секунд, вертолёт или личный транспорт, не впускать врага в квадрат\n" ..
        "- выход из квадрата, маска, броня, оружие кроме Desert Eagle, M4, Shotgun, Rifle\n" ..
        "- SK, DB, TK, слив или стрельба вне квадрата, игнор стрелы и следящих\n" ..
        "- антифраг: прыжок с моста или горы, суицид\n\n" ..
        "{FF6666}Тяжёлые нарушения\n" ..
        "{FFFFFF}- баги, сбив анимаций в бою: 2/3\n" ..
        "- стрельба с пассажирского сиденья: 1/3 и джейл 10 минут\n" ..
        "- стрела вне 12:00-22:00: остановка стрелы и выговор лидеру",
    },
}

local function showRules(kind)
    local r = RULES_TEXT[kind]
    if r then uiShow(D_RULES, r[1], r[2], "Закрыть", "", 0) end
end
uiHandlers[D_RULES] = function() end

local VOPROS = {
    { "Что такое ЧП?", "ЧП - час пик, обязательное время онлайна лидеров." },
    { "Какая норма онлайна у лидера в будни?", "В будни норма - 1 час." },
    { "Какая норма онлайна у лидера в выходные?", "В выходные норма - 1 час 30 минут." },
    { "Что обязан делать лидер фракции?", "Следить за фракцией, форумом и составом." },
    { "Что такое блат?", "Блат - выдача высокой должности без отчётов и обзвона." },
    { "Со скольки до скольки ЧП в будни?", "В будни ЧП с 17:00 до 20:00." },
    { "Со скольки до скольки ЧП в выходные?", "В выходные ЧП с 16:00 до 19:00." },
}

local function askVopros(p)
    local n = tonumber((p or ""):match("^%d+"))
    local v = n and VOPROS[n]
    if not v then fmsg("Использование: /vopros 1-" .. #VOPROS .. " (вопрос лидеру в чат, ответ покажу вам).") return end
    if not safeSend(v[1]) then
        fmsg(fromUi("Не удалось отправить ответ в чат."))
        return
    end
    fmsg("Ответ: " .. v[2])
end

local INFO = {
    a1 = sayA1, a1args = sayA1Args, chk = uiChk, chkres = chkShow, chkend = function() chkEnd(true) end, chkfin = function() chkEnd(false) end, rules = sayRules, inf = sayInfo, time = sayTimeInfo, intro = sayGwIntro,
    capt = function() showRules("capt") end, biz = function() showRules("biz") end, q = askVopros,
}
local vrThread
local vrToken = 0

local function stopVehicleTimer()
    if not vrThread then
        fmsg(fromUi("Таймер не запущен."))
        return false
    end
    vrToken = vrToken + 1
    local thread = vrThread
    vrThread = nil
    local ok, err = pcall(function() thread:terminate() end)
    if not ok then
        pcall(FH_CTRL.captureError, "Vehicle timer cancellation", err)
        fmsg(fromUi("Не удалось отменить таймер транспорта."))
        return false
    end
    fmsg(fromUi("Удаление транспорта отменено."))
    return true
end

local function dvTimer(spawn)
    if vrThread then fmsg("Таймер уже идёт. Для отмены нажми кнопку в разделе «Транспорт».") return end
    vrToken = vrToken + 1
    local timerToken = vrToken
    vrThread = createThread("Vehicle timer", function()
        local ok, err = pcall(function()
            if not safeSend("/a Через 15 секунд админ-транспорт будет удалён" .. (spawn and " и весь транспорт сервера возвращён на места!" or "!")) then error("vehicle warning dispatch failed") end
            wait(15000)
            if vrToken ~= timerToken then return end
            if not safeSend("/dvall") then error("vehicle delete dispatch failed") end
            if spawn then
                wait(1500)
                if vrToken ~= timerToken then return end
                if not safeSend("/spawncars") then error("vehicle spawn dispatch failed") end
            end
        end)
        if vrToken == timerToken then vrThread = nil end
        if not ok and vrToken == timerToken then
            pcall(FH_CTRL.captureError, "Vehicle timer", err)
            fmsg("Vehicle timer stopped because a command could not be sent.")
        end
    end)
    if not vrThread then
        fmsg("Could not start vehicle timer.")
        return false
    end
    return true
end
local function carsDo(kind)
    if kind == "spawn" then
        if not safeSend("/spawncars") then fmsg(fromUi("Не удалось отправить /spawncars.")) end
    elseif kind == "dv" then
        dvTimer(false)
    elseif kind == "fuel" then
        if not safeSend("/fuelcars") then fmsg(fromUi("Не удалось отправить /fuelcars.")) end
    elseif kind == "dvs" then
        dvTimer(true)
    end
end
local function infoDo(kind, arg) local f = INFO[kind] if f then f(arg) end end

local postedActions = {}
local postedHead, postedTail = 1, 0
local POSTED_MAX, POSTED_PER_TICK = 256, 16

local function post(fn)
    if type(fn) ~= "function" then return false end
    if postedTail - postedHead + 1 >= POSTED_MAX then
        print("[FH] gui action queue full; action skipped")
        return false
    end
    postedTail = postedTail + 1
    postedActions[postedTail] = fn
    return true
end

local function runPosted()
    local processed = 0
    while postedHead <= postedTail and processed < POSTED_PER_TICK do
        local fn = postedActions[postedHead]
        postedActions[postedHead] = nil
        postedHead = postedHead + 1
        processed = processed + 1
        local ok, err = pcall(fn)
        if not ok then pcall(FH_CTRL.captureError, "GUI action", err) end
    end
    if postedHead > postedTail then
        postedActions = {}
        postedHead, postedTail = 1, 0
    end
end

local guiState

local LD_GHETTO = {
    { key = "ballas", fractionKey = "bal", name = "Southside Ballas", color = "FF1493" },
    { key = "vagos", fractionKey = "vag", name = "LS Vagos", color = "FFD700" },
    { key = "grove", fractionKey = "gro", name = "Grove Street", color = "3FB950" },
    { key = "aztecas", fractionKey = "azt", name = "Varios Los Aztecas", color = "87CEEB" },
    { key = "rifa", fractionKey = "rif", name = "Rifa Gang", color = "4169E1" },
}
local LD_CATCOL = { mafia = "FF8C00", gov = "1E90FF", other = "8B949E" }
local LD_ORDER = { ghetto = 1, mafia = 2, gov = 3, other = 4 }

local function ldCat(fr)
    local low = lower1251(tostring(fr or ""))
    for _, g in ipairs(LD_GHETTO) do
        if low:find(g.key, 1, true) then return "ghetto" end
    end
    if low:find("афия", 1, true) or low:find("mafia", 1, true) or low:find("yakuza", 1, true) then return "mafia" end
    for _, faction in ipairs(FRACTIONS) do
        local factionName = lower1251(tostring(faction[2] or ""))
        if factionName ~= "" and low:find(factionName, 1, true) then
            if faction[4] == "gang" then return "ghetto" end
            if faction[4] == "mafia" or faction[4] == "gov" then return faction[4] end
        end
    end
    return "other"
end

local function ldGhettoMatches(fr, group)
    local low = lower1251(tostring(fr or ""))
    if low:find(group.key, 1, true) then return true end
    for _, faction in ipairs(FRACTIONS) do
        if faction[1] == group.fractionKey and faction[4] == "gang" then
            local factionName = lower1251(tostring(faction[2] or ""))
            if factionName ~= "" and low:find(factionName, 1, true) then return true end
        end
    end
    return false
end

local function ldHM(min)
    return string.format("%d:%02d", math.floor(min / 60), min % 60)
end

local function ldParse(text)
    local list = {}
    text = fromGame(tostring(text or "")):gsub("{%x%x%x%x%x%x}", ""):gsub("\r", "")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        line = trim(line:gsub("\t", " "))
        local fr, nick, rest = line:match("^Лидер%s+(.-):%s*([%w_%.%[%]]+)(.*)$")
        if not fr then
            fr, nick, rest = line:match("^(.-):%s*([%a][%w%.%[%]]*_[%w_%.%[%]]+)(.*)$")
        end
        if fr and nick and trim(fr) ~= "" then
            local h, m = (rest or ""):match("%[%s*(%d+)%D-(%d+)%D-%]")
            list[#list + 1] = { fr = trim(fr), nick = nick, min = h and (tonumber(h) * 60 + tonumber(m)) or nil }
        end
    end
    return list
end

local function ldDir()
    local dir = getWorkingDirectory() .. "/config"
    pcall(createDirectory, dir)
    return dir
end

function LD.capture(id, style, title, text)
    local list = ldParse(text)
    local body = fromGame(tostring(text or ""))
    if #list == 0 then
        local ttl = fromGame(tostring(title or ""))
        if not (ttl:find("идер", 1, true) or body:find("идер", 1, true)) then return false end
        LD.rawMiss[LD.expect] = body
    else
        LD.raw[LD.expect] = body
        if LD.expect == "all" then LD.all = list else LD.online = list end
    end
    LD.got = true
    local responseThread = createThread("Leaders dialog response", function()
        wait(200)
        pcall(sampSendDialogResponse, id, 0, 0, "")
    end)
    if not responseThread then pcall(sampSendDialogResponse, id, 0, 0, "") end
    return true
end

function LD.merge()
    local src = (#LD.all > 0) and LD.all or LD.online
    local on, seen, rows = {}, {}, {}
    for _, o in ipairs(LD.online) do on[o.nick:lower()] = o end
    for _, l in ipairs(src) do
        local o = on[l.nick:lower()]
        seen[l.nick:lower()] = true
        rows[#rows + 1] = { fr = l.fr, nick = l.nick, min = (o and o.min) or l.min or 0, online = o ~= nil, cat = ldCat(l.fr) }
    end
    for _, o in ipairs(LD.online) do
        if not seen[o.nick:lower()] then
            rows[#rows + 1] = { fr = o.fr, nick = o.nick, min = o.min or 0, online = true, cat = ldCat(o.fr) }
        end
    end
    table.sort(rows, function(a, b)
        local aOrder, bOrder = LD_ORDER[a.cat] or 99, LD_ORDER[b.cat] or 99
        if aOrder ~= bOrder then return aOrder < bOrder end
        if a.fr ~= b.fr then return a.fr < b.fr end
        return a.nick < b.nick
    end)
    LD.rows = rows
end

function LD.saveRaw()
    local rows = {}
    for _, key in ipairs({ "all", "online" }) do
        rows[#rows + 1] = "=== " .. (key == "all" and "/aleaders" or "/leaders") .. " ==="
        local text = LD.raw[key] or LD.rawMiss[key] or "(dialog did not arrive)"
        rows[#rows + 1] = tostring(text):gsub("\r?\n", "\r\n")
    end
    local path = ldDir() .. "/FilippHelper_leaders_raw.txt"
    local data = table.concat(rows, "\r\n") .. "\r\n"
    local ok, err = FH_CTRL.writeAtomic(path, data, true)
    if not ok then pcall(FH_CTRL.captureError, "Leader raw log save", err) end
    return ok
end



function LD.refresh()
    if LD.busy then return false end
    LD.requestOk = false
    LD.busy = true
    LD.status = "Запрашиваю /aleaders..."
    LD.raw, LD.rawMiss = {}, {}
    local refreshThread = createThread("Leaders refresh", function()
        local ok, err = pcall(function()
            local function ask(cmd, kind)
                LD.expect, LD.got = kind, false
                if not safeSend(cmd) then LD.expect = nil return false end
                local t0 = os.clock()
                while not LD.got and os.clock() - t0 < 5 do wait(100) end
                LD.expect = nil
                return LD.got
            end
            if not ask("/aleaders", "all") then error("No /aleaders response received") end
            LD.status = "Запрашиваю /leaders..."
            wait(2000)
            if not ask("/leaders", "online") then error("No /leaders response received") end
            LD.merge()
            LD.saveRaw()
        end)
        LD.busy, LD.expect = false, nil
        if not ok then
            LD.requestOk = false
            print("[FH] leaders error: " .. tostring(err))
            LD.status = "Ошибка, смотрите moonloader.log"
            return
        end
        LD.requestOk = true
        if #LD.rows == 0 then
            LD.status = "Лидеры не найдены (формат диалога не распознан)."
            fmsg("{FF6666}Не удалось разобрать диалоги. Сырой текст сохранён: {FFFFFF}moonloader/config/FilippHelper_leaders_raw.txt")
        else
            LD.status = string.format("Лидеров: %d (в сети: %d)", #LD.rows, #LD.online)
            fmsg("{66FF66}" .. LD.status .. ". Открой раздел «Лидеры» в панели.")
        end
    end)
    if not refreshThread then
        LD.busy, LD.expect = false, nil
        LD.status = "Could not start leaders refresh."
        fmsg(LD.status)
        return false
    end
    return true
end

function LD.report(scope)
    local out = { "[CENTER][SIZE=4][B][COLOR=#FFD700]ОНЛАЙН СТРУКТУР НА " .. os.date("%d.%m") .. "[/COLOR][/B][/SIZE][/CENTER]", "" }
    local function block(name, color, items, cat)
        out[#out + 1] = string.format("[COLOR=#%s][B]%s:[/B][/COLOR]", color, name)
        if #items == 0 then
            out[#out + 1] = "[COLOR=#C9D1D9]Лидер: отсутствует[/COLOR]"
        else
            for _, r in ipairs(items) do
                local threshold = LD.norm[cat]
                local status = threshold and (r.min >= threshold and "Выполнено" or "Не выполнено") or "Категория не распознана"
                out[#out + 1] = string.format("[COLOR=#C9D1D9]Лидер: %s | Онлайн: %s | %s[/COLOR]", r.nick, ldHM(r.min), status)
            end
        end
        out[#out + 1] = ""
    end
    if scope == "all" or scope == "ghetto" then
        for _, g in ipairs(LD_GHETTO) do
            local items = {}
            for _, r in ipairs(LD.rows) do
                if r.cat == "ghetto" and ldGhettoMatches(r.fr, g) then items[#items + 1] = r end
            end
            block(g.name, g.color, items, "ghetto")
        end
    end
    for _, cat in ipairs { "mafia", "gov", "other" } do
        if scope == "all" or scope == cat then
            local order, by = {}, {}
            for _, r in ipairs(LD.rows) do
                if r.cat == cat then
                    if not by[r.fr] then by[r.fr] = {} order[#order + 1] = r.fr end
                    by[r.fr][#by[r.fr] + 1] = r
                end
            end
            for _, fr in ipairs(order) do block(fr, LD_CATCOL[cat], by[fr], cat) end
        end
    end
    while out[#out] == "" do out[#out] = nil end
    return table.concat(out, "\n")
end

function LD.plain(scope)
    local out = {}
    local function add(name, items)
        if #items == 0 then
            out[#out + 1] = name .. ": отсутствует"
        else
            for _, r in ipairs(items) do out[#out + 1] = string.format("%s: %s | %s", name, r.nick, ldHM(r.min)) end
        end
    end
    if scope == "all" or scope == "ghetto" then
        for _, g in ipairs(LD_GHETTO) do
            local items = {}
            for _, r in ipairs(LD.rows) do
                if r.cat == "ghetto" and ldGhettoMatches(r.fr, g) then items[#items + 1] = r end
            end
            add(g.name, items)
        end
    end
    for _, cat in ipairs { "mafia", "gov", "other" } do
        if scope == "all" or scope == cat then
            local order, by = {}, {}
            for _, r in ipairs(LD.rows) do
                if r.cat == cat then
                    if not by[r.fr] then by[r.fr] = {} order[#order + 1] = r.fr end
                    by[r.fr][#by[r.fr] + 1] = r
                end
            end
            for _, fr in ipairs(order) do add(fr, by[fr]) end
        end
    end
    return table.concat(out, "\n")
end

function LD.build(scope, fmt)
    if scope == "lead" then return LD.lead() end
    if fmt == "struct" then return LD.struct(scope) end
    if fmt == "list" then return LD.plain(scope) end
    return LD.report(scope)
end

function LD.press(kind, nick)
    if kind == "off" then return "/offleader " .. nick end
end

function LD.saveReport(text)
    local path = ldDir() .. "/FilippHelper_norm.txt"
    local data = tostring(text or ""):gsub("\r?\n", "\r\n")
    local ok, err = FH_CTRL.writeAtomic(path, data .. "\r\n", true)
    if not ok then pcall(FH_CTRL.captureError, "Leader report save", err) end
    return ok and path or nil
end



function LD.saveNorm()
    local data = string.format("ghetto=%d\r\nmafia=%d\r\ngov=%d\r\n",
        tonumber(LD.norm.ghetto) or 120,
        tonumber(LD.norm.mafia) or 120,
        tonumber(LD.norm.gov) or 120)
    local ok, err = FH_CTRL.writeAtomic(ldDir() .. "/FilippHelper_norm_cfg.txt", data, true)
    if not ok then pcall(FH_CTRL.captureError, "Leader norms save", err) end
    return ok
end



function LD.loadNorm()
    local f = FH_CTRL.openWithBackup(ldDir() .. "/FilippHelper_norm_cfg.txt")
    if not f then return end
    for line in f:lines() do
        local k, v = line:match("^(%a+)=(%d+)")
        if k and LD.norm[k] then LD.norm[k] = math.min(1440, tonumber(v)) end
    end
    f:close()
end
pcall(LD.loadNorm)

function LD.cmdNorm(p)
    local scope, fmt = "all", "struct"
    for w in trim(p or ""):lower():gmatch("%S+") do
        if w == "list" or w == "struct" or w == "forum" then fmt = w
        elseif ({ ghetto = true, mafia = true, gov = true, other = true, all = true, lead = true })[w] then scope = w end
    end
    if #LD.rows == 0 and not (fmt == "struct" and #AD.list > 0) then fmsg("Список лидеров пуст. Сначала /ldrefresh.") return end
    local text = LD.build(scope, fmt)
    if scope == "lead" then text = nrOut(text) end
    local path = LD.saveReport(text)
    if path then fmsg("{66FF66}Норма сохранена в файл: {FFFFFF}" .. path)
    else fmsg("{FF6666}Не удалось сохранить файл нормы.") end
end

local IS_UTF8 = ("я"):byte(1) == 209
local function lowAny(s)
    s = tostring(s or ""):lower()
    if IS_UTF8 then return lower1251(s) end
    return (s:gsub("[\192-\223]", function(c) return string.char(c:byte() + 32) end))
end

AD = { list = {}, res = {}, expect = nil, cap = nil, busy = false, status = "", norm = 120, key = "онлайн", pageIdx = 14 }

local function validAdminNick(nick)
    return type(nick) == "string" and #nick <= 24 and nick:match("^[%w_%.%[%]]+$") ~= nil and nick:find("_", 1, true) ~= nil
end

function AD.parse(text)
    local out = {}
    text = tostring(text or ""):gsub("{%x%x%x%x%x%x}", ""):gsub("\r", "")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        line = trim(line:gsub("\t", " "))
        local nick, rest = line:match("^%d+%.%s*.-%s%-%s+([%a][%w%.%[%]]*_[%w_%.%[%]]+)(.*)$")
        if not nick then nick, rest = line:match("^.-%s%-%s+([%a][%w%.%[%]]*_[%w_%.%[%]]+)(.*)$") end
        if nick and validAdminNick(nick) and #out < 500 then
            rest = rest:gsub("^%s*|%s*", ""):gsub("^%s+I%s+", "")
            local role = rest:match("^(.-)%s*|") or rest
            role = role:match("^(.-)%s+I%s") or role
            role = trim(role:gsub("%s+%d+%.%d+.*$", ""):gsub("[%c|]", " ")):sub(1, 80)
            out[#out + 1] = { nick = nick, role = role }
        end
    end
    return out
end

function AD.save()
    local rows = {}
    for _, admin in ipairs(AD.list) do
        if validAdminNick(admin.nick) then
            rows[#rows + 1] = admin.nick .. "|" .. tostring(admin.role or ""):gsub("[%c|]", " "):sub(1, 80)
        end
    end
    local data = #rows > 0 and (table.concat(rows, "\r\n") .. "\r\n") or ""
    local ok, err = FH_CTRL.writeAtomic(ldDir() .. "/FilippHelper_admins.txt", data, true)
    if not ok then pcall(FH_CTRL.captureError, "Admin list save", err) end
    return ok
end



function AD.saveCfg()
    local data = "norm=" .. tostring(AD.norm) .. "\r\nkey=" .. tostring(AD.key or "") .. "\r\n"
    local ok, err = FH_CTRL.writeAtomic(ldDir() .. "/FilippHelper_adm_cfg.txt", data, true)
    if not ok then pcall(FH_CTRL.captureError, "Admin check settings save", err) end
    return ok
end



function AD.load()
    AD.list = {}
    local seen = {}
    local f = FH_CTRL.openWithBackup(ldDir() .. "/FilippHelper_admins.txt")
    if f then
        for line in f:lines() do
            local n, r = line:gsub("\r", ""):match("^([^|]+)|(.*)$")
            if validAdminNick(n) and not seen[n:lower()] and #AD.list < 500 then
                seen[n:lower()] = true
                AD.list[#AD.list + 1] = { nick = n, role = tostring(r or ""):gsub("[%c|]", " "):sub(1, 80) }
            end
        end
        f:close()
    end
    f = FH_CTRL.openWithBackup(ldDir() .. "/FilippHelper_adm_cfg.txt")
    if f then
        for line in f:lines() do
            line = line:gsub("\r", "")
            local k, v = line:match("^(%a+)=(.*)$")
            if k == "norm" and tonumber(v) then AD.norm = math.max(0, math.min(100000, tonumber(v))) end
            if k == "key" then AD.key = tostring(v or ""):gsub("[%c]", ""):sub(1, 40) end
        end
        f:close()
    end
end
pcall(AD.load)

function AD.add(text)
    local added, upd, skipped = 0, 0, 0
    for _, p in ipairs(AD.parse(text)) do
        local found
        for _, a in ipairs(AD.list) do
            if a.nick:lower() == p.nick:lower() then found = a break end
        end
        if found then
            if p.role ~= "" and found.role ~= p.role then found.role = p.role upd = upd + 1 end
        elseif #AD.list < 500 then
            AD.list[#AD.list + 1] = p
            added = added + 1
        else
            skipped = skipped + 1
        end
    end
    if added + upd > 0 then AD.save() end
    return added, upd, skipped
end

function AD.remove(nick)
    for i, a in ipairs(AD.list) do
        if a.nick == nick then table.remove(AD.list, i) break end
    end
    AD.res[nick:lower()] = nil
    AD.save()
end

function AD.dialog(id, style, title, text)
    local cap = AD.cap
    if not (AD.expect and cap) then return false end
    local body = fromGame(tostring(text or ""))
    local ttl = fromGame(tostring(title or ""))
    local nl = AD.expect:lower()
    if not (body:lower():find(nl, 1, true) or ttl:lower():find(nl, 1, true) or lowAny(ttl):find("стат", 1, true)) then return false end
    body = body:gsub("{%x%x%x%x%x%x}", ""):gsub("\r", "")
    for line in (body .. "\n"):gmatch("(.-)\n") do
        line = trim(line:gsub("\t", " "))
        if line ~= "" and #cap.lines < 80 then cap.lines[#cap.lines + 1] = line end
    end
    cap.dialog = true
    cap.last = os.clock()
    local responseThread = createThread("Admin stats dialog response", function()
        wait(200)
        pcall(sampSendDialogResponse, id, 0, 0, "")
    end)
    if not responseThread then pcall(sampSendDialogResponse, id, 0, 0, "") end
    return true
end

function AD.chat(text)
    local cap = AD.cap
    if not (AD.expect and cap) then return end
    local clean = trim(text:gsub("{%x%x%x%x%x%x}", ""):gsub("%c", ""))
    if clean == "" or #cap.lines >= 80 then return end
    cap.lines[#cap.lines + 1] = clean
    cap.last = os.clock()
end

function AD.extract(lines)
    local key = lowAny(AD.key)
    if key == "" then return nil end
    for _, ln in ipairs(lines) do
        local s, e = lowAny(ln):find(key, 1, true)
        if s then
            local tail = ln:sub(e + 1)
            local h, m = tail:match("(%d+)%s*ч%D-(%d+)%s*м")
            if not h then h, m = tail:match("(%d+):(%d+)") end
            if h then return tonumber(h) * 60 + tonumber(m), ln end
            local n = tail:match("(%d+)")
            if n then return tonumber(n), ln end
        end
    end
    return nil
end

function AD.recalc()
    for _, a in ipairs(AD.list) do
        local r = AD.res[a.nick:lower()]
        if r then r.value, r.line = AD.extract(r.lines) end
    end
end

function AD.saveRaw()
    local rows = {}
    for _, admin in ipairs(AD.list) do
        local record = AD.res[admin.nick:lower()]
        if record then
            rows[#rows + 1] = "=== " .. admin.nick .. " ==="
            if #record.lines == 0 then rows[#rows + 1] = "(no response)" end
            for _, line in ipairs(record.lines) do rows[#rows + 1] = tostring(line) end
        end
    end
    local path = ldDir() .. "/FilippHelper_getoffstats_raw.txt"
    local data = #rows > 0 and (table.concat(rows, "\r\n") .. "\r\n") or ""
    local ok, err = FH_CTRL.writeAtomic(path, data, true)
    if not ok then pcall(FH_CTRL.captureError, "Admin raw log save", err) end
    return ok
end



function AD.run(nicks)
    if AD.busy then return false end
    if type(nicks) ~= "table" then nicks = {} end
    if #nicks == 0 then AD.status = "Список админов пуст." return end
    local queue, seen = {}, {}
    for _, a in ipairs(nicks) do
        if type(a) == "table" and validAdminNick(a.nick) and not seen[a.nick:lower()] and #queue < 500 then
            seen[a.nick:lower()] = true
            queue[#queue + 1] = { nick = a.nick, role = tostring(a.role or ""):gsub("[%c|]", " "):sub(1, 80) }
        end
    end
    if #queue == 0 then AD.status = "No valid admin names to check." return false end
    AD.busy = true
    local adminThread = createThread("Admin stats check", function()
        local ok, err = pcall(function()
            for i, a in ipairs(queue) do
                AD.status = string.format("Проверка %d/%d: %s", i, #queue, a.nick)
                local cap = { lines = {}, last = nil, dialog = false }
                AD.cap, AD.expect = cap, a.nick
                if not safeSend("/getoffstats " .. a.nick) then error("Could not send admin stats request for " .. a.nick) end
                local t0 = os.clock()
                while os.clock() - t0 < 5 do
                    wait(100)
                    if cap.last and os.clock() - cap.last > (cap.dialog and 0.4 or 1.2) then break end
                end
                AD.expect, AD.cap = nil, nil
                local v, line = AD.extract(cap.lines)
                AD.res[a.nick:lower()] = { lines = cap.lines, value = v, line = line }
                if i < #queue then wait(1800) end
            end
        end)
        AD.busy, AD.expect, AD.cap = false, nil, nil
        if not ok then
            print("[FH] AD.run error: " .. tostring(err))
            AD.status = "Ошибка, смотрите moonloader.log"
        else
            local got = 0
            for _, a in ipairs(queue) do
                local r = AD.res[a.nick:lower()]
                if r and r.value then got = got + 1 end
            end
            AD.status = string.format("Проверено: %d, норма найдена у %d", #queue, got)
            pcall(AD.saveRaw)
            fmsg("{66FF66}" .. AD.status .. ". Открой раздел «Нормы» в панели.")
        end
    end)
    if not adminThread then
        AD.busy, AD.expect, AD.cap = false, nil, nil
        AD.status = "Could not start admin stats check."
        fmsg(AD.status)
        return false
    end
    return true
end

function AD.report()
    local lines = { "Норма админов (" .. AD.key .. " >= " .. AD.norm .. ")" }
    for _, a in ipairs(AD.list) do
        local r = AD.res[a.nick:lower()]
        local st
        if r and r.value then st = r.value .. " | " .. (r.value >= AD.norm and "Выполнено" or "Не выполнено")
        else st = "нет данных" end
        lines[#lines + 1] = a.nick .. " | " .. a.role .. " | " .. st
    end
    return table.concat(lines, "\n")
end

function AD.saveReport()
    local path = ldDir() .. "/FilippHelper_adm_norm.txt"
    local data = tostring(AD.report() or ""):gsub("\r?\n", "\r\n")
    local ok, err = FH_CTRL.writeAtomic(path, data .. "\r\n", true)
    if not ok then pcall(FH_CTRL.captureError, "Admin report save", err) end
    return ok and path or nil
end



local NR_TAG = { ghetto = "#ghetto", mafia = "#mafia", gov = "#goss", other = "#other" }

local function nrHM(min)
    return string.format("%dч %dмин", math.floor(min / 60), min % 60)
end

function AD.cat(role)
    local low = lowAny(role)
    if low:find("куратор", 1, true) then return nil end
    if low:find("goss", 1, true) or low:find("gov", 1, true) or low:find("госс", 1, true) then return "gov" end
    if low:find("mafia", 1, true) or low:find("мафи", 1, true) then return "mafia" end
    if low:find("ghetto", 1, true) or low:find("гетто", 1, true) then return "ghetto" end
    return "other"
end

function LD.struct(scope)
    local out = {}
    for _, cat in ipairs { "ghetto", "mafia", "gov", "other" } do
        if scope == "all" or scope == cat then
            out[#out + 1] = NR_TAG[cat] or "#other"
            out[#out + 1] = ""
            out[#out + 1] = "Следящие :"
            local n = 0
            for _, a in ipairs(AD.list) do
                if AD.cat(a.role) == cat then
                    n = n + 1
                    local r = AD.res[a.nick:lower()]
                    out[#out + 1] = string.format("%d. %s | %s | %s", n, a.nick, a.role, (r and r.value) and nrHM(r.value) or "нет данных")
                end
            end
            if n == 0 then out[#out + 1] = "отсутствуют" end
            out[#out + 1] = ""
            out[#out + 1] = "Лидеры :"
            local m = 0
            for _, r in ipairs(LD.rows) do
                if r.cat == cat then
                    m = m + 1
                    out[#out + 1] = string.format("%s | %s | %s", r.nick, r.fr, nrHM(r.min or 0))
                end
            end
            if m == 0 then out[#out + 1] = "отсутствуют" end
            out[#out + 1] = ""
        end
    end
    return table.concat(out, "\n")
end

function LD.updateAll()
    local updateThread = createThread("Leaders and admin refresh", function()
        if not LD.refresh() then return end
        local t0 = os.clock()
        while LD.busy and os.clock() - t0 < 25 do wait(200) end
        if LD.busy then fmsg("Leaders refresh timed out; admin checks were not started.") return end
        if not LD.requestOk then fmsg("Leaders refresh failed; admin checks were not started.") return end
        wait(2500)
        AD.run(AD.list)
    end)
    if not updateThread then
        fmsg("Could not start combined leaders/admin refresh.")
        return false
    end
    return true
end

local NR_EMO = { R = "\240\159\141\146", L = "\240\159\140\153", G = "\240\159\148\174", P = "\240\159\147\140" }

local function nrOut(s)
    return (toUi(s):gsub("<<(%a)>>", NR_EMO))
end

function AD.rank(role)
    local low = " " .. lowAny(role) .. " "
    if low:find("куратор", 1, true) and (low:find("сервер", 1, true) or low:find(" кс ", 1, true)) or (low:find(" кс ", 1, true) and low:find("зам", 1, true)) then
        if low:find("зам", 1, true) then return "R", 2, "Заместитель Куратора Сервера" end
        return "R", 1, "Куратор Сервер"
    end
    if low:find(" зга ", 1, true) or (low:find("главн", 1, true) and low:find("администратор", 1, true) and low:find("зам", 1, true)) then
        return "L", 2, "Заместитель Главного Администратора"
    end
    if low:find(" га ", 1, true) or (low:find("главн", 1, true) and low:find("администратор", 1, true)) then
        return "L", 1, "Главный Администратор"
    end
    if low:find(" gs ", 1, true) or low:find(" гс ", 1, true) then
        local c = AD.cat(role)
        if c == "ghetto" then return "G", 1, "Главный Следящий за Нелегальными Группировками" end
        if c == "gov" then return "G", 2, "Главный Следящий за Государственными Структурами" end
        if c == "mafia" then return "G", 3, "Главный Следящий за Преступными Группировками" end
    end
    return nil
end

function LD.lead()
    local date = os.date("%d.%m")
    local out = { "норма " .. date, "" }
    for _, g in ipairs { { "R", "КРАСНАЯ АДМИНИСТРАЦИЯ" }, { "L", "ВЕДУЩАЯ АДМИНИСТРАЦИЯ" }, { "G", "ГЛАВНЫЕ СЛЕДЯЩИЕ" } } do
        local items = {}
        for i, a in ipairs(AD.list) do
            local k, ord, ttl = AD.rank(a.role)
            if k == g[1] then
                local r = AD.res[a.nick:lower()]
                local t = (r and r.value) and string.format("%dч %dм", math.floor(r.value / 60), r.value % 60) or "нет данных"
                items[#items + 1] = { ord = ord, i = i, line = string.format("<<%s>> %s | %s | %s", k, ttl, a.nick, t) }
            end
        end
        table.sort(items, function(x, y) if x.ord ~= y.ord then return x.ord < y.ord end return x.i < y.i end)
        out[#out + 1] = "<<P>> " .. g[2] .. ":"
        out[#out + 1] = ""
        if #items == 0 then out[#out + 1] = "отсутствуют" out[#out + 1] = "" end
        for _, it in ipairs(items) do out[#out + 1] = it.line out[#out + 1] = "" end
        out[#out + 1] = "#норма " .. date
        out[#out + 1] = ""
    end
    return table.concat(out, "\n")
end

local function setupGui()
    if not GUI_ENCODING_OK then
        FH_CTRL.guiSetupError = "encoding library is unavailable"
        return nil
    end
    local okI, imgui = pcall(require, 'mimgui')
    if not okI or type(imgui) ~= "table" then
        FH_CTRL.guiSetupError = "mimgui is unavailable: " .. tostring(imgui)
        return nil
    end
    local okF, ffi = pcall(require, 'ffi')
    if not okF then
        FH_CTRL.guiSetupError = "ffi is unavailable: " .. tostring(ffi)
        return nil
    end

    local sw, sh = 1280, 720
    pcall(function() sw, sh = getScreenResolution() end)
    local baseFs = math.max(12, math.min(20, math.floor(math.min(sh / 68, sw / 34))))
    local uiScale = math.max(0.80, math.min(1.25, tonumber(FH_CTRL.prefs.uiScale) or 1.0))
    local fs = math.max(10, math.min(26, math.floor(baseFs * uiScale)))

    local fontPath
    local candidates = {}
    local okD, dir = pcall(getFolderPath, 0x14)
    if okD and type(dir) == "string" then
        for _, n in ipairs({ "arial.ttf", "segoeui.ttf", "tahoma.ttf", "arialbd.ttf" }) do candidates[#candidates + 1] = dir .. "\\" .. n end
    end
    for _, p in ipairs({ "/system/fonts/Roboto-Regular.ttf", "/system/fonts/NotoSans-Regular.ttf", "/system/fonts/DroidSans.ttf" }) do
        candidates[#candidates + 1] = p
    end
    for _, p in ipairs(candidates) do
        local f = io.open(p, "rb")
        if f then f:close() fontPath = p break end
    end
    if not fontPath then
        FH_CTRL.guiSetupError = "No supported GUI font was found"
        return nil
    end

    local G = { show = imgui.new.bool(false), page = 12, navOpen = false, errors = 0, failedPages = {}, disabled = false, initFailed = false, initialized = false, fs = fs, windowCenterX = sw / 2, windowCenterY = sh / 2, openStarted = 0, lastRenderedPage = 12, pageAnimAt = 0, pressStrength = 0, searchFocusPending = false }
    local ACC = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1)
    local YEL = imgui.ImVec4(1, 0.85, 0.35, 1)
    local GRAY = imgui.ImVec4(0.62, 0.65, 0.70, 1)
    local GREEN = imgui.ImVec4(0.40, 0.85, 0.50, 1)
    local RED = imgui.ImVec4(0.95, 0.40, 0.40, 1)
    local V2 = imgui.ImVec2

    local function easeOutCubic(started, duration)
        if FH_CTRL.prefs.animations == false then return 1 end
        if not started or started <= 0 then return 1 end
        local t = math.max(0, math.min(1, (os.clock() - started) / duration))
        local inv = 1 - t
        return 1 - inv * inv * inv
    end

    local function buf(n) return imgui.new.char[n]() end
    local B = {
        gwWord = buf(64), gwPrize = buf(96), reply = buf(512), evId = buf(12),
        bindName = buf(24), bindText = buf(256), bindLine = buf(256), noteTitle = buf(48), noteText = buf(256), tpl = buf(160), claim = buf(64), evPrize = buf(96), evWinner = buf(32), evWinnerPrize = buf(96), evCustom = buf(512), chkWord = buf(24), chkSecs = buf(8), search = buf(48),
        aiUrl = buf(200), aiKey = buf(200), aiModel = buf(64), aiPrompt = buf(700),
        vehSearch = buf(64),
    }
    local accBuf = imgui.new.float[3](cfg.accent[1], cfg.accent[2], cfg.accent[3])
    local bgBuf = imgui.new.float[3](cfg.bg[1], cfg.bg[2], cfg.bg[3])
    local autoBuf = imgui.new.bool(cfg.automp)
    local autoHpBuf = imgui.new.bool(FH_CTRL.prefs.autoHp ~= false)
    local liteBuf = imgui.new.bool(cfg.lite)
    local compactBuf = imgui.new.bool(cfg.compactUi)
    local toastBuf = imgui.new.bool(FH_CTRL.prefs.toast)
    local toastDurationBuf = imgui.new.int(FH_CTRL.prefs.toastDuration or 4)
    local uiScaleBuf = imgui.new.float(tonumber(FH_CTRL.prefs.uiScale) or 1.0)
    local fontScaleBuf = imgui.new.float(tonumber(FH_CTRL.prefs.fontScale) or 1.0)
    local animationsBuf = imgui.new.bool(FH_CTRL.prefs.animations ~= false)
    local dashReportsBuf = imgui.new.bool(FH_CTRL.prefs.dashReports ~= false)
    local dashAutompBuf = imgui.new.bool(FH_CTRL.prefs.dashAutomp ~= false)
    local dashChecksBuf = imgui.new.bool(FH_CTRL.prefs.dashChecks ~= false)
    local dashNotificationsBuf = imgui.new.bool(FH_CTRL.prefs.dashNotifications ~= false)
    local dashQuickActionsBuf = imgui.new.bool(FH_CTRL.prefs.dashQuickActions ~= false)
    local dashActivityBuf = imgui.new.bool(FH_CTRL.prefs.dashActivity ~= false)
    local applyStyle

    local function getBuf(b) return fromUi(ffi.string(b)) end
    local function cutUtf8(s, n)
        if #s <= n then return s end
        local c = s:sub(1, n)
        while #c > 0 and c:byte(#c) >= 0x80 and c:byte(#c) < 0xC0 do c = c:sub(1, -2) end
        if #c > 0 and c:byte(#c) >= 0xC0 then c = c:sub(1, -2) end
        return c
    end
    local function loadAiBufs()
        ffi.copy(B.aiUrl, cutUtf8(toUi(cfg.aiUrl), 199)) ffi.copy(B.aiKey, cutUtf8(toUi(cfg.aiKey), 199))
        ffi.copy(B.aiModel, cutUtf8(toUi(cfg.aiModel), 63)) ffi.copy(B.aiPrompt, cutUtf8(toUi(cfg.aiPrompt), 699))
    end
    loadAiBufs()
    local function saveAi()
        cfg.aiUrl, cfg.aiKey, cfg.aiModel, cfg.aiPrompt = trim(getBuf(B.aiUrl)), trim(getBuf(B.aiKey)), trim(getBuf(B.aiModel)), trim(getBuf(B.aiPrompt))
        saveCfg()
    end
    local function clearBuf(b) ffi.fill(b, ffi.sizeof(b), 0) end
    local bindSearch = buf(64)
    local sel = { report = 0, fraction = 0, bind = "", bindLine = 0, note = 0, roles = {} }
    local vehicleUi = { screen = "admin", page = 1, lastQuery = "", filter = "all", selected = nil, colorPage = 1, colorSlot = 1, color1 = 0, color2 = 0, turbo = 0, temporary = 0 }

    local ucache = {}
    local function U(s)
        local c = ucache[s]
        if not c then c = toUi(s) ucache[s] = c end
        return c
    end
    local function EU(s) return (toUi(tostring(s)):gsub("%%", "%%%%")) end

    local function bigText(s, color)
        local pushed = G.big and pcall(imgui.PushFont, G.big)
        imgui.TextColored(color or ACC, EU(s))
        if pushed then imgui.PopFont() end
    end
    local function title(s, sub)
        imgui.Spacing()
        bigText(s, ACC)
        if sub then imgui.TextColored(GRAY, EU(sub)) end
        imgui.Spacing()
        imgui.PushStyleColor(imgui.Col.Separator, imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 0.55))
        imgui.Separator()
        imgui.PopStyleColor()
        imgui.Spacing()
    end

    local function primary(label, size)
        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(cfg.accent[1] * 0.74, cfg.accent[2] * 0.74, cfg.accent[3] * 0.74, 1))
        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1))
        local clicked = imgui.Button(U(label), size)
        imgui.PopStyleColor(2)
        return clicked
    end


    -- Complete GTA: San Andreas vehicle model range: IDs 400 through 611, including special and military vehicles.
    local VEHICLE_ENTRIES = [[400|Landstalker|offroad;401|Bravura|car;402|Buffalo|muscle;403|Linerunner|utility;404|Perennial|offroad;405|Sentinel|car;406|Dumper|utility;407|Firetruck|service;408|Trashmaster|service;409|Stretch|car;410|Manana|car;411|Infernus|sport;412|Voodoo|lowrider;413|Pony|utility;414|Mule|utility;415|Cheetah|sport;416|Ambulance|service;417|Leviathan|helicopter;418|Moonbeam|utility;419|Esperanto|car;420|Taxi|service;421|Washington|car;422|Bobcat|utility;423|Mr. Whoopee|utility;424|BF Injection|offroad;425|Hunter|helicopter;426|Premier|car;427|Enforcer|service;428|Securicar|service;429|Banshee|sport;430|Predator|boat;431|Bus|service;432|Rhino|military;433|Barracks|service;434|Hotknife|sport;435|Trailer 1|trailer;436|Previon|car;437|Coach|service;438|Cabbie|service;439|Stallion|car;440|Rumpo|utility;441|RC Bandit|rc;442|Romero|offroad;443|Packer|utility;444|Monster|offroad;445|Admiral|car;446|Squalo|boat;447|Seasparrow|helicopter;448|Pizzaboy|bike;449|Tram|train;450|Trailer 2|trailer;451|Turismo|sport;452|Speeder|boat;453|Reefer|boat;454|Tropic|boat;455|Flatbed|utility;456|Yankee|utility;457|Caddy|offroad;458|Solair|offroad;459|RC Van|rc;460|Skimmer|plane;461|PCJ-600|bike;462|Faggio|bike;463|Freeway|bike;464|RC Baron|rc;465|RC Raider|rc;466|Glendale|car;467|Oceanic|car;468|Sanchez|bike;469|Sparrow|helicopter;470|Patriot|offroad;471|Quadbike|bike;472|Coastguard|boat;473|Dinghy|boat;474|Hermes|car;475|Sabre|muscle;476|Rustler|plane;477|ZR-350|sport;478|Walton|utility;479|Regina|offroad;480|Comet|sport;481|BMX|bike;482|Burrito|utility;483|Camper|offroad;484|Marquis|boat;485|Baggage|service;486|Dozer|utility;487|Maverick|helicopter;488|News Chopper|helicopter;489|Rancher|offroad;490|FBI Rancher|service;491|Virgo|car;492|Greenwood|car;493|Jetmax|boat;494|Hotring Racer|sport;495|Sandking|offroad;496|Blista Compact|car;497|Police Maverick|helicopter;498|Boxville|utility;499|Benson|utility;500|Mesa|offroad;501|RC Goblin|rc;502|Hotring Racer 3|sport;503|Hotring Racer 2|sport;504|Bloodring Banger|sport;505|Rancher Lure|offroad;506|Super GT|sport;507|Elegant|car;508|Journey|offroad;509|Bike|bike;510|Mountain Bike|bike;511|Beagle|plane;512|Cropduster|plane;513|Stuntplane|plane;514|Tanker|utility;515|Roadtrain|utility;516|Nebula|car;517|Majestic|car;518|Buccaneer|car;519|Shamal|plane;520|Hydra|plane;521|FCR-900|bike;522|NRG-500|bike;523|HPV1000|bike;524|Cement Truck|utility;525|Towtruck|service;526|Fortune|car;527|Cadrona|car;528|FBI Truck|service;529|Willard|car;530|Forklift|utility;531|Tractor|utility;532|Combine Harvester|utility;533|Feltzer|car;534|Remington|lowrider;535|Slamvan|lowrider;536|Blade|lowrider;537|Freight|train;538|Brownstreak|train;539|Vortex|boat;540|Vincent|car;541|Bullet|sport;542|Clover|muscle;543|Sadler|utility;544|Firetruck LA|service;545|Hustler|car;546|Intruder|car;547|Primo|car;548|Cargobob|helicopter;549|Tampa|car;550|Sunrise|car;551|Merit|car;552|Utility Van|service;553|Nevada|plane;554|Yosemite|utility;555|Windsor|sport;556|Monster 2|offroad;557|Monster 3|offroad;558|Uranus|sport;559|Jester|sport;560|Sultan|sport;561|Stratum|sport;562|Elegy|sport;563|Raindance|helicopter;564|RC Tiger|rc;565|Flash|sport;566|Tahoma|car;567|Savanna|lowrider;568|Bandito|offroad;569|Freight Flat|train;570|Streak Carriage|train;571|Kart|bike;572|Mower|utility;573|Dune|utility;574|Sweeper|service;575|Broadway|lowrider;576|Tornado|lowrider;577|AT-400|plane;578|DFT-30|utility;579|Huntley|offroad;580|Stafford|car;581|BF-400|bike;582|Newsvan|utility;583|Tug|utility;584|Trailer 3|trailer;585|Emperor|car;586|Wayfarer|bike;587|Euros|car;588|Hotdog|utility;589|Club|car;590|Freight Trailer|train;591|Trailer 3|trailer;592|Andromada|plane;593|Dodo|plane;594|RC Cam|rc;595|Launch|boat;596|LSPD car|service;597|SFPD car|service;598|LVPD car|service;599|Ranger|service;600|Picador|car;601|S.W.A.T. Van|service;602|Alpha|car;603|Phoenix|muscle;604|Glendale Damaged|car;605|Sadler Damaged|utility;606|Baggage Trailer A|trailer;607|Baggage Trailer B|trailer;608|Stairs Trailer|trailer;609|Boxville|utility;610|Farm Trailer|trailer;611|Utility Trailer|trailer]]
    local VEHICLE_TYPE_LABELS = {
        car = fromUi("Легковые автомобили"),
        service = fromUi("Служебный транспорт"),
        utility = fromUi("Грузовой / спецтехника"),
        offroad = fromUi("Внедорожники"),
        lowrider = fromUi("Лоурайдеры"),
        muscle = fromUi("Маслкары"),
        sport = fromUi("Спорткары"),
        bike = fromUi("Мотоциклы / велосипеды"),
        helicopter = fromUi("Вертолёты"),
        plane = fromUi("Самолёты"),
        boat = fromUi("Лодки"),
        train = fromUi("Поезда / трамваи"),
        trailer = fromUi("Прицепы"),
        rc = fromUi("Радиоуправляемые"),
        military = fromUi("Военная техника")
    }
    local VEHICLE_ALIAS_ENTRIES = [[400|Лендсталкер / Land Stalker;401|Бравура;402|Буффало;403|Лайнерраннер / Linerunner;404|Перенниал;405|Сентинел;406|Самосвал / Dumper;408|Мусоровоз / Trashmaster;409|Лимузин / Stretch;410|Манана;411|Инфернус;412|Вуду;413|Пони;414|Мул;415|Читах;418|Мунбим / Moonbeam;420|Такси;421|Вашингтон;422|Бобкэт / Bobcat;423|Мистер Вупи / Mr Whoopee;424|BF Инжекшн;426|Премьер;429|Банши;431|Автобус;434|Хотнайф / Hotknife;436|Превион;437|Коуч / Coach;438|Кэбби / Cabbie;439|Сталлион / Stallion;440|Румпо;442|Катафалк / Romero;443|Пакер / Packer;444|Монстр / Monster;445|Адмирал;448|Пицца-бой / Pizza Boy;451|Туризмо;455|Флэтбэд / Flatbed;456|Янки;457|Гольф-кар / Caddy;458|Солэйр / Solair;461|PCJ-600 / Пи-Си-Джей;462|Фаджио;463|Фривей;468|Санчес;471|Квадроцикл / Quadbike;474|Гермес;475|Сейбр / Sabre;477|ZR-350;478|Уолтон;479|Реджина;480|Комета / Comet;481|BMX / Велосипед;482|Буррито;483|Кемпер / Camper;485|Багажный тягач / Baggage;486|Бульдозер / Dozer;489|Ранчер;491|Вирго;492|Гринвуд;494|Гоночный / Hotring;495|Сэндкинг;496|Блиста Компакт;498|Боксвилл / Boxville;499|Бенсон;500|Меса;502|Hotring Racer 3 / Гоночный 3;503|Hotring Racer 2 / Гоночный 2;505|Rancher Lure / Ранчер-приманка;506|Супер ГТ / Super GT;507|Элегант;508|Джорни / Journey;509|Байк / Bike;510|Горный велосипед / Mountain Bike;514|Цистерна / Tanker;515|Роудтрейн / Roadtrain;516|Небула;517|Маджестик;518|Букканир / Buccaneer;521|FCR-900;522|NRG-500 / НРГ;524|Цементовоз / Cement Truck;525|Эвакуатор / Tow Truck;526|Форчун / Fortune;527|Кадрона;529|Уиллард;530|Погрузчик / Forklift;531|Трактор;532|Комбайн;533|Фельтцер / Feltzer;534|Ремингтон;535|Слэмван / Slamvan;536|Блэйд / Blade;540|Винсент;541|Буллет / Bullet;542|Кловер;543|Сэдлер / Sadler;545|Хастлер;546|Интрудер;547|Примо;549|Тампа;550|Санрайз;551|Мерит;552|Сервисный фургон / Utility Van;554|Йосемити;555|Виндзор;556|Монстр 2;557|Монстр 3;558|Уранус / Uranus;559|Джестер / Jester;560|Султан;561|Стратум;562|Элегия / Elegy;565|Флэш / Flash;566|Тахома;567|Саванна;568|Бандито;571|Карт / Kart;572|Газонокосилка / Mower;573|Дюна / Dune;574|Подметальная машина / Sweeper;575|Бродвей;576|Торнадо;578|DFT-30;579|Хантли;580|Стаффорд;581|BF-400;582|Новостной фургон / Newsvan;583|Буксир / Tug;585|Эмперор;586|Вэйфарер / Wayfarer;587|Еврос / Euros;588|Хотдог / Hotdog;589|Клаб / Club;600|Пикадор / Picador;602|Альфа;603|Феникс / Phoenix;604|Глендейл (повреждённый);605|Сэдлер (повреждённый);609|Боксвилл / Boxville;407|Пожарная машина / Fire Truck;416|Скорая помощь / Ambulance;417|Левиафан / Leviathan;427|Полицейский броневик / Enforcer;428|Инкассаторский фургон / Securicar;433|Военный грузовик / Barracks;435|Прицеп 1;441|Радиоуправляемая машинка / RC Bandit;446|Сквало / Squalo;449|Трамвай / Tram;450|Прицеп 2;452|Спидер / Speeder;453|Рифер / Reefer;454|Тропик / Tropic;459|RC-фургон / Berkley's RC Van;460|Гидросамолёт / Skimmer;464|Радиоуправляемый самолёт / RC Baron;465|Радиоуправляемый вертолёт / RC Raider;469|Спэрроу / Sparrow;470|Патриот / Patriot;472|Береговая охрана / Coastguard;473|Динги / Dinghy;484|Маркиз / Marquis;487|Маверик / Maverick;488|Новостной вертолёт / News Chopper;490|Ранчер ФБР / FBI Rancher;493|Джетмакс / Jetmax;497|Полицейский Маверик / Police Maverick;501|Радиоуправляемый вертолёт / RC Goblin;504|Бладринг / Bloodring Banger;511|Бигль / Beagle;512|Самолёт-опрыскиватель / Cropduster;513|Пилотажный самолёт / Stuntplane;519|Шамал / Shamal;523|Полицейский мотоцикл / HPV1000;528|Грузовик ФБР / FBI Truck;537|Грузовой поезд / Freight;538|Пассажирский поезд / Brownstreak;539|Ховеркрафт / Vortex;544|Пожарная машина ЛС / Firetruck LA;548|Транспортный вертолёт / Cargobob;553|Невада / Nevada;563|Рэйндэнс / Raindance;564|Радиоуправляемая модель / RC Tiger;569|Грузовая платформа / Freight Flat;570|Вагон Streak / Streak Carriage;577|Пассажирский авиалайнер / AT-400;584|Прицеп 3;590|Грузовой вагон / Freight Trailer;591|Прицеп 3 (вариант);592|Андромада / Andromada;593|Додо / Dodo;594|Радиоуправляемая машинка / RC Cam;595|Катер / Launch;596|Полиция Лос-Сантоса / LSPD;597|Полиция Сан-Фиерро / SFPD;598|Полиция Лас-Вентураса / LVPD;599|Полицейский внедорожник / Ranger;601|Фургон спецслужб / SWAT Van;606|Багажный прицеп A;607|Багажный прицеп B;608|Трап-прицеп / Stairs Trailer;610|Сельскохозяйственный прицеп / Farm Trailer;611|Служебный прицеп / Utility Trailer;419|Эсперанто / Esperanto;466|Глендейл / Glendale;467|Оушеаник / Oceanic;425|Хантер / Hunter;430|Предатор / Predator;432|Рино / Rhino / Танк;447|Морской воробей / Seasparrow;476|Растлер / Rustler;520|Гидра / Hydra]]
    local VEHICLE_ALIASES = {}
    for entry in string.gmatch(VEHICLE_ALIAS_ENTRIES, "([^;]+)") do
        local idText, aliasName = entry:match("^(%d+)|(.+)$")
        local aliasId = tonumber(idText)
        if aliasId and aliasName then VEHICLE_ALIASES[aliasId] = fromUi(aliasName) end
    end

    local VEHICLE_CATALOG = {}
    local VEHICLE_BY_ID = {}
    for entry in string.gmatch(VEHICLE_ENTRIES, "([^;]+)") do
        local idText, vehicleName, typeKey = entry:match("^(%d+)|([^|]+)|([^|]+)$")
        local vehicleId = tonumber(idText)
        if vehicleId and vehicleName and VEHICLE_TYPE_LABELS[typeKey] then
            local vehicleModel = {
                id = vehicleId,
                name = vehicleName,
                kind = VEHICLE_TYPE_LABELS[typeKey],
                typeKey = typeKey,
                alias = VEHICLE_ALIASES[vehicleId] or ""
            }
            VEHICLE_CATALOG[#VEHICLE_CATALOG + 1] = vehicleModel
            VEHICLE_BY_ID[vehicleId] = vehicleModel
        end
    end

    -- SA-MP 0.3x vehicle palette: exact RGBA table, indexed 0..255.
    local VEHICLE_COLOR_HEX = [[000000 F5F5F5 2A77A1 840410 263739 86446E D78E10 4C75B7 BDBEC6 5E7072 46597A 656A79 5D7E8D 58595A D6DAD6 9CA1A3 335F3F 730E1A 7B0A2A 9F9D94 3B4E78 732E3E 691E3B 96918C 515459 3F3E45 A5A9A7 635C5A 3D4A68 979592 421F21 5F272B 8494AB 767B7C 646464 5A5752 252527 2D3A35 93A396 6D7A88 221918 6F675F 7C1C2A 5F0A15 193826 5D1B20 9D9872 7A7560 989586 ADB0B0 848988 304F45 4D6268 162248 272F4B 7D6256 9EA4AB 9C8D71 6D1822 4E6881 9C9C98 917347 661C26 949D9F A4A7A5 8E8C46 341A1E 6A7A8C AAAD8E AB988F 851F2E 6F8297 585853 9AA790 601A23 20202C A4A096 AA9D84 78222B 0E316D 722A3F 7B715E 741D28 1E2E32 4D322F 7C1B44 2E5B20 395A83 6D2837 A7A28F AFB1B1 364155 6D6C6E 0F6A89 204B6B 2B3E57 9B9F9D 6C8495 4D8495 AE9B7F 406C8F 1F253B AB9276 134573 96816C 64686A 105082 A19983 385694 525661 7F6956 8C929A 596E87 473532 44624F 730A27 223457 640D1B A3ADC6 695853 9B8B80 620B1C 5B5D5E 624428 731827 1B376D EC6AAE 000000 177517 210606 125478 452A0D 571E1E 010701 25225A 2C89AA 8A4DBD 35963A B7B7B7 464C8D 84888C 817867 817A26 6A506F 583E6F 8CB972 824F78 6D276A 1E1D13 1E1306 1F2518 2C4531 1E4C99 2E5F43 1E9948 1E9999 999976 7C8499 992E1E 2C1E08 142407 993E4D 1E4C99 198181 1A292A 16616F 1B6687 6C3F99 481A0E 7A7399 746D99 53387E 222407 3E190C 46210E 991E1E 8D4C8D 805B80 7B3E7E 3C1737 733517 781818 83341A 8E2F1C 7E3E53 7C6D7C 020C02 072407 163012 16301B 642B4F 368452 999590 818D96 99991E 7F994C 839292 788222 2B3C99 3A3A0B 8A794E 0E1F49 15371C 15273A 375775 060820 071326 20394B 2C5089 15426C 103250 241663 692015 8C8D94 516013 090F02 8C573A 52888E 995C52 99581E 993A63 998F4E 99311E 0D1842 521E1E 42420D 4C991E 082A1D 96821D 197F19 3B141F 745217 893F8D 7E1A6C 0B370B 27450D 071F24 784573 8A653A 732617 319490 56941D 59163D 1B8A2F 38160B 041804 355D8E 2E3F5B 561A28 4E0E27 706C67 3B3E42 2E2D33 7B7E7D 4A4442 28344E]]
    local VEHICLE_COLOR_SWATCHES = {}
    for hex in string.gmatch(VEHICLE_COLOR_HEX, "(%x%x%x%x%x%x)") do
        local index = #VEHICLE_COLOR_SWATCHES
        local red = tonumber(hex:sub(1, 2), 16) or 0
        local green = tonumber(hex:sub(3, 4), 16) or 0
        local blue = tonumber(hex:sub(5, 6), 16) or 0
        VEHICLE_COLOR_SWATCHES[#VEHICLE_COLOR_SWATCHES + 1] = {
            id = index,
            hex = string.upper(hex),
            color = imgui.ImVec4(red / 255, green / 255, blue / 255, 1),
            luminance = (red * 0.299 + green * 0.587 + blue * 0.114) / 255
        }
    end

    local function normalizeVehicleSearch(value)
        local normalized = lower1251(tostring(value or ""))
        return normalized:gsub(fromUi("ё"), fromUi("е"))
    end
    local function vehicleMatchesSearch(vehicle, query)
        if query == "" then return true end
        local haystack = normalizeVehicleSearch(vehicle.name .. " " .. vehicle.alias .. " " .. tostring(vehicle.id) .. " " .. vehicle.kind .. " " .. vehicle.typeKey)
        return haystack:find(query, 1, true) ~= nil
    end
    local VEHICLE_FILTER_GROUPS = {
        all = nil,
        cars = { car = true, sport = true, muscle = true, lowrider = true, offroad = true },
        moto = { bike = true },
        air = { plane = true, helicopter = true },
        water = { boat = true },
        work = { service = true, utility = true, trailer = true, train = true },
        rc = { rc = true },
        military = { military = true, ids = { [433] = true, [470] = true } }
    }
    local function vehicleMatchesFilter(vehicle, filter)
        if not filter or filter == "all" then return true end
        local group = VEHICLE_FILTER_GROUPS[filter]
        if not group then return false end
        if group[vehicle.typeKey] == true then return true end
        return group.ids ~= nil and group.ids[vehicle.id] == true
    end

    local pages = {}

    pages[1] = { fromUi("Справка"), function()
        title(fromUi("Управление через интерфейс"), fromUi("Все действия помощника собраны в разделах и кнопках."))
        imgui.BeginChild("##uiOnlyHelp", V2(0, fs * 7.5), false)
        bigText(fromUi("Только кнопки, без команд хелпера"), ACC)
        imgui.Spacing()
        hint(fromUi("Для открытия окна используется /fh. Другие команды помощника в чат не регистрируются."))
        hint(fromUi("Команды игрового сервера отправляются самим скриптом после нажатия кнопок."))
        hint(fromUi("Пользовательские бинды запускаются из библиотеки биндера, а не вводом их имени в чат."))
        imgui.EndChild()
        imgui.Spacing()
        bigText(fromUi("Команды сервера"), ACC)
        hint(fromUi("/veh [id авто] [цвет 1] [цвет 2] [Turbo 1/0] [временный 0/1] — создание автомобиля."))
        hint(fromUi("Это команда сервера, а не команда самого ByFilippHelper."))
        hint(fromUi("Для выбора модели открой раздел «Транспорт»: поиск по названию, ID и типу."))
        imgui.Spacing()
        bigText(fromUi("Быстрый переход"), ACC)
        local shortcuts = {
            { "Репорты", 3 }, { "Мероприятия", 4 },
            { "Биндер", 6 }, { "Проверка активности", 13 },
            { "Настройки", 8 }, { "Профили и резервные копии", 18 }
        }
        local width = imgui.GetContentRegionAvail().x
        local buttonW = (width - fs) / 2
        for i, item in ipairs(shortcuts) do
            if imgui.Button(U(fromUi(item[1])) .. "##uiHelpJump" .. i, V2(buttonW, fs * 2)) then G.page = item[2] end
            if i % 2 == 1 then imgui.SameLine() end
        end
    end }

    pages[2] = { "Раздачи", function()
        title("Раздача призов")
        imgui.Text(EU("Кодовое слово")) imgui.PushItemWidth(-1) imgui.InputText("##gwword", B.gwWord, 64) imgui.PopItemWidth()
        imgui.Text(EU("Приз")) imgui.PushItemWidth(-1) imgui.InputText("##gwprize", B.gwPrize, 96) imgui.PopItemWidth()
        hint("Формат приза: тип и число. Например: банк 500000, лвл 3, #9 15 (номер статы).")
        imgui.Spacing()
        local function start(isLast)
            local w, p = getBuf(B.gwWord), getBuf(B.gwPrize)
            post(function() gwStart(w .. " | " .. p, isLast) end)
        end
        if imgui.Button(U("Старт"), V2(fs * 7, fs * 2)) then start(false) end
        imgui.SameLine()
        if imgui.Button(U("Финальный раунд"), V2(fs * 10, fs * 2)) then start(true) end
        imgui.SameLine()
        if imgui.Button(U("Стоп"), V2(fs * 6, fs * 2)) then post(function() gw.active = false gw.last = false fmsg("Раздача отменена.") end) end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        if gw.active then
            imgui.TextColored(GREEN, EU("Идёт раздача"))
            imgui.Text(EU("Слово: " .. gw.word))
            imgui.Text(EU("Приз: " .. gw.prize))
            if not gw.stat then imgui.TextColored(RED, EU("Тип приза не распознан - выдавать вручную.")) end
        else
            imgui.TextColored(GRAY, EU("Раздача не запущена."))
        end
    end }

    pages[3] = { "Репорты", function()
        title("Последние репорты")
        if #reports == 0 then
            hint("Репортов пока нет.")
        else
            imgui.BeginChild("##replist", V2(0, fs * 9), false)
            for i, r in ipairs(reports) do
                if imgui.Selectable(toUi(string.format("[%s] %s: %s", r.id, r.name, r.text)) .. "##r" .. i, sel.report == i) then sel.report = i end
            end
            imgui.EndChild()
            local r = reports[sel.report]
            local res = AI.result
            if res and r and res.id == r.id then
                AI.result = nil
                ffi.copy(B.reply, cutUtf8(toUi(res.text), 500))
            end
            if r then
                imgui.Spacing()
                imgui.PushItemWidth(-1) imgui.InputTextWithHint("##reply", U("Ответ игроку (уйдёт через /pm)"), B.reply, 512) imgui.PopItemWidth()
                if imgui.Button(U("Ответить"), V2(fs * 8, fs * 2)) then
                    local text, id = getBuf(B.reply), r.id
                    post(function() if replyTo(id, text) then clearBuf(B.reply) end end)
                end
                imgui.SameLine()
                if imgui.Button(U("Принять в /a"), V2(fs * 9, fs * 2)) then
                    local id = r.id
                    post(function() cmdAr(id) end)
                end
                imgui.SameLine()
                if primary("ИИ ответ##aibtn", V2(fs * 8, fs * 2)) then
                    local rr = r
                    post(function() AI.suggest(rr, function() end) end)
                end
                if AI.status ~= "" then imgui.TextColored(GRAY, EU(AI.status)) end
            else hint("Выберите репорт из списка.") end
        end
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, EU("Шаблоны ответов (нажмите - текст попадёт в поле ответа)"))
        for i, t in ipairs(templates) do
            if imgui.SmallButton(U("x") .. "##td" .. i) then
                local idx = i
                post(function() table.remove(templates, idx) saveTemplates() end)
            end
            imgui.SameLine()
            if imgui.Selectable(toUi(t) .. "##tp" .. i, false) then ffi.copy(B.reply, toUi(t):sub(1, 500)) end
        end
        imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##tplnew", U("новый шаблон"), B.tpl, 160) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("Добавить шаблон"), V2(fs * 8, 0)) then
            local text = getBuf(B.tpl)
            post(function()
                local ok, msg = tplAdd(text)
                fmsg(msg)
                if ok then clearBuf(B.tpl) end
            end)
        end
    end }

    pages[4] = { fromUi("Мероприятия"), function()
        title(fromUi("Анонсы мероприятий"), fromUi("Готовые объявления отправляются кнопками через /aad."))
        imgui.Text(EU(fromUi("ID ведущего (для «Догони Инфернус»)"))) imgui.SameLine()
        imgui.PushItemWidth(fs * 5) imgui.InputText("##evid", B.evId, 12) imgui.PopItemWidth()
        imgui.Text(EU(fromUi("Приз для анонса (необязательно)"))) imgui.SameLine()
        imgui.PushItemWidth(fs * 14) imgui.InputText("##evprize", B.evPrize, 90) imgui.PopItemWidth()
        imgui.Spacing()
        for i, e in ipairs(EVENTS) do
            if imgui.Button(U(e[2]) .. "##e" .. i, V2(fs * 11, fs * 2)) then
                local key, arg = e, (getBuf(B.evId) .. " " .. getBuf(B.evPrize))
                post(function() announceEvent(key, arg) end)
            end
            if i % 3 ~= 0 then imgui.SameLine() end
        end
        imgui.Spacing()
        imgui.Separator()
        bigText(fromUi("Свой текст МП"), ACC)
        hint(fromUi("Введи свой текст без /aad [МП]. Несколько сообщений разделяй через ;;."))
        imgui.PushItemWidth(-1)
        imgui.InputTextWithHint("##evcustom", U(fromUi("Текст объявления МП")), B.evCustom, 512)
        imgui.PopItemWidth()
        if primary(fromUi("Отправить свой текст МП"), V2(0, fs * 2.2)) then
            local customText = getBuf(B.evCustom)
            post(function()
                if FH_CTRL.announceCustomMp(customText) then clearBuf(B.evCustom) end
            end)
        end
        imgui.Spacing()
        imgui.Separator()
        bigText(fromUi("Объявить победителя МП"), ACC)
        hint(fromUi("Укажи игровой ник победителя. Объявление будет отправлено в /aad."))
        imgui.PushItemWidth(math.max(fs * 14, imgui.GetContentRegionAvail().x))
        imgui.InputTextWithHint("##evwinner", U(fromUi("Ник победителя")), B.evWinner, 32)
        imgui.PopItemWidth()
        imgui.PushItemWidth(math.max(fs * 14, imgui.GetContentRegionAvail().x))
        imgui.InputTextWithHint("##evwinnerprize", U(fromUi("Приз победителю (необязательно)")), B.evWinnerPrize, 96)
        imgui.PopItemWidth()
        if primary(fromUi("Объявить победителя в /aad"), V2(0, fs * 2.2)) then
            local winner, prize = getBuf(B.evWinner), getBuf(B.evWinnerPrize)
            post(function()
                if FH_CTRL.announceMpWinner(winner, prize) then clearBuf(B.evWinner) clearBuf(B.evWinnerPrize) end
            end)
        end
    end }

    pages[10] = { fromUi("Транспорт"), function()
        if vehicleUi.screen == "admin" then
            bigText(fromUi("ТРАНСПОРТ"), ACC)
            hint(fromUi("Создание транспорта и административные действия разделены."))
            bigText(fromUi("СОЗДАНИЕ ТРАНСПОРТА"), ACC)
            if primary(fromUi("ОТКРЫТЬ КАТАЛОГ ТРАНСПОРТА  →"), V2(0, fs * 2.7)) then
                vehicleUi.screen = "catalog"
                vehicleUi.page = 1
                vehicleUi.lastQuery = ""
                vehicleUi.filter = "all"
                clearBuf(B.vehSearch)
            end
            imgui.Spacing()
            imgui.Separator()
            imgui.Spacing()
            bigText(fromUi("АДМИНИСТРИРОВАНИЕ"), ACC)
            local available = imgui.GetContentRegionAvail().x
            local buttonGap = fs * 0.45
            local buttonColumns = available >= fs * 30 and 2 or 1
            local buttonWidth = (available - buttonGap * (buttonColumns - 1)) / buttonColumns
            local adminButtons = {
                { "Заспавнить кары сервера", "##vehAdminSpawn", function() carsDo("spawn") end },
                { "Удалить админ-кары", "##vehAdminDelete", function() carsDo("dv") end },
                { "Удалить + заспавнить", "##vehAdminRespawn", function() carsDo("dvs") end },
                { "Заправить кары", "##vehAdminFuel", function() carsDo("fuel") end }
            }
            for i, item in ipairs(adminButtons) do
                if imgui.Button(U(fromUi(item[1])) .. item[2], V2(buttonWidth, fs * 2)) then post(item[3]) end
                if buttonColumns == 2 and i % 2 == 1 and i < #adminButtons then imgui.SameLine(0, buttonGap) end
            end
            hint(fromUi("Удаление админ-каров: сначала предупреждение в /a, через 15 секунд /dvall."))
            if imgui.Button(U(fromUi("Отменить удаление")) .. "##vehAdminCancel", V2(buttonWidth, fs * 1.9)) then
                post(function() stopVehicleTimer() end)
            end

        elseif vehicleUi.screen == "catalog" then
            if imgui.Button(U(fromUi("← Управление транспортом")) .. "##vehCatalogBack", V2(fs * 16, fs * 1.9)) then
                vehicleUi.screen = "admin"
                vehicleUi.selected = nil
            end
            imgui.Spacing()
            bigText(fromUi("КАТАЛОГ ТРАНСПОРТА"), ACC)
            hint(fromUi("Найди модель по названию, ID или дополнительному имени, затем нажми на карточку."))

            local searchWidth = math.max(fs * 8, imgui.GetContentRegionAvail().x - fs * 7)
            imgui.PushItemWidth(searchWidth)
            imgui.InputTextWithHint(
                "##vehCatalogSearch",
                U(fromUi("Поиск: название, ID, русский или английский вариант...")),
                B.vehSearch,
                64
            )
            imgui.PopItemWidth()
            imgui.SameLine()
            if imgui.Button(U(fromUi("Очистить")) .. "##vehSearchClear", V2(fs * 6, fs * 1.8)) then
                clearBuf(B.vehSearch)
                vehicleUi.lastQuery = ""
                vehicleUi.page = 1
            end

            local filters = {
                { "Все", "all" }, { "Авто", "cars" }, { "Мото", "moto" },
                { "Воздух", "air" }, { "Вода", "water" }, { "Работа", "work" }, { "Воен.", "military" }, { "RC", "rc" }
            }
            local filterWidth = imgui.GetContentRegionAvail().x
            local filterColumns = filterWidth >= fs * 42 and 7 or (filterWidth >= fs * 25 and 4 or 2)
            local filterGap = fs * 0.25
            local filterButtonWidth = (filterWidth - filterGap * (filterColumns - 1)) / filterColumns
            for i, filter in ipairs(filters) do
                local active = vehicleUi.filter == filter[2]
                if active then
                    imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(cfg.accent[1] * 0.72, cfg.accent[2] * 0.72, cfg.accent[3] * 0.72, 1))
                    imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1))
                end
                local clicked = imgui.Button(U(fromUi(filter[1])) .. "##vehFilter" .. filter[2], V2(filterButtonWidth, fs * 1.75))
                if active then imgui.PopStyleColor(2) end
                if clicked then
                    vehicleUi.filter = filter[2]
                    vehicleUi.page = 1
                end
                if i % filterColumns ~= 0 and i < #filters then imgui.SameLine(0, filterGap) end
            end

            local query = normalizeVehicleSearch(trim(getBuf(B.vehSearch)))
            if query ~= vehicleUi.lastQuery then
                vehicleUi.lastQuery = query
                vehicleUi.page = 1
            end
            local matches = {}
            for _, vehicle in ipairs(VEHICLE_CATALOG) do
                if vehicleMatchesSearch(vehicle, query) and vehicleMatchesFilter(vehicle, vehicleUi.filter) then
                    matches[#matches + 1] = vehicle
                end
            end
            local available = imgui.GetContentRegionAvail().x
            local columns = available >= fs * 58 and 3 or (available >= fs * 30 and 2 or 1)
            local pageSize = columns * 5
            local pageCount = math.max(1, math.ceil(#matches / pageSize))
            if vehicleUi.page > pageCount then vehicleUi.page = pageCount end
            hint(fromUi("Найдено: ") .. tostring(#matches) .. fromUi(" моделей • страница ") .. tostring(vehicleUi.page) .. " / " .. tostring(pageCount))
            imgui.Spacing()

            if #matches == 0 then
                if query ~= "" and vehicleUi.filter ~= "all" then
                    hint(fromUi("В этой категории совпадений нет. Выбери «Все» или подходящую категорию."))
                else
                    hint(fromUi("Ничего не найдено. Проверь название или ID модели."))
                end
            else
                local first = (vehicleUi.page - 1) * pageSize + 1
                local last = math.min(#matches, first + pageSize - 1)
                local cardGap = fs * 0.45
                local cardWidth = (imgui.GetContentRegionAvail().x - (columns - 1) * cardGap) / columns
                for i = first, last do
                    local vehicle = matches[i]
                    local cardText = vehicle.name
                        .. "\nID " .. tostring(vehicle.id) .. "  •  " .. vehicle.kind
                        .. (vehicle.alias ~= "" and ("\n" .. vehicle.alias) or "")
                    if imgui.Selectable(U(cardText) .. "##vehPick" .. tostring(vehicle.id), false, 0, V2(cardWidth, fs * 3.35)) then
                        vehicleUi.selected = vehicle.id
                        vehicleUi.color1 = 0
                        vehicleUi.color2 = 0
                        vehicleUi.turbo = 0
                        vehicleUi.temporary = 0
                        vehicleUi.screen = "configure"
                    end
                    if columns > 1 and (i - first + 1) % columns ~= 0 and i < last then imgui.SameLine(0, cardGap) end
                end
            end
            imgui.Spacing()
            if vehicleUi.page > 1 then
                if imgui.Button(U(fromUi("← Предыдущая")) .. "##vehPrev", V2(fs * 10, fs * 1.9)) then
                    vehicleUi.page = math.max(1, vehicleUi.page - 1)
                end
                imgui.SameLine()
            end
            hint(fromUi("Страница ") .. tostring(vehicleUi.page) .. " / " .. tostring(pageCount))
            if vehicleUi.page < pageCount then
                imgui.SameLine()
                if imgui.Button(U(fromUi("Следующая →")) .. "##vehNext", V2(fs * 10, fs * 1.9)) then
                    vehicleUi.page = math.min(pageCount, vehicleUi.page + 1)
                end
            end
        elseif vehicleUi.screen == "configure" then
            local selectedVehicle = vehicleUi.selected and VEHICLE_BY_ID[vehicleUi.selected] or nil
            if imgui.Button(U(fromUi("← К списку моделей")) .. "##vehBack", V2(fs * 15, fs * 1.9)) then
                vehicleUi.screen = "catalog"
            end
            if not selectedVehicle then
                hint(fromUi("Модель не найдена. Вернись в каталог и выбери транспорт снова."))
                vehicleUi.screen = "catalog"
            else
                imgui.Spacing()
                bigText(selectedVehicle.name, ACC)
                if selectedVehicle.alias ~= "" then hint(selectedVehicle.alias) end
                hint(fromUi("ID модели: ") .. tostring(selectedVehicle.id) .. "  |  " .. selectedVehicle.kind)
                imgui.Separator()
                imgui.Spacing()

                local function drawColorButton(slot, colorId)
                    local swatch = VEHICLE_COLOR_SWATCHES[colorId + 1]
                    if not swatch then return end
                    local textColor = swatch.luminance > 0.60
                        and imgui.ImVec4(0.04, 0.05, 0.07, 1)
                        or imgui.ImVec4(1, 1, 1, 1)
                    imgui.PushStyleColor(imgui.Col.Button, swatch.color)
                    imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(
                        math.min(1, swatch.color.x + 0.10),
                        math.min(1, swatch.color.y + 0.10),
                        math.min(1, swatch.color.z + 0.10), 1
                    ))
                    imgui.PushStyleColor(imgui.Col.Text, textColor)
                    local clicked = imgui.Button(
                        U(fromUi("ЦВЕТ ") .. tostring(slot) .. "  |  ID " .. tostring(colorId) .. "  |  #" .. swatch.hex)
                            .. "##vehColorSlot" .. tostring(slot),
                        V2(0, fs * 2.3)
                    )
                    imgui.PopStyleColor(3)
                    if clicked then
                        vehicleUi.colorSlot = slot
                        vehicleUi.colorPage = math.floor(colorId / 64) + 1
                        vehicleUi.screen = "palette"
                    end
                end

                hint(fromUi("Выбери цвет нажатием на образец. Сервер получит точный ID выбранного оттенка."))
                drawColorButton(1, vehicleUi.color1 or 0)
                drawColorButton(2, vehicleUi.color2 or 0)
                imgui.Spacing()

                local toggleAvailable = imgui.GetContentRegionAvail().x
                local twoToggles = toggleAvailable >= fs * 25
                local toggleWidth = twoToggles and ((toggleAvailable - fs * 0.6) / 2) or toggleAvailable
                local turboLabel = vehicleUi.turbo == 1 and fromUi("Turbo: 1 / ВКЛ") or fromUi("Turbo: 0 / ВЫКЛ")
                if imgui.Button(U(turboLabel) .. "##vehTurbo", V2(toggleWidth, fs * 2)) then
                    vehicleUi.turbo = vehicleUi.turbo == 1 and 0 or 1
                end
                if twoToggles then imgui.SameLine() end
                local tempLabel = vehicleUi.temporary == 1 and fromUi("Временный: 1 / ДА") or fromUi("Временный: 0 / НЕТ")
                if imgui.Button(U(tempLabel) .. "##vehTemporary", V2(toggleWidth, fs * 2)) then
                    vehicleUi.temporary = vehicleUi.temporary == 1 and 0 or 1
                end

                local colorOne = tonumber(vehicleUi.color1 or 0)
                local colorTwo = tonumber(vehicleUi.color2 or 0)
                local colorsValid = colorOne and colorTwo
                    and colorOne >= 0 and colorOne <= 255 and colorOne % 1 == 0
                    and colorTwo >= 0 and colorTwo <= 255 and colorTwo % 1 == 0
                local vehicleCommand = colorsValid and string.format(
                    "/veh %d %d %d %d %d",
                    selectedVehicle.id, colorOne, colorTwo, vehicleUi.turbo, vehicleUi.temporary
                ) or nil

                imgui.Spacing()
                if colorsValid then
                    hint(fromUi("Команда для сервера: ") .. vehicleCommand)
                else
                    imgui.TextColored(RED, EU(fromUi("Не удалось определить ID цвета.")))
                end
                hint(fromUi("Важно: сервер запрещает создавать автомобили в зелёной зоне."))
                imgui.Spacing()
                if primary(fromUi("ОТПРАВИТЬ /veh"), V2(0, fs * 2.3)) then
                    if vehicleCommand then
                        local commandToSend = vehicleCommand
                        post(function()
                            if safeSend(commandToSend) then
                                fmsg(fromUi("Команда /veh отправлена."))
                            else
                                fmsg(fromUi("Не удалось отправить /veh. Проверь подключение к серверу."))
                            end
                        end)
                    else
                        fmsg(fromUi("Проверь выбранные цвета."))
                    end
                end
            end

        elseif vehicleUi.screen == "palette" then
            if imgui.Button(U(fromUi("← Назад к настройке")) .. "##vehPaletteBack", V2(fs * 15, fs * 1.9)) then
                vehicleUi.screen = "configure"
            end
            imgui.Spacing()
            bigText(fromUi("ПАЛИТРА ЦВЕТОВ SA-MP"), ACC)
            hint(fromUi("Выбери настоящий ID цвета. В палитре 256 оттенков, включая цвета SA-MP 0.3x."))
            hint(fromUi("Сейчас выбирается цвет: ") .. tostring(vehicleUi.colorSlot or 1))
            local colorFirst = ((vehicleUi.colorPage or 1) - 1) * 64
            local colorLast = math.min(255, colorFirst + 63)
            local paletteWidth = imgui.GetContentRegionAvail().x
            local colorColumns = math.max(4, math.min(12, math.floor(paletteWidth / math.max(fs * 3.2, 1))))
            local colorGap = fs * 0.22
            local colorCellWidth = (paletteWidth - colorGap * (colorColumns - 1)) / colorColumns
            for colorId = colorFirst, colorLast do
                local swatch = VEHICLE_COLOR_SWATCHES[colorId + 1]
                if swatch then
                    local textColor = swatch.luminance > 0.60
                        and imgui.ImVec4(0.04, 0.05, 0.07, 1)
                        or imgui.ImVec4(1, 1, 1, 1)
                    imgui.PushStyleColor(imgui.Col.Button, swatch.color)
                    imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(
                        math.min(1, swatch.color.x + 0.10),
                        math.min(1, swatch.color.y + 0.10),
                        math.min(1, swatch.color.z + 0.10), 1
                    ))
                    imgui.PushStyleColor(imgui.Col.Text, textColor)
                    local chosen = imgui.Button(
                        tostring(colorId) .. "##vehColorChoice" .. tostring(colorId),
                        V2(colorCellWidth, fs * 2.25)
                    )
                    imgui.PopStyleColor(3)
                    if chosen then
                        if vehicleUi.colorSlot == 1 then
                            vehicleUi.color1 = colorId
                        else
                            vehicleUi.color2 = colorId
                        end
                        vehicleUi.screen = "configure"
                    end
                    if (colorId - colorFirst + 1) % colorColumns ~= 0 and colorId < colorLast then
                        imgui.SameLine(0, colorGap)
                    end
                end
            end
            imgui.Spacing()
            if vehicleUi.colorPage > 1 then
                if imgui.Button(U(fromUi("← Цвета")) .. "##vehPalettePrev", V2(fs * 8, fs * 1.8)) then
                    vehicleUi.colorPage = math.max(1, vehicleUi.colorPage - 1)
                end
                imgui.SameLine()
            end
            hint(fromUi("Набор ") .. tostring(vehicleUi.colorPage) .. " / 4  •  ID " .. tostring(colorFirst) .. "-" .. tostring(colorLast))
            if vehicleUi.colorPage < 4 then
                imgui.SameLine()
                if imgui.Button(U(fromUi("Следующие →")) .. "##vehPaletteNext", V2(fs * 9, fs * 1.8)) then
                    vehicleUi.colorPage = math.min(4, vehicleUi.colorPage + 1)
                end
            end
        end
    end }

local function selNames()
        local names = {}
        for i, r in ipairs(ROLES) do if sel.roles[i] then names[#names + 1] = r[3] end end
        return names
    end


    pages[12] = { fromUi("Главная"), function()
        title(fromUi("Главная"), fromUi("Быстрые действия и состояние"))
        local active = CHK and CHK.active
        local checkedCount = (CHK and CHK.list and #CHK.list) or 0
        local reportCount = type(reports) == "table" and #reports or 0
        local stats = {}
        if FH_CTRL.prefs.dashReports ~= false then stats[#stats + 1] = { "Репортов в списке", tostring(reportCount), ACC, "Текущая очередь" } end
        if FH_CTRL.prefs.dashAutomp ~= false then stats[#stats + 1] = { "Авто-/mp", cfg.automp and "ВКЛ" or "ВЫКЛ", cfg.automp and GREEN or GRAY, "Автоматизация мероприятий" } end
        if FH_CTRL.prefs.dashChecks ~= false then stats[#stats + 1] = { "Проверка активности", active and tostring(checkedCount) or "НЕТ", active and GREEN or GRAY, active and "Игроков в проверке" or "Сейчас не запущена" } end
        if FH_CTRL.prefs.dashNotifications ~= false then stats[#stats + 1] = { "УВЕДОМЛЕНИЯ", tostring(#FH_CTRL.data.notifications), YEL, "Событий в центре уведомлений" } end
        local available = imgui.GetContentRegionAvail().x
        local columns = available >= fs * 43 and 4 or (available >= fs * 20 and 2 or 1)
        local gap = fs * 0.45
        local tileW = (available - gap * (columns - 1)) / columns
        for i, item in ipairs(stats) do
            imgui.BeginChild("##dashMetric" .. i, V2(tileW, fs * 4.2), false)
            hint(fromUi(item[1]))
            imgui.Spacing()
            bigText(item[2], item[3])
            hint(fromUi(item[4]))
            imgui.EndChild()
            if i % columns ~= 0 and i < #stats then imgui.SameLine(0, gap) end
        end
        if #stats == 0 then hint(fromUi("Карточки статистики скрыты. Настрой их в разделе «Настройки».")) end

        local actionGroups = {
            { "ПРОВЕРКИ И РЕПОРТЫ", { { "Проверка активности", 13 }, { "Список репортов", 3 }, { "Центр уведомлений", 16 } } },
            { "АДМИНИСТРИРОВАНИЕ", { { "Фракции", 5 }, { "Транспорт", 10 }, { "Занять место", 9 }, { "Норма", 14 } } },
            { "МЕРОПРИЯТИЯ И ИНСТРУМЕНТЫ", { { "Раздача призов", 2 }, { "Мероприятия", 4 }, { "Автоматизация и биндер", 6 }, { "Памятки и шпаргалки", 7 }, { "Информация сервера", 11 }, { "Профили и резервные копии", 18 } } }
        }
        if FH_CTRL.prefs.dashQuickActions ~= false then
            for groupIndex, group in ipairs(actionGroups) do
                imgui.Spacing()
                imgui.TextColored(ACC, EU(fromUi(group[1])))
                local width = imgui.GetContentRegionAvail().x
                local actionColumns = width >= fs * 42 and 3 or (width >= fs * 21 and 2 or 1)
                local actionGap = fs * 0.45
                local buttonW = (width - actionGap * (actionColumns - 1)) / actionColumns
                for i, action in ipairs(group[2]) do
                    if imgui.Button(U(fromUi(action[1])) .. "##dashAction" .. groupIndex .. "_" .. i, V2(buttonW, fs * 2.15)) then G.page = action[2] end
                    if i % actionColumns ~= 0 and i < #group[2] then imgui.SameLine(0, actionGap) end
                end
            end
        else
            hint(fromUi("Быстрые действия скрыты. Их можно вернуть в настройках главной панели."))
        end
        if FH_CTRL.prefs.dashActivity ~= false then
            imgui.Spacing()
            imgui.BeginChild("##dashActivity", V2(0, fs * 4.2), false)
            imgui.TextColored(ACC, EU(fromUi("ПОСЛЕДНЯЯ АКТИВНОСТЬ")))
            hint(fromUi("Недавние события, зарегистрированные помощником."))
            imgui.Spacing()
            local shown = 0
            for i = 1, math.min(3, #FH_CTRL.data.activity) do
                local event = FH_CTRL.data.activity[i]
                imgui.TextColored(GRAY, EU(tostring(event.time or "") .. "  /  " .. tostring(event.kind or "")))
                imgui.TextWrapped(EU(tostring(event.text or "")))
                shown = shown + 1
                if i < math.min(3, #FH_CTRL.data.activity) then imgui.Separator() end
            end
            if shown == 0 then hint(fromUi("Пока нет событий. Активность появится здесь после работы помощника.")) end
            imgui.EndChild()
        end
    end }
    pages[13] = { "Проверка", function()
        title("Проверка активности")
        hint("Выберите должности или набор. Если никого не выбрать - общая проверка.")
        local presetAvailable = imgui.GetContentRegionAvail().x
        local presetColumns = presetAvailable >= fs * 48 and 3 or (presetAvailable >= fs * 24 and 2 or 1)
        local presetGap = fs * 0.35
        local presetButtonWidth = (presetAvailable - presetGap * (presetColumns - 1)) / presetColumns
        for i, p in ipairs(CHK_PRESETS) do
            if imgui.Button(U(p[1]) .. "##pre" .. i, V2(presetButtonWidth, fs * 1.8)) then
                sel.roles = {}
                for _, k in ipairs(p[2]) do
                    for ri, r in ipairs(ROLES) do if r[1] == k then sel.roles[ri] = true end end
                end
            end
            if i % presetColumns ~= 0 and i < #CHK_PRESETS then imgui.SameLine() end
        end
        if imgui.Button(U("Сбросить") .. "##prer", V2(fs * 7, fs * 1.8)) then sel.roles = {} end
        imgui.Spacing()
        local roleAvailable = imgui.GetContentRegionAvail().x
        local roleColumns = roleAvailable >= fs * 29 and 3 or (roleAvailable >= fs * 18 and 2 or 1)
        local roleGap = fs * 0.4
        local roleButtonWidth = (roleAvailable - roleGap * (roleColumns - 1)) / roleColumns
        local function roleBtn(i)
            if imgui.Selectable(U(ROLES[i][2]) .. "##crole" .. i, sel.roles[i] == true, 0, V2(roleButtonWidth, fs * 1.6)) then
                sel.roles[i] = not sel.roles[i]
            end
        end
        local function drawRoleRange(first, last)
            for i = first, last do
                roleBtn(i)
                if (i - first + 1) % roleColumns ~= 0 and i < last then imgui.SameLine() end
            end
        end
        imgui.TextColored(ACC, EU("Руководящие"))
        drawRoleRange(1, 7)
        imgui.Spacing() imgui.TextColored(ACC, EU("Следящие (ГС, ЗГС, ПГС по структурам)"))
        drawRoleRange(8, #ROLES)
        imgui.Spacing()
        imgui.Text(EU("Ответ")) imgui.SameLine()
        imgui.PushItemWidth(fs * 6) imgui.InputText("##chkword", B.chkWord, 20) imgui.PopItemWidth()
        imgui.SameLine() imgui.Text(EU("Секунд")) imgui.SameLine()
        imgui.PushItemWidth(fs * 4) imgui.InputText("##chksecs", B.chkSecs, 6) imgui.PopItemWidth()
        imgui.SameLine() hint("(0 - без таймера)")
        local word = trim(getBuf(B.chkWord))
        local secs = tonumber(getBuf(B.chkSecs)) or 0
        imgui.Spacing()
        imgui.TextColored(YEL, EU("Что уйдёт в /a:"))
        local lines = chkLines(selNames(), word, secs)
        for _, l in ipairs(lines) do imgui.TextWrapped(EU(l)) end
        imgui.Spacing()
        local bw = V2(fs * 11, fs * 2.2)
        if primary("Начать проверку##chkgo", bw) then
            local names = selNames()
            post(function() sayA1(names, { word = word, seconds = secs }) end)
        end
        imgui.SameLine()
        if imgui.Button(U("Завершить и объявить") .. "##chkfin", bw) then post(function() chkEnd(true) end) end
        imgui.SameLine()
        if imgui.Button(U("Итог окном") .. "##chkres", bw) then post(chkShow) end
        imgui.Spacing()
        if CHK and CHK.active then imgui.TextColored(GREEN, EU("Идёт проверка. Отметились: " .. #CHK.list))
        else imgui.TextColored(GRAY, EU("Проверка не идёт. Последний результат: " .. #CHK.list)) end
        imgui.BeginChild("##chkans", V2(0, fs * 7), false)
        if #CHK.list == 0 then hint("Пока никто не ответил.") end
        for i, e in ipairs(CHK.list) do
            imgui.TextWrapped(EU(i .. ". " .. e.name .. (e.id and ("[" .. e.id .. "]") or "")))
            imgui.TextColored(GRAY, EU("через " .. e.sec .. " сек."))
        end
        imgui.EndChild()
    end }

    pages[11] = { "\208\152\208\189\209\132\208\190\209\128\208\188\208\176\209\134\208\184\209\143", function()
        title("\208\152\208\189\209\132\208\190\209\128\208\188\208\176\209\134\208\184\209\143", "\208\158\208\177\209\138\209\143\208\178\208\187\208\181\208\189\208\184\209\143\044\032\208\191\209\128\208\176\208\178\208\184\208\187\208\176\032\208\184\032\208\190\209\130\208\178\208\181\209\130\209\139\032\208\187\208\184\208\180\208\181\209\128\208\176\208\188")
        local bw = V2(fs * 14, fs * 2.2)
        local function action(id, label, fn)
            if imgui.Button(U(label) .. "##info" .. id, bw) then post(fn) end
        end

        imgui.TextColored(ACC, EU("\208\158\208\145\208\170\208\175\208\146\208\155\208\149\208\157\208\152\208\175"))
        action(1, "\208\159\209\128\208\176\208\178\208\184\208\187\208\176\032\208\187\208\184\208\180\208\181\209\128\208\176\208\188", function() infoDo("rules") end)
        action(2, "\208\152\208\189\209\132\208\190\209\128\208\188\208\176\209\134\208\184\209\143\032\208\184\208\179\209\128\208\190\208\186\208\176\208\188", function() infoDo("inf") end)
        action(3, "\208\144\208\186\209\134\208\184\209\143\032\208\183\208\176\032\208\190\208\189\208\187\208\176\208\185\208\189", function() infoDo("time") end)
        if imgui.Button(U("\208\146\209\129\209\130\209\131\208\191\208\187\208\181\208\189\208\184\208\181\032\208\186\032\209\128\208\176\208\183\208\180\208\176\209\135\208\181") .. "##info4", bw) then
            post(function() infoDo("intro", getBuf(B.gwPrize)) end)
        end
        hint("\208\159\209\128\208\184\208\183\032\208\180\208\187\209\143\032\208\178\209\129\209\130\209\131\208\191\208\187\208\181\208\189\208\184\209\143\032\208\177\208\181\209\128\209\145\209\130\209\129\209\143\032\208\184\208\183\032\208\191\208\190\208\187\209\143\032\209\128\208\176\208\183\208\180\208\176\209\135\208\184\032\208\189\208\176\032\209\129\209\130\209\128\208\176\208\189\208\184\209\134\208\181\032\194\171\208\160\208\176\208\183\208\180\208\176\209\135\208\184\194\187\046")

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, EU("\208\159\208\144\208\156\208\175\208\162\208\154\208\152\032\208\152\032\208\159\208\160\208\144\208\146\208\152\208\155\208\144"))
        action(5, "\208\159\209\128\208\176\208\178\208\184\208\187\208\176\032\208\186\208\176\208\191\209\130\208\190\208\178", function() infoDo("capt") end)
        action(6, "\208\159\209\128\208\176\208\178\208\184\208\187\208\176\032\208\177\208\184\208\183\208\178\208\176\209\128\208\190\208\178", function() infoDo("biz") end)

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, EU("\208\146\208\158\208\159\208\160\208\158\208\161\208\171\032\208\155\208\152\208\148\208\149\208\160\208\144\208\156"))
        hint("\208\146\209\139\208\177\208\181\209\128\208\184\209\130\208\181\032\208\189\208\190\208\188\208\181\209\128\032\208\178\208\190\208\191\209\128\208\190\209\129\208\176\046\032\208\158\209\130\208\178\208\181\209\130\032\208\191\208\190\209\143\208\178\208\184\209\130\209\129\209\143\032\209\130\208\190\208\187\209\140\208\186\208\190\032\209\131\032\208\178\208\176\209\129\032\208\178\032\209\135\208\176\209\130\208\181\046")
        for i = 1, #VOPROS do
            if imgui.Button(tostring(i) .. "##infoq" .. i, V2(fs * 3, fs * 2)) then
                local n = i
                post(function() infoDo("q", tostring(n)) end)
            end
            if i % 5 ~= 0 and i < #VOPROS then imgui.SameLine() end
        end
    end }

    pages[5] = { "Фракции", function()
        title("Наборы, отборы, лидерки")
        imgui.BeginChild("##frlist", V2(0, fs * 11), false)
        for i, f in ipairs(FRACTIONS) do
            if imgui.Selectable(U(f[2]) .. "##f" .. i, sel.fraction == i) then sel.fraction = i end
        end
        imgui.EndChild()
        local f = FRACTIONS[sel.fraction]
        imgui.Spacing()
        if not f then hint("Выберите фракцию.") return end
        imgui.TextColored(YEL, EU(f[2]))
        if imgui.Button(U("Набор (/o)"), V2(fs * 9, fs * 2)) then post(function() recruit(f) end) end
        imgui.SameLine()
        if imgui.Button(U("Отбор (/aad)"), V2(fs * 9, fs * 2)) then post(function() tryoutAad(f) end) end
        imgui.SameLine()
        if imgui.Button(U("Отбор (/o)"), V2(fs * 9, fs * 2)) then post(function() tryoutO(f) end) end
        if imgui.Button(U("Взять лидерку"), V2(fs * 9, fs * 2)) then post(function() tempLeader(f) end) end
    end }

    local bindDelayBuf = imgui.new.int(SEND_GAP)
    pages[6] = { fromUi("Автоматизация"), function()
        title(fromUi("Конструктор сценариев"), fromUi("Собирай последовательности из шагов, настраивай паузы и запускай вручную."))
        hint(fromUi("Запуск только кнопкой. Остановка доступна во время выполнения."))
        imgui.Text(EU(fromUi("Поиск бинда")))
        imgui.PushItemWidth(-1) imgui.InputText("##bindsearch", bindSearch, 64) imgui.PopItemWidth()
        local bq = lower1251(trim(getBuf(bindSearch)))
        local names = sortedBindNames()
        imgui.BeginChild("##bindlist", V2(fs * 12, fs * 10), false)
        for _, n in ipairs(names) do
            if bq == "" or lower1251(n):find(bq, 1, true) then
                if imgui.Selectable(U(n) .. "##b" .. n, sel.bind == n) then
                    sel.bind = n
                    sel.bindLine = 0
                    if binds[n] then bindDelayBuf[0] = binds[n].delay end
                end
            end
        end
        imgui.EndChild()
        imgui.SameLine()
        imgui.BeginChild("##bindinfo", V2(0, fs * 10), false)
        local b = binds[sel.bind]
        if b then
            imgui.TextColored(YEL, EU(sel.bind .. "  (" .. fromUi("пауза") .. " " .. b.delay .. " мс)"))
            local category = fromUi("Пользовательские")
            if sel.bind:match("^ban") or sel.bind:match("^kick") or sel.bind:match("^mute") or sel.bind:match("^jail") or sel.bind:match("^warn") then category = fromUi("Модерация")
            elseif sel.bind:match("^info") or sel.bind:match("^rule") or sel.bind:match("^help") then category = fromUi("Справка")
            elseif sel.bind:match("^gw") or sel.bind:match("^ev") or sel.bind:match("^event") then category = fromUi("События") end
            imgui.TextColored(GRAY, EU(fromUi("Категория: ") .. category))
            imgui.Text(EU(fromUi("Пауза между шагами, мс")))
            imgui.PushItemWidth(fs * 9)
            if imgui.InputInt("##automationDelay", bindDelayBuf, 0) then
                local updatedDelay = math.max(300, math.min(10000, tonumber(bindDelayBuf[0]) or SEND_GAP))
                bindDelayBuf[0] = updatedDelay
                local selectedName = sel.bind
                post(function()
                    if binds[selectedName] then
                        binds[selectedName].delay = updatedDelay
                        saveBinds()
                        FH_CTRL.record(fromUi("Автоматизация"), fromUi("Изменена пауза: ") .. selectedName)
                    end
                end)
            end
            imgui.PopItemWidth()
            for i, l in ipairs(b.lines) do
                if imgui.Selectable(toUi(i .. ". " .. l) .. "##bindline" .. i, sel.bindLine == i) then
                    sel.bindLine = i
                    ffi.copy(B.bindLine, cutUtf8(toUi(l), 255))
                end
            end
        else hint(fromUi("Выбери бинд слева или создай новый ниже.")) end
        imgui.EndChild()
        if b and sel.bindLine > 0 and b.lines[sel.bindLine] then
            local name = sel.bind
            imgui.PushItemWidth(-fs * 10) imgui.InputText("##bindlineedit", B.bindLine, 256) imgui.PopItemWidth()
            imgui.SameLine()
            if imgui.Button(U(fromUi("Сохранить строку")) .. "##savebindline") then
                local idx, value = sel.bindLine, trim(getBuf(B.bindLine))
                if value ~= "" then post(function()
                    if binds[name] and binds[name].lines[idx] then
                        binds[name].lines[idx] = value
                        saveBinds()
                        FH_CTRL.record(fromUi("Биндер"), fromUi("Изменена строка: ") .. name)
                    end
                end) end
            end
            imgui.SameLine()
            if imgui.Button(U(fromUi("Удалить строку")) .. "##delbindline") then
                local idx = sel.bindLine
                post(function()
                    if binds[name] and binds[name].lines[idx] then
                        table.remove(binds[name].lines, idx)
                        if #binds[name].lines == 0 then bindDelete(name) sel.bind = "" else saveBinds() end
                        sel.bindLine = 0
                        clearBuf(B.bindLine)
                    end
                end)
            end
        end
        if b then
            local name = sel.bind
            if FH_CTRL.isBinderRunning() then
                if primary(fromUi("Остановить выполнение"), V2(fs * 13, fs * 2)) then post(function() FH_CTRL.stopBind() end) end
            else
                if primary(fromUi("Запустить сценарий"), V2(fs * 13, fs * 2)) then post(function() runBind(name, "") end) end
            end
            if not bindRunning then
                imgui.SameLine()
                if imgui.Button(U(fromUi("Удалить бинд")), V2(fs * 9, fs * 2)) then post(function() bindDelete(name) sel.bind = "" end) end
            end
        end
        hint(fromUi("Шаги разделяй через ;; или &. Для паузы перед шагом используй {wait(1500)}. Лимит: 20 шагов; остановка: кнопка выше."))
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, EU(fromUi("Новый бинд / добавить строки")))
        imgui.PushItemWidth(fs * 10) imgui.InputTextWithHint("##bname", U(fromUi("название")), B.bindName, 24) imgui.PopItemWidth()
        imgui.SameLine() imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##btext", U(fromUi("текст; строки через ;;")), B.bindText, 256) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U(fromUi("Добавить")), V2(fs * 6, 0)) then
            local name, text = trim(getBuf(B.bindName)):lower(), getBuf(B.bindText)
            post(function()
                local ok, msg, n2 = bindAdd(name, text)
                bmsg(msg)
                if ok then sel.bind = n2 clearBuf(B.bindText) end
            end)
        end
    end }

    pages[7] = { "Шпаргалки", function()
        title("Свои заметки")
        imgui.BeginChild("##notelist", V2(fs * 12, fs * 10), false)
        for i, n in ipairs(notes) do
            if imgui.Selectable(toUi(n.title) .. "##n" .. i, sel.note == i) then sel.note = i end
        end
        imgui.EndChild()
        imgui.SameLine()
        imgui.BeginChild("##noteinfo", V2(0, fs * 10), false)
        local n = notes[sel.note]
        if n then for _, l in ipairs(n.lines) do imgui.TextWrapped(EU(l)) end
        else hint("Выберите заметку слева или создайте новую ниже.") end
        imgui.EndChild()
        if n and imgui.Button(U("Удалить заметку"), V2(fs * 10, fs * 2)) then
            local idx = sel.note
            post(function() table.remove(notes, idx) saveNotes() sel.note = 0 end)
        end
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, EU("Новая заметка / добавить строку"))
        imgui.PushItemWidth(fs * 10) imgui.InputTextWithHint("##ntitle", U("название"), B.noteTitle, 48) imgui.PopItemWidth()
        imgui.SameLine() imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##ntext", U("текст; несколько строк через ;;"), B.noteText, 256) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("Сохранить"), V2(fs * 6, 0)) then
            local t, x = getBuf(B.noteTitle), getBuf(B.noteText)
            post(function()
                local ok, msg = noteAdd(t, x)
                fmsg(msg)
                if ok then clearBuf(B.noteText) end
            end)
        end
    end }

    local function applyColors()
        cfg.accent = { accBuf[0], accBuf[1], accBuf[2] }
        cfg.bg = { bgBuf[0], bgBuf[1], bgBuf[2] }
        ACC = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1)
        applyStyle()
        post(saveCfg)
    end
    local PRESETS = {
        { "Аметист", 0.72, 0.31, 0.94 }, { "Синяя", 0.26, 0.62, 0.96 },
        { "Красная", 0.92, 0.30, 0.30 }, { "Зелёная", 0.30, 0.78, 0.45 },
        { "Оранжевая", 0.98, 0.58, 0.20 },
    }

    pages[8] = { "Настройки", function()
        title("Оформление окна")
        imgui.Text(EU("Цвет акцента")) imgui.PushItemWidth(fs * 16)
        if imgui.ColorEdit3("##acc", accBuf) then applyColors() end
        imgui.PopItemWidth()
        imgui.Text(EU("Цвет фона")) imgui.PushItemWidth(fs * 16)
        if imgui.ColorEdit3("##bg", bgBuf) then applyColors() end
        imgui.PopItemWidth()
        imgui.Spacing() imgui.Text(EU("Готовые цвета акцента:"))
        for i, p in ipairs(PRESETS) do
            if imgui.Button(U(p[1]) .. "##pr" .. i, V2(fs * 8, fs * 1.8)) then
                accBuf[0], accBuf[1], accBuf[2] = p[2], p[3], p[4]
                applyColors()
            end
            if i < #PRESETS then imgui.SameLine() end
        end
        if imgui.Button(U("Сбросить цвета"), V2(fs * 10, fs * 1.8)) then
            accBuf[0], accBuf[1], accBuf[2] = 0.72, 0.31, 0.94
            bgBuf[0], bgBuf[1], bgBuf[2] = 0.035, 0.042, 0.075
            cfg.alpha = 0.97
            applyColors()
        end
        imgui.Spacing()
        if imgui.Checkbox(U("Лёгкий режим (если окно лагает)"), liteBuf) then
            cfg.lite = liteBuf[0] and true or false
            applyStyle()
            post(saveCfg)
        end
        hint("Убирает блики и прозрачность окна - заметно меньше нагрузка на телефоне.")
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("Мероприятия")
        if imgui.Checkbox(U("После анонса МП вводить /mp и нажимать 1-ю строку"), autoBuf) then
            cfg.automp = autoBuf[0] and true or false
            post(saveCfg)
        end
        hint("То же вручную: /mpa. Переключатель командой: /fhset automp on|off.")
        if imgui.Checkbox(U(fromUi("Авто /hp при сильном повреждении машины")), autoHpBuf) then
            FH_CTRL.prefs.autoHp = autoHpBuf[0] and true or false
            FH_CTRL.savePrefs()
        end
        hint(fromUi("Отправляет /hp один раз, когда ты за рулём и прочность машины не выше 350/1000."))
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("ИИ-ответы на репорты")
        hint("Любой сервис с OpenAI-совместимым API (chat/completions). Нужны библиотеки effil и requests.")
        hint("Ключ хранится в moonloader/config/FilippHelper_settings.txt - не выкладывайте этот файл.")
        local pw = (imgui.InputTextFlags and imgui.InputTextFlags.Password) or 0
        imgui.Text(EU("Адрес API")) imgui.PushItemWidth(-1) imgui.InputText("##aiurl", B.aiUrl, 200) imgui.PopItemWidth()
        imgui.Text(EU("Ключ API")) imgui.PushItemWidth(-1) imgui.InputText("##aikey", B.aiKey, 200, pw) imgui.PopItemWidth()
        imgui.Text(EU("Модель")) imgui.PushItemWidth(-1) imgui.InputText("##aimodel", B.aiModel, 60) imgui.PopItemWidth()
        imgui.Text(EU("Инструкция для ИИ (правила вашего сервера, стиль ответа)"))
        imgui.PushItemWidth(-1) imgui.InputText("##aiprompt", B.aiPrompt, 690) imgui.PopItemWidth()
        if imgui.Button(U("Сохранить") .. "##aisave", V2(fs * 9, fs * 2)) then post(function() saveAi() fmsg("Настройки ИИ сохранены.") end) end
        imgui.SameLine()
        if imgui.Button(U("Сохранить и проверить") .. "##aitest", V2(fs * 12, fs * 2)) then post(function() saveAi() AI.test() end) end
        if AI.status ~= "" then imgui.TextWrapped(EU(AI.status)) end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("Персонализация и уведомления")
        if imgui.Checkbox(U("Компактная навигация"), compactBuf) then
            cfg.compactUi = compactBuf[0] and true or false
            post(saveCfg)
        end
        if imgui.Checkbox(U("Всплывающие уведомления"), toastBuf) then
            FH_CTRL.prefs.toast = toastBuf[0] and true or false
            if not FH_CTRL.prefs.toast then FH_CTRL.data.toasts = {} end
            FH_CTRL.savePrefs()
        end
        imgui.Text(EU("Длительность уведомления (2-8 сек)"))
        imgui.PushItemWidth(fs * 10)
        if imgui.InputInt("##toastDuration", toastDurationBuf, 0) then
            FH_CTRL.prefs.toastDuration = math.max(2, math.min(8, tonumber(toastDurationBuf[0]) or 4))
            toastDurationBuf[0] = FH_CTRL.prefs.toastDuration
            FH_CTRL.savePrefs()
        end
        imgui.PopItemWidth()
        imgui.Text(EU(fromUi("Расположение уведомлений")))
        local toastPositionOptions = { { "Справа", 1 }, { "По центру", 2 }, { "Слева", 3 } }
        local toastPositionWidth = imgui.GetContentRegionAvail().x
        local toastPositionGap = fs * 0.30
        local toastPositionButtonWidth = (toastPositionWidth - toastPositionGap * 2) / 3
        for i, option in ipairs(toastPositionOptions) do
            local selected = tonumber(FH_CTRL.prefs.toastPosition) == option[2]
            if selected then
                imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(cfg.accent[1] * 0.70, cfg.accent[2] * 0.70, cfg.accent[3] * 0.70, 1))
                imgui.PushStyleColor(imgui.Col.ButtonHovered, ACC)
            end
            local clicked = imgui.Button(U(fromUi(option[1])) .. "##toastPosition" .. option[2], V2(toastPositionButtonWidth, fs * 1.8))
            if selected then imgui.PopStyleColor(2) end
            if clicked then
                FH_CTRL.prefs.toastPosition = option[2]
                FH_CTRL.savePrefs()
                FH_CTRL.toast("ByFilippHelper", fromUi("Положение уведомлений: " .. option[1]), "success")
            end
            if i < #toastPositionOptions then imgui.SameLine(0, toastPositionGap) end
        end
        title("О скрипте")
        imgui.Text(EU("ByFilippHelper - крутой помощник администратора: репорты, раздачи, проверки,"))
        imgui.Text(EU("биндер, норма лидеров и следящих. Версия " .. VERSION .. "."))
        imgui.Spacing()
        imgui.Spacing()
        title(fromUi("Масштаб, текст и анимации"))
        local function scaleStepper(label, key, buffer, minValue, maxValue, step, suffix)
            imgui.Text(EU(fromUi(label)))
            if imgui.Button(U("−") .. "##" .. key .. "Down", V2(fs * 3.2, fs * 1.8)) then
                local value = math.max(minValue, math.min(maxValue, (tonumber(buffer[0]) or 1.0) - step))
                buffer[0] = value
                FH_CTRL.prefs[key] = value
                FH_CTRL.savePrefs()
            end
            imgui.SameLine()
            imgui.TextColored(ACC, EU(string.format("%.2fx", tonumber(buffer[0]) or 1.0) .. (suffix or "")))
            imgui.SameLine()
            if imgui.Button(U("+") .. "##" .. key .. "Up", V2(fs * 3.2, fs * 1.8)) then
                local value = math.max(minValue, math.min(maxValue, (tonumber(buffer[0]) or 1.0) + step))
                buffer[0] = value
                FH_CTRL.prefs[key] = value
                FH_CTRL.savePrefs()
            end
        end
        scaleStepper("Масштаб интерфейса (применится после перезапуска)", "uiScale", uiScaleBuf, 0.80, 1.25, 0.05)
        scaleStepper("Размер текста", "fontScale", fontScaleBuf, 0.80, 1.35, 0.05)
        if imgui.Checkbox(U(fromUi("Плавные анимации интерфейса")), animationsBuf) then FH_CTRL.prefs.animations = animationsBuf[0] and true or false FH_CTRL.savePrefs() end
        local hotkeyNames = { "Ctrl + K", "Ctrl + Space", "Ctrl + Shift + F" }
        local hotkeyIndex = math.max(1, math.min(3, tonumber(FH_CTRL.prefs.searchHotkey) or 1))
        imgui.Text(EU(fromUi("Глобальный поиск: ") .. hotkeyNames[hotkeyIndex]))
        if imgui.Button(U(fromUi("Изменить сочетание поиска")) .. "##fhChangeSearchHotkey", V2(fs * 18, fs * 1.8)) then
            FH_CTRL.prefs.searchHotkey = (hotkeyIndex % #hotkeyNames) + 1
            FH_CTRL.savePrefs()
        end
        hint(fromUi("Быстрый переход: Ctrl+1 — главная, Ctrl+2 — репорты, Ctrl+3 — уведомления, Ctrl+4 — Binder, Ctrl+5 — проверка, Ctrl+6 — настройки."))
        imgui.Spacing()
        title(fromUi("Карточки главной панели"))
        local function dashboardToggle(label, key, buffer)
            if imgui.Checkbox(U(fromUi(label)), buffer) then FH_CTRL.prefs[key] = buffer[0] and true or false FH_CTRL.savePrefs() end
        end
        dashboardToggle("Репорты", "dashReports", dashReportsBuf)
        dashboardToggle("Автоматизация /mp", "dashAutomp", dashAutompBuf)
        dashboardToggle("Проверка активности", "dashChecks", dashChecksBuf)
        dashboardToggle("Количество уведомлений", "dashNotifications", dashNotificationsBuf)
        dashboardToggle("Быстрые действия", "dashQuickActions", dashQuickActionsBuf)
        dashboardToggle("Последняя активность", "dashActivity", dashActivityBuf)
        imgui.Spacing()
        imgui.Text("Author: ByFilipp")
    end }

    pages[9] = { "Занять", function()
        title("Занять задачу")
        hint("Нажмите кнопку - в /a три раза подряд уйдёт «z ...».")
        imgui.Spacing()
        for i, c in ipairs(CLAIMS) do
            if imgui.Button(toUi("z " .. c[2]) .. "##z" .. i, V2(fs * 11, fs * 2)) then
                local txt = c[2]
                post(function() claim(txt) end)
            end
            if i % 3 ~= 0 then imgui.SameLine() end
        end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        imgui.Text(EU("Свой текст (после «z »)"))
        imgui.PushItemWidth(-fs * 7) imgui.InputText("##claimtext", B.claim, 64) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("Занять") .. "##claimgo", V2(fs * 6, 0)) then
            local txt = getBuf(B.claim)
            post(function() claim(txt) end)
        end
    end }

    local function guarded(fn)
        local ok, err = pcall(fn)
        if not ok then
            G.errors = G.errors + 1
            pcall(FH_CTRL.captureError, "GUI", err)
            if G.errors >= 3 then G.disabled = true G.show[0] = false end
        end
    end

local function renderPageSafely(index, page)
        local failure = G.failedPages[index]
        if failure then
            imgui.TextColored(RED, EU(fromUi("РАЗДЕЛ ВРЕМЕННО ОСТАНОВЛЕН")))
            imgui.TextWrapped(EU(fromUi("В этом разделе произошла ошибка. Остальные разделы доступны, а подробности записаны в журнал.")))
            if imgui.Button(U(fromUi("ПОВТОРИТЬ РАЗДЕЛ")) .. "##retryPage" .. tostring(index), V2(fs * 14, fs * 2)) then
                G.failedPages[index] = nil
            end
            return
        end

        local ok, err = pcall(page[2])
        if ok then return end

        G.errors = G.errors + 1
        G.failedPages[index] = true
        pcall(FH_CTRL.captureError, "GUI page " .. tostring(index) .. " / " .. tostring(page[1]), err)
        imgui.TextColored(RED, EU(fromUi("РАЗДЕЛ ВРЕМЕННО ОСТАНОВЛЕН")))
        imgui.TextWrapped(EU(fromUi("В этом разделе произошла ошибка. Остальные разделы доступны, а подробности записаны в журнал.")))
        if imgui.Button(U(fromUi("ПОВТОРИТЬ РАЗДЕЛ")) .. "##retryPage" .. tostring(index), V2(fs * 14, fs * 2)) then
            G.failedPages[index] = nil
        end
    end

    local ldBuf = { ghetto = imgui.new.int(LD.norm.ghetto), mafia = imgui.new.int(LD.norm.mafia), gov = imgui.new.int(LD.norm.gov) }
    local ldScope, ldFmt = "all", "struct"
    local LD_SCOPES = { { "all", "Все" }, { "ghetto", "Гетто" }, { "mafia", "Мафии" }, { "gov", "Госс (ТД)" }, { "other", "Прочее" }, { "lead", "Ведущие" } }
    local adNorm = imgui.new.int(AD.norm)
    local notifyBuf = imgui.new.bool(FH_CTRL.prefs.notifications)
    local smartBuf = imgui.new.bool(FH_CTRL.prefs.smart)
    local binderBuf = imgui.new.bool(FH_CTRL.prefs.binder)
    local aiBuf = imgui.new.bool(FH_CTRL.prefs.ai)
    local notificationSearch = buf(80)
    local notificationFilter = "all"
    local adKey = buf(40)
    ffi.copy(adKey, cutUtf8(toUi(AD.key), 39))
    local adPaste = buf(8192)

    local function nrSettings()
        hint("Норма лидеров, минут онлайн:")
        for i, k in ipairs { "ghetto", "mafia", "gov" } do
            if i > 1 then imgui.SameLine() end
            imgui.Text(EU(k == "ghetto" and "Гетто" or (k == "mafia" and "Мафии" or "Госс")))
            imgui.SameLine() imgui.PushItemWidth(fs * 5)
            if imgui.InputInt("##ldn" .. k, ldBuf[k], 0) then
                LD.norm[k] = math.max(0, math.min(1440, ldBuf[k][0]))
                post(LD.saveNorm)
            end
            imgui.PopItemWidth()
        end
        imgui.Spacing()
        hint("Норма следящих: слово из ответа /getoffstats и минимум:")
        imgui.PushItemWidth(fs * 10)
        if imgui.InputText("##adkey", adKey, 40) then
            AD.key = getBuf(adKey)
            post(function() AD.recalc() AD.saveCfg() end)
        end
        imgui.PopItemWidth()
        imgui.SameLine() imgui.Text(EU("минимум"))
        imgui.SameLine() imgui.PushItemWidth(fs * 5)
        if imgui.InputInt("##adnorm", adNorm, 0) then
            AD.norm = math.max(0, math.min(100000, adNorm[0]))
            post(AD.saveCfg)
        end
        imgui.PopItemWidth()
        imgui.Spacing()
        hint("Вставьте нлист из ВК (берутся только ник и должность):")
        imgui.InputTextMultiline("##adpaste", adPaste, 8192, V2(-1, fs * 6))
        if imgui.Button(U("Добавить из поля") .. "##adaddf", V2(fs * 10, fs * 1.9)) then
            local text = getBuf(adPaste)
            post(function()
                local a, u, skipped = AD.add(text)
                AD.status = string.format("Добавлено: %d, обновлено: %d, всего: %d", a, u, #AD.list)
                if skipped > 0 then AD.status = AD.status .. " (limit 500, skipped " .. skipped .. ")" end
                ffi.fill(adPaste, ffi.sizeof(adPaste), 0)
            end)
        end
        imgui.SameLine()
        if imgui.Button(U("Добавить из буфера") .. "##adaddc", V2(fs * 11, fs * 1.9)) then
            local okc, clip = pcall(function() return ffi.string(imgui.GetClipboardText()) end)
            if okc and clip then
                clip = fromUi(clip)
                post(function()
                    local a, u, skipped = AD.add(clip)
                    AD.status = string.format("Добавлено: %d, обновлено: %d, всего: %d", a, u, #AD.list)
                    if skipped > 0 then AD.status = AD.status .. " (limit 500, skipped " .. skipped .. ")" end
                end)
            else
                AD.status = "Буфер обмена пуст."
            end
        end
        imgui.SameLine()
        local armedClr = AD.armClear and os.clock() - AD.armClear < 5
        if armedClr then imgui.PushStyleColor(imgui.Col.Button, RED) end
        if imgui.Button(U(armedClr and "Точно?" or "Очистить список") .. "##adclr", V2(fs * 9, fs * 1.9)) then
            if armedClr then
                AD.armClear = nil
                post(function() AD.list, AD.res = {}, {} AD.save() AD.status = "Список следящих очищен." end)
            else
                AD.armClear = os.clock()
            end
        end
        if armedClr then imgui.PopStyleColor() end
    end

    pages[14] = { "Норма", function()
        title("Норма", "Лидеры (/aleaders, /leaders) и следящие (нлист, /getoffstats) по структурам")
        if primary("Обновить всё##nrall", V2(fs * 9, fs * 2)) then post(LD.updateAll) end
        imgui.SameLine()
        local st = (AD.busy and AD.status) or (LD.busy and LD.status) or (AD.status ~= "" and AD.status) or LD.status
        imgui.TextColored((AD.busy or LD.busy) and YEL or GRAY, EU(st ~= "" and st or "Нажмите «Обновить всё»."))
        imgui.Spacing()
        local scopeAvailable = imgui.GetContentRegionAvail().x
        local scopeColumns = scopeAvailable >= fs * 42 and 6 or (scopeAvailable >= fs * 28 and 4 or 2)
        local scopeGap = fs * 0.3
        local scopeButtonWidth = (scopeAvailable - scopeGap * (scopeColumns - 1)) / scopeColumns
        for i, sc in ipairs(LD_SCOPES) do
            local act = ldScope == sc[1]
            if act then imgui.PushStyleColor(imgui.Col.Button, ACC) end
            if imgui.Button(U(sc[2]) .. "##ldsc" .. i, V2(scopeButtonWidth, fs * 1.8)) then ldScope = sc[1] end
            if act then imgui.PopStyleColor() end
            if i % scopeColumns ~= 0 and i < #LD_SCOPES then imgui.SameLine(0, scopeGap) end
        end
        imgui.Spacing()
        for i, f in ipairs { { "struct", "Структуры" }, { "forum", "Для форума" }, { "list", "Простой список" } } do
            if i > 1 then imgui.SameLine() end
            local act = ldFmt == f[1]
            if act then imgui.PushStyleColor(imgui.Col.Button, ACC) end
            if imgui.Button(U(f[2]) .. "##ldfmt" .. i, V2(fs * 9, fs * 1.8)) then ldFmt = f[1] end
            if act then imgui.PopStyleColor() end
        end
        imgui.Spacing()
        if imgui.CollapsingHeader(U("Настройки нормы и список следящих") .. "##nrset") then nrSettings() end
        imgui.Spacing() imgui.Separator() imgui.Spacing()

        if ldScope ~= "lead" then
            imgui.TextColored(ACC, EU("Лидеры"))
            imgui.Spacing()
            local shown = 0
            for i, r in ipairs(LD.rows) do
                if ldScope == "all" or r.cat == ldScope then
                    shown = shown + 1
                    local threshold = LD.norm[r.cat]
                    local done = threshold ~= nil and r.min >= threshold
                    local statusText = threshold and (done and "Выполнено" or "Не выполнено") or "Категория не распознана"
                    local w = imgui.GetContentRegionAvail().x
                    imgui.TextColored(GRAY, EU(r.fr))
                    imgui.SameLine(w * 0.30) imgui.Text(EU(r.nick))
                    imgui.SameLine(w * 0.58) imgui.TextColored(r.online and GREEN or GRAY, EU(ldHM(r.min)))
                    imgui.SameLine(w * 0.70) imgui.TextColored(threshold and (done and GREEN or RED) or YEL, EU(statusText))
                    imgui.Indent(fs * 1.5)
                    local armed = LD.arm and LD.arm.nick == r.nick and os.clock() - LD.arm.t < 5
                    if armed then imgui.PushStyleColor(imgui.Col.Button, RED) end
                    local clicked = imgui.Button(U(armed and "Точно?" or "Снять") .. "##ldoff" .. i, V2(fs * 5, 0))
                    if armed then imgui.PopStyleColor() end
                    if clicked then
                        if armed then
                            LD.arm = nil
                            local cmd = LD.press("off", r.nick)
                            post(function()
                                if safeSend(cmd) then
                                    fmsg(fromUi("Команда отправлена: " .. cmd))
                                else
                                    fmsg(fromUi("Не удалось отправить команду: " .. cmd))
                                end
                            end)
                        else
                            LD.arm = { nick = r.nick, t = os.clock(), kind = "off" }
                        end
                    end
                    imgui.Unindent(fs * 1.5)
                    imgui.Spacing()
                end
            end
            if shown == 0 then hint("Лидеров нет. Нажмите «Обновить всё».") end
            imgui.Spacing() imgui.Separator() imgui.Spacing()
        end

        if ldFmt ~= "forum" or ldScope == "lead" then
            imgui.TextColored(ACC, EU("Следящие"))
            imgui.Spacing()
            local shownA = 0
            for i, a in ipairs(AD.list) do
                if ldScope == "all" or AD.cat(a.role) == ldScope or (ldScope == "lead" and AD.rank(a.role)) then
                    shownA = shownA + 1
                    local r = AD.res[a.nick:lower()]
                    local w = imgui.GetContentRegionAvail().x
                    imgui.Text(EU(a.nick))
                    imgui.SameLine(w * 0.34) imgui.TextColored(GRAY, EU(a.role))
                    imgui.SameLine(w * 0.64)
                    if r and r.value then
                        local done = r.value >= AD.norm
                        imgui.TextColored(done and GREEN or RED, EU(nrHM(r.value) .. "  " .. (done and "Выполнено" or "Не выполнено")))
                    else
                        imgui.TextColored(GRAY, EU(r and "нет данных" or "не проверен"))
                    end
                    imgui.Indent(fs * 1.5)
                    if imgui.Button(U("Проверить") .. "##adck" .. i, V2(fs * 6, 0)) then
                        local one = { a }
                        post(function() AD.run(one) end)
                    end
                    imgui.SameLine()
                    if imgui.Button(U("Убрать") .. "##addel" .. i, V2(fs * 5, 0)) then
                        local nk = a.nick
                        post(function() AD.remove(nk) end)
                    end
                    imgui.Unindent(fs * 1.5)
                    imgui.Spacing()
                end
            end
            if shownA == 0 then hint("Следящих нет. Добавьте нлист в настройках выше.") end
            imgui.Spacing() imgui.Separator() imgui.Spacing()
        end

        if primary("Скопировать норму##ldcopy", V2(fs * 11, fs * 2)) then
            imgui.SetClipboardText(nrOut(LD.build(ldScope, ldFmt)))
            LD.status = "Норма скопирована в буфер."
        end
        imgui.SameLine()
        if imgui.Button(U("Сохранить в файл") .. "##ldsave", V2(fs * 11, fs * 2)) then
            post(function() LD.cmdNorm(ldScope .. " " .. ldFmt) end)
        end
        hint("«Снять» (/offleader): нажмите, затем «Точно?» в течение 5 секунд. Ответ /getoffstats сохраняется в config/FilippHelper_getoffstats_raw.txt.")
    end }


    local profileName = buf(32)
    local logSearch = buf(48)
    local function profileRead(path)
        local f = FH_CTRL.openWithBackup(path)
        if not f then return nil end
        local ok, data = pcall(function() return f:read("*a") end)
        pcall(function() f:close() end)
        if ok then return data end
        return nil
    end
    local function profileWrite(path, data, keepBackup)
        local ok, err = FH_CTRL.writeAtomic(path, data, keepBackup ~= false)
        if not ok then
            pcall(FH_CTRL.captureError, "Profile file save", err)
            return false
        end
        return true
    end

    local diagnosticChecks
    local function refreshDiagnostics()
        diagnosticChecks = {
            { "mimgui", pcall(require, "mimgui") },
            { "ffi", pcall(require, "ffi") },
            { "samp.events", okEv },
            { "encoding", encOk },
            { "sampSendChat", type(sampSendChat) == "function" },
            { "lua_thread.create", type(lua_thread) == "table" and type(lua_thread.create) == "function" },
            { "io.open", type(io) == "table" and type(io.open) == "function" },
            { "requests (AI HTTPS)", pcall(require, "requests") },
            { "effil (AI background worker)", pcall(require, "effil") }
        }
        return diagnosticChecks
    end

    pages[15] = { "Журнал действий", function()
        title("Журнал действий", "История событий помощника, команд и репортов")
        imgui.Text("Поиск")
        imgui.SameLine()
        imgui.PushItemWidth(-1) imgui.InputText("##fhlogsearch", logSearch, 48) imgui.PopItemWidth()
        local q = lower1251(trim(getBuf(logSearch)))
        imgui.BeginChild("##fhactivity", V2(0, fs * 22), false)
        local shown = 0
        for _, e in ipairs(FH_CTRL.data.activity) do
            local line = e.time .. "  [" .. e.kind .. "]  " .. e.text
            if q == "" or lower1251(line):find(q, 1, true) then
                imgui.TextColored(ACC, EU(e.time .. "  [" .. e.kind .. "]"))
                imgui.TextWrapped(EU(e.text))
                imgui.Separator()
                shown = shown + 1
                if shown >= 60 then break end
            end
        end
        if shown == 0 then hint("Записей не найдено.") end
        imgui.EndChild()
        if imgui.Button("Очистить журнал", V2(fs * 12, fs * 2)) then
            FH_CTRL.data.activity = {}
            pcall(os.remove, FH_CTRL.dataDir() .. "/FilippHelper_activity.log")
            FH_CTRL.record("Система", "Журнал очищен")
        end
    end }
    pages[16] = { fromUi("Уведомления"), function()
        title(fromUi("Центр уведомлений"), fromUi("Единая лента сообщений и событий"))
        local unread = tonumber(FH_CTRL.data.unread) or 0
        imgui.TextColored(ACC, EU(fromUi("Непрочитанных: ") .. tostring(unread)))
        if imgui.Button(U(fromUi("Отметить всё прочитанным")) .. "##notifyReadAll", V2(fs * 15, fs * 2)) then FH_CTRL.data.unread = 0 FH_CTRL.saveUnread() end
        imgui.SameLine()
        if imgui.Button(U(fromUi("Очистить")) .. "##notifyClear", V2(fs * 8, fs * 2)) then
            FH_CTRL.data.notifications = {}
            FH_CTRL.data.unread = 0
            FH_CTRL.saveUnread()
            pcall(os.remove, FH_CTRL.dataDir() .. "/FilippHelper_notifications.log")
        end
        imgui.PushItemWidth(-1)
        imgui.InputTextWithHint("##fhNotificationSearch", U(fromUi("Поиск по тексту, типу или времени...")), notificationSearch, 80)
        imgui.PopItemWidth()
        local filters = { { "Все", "all" }, { "Ошибки", "errors" }, { "Предупреждения", "warnings" }, { "Успешные", "success" } }
        local filterWidth = imgui.GetContentRegionAvail().x
        local filterColumns = filterWidth >= fs * 38 and 4 or 2
        local filterGap = fs * 0.3
        local filterButtonWidth = (filterWidth - filterGap * (filterColumns - 1)) / filterColumns
        for i, filter in ipairs(filters) do
            local activeFilter = notificationFilter == filter[2]
            if activeFilter then
                imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(cfg.accent[1] * 0.68, cfg.accent[2] * 0.68, cfg.accent[3] * 0.72, 1))
                imgui.PushStyleColor(imgui.Col.ButtonHovered, ACC)
            end
            local clicked = imgui.Button(U(fromUi(filter[1])) .. "##notifyFilter" .. filter[2], V2(filterButtonWidth, fs * 1.75))
            if activeFilter then imgui.PopStyleColor(2) end
            if clicked then notificationFilter = filter[2] end
            if i % filterColumns ~= 0 and i < #filters then imgui.SameLine(0, filterGap) end
        end
        local query = lower1251(trim(getBuf(notificationSearch)))
        imgui.BeginChild("##fhnotifications", V2(0, fs * 23), false)
        local notificationCount = math.min(#FH_CTRL.data.notifications, 120)
        local shown = 0
        for i = 1, notificationCount do
            local e = FH_CTRL.data.notifications[i]
            local kind = cleanControlLogText(tostring(e.kind or ""))
            local message = cleanControlLogText(tostring(e.text or ""))
            local lowerKind = lower1251(kind)
            local category, tint = "info", ACC
            if lowerKind:find("error", 1, true) or lowerKind:find("ошиб", 1, true) then category, tint = "errors", RED
            elseif lowerKind:find("warning", 1, true) or lowerKind:find("предупреж", 1, true) then category, tint = "warnings", YEL
            elseif lowerKind:find("success", 1, true) or lowerKind:find("успеш", 1, true) then category, tint = "success", GREEN end
            local searchable = lower1251(tostring(e.time or "") .. " " .. kind .. " " .. message)
            local matchesFilter = notificationFilter == "all" or notificationFilter == category
            local matchesSearch = query == "" or searchable:find(query, 1, true) ~= nil
            if matchesFilter and matchesSearch then
                imgui.BeginChild("##fhNotificationCard" .. i, V2(0, fs * 4.2), false)
                imgui.TextColored(tint, EU("●"))
                imgui.SameLine()
                imgui.TextColored(ACC, EU(tostring(e.time or "") .. "  /  " .. kind))
                imgui.TextWrapped(EU(message))
                imgui.EndChild()
                imgui.Separator()
                shown = shown + 1
            end
        end
        if shown == 0 then hint(fromUi(query == "" and "Уведомлений в этой категории пока нет." or "Ничего не найдено."))
        else hint(fromUi("Показано: ") .. tostring(shown) .. " / " .. tostring(notificationCount)) end
        imgui.EndChild()
    end }
    pages[17] = { "Модули и диагностика", function()
        title("Модули и диагностика", "Состояние компонентов и доступных библиотек")
        imgui.BeginChild("##fhmodules", V2(0, fs * 9), false)
        imgui.TextColored(ACC, "АВТОМАТИЗАЦИЯ")
        imgui.Text("Авто /mp: " .. (cfg.automp and "Включено" or "Выключено"))
        imgui.Text("Проверка активности: " .. (CHK.active and "Активна" or "Не запущена"))
        imgui.Text("Биндер: " .. tostring(#sortedBindNames()) .. " команд")
        imgui.Text("ИИ-помощник: " .. (AI.ready() and "Настроен" or "Не настроен"))
        imgui.Text("Репортов за сессию: " .. tostring(FH_CTRL.data.reports))
        imgui.Text("Ответов за сессию: " .. tostring(FH_CTRL.data.replies))
        imgui.EndChild()
        imgui.Spacing()
        imgui.TextColored(ACC, "ПРОВЕРКА СРЕДЫ")
        imgui.TextColored(ACC, "УПРАВЛЕНИЕ МОДУЛЯМИ")
        if imgui.Checkbox("Центр уведомлений", notifyBuf) then FH_CTRL.prefs.notifications = notifyBuf[0] FH_CTRL.savePrefs() end
        if imgui.Checkbox("Объединять повторы", smartBuf) then FH_CTRL.prefs.smart = smartBuf[0] FH_CTRL.savePrefs() end
        if imgui.Checkbox("Биндер", binderBuf) then FH_CTRL.prefs.binder = binderBuf[0] FH_CTRL.savePrefs() end
        if imgui.Checkbox("ИИ-помощник", aiBuf) then FH_CTRL.prefs.ai = aiBuf[0] FH_CTRL.savePrefs() end
        imgui.Spacing()
        local checks = diagnosticChecks or refreshDiagnostics()
        for _, c in ipairs(checks) do
            imgui.TextColored(c[2] and GREEN or RED, (c[2] and "[OK] " or "[--] ") .. c[1])
        end
        imgui.Spacing()
        if imgui.Button("Обновить диагностику", V2(fs * 15, fs * 2)) then
            checks = refreshDiagnostics()
            FH_CTRL.record("Диагностика", "Пользователь запустил повторную проверку")
        end

        imgui.Text(EU("Ошибок за сессию: " .. tostring(FH_CTRL.data.errorCount or 0)))
        if imgui.Button(U("Сохранить отчёт"), V2(fs * 11, fs * 2)) then
            local currentChecks = diagnosticChecks or refreshDiagnostics()
            local reportOk, reportPath = FH_CTRL.writeDiagnosticReport(currentChecks, VERSION)
            if reportOk then
                fmsg(fromUi("Отчёт сохранён: ") .. tostring(reportPath))
            else
                fmsg(fromUi("Не удалось сохранить диагностический отчёт."))
            end
        end
        hint("Диагностика проверяет наличие библиотек. Она не заменяет тестирование в игре.")
    end }
    pages[18] = { "Профили и резервные копии", function()
        title("Профили и резервные копии", "Сохранение настроек и восстановление конфигурации")
        imgui.Text(EU("Имя профиля"))
        imgui.PushItemWidth(fs * 18) imgui.InputText("##fhprofilename", profileName, 32) imgui.PopItemWidth()
        local name = trim(getBuf(profileName)):gsub("[^%w_%-]", "")
        local dir = FH_CTRL.dataDir() .. "/FilippHelper_profiles"
        local settingsPath = FH_CTRL.dataDir() .. "/FilippHelper_settings.txt"
        local controlPath = FH_CTRL.dataDir() .. "/FilippHelper_control.txt"
        local favoritesPath = FH_CTRL.dataDir() .. "/FilippHelper_favorites.txt"

        if imgui.Button(U(fromUi("Сохранить профиль")) .. "##saveProfile", V2(fs * 13, fs * 2)) then
            if name ~= "" then
                pcall(createDirectory, dir)
                local cfgSaved = saveCfg()
                local prefsSaved = FH_CTRL.savePrefs()
                local favoritesSaved = FH_CTRL.saveFavorites()
                local settingsData = cfgSaved and profileRead(settingsPath) or nil
                local controlData = prefsSaved and profileRead(controlPath) or nil
                local favoritesData = favoritesSaved and profileRead(favoritesPath) or nil
                local saved = cfgSaved and prefsSaved and favoritesSaved
                    and settingsData ~= nil and controlData ~= nil and favoritesData ~= nil
                    and profileWrite(dir .. "/" .. name .. ".ini", settingsData)
                    and profileWrite(dir .. "/" .. name .. ".control", controlData)
                    and profileWrite(dir .. "/" .. name .. ".favorites", favoritesData)
                if saved then
                    FH_CTRL.record(fromUi("Профиль"), fromUi("Сохранён: ") .. name)
                    fmsg(fromUi("Профиль сохранён: ") .. name)
                else
                    fmsg(fromUi("Профиль не сохранён: одна из настроек не записалась или не прошла проверку."))
                end
            else
                fmsg(fromUi("Укажи имя профиля латиницей."))
            end
        end

        imgui.SameLine()
        if imgui.Button(U(fromUi("Загрузить профиль")) .. "##loadProfile", V2(fs * 13, fs * 2)) then
            if name ~= "" then
                local profileSettings = profileRead(dir .. "/" .. name .. ".ini")
                local profileControl = profileRead(dir .. "/" .. name .. ".control")
                local profileFavorites = profileRead(dir .. "/" .. name .. ".favorites")
                if profileSettings then
                    local oldSettings = profileRead(settingsPath)
                    local oldControl = profileControl and profileRead(controlPath) or nil
                    local oldFavorites = profileFavorites and profileRead(favoritesPath) or nil

                    local settingsSaved = profileWrite(settingsPath, profileSettings)
                    local favoritesSaved = not profileFavorites or profileWrite(favoritesPath, profileFavorites)
                    local controlSaved = not profileControl or profileWrite(controlPath, profileControl)

                    if settingsSaved and controlSaved and favoritesSaved then
                        loadCfg()
                        FH_CTRL.secret = cfg.aiKey or ""
                        accBuf[0], accBuf[1], accBuf[2] = cfg.accent[1], cfg.accent[2], cfg.accent[3]
                        bgBuf[0], bgBuf[1], bgBuf[2] = cfg.bg[1], cfg.bg[2], cfg.bg[3]
                        autoBuf[0] = cfg.automp and true or false
                        liteBuf[0] = cfg.lite and true or false
                        compactBuf[0] = cfg.compactUi and true or false
                        loadAiBufs()
                        ACC = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1)
                        if applyStyle then applyStyle() end
                        if profileFavorites then FH_CTRL.loadFavorites() end
                        if profileControl then
                            FH_CTRL.loadPrefs()
                            notifyBuf[0] = FH_CTRL.prefs.notifications and true or false
                            smartBuf[0] = FH_CTRL.prefs.smart and true or false
                            binderBuf[0] = FH_CTRL.prefs.binder and true or false
                            aiBuf[0] = FH_CTRL.prefs.ai and true or false
                            toastBuf[0] = FH_CTRL.prefs.toast and true or false
                            toastDurationBuf[0] = FH_CTRL.prefs.toastDuration or 4
                            autoHpBuf[0] = FH_CTRL.prefs.autoHp ~= false
                            uiScaleBuf[0] = FH_CTRL.prefs.uiScale or 1.0
                            fontScaleBuf[0] = FH_CTRL.prefs.fontScale or 1.0
                            animationsBuf[0] = FH_CTRL.prefs.animations ~= false
                            dashReportsBuf[0] = FH_CTRL.prefs.dashReports ~= false
                            dashAutompBuf[0] = FH_CTRL.prefs.dashAutomp ~= false
                            dashChecksBuf[0] = FH_CTRL.prefs.dashChecks ~= false
                            dashNotificationsBuf[0] = FH_CTRL.prefs.dashNotifications ~= false
                            dashQuickActionsBuf[0] = FH_CTRL.prefs.dashQuickActions ~= false
                            dashActivityBuf[0] = FH_CTRL.prefs.dashActivity ~= false
                            if not FH_CTRL.prefs.toast then FH_CTRL.data.toasts = {} end
                        end
                        FH_CTRL.record(fromUi("Профиль"), fromUi("Загружен: ") .. name)
                        fmsg(fromUi("Профиль загружен. Перезапусти скрипт для применения настроек."))
                    else
                        local rollbackOk = true
                        local function restoreFile(path, oldData)
                            if oldData ~= nil then
                                return profileWrite(path, oldData, false)
                            end
                            local okRemove = pcall(os.remove, path)
                            local check = io.open(path, "rb")
                            if check then check:close() return false end
                            return okRemove
                        end
                        rollbackOk = restoreFile(settingsPath, oldSettings) and rollbackOk
                        if profileFavorites then rollbackOk = restoreFile(favoritesPath, oldFavorites) and rollbackOk end
                        if profileControl then rollbackOk = restoreFile(controlPath, oldControl) and rollbackOk end
                        fmsg(rollbackOk
                            and fromUi("Не удалось полностью загрузить профиль. Исходные файлы восстановлены.")
                            or fromUi("Не удалось загрузить профиль и полностью откатить запись. Проверь .bak и .replace-old."))
                    end
                else
                    fmsg(fromUi("Профиль не найден."))
                end
            else
                fmsg(fromUi("Укажи имя профиля."))
            end
        end

        imgui.Separator()
        if imgui.Button(U("Создать резервную копию"), V2(fs * 18, fs * 2.2)) then
            local stamp = os.date("%Y%m%d_%H%M%S")
            local backupRoot = FH_CTRL.dataDir() .. "/FilippHelper_backups"
            local backupDir = backupRoot .. "/" .. stamp
            pcall(createDirectory, backupRoot)
            pcall(createDirectory, backupDir)
            local copied, failed = 0, 0
            for _, file in ipairs({ "FilippHelper_settings.txt", "FilippHelper_control.txt", "FilippHelper_binds.txt", "FilippHelper_templates.txt", "FilippHelper_notes.txt", "FilippHelper_activity.log", "FilippHelper_notifications.log", "FilippHelper_notifications_state.txt", "FilippHelper_favorites.txt" }) do
                local data = profileRead(FH_CTRL.dataDir() .. "/" .. file)
                if data then
                    local target = backupDir .. "/" .. file
                    local written = profileWrite(target, data)
                    local verified = written and profileRead(target)
                    if verified == data then copied = copied + 1 else failed = failed + 1 end
                end
            end
            FH_CTRL.record("Резервная копия", "Сохранено файлов: " .. copied .. " (" .. stamp .. ")")
            if failed == 0 then
                fmsg("Резервная копия создана. Файлов: " .. tostring(copied))
            else
                fmsg("Резервная копия создана не полностью. Ошибок записи: " .. tostring(failed))
            end
        end
        hint("Профили сохраняют основные настройки и переключатели модулей. Резервные копии находятся в папке config.")
    end }
    local navSearch = buf(64)
    local globalSearch = buf(80)
    local PAGE_SEARCH_TERMS = {
        [1] = fromUi("помощь справка инструкции"),
        [2] = fromUi("кодовое слово приз раздача конкурс"),
        [3] = fromUi("жалоба игрок ответ личное сообщение"),
        [4] = fromUi("анонс победитель мероприятие /aad"),
        [5] = fromUi("фракция лидер администрация"),
        [6] = fromUi("автоматизация конструктор сценарии бинд шаги паузы"),
        [7] = fromUi("шпаргалка заметка шаблон"),
        [8] = fromUi("цвет тема прозрачность настройки"),
        [9] = fromUi("занять место claim"),
        [10] = fromUi("машина транспорт spawn fuel"),
        [11] = fromUi("информация правила сервер"),
        [12] = fromUi("главная статистика сводка dashboard"),
        [13] = fromUi("проверка активности состав"),
        [14] = fromUi("норма лидера онлайн getoffstats"),
        [15] = fromUi("журнал история лог события"),
        [16] = fromUi("уведомления непрочитанные"),
        [17] = fromUi("модули диагностика библиотеки"),
        [18] = fromUi("профиль резервная копия восстановление")
    }
    local br, bg_, bb = cfg.bg[1], cfg.bg[2], cfg.bg[3]
    local function processUiHotkeys()
        local okIo, ioState = pcall(imgui.GetIO)
        if not okIo or not ioState then return end
        local function keyDown(key)
            local okKey, value = pcall(function() return ioState.KeysDown[key] end)
            return okKey and value and true or false
        end
        local ctrl = (ioState.KeyCtrl and true or false) or keyDown(17)
        local wantsText = ioState.WantTextInput and true or false
        local hotkey = math.max(1, math.min(3, tonumber(FH_CTRL.prefs.searchHotkey) or 1))
        local searchDown = false
        if not wantsText and ctrl then
            if hotkey == 1 then searchDown = keyDown(75)
            elseif hotkey == 2 then searchDown = keyDown(32)
            elseif hotkey == 3 then
                local shift = (ioState.KeyShift and true or false) or keyDown(16)
                searchDown = shift and keyDown(70) or false
            end
        end
        if searchDown and not G.searchShortcutWasDown then
            G.searchOpen = true
            G.searchFocusPending = true
        end
        G.searchShortcutWasDown = searchDown
        local escapeDown = keyDown(27)
        if escapeDown and not G.escapeShortcutWasDown then
            G.searchOpen = false
            G.searchFocusPending = false
            clearBuf(globalSearch)
        end
        G.escapeShortcutWasDown = escapeDown
        local quickMap = { {49, 12}, {50, 3}, {51, 16}, {52, 6}, {53, 13}, {54, 8} }
        local quickDown, targetPage = false, nil
        if not wantsText and ctrl then
            for _, item in ipairs(quickMap) do if keyDown(item[1]) then quickDown, targetPage = true, item[2] break end end
        end
        if quickDown and not G.quickShortcutWasDown and targetPage then G.page = targetPage G.searchOpen = false clearBuf(globalSearch) end
        G.quickShortcutWasDown = quickDown
    end

    local function drawGlobalSearchResults()
        local query = lower1251(trim(getBuf(globalSearch)))
        if query == "" then return false end
        local results = {}
        for index, page in ipairs(pages) do
            if index ~= 1 and page then
                local searchable = lower1251(tostring(page[1] or "") .. " " .. tostring(PAGE_SEARCH_TERMS[index] or ""))
                if searchable:find(query, 1, true) then results[#results + 1] = index end
            end
        end
        local visible = math.min(#results, 6)
        local panelHeight = fs * math.max(2.2, visible * 1.9 + 0.35)
        imgui.BeginChild("##fhGlobalSearchResults", V2(0, panelHeight), false)
        if #results == 0 then
            hint(fromUi("Ничего не найдено. Попробуй другое название или ключевое слово."))
        else
            for i = 1, visible do
                local index = results[i]
                local page = pages[index]
                if imgui.Button(U(page[1]) .. "  ->##fhGlobalResult" .. index, V2(-1, fs * 1.75)) then
                    G.page = index
                    G.searchOpen = false
                    G.searchFocusPending = false
                    clearBuf(globalSearch)
                end
            end
            if #results > visible then hint(fromUi("Ещё результатов: ") .. tostring(#results - visible)) end
        end
        imgui.EndChild()
        return true
    end

    local function drawBody()
        processUiHotkeys()
        local now = os.clock()
        if G.lastRenderedPage ~= G.page then
            G.lastRenderedPage = G.page
            G.pageAnimAt = now
        end
        local pageProgress = G.pageAnimAt > 0 and easeOutCubic(G.pageAnimAt, 0.18) or 1
        local noScrollbar = (imgui.WindowFlags and imgui.WindowFlags.NoScrollbar) or 0
        local function panelLift(value, amount)
            return math.max(0, math.min(1, value + amount))
        end
        local compact = cfg.compactUi or sw < 900 or (sw / math.max(sh, 1)) < 1.15
        local groups = {
            { fromUi("ГЛАВНОЕ"), { 12, 13, 3, 2, 4 } },
            { fromUi("АДМИНИСТРИРОВАНИЕ"), { 5, 10, 9 } },
            { fromUi("НОРМА"), { 14 } },
            { fromUi("ИНСТРУМЕНТЫ"), { 6, 7, 11 } },
            { fromUi("СИСТЕМА"), { 15, 16, 17, 18 } }
        }

        local function drawNavButton(index, width, idScope)
            local page = pages[index]
            if not page then return end
            if not width or width <= 0 then width = imgui.GetContentRegionAvail().x end
            local active = G.page == index
            local activeBg = imgui.ImVec4(cfg.accent[1] * 0.50, cfg.accent[2] * 0.42, cfg.accent[3] * 0.70, 0.50 + 0.38 * pageProgress)
            local idleBg = imgui.ImVec4(0.10, 0.11, 0.17, 0.24)
            imgui.PushStyleColor(imgui.Col.Header, active and activeBg or idleBg)
            imgui.PushStyleColor(imgui.Col.HeaderHovered, imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 0.26))
            imgui.PushStyleColor(imgui.Col.Text, active and ACC or imgui.ImVec4(0.78, 0.81, 0.88, 1))
            local prefix = active and ">  " or "   "
            local clicked = imgui.Selectable(prefix .. U(page[1]) .. "##nav" .. tostring(idScope or "regular") .. index, active, 0, V2(width, fs * 2.05))
            imgui.PopStyleColor(3)
            if clicked then G.page = index G.navOpen = false end
        end

        local function drawFavorites(width)
            local favorites = FH_CTRL.data.favorites or {}
            if #favorites == 0 then return end
            imgui.Spacing()
            imgui.TextColored(ACC, EU(fromUi("ИЗБРАННОЕ")))
            for _, index in ipairs(favorites) do
                if index ~= 1 and index ~= 8 and pages[index] then drawNavButton(index, width, "favorite") end
            end
        end

        local function drawNavEntries(width, horizontal)
            local query = lower1251(trim(getBuf(navSearch)))
            for _, group in ipairs(groups) do
                local visible = {}
                local groupMatch = query ~= "" and lower1251(group[1]):find(query, 1, true) ~= nil
                for _, index in ipairs(group[2]) do
                    local page = pages[index]
                    local searchable = page and lower1251(page[1] .. " " .. (PAGE_SEARCH_TERMS[index] or ""))
                    if page and index ~= 1 and index ~= 8 and (query == "" or groupMatch or searchable:find(query, 1, true)) then
                        visible[#visible + 1] = index
                    end
                end
                if #visible > 0 then
                    imgui.Spacing()
                    imgui.TextColored(GRAY, EU(group[1]))
                    imgui.Separator()
                    for i, index in ipairs(visible) do
                        drawNavButton(index, width)
                        if horizontal and i % 2 == 1 and i < #visible then imgui.SameLine() end
                    end
                end
            end
        end

        local function drawSidebar()
            local sideW = math.min(math.max(fs * 10.0, sw * 0.17), fs * 12.5)
            local sideBg = imgui.ImVec4(panelLift(br, 0.025), panelLift(bg_, 0.030), panelLift(bb, 0.045), cfg.lite and 1 or 0.985)
            imgui.PushStyleColor(imgui.Col.ChildBg, sideBg)
            local childRound = imgui.StyleVar and imgui.StyleVar.ChildRounding
            local childRoundPushed = false
            if childRound ~= nil and type(imgui.PushStyleVar) == "function" then
                local styleOk = pcall(imgui.PushStyleVar, childRound, math.max(10, fs * 0.8))
                childRoundPushed = styleOk
            end
            imgui.BeginChild("##sidebar", V2(sideW, 0), false, noScrollbar)

            imgui.TextColored(ACC, EU("FilippHelper"))
            imgui.TextColored(GRAY, EU("v" .. VERSION))
            imgui.Separator()
            imgui.Spacing()

            imgui.PushItemWidth(-1)
            imgui.InputTextWithHint("##fhnavsearch", U(fromUi("Поиск раздела...")), navSearch, 64)
            imgui.PopItemWidth()

            drawFavorites(-1)
            drawNavEntries(-1, false)

            imgui.Spacing()
            imgui.Separator()
            drawNavButton(8, -1)
            hint("BYFILIPP  /  SA-MP")
            imgui.EndChild()

            if childRoundPushed and type(imgui.PopStyleVar) == "function" then
                pcall(imgui.PopStyleVar)
            end
            imgui.PopStyleColor()
        end

        local function drawMobileNav()
            local navH = math.min(sh * 0.42, fs * 18)
            local navW = math.max(fs * 7.2, (sw - fs * 4) * 0.46)
            imgui.BeginChild("##mobileNav", V2(0, navH), false)
            bigText("BYFILIPP  /  " .. U(fromUi("РАЗДЕЛЫ")), ACC)
            imgui.PushItemWidth(-1)
            imgui.InputTextWithHint("##fhnavsearchMobile", U(fromUi("Поиск раздела...")), navSearch, 64)
            imgui.PopItemWidth()
            drawFavorites(navW)
            drawNavEntries(navW, true)
            imgui.Spacing()
            drawNavButton(8, -1)
            imgui.EndChild()
        end

        local function getCurrentGroup()
            for _, group in ipairs(groups) do
                for _, index in ipairs(group[2]) do
                    if index == G.page then return group[1] end
                end
            end
            return fromUi("НАСТРОЙКИ")
        end

        local function drawWorkspace()
            local page = pages[G.page] or pages[12]
            local workBg = imgui.ImVec4(panelLift(br, 0.055), panelLift(bg_, 0.065), panelLift(bb, 0.090), cfg.lite and 1 or 0.985)
            imgui.PushStyleColor(imgui.Col.ChildBg, workBg)
            local childRound = imgui.StyleVar and imgui.StyleVar.ChildRounding
            local childRoundPushed = false
            if childRound ~= nil and type(imgui.PushStyleVar) == "function" then
                local styleOk = pcall(imgui.PushStyleVar, childRound, math.max(10, fs * 0.8))
                childRoundPushed = styleOk
            end
            imgui.BeginChild("##workspace", V2(0, 0), false)

            if compact then
                if imgui.Button(U(fromUi("РАЗДЕЛЫ")) .. "##navToggle", V2(fs * 7.0, fs * 1.85)) then
                    G.navOpen = not G.navOpen
                end
                imgui.SameLine()
            end

            imgui.TextColored(ACC, EU("FilippHelper"))
            imgui.SameLine()
            hint("v" .. VERSION)
            imgui.Separator()

            imgui.TextColored(GRAY, EU(fromUi("ТЕКУЩИЙ РАЗДЕЛ  /  ") .. page[1]))
            imgui.SameLine()
            local favoriteLabel = FH_CTRL.isFavorite(G.page) and "[*]" or "[+]"
            if G.page ~= 1 and imgui.Button(U(favoriteLabel) .. "##currentFavorite", V2(fs * 3.2, fs * 1.45)) then
                local pageIndex = G.page
                post(function()
                    local added = FH_CTRL.toggleFavorite(pageIndex)
                    fmsg(added and fromUi("Раздел добавлен в избранное.") or fromUi("Раздел убран из избранного."))
                end)
            end
            imgui.Separator()
            if G.searchFocusPending then
                pcall(function() imgui.SetKeyboardFocusHere() end)
                G.searchFocusPending = false
            end
            imgui.PushItemWidth(-1)
            imgui.InputTextWithHint("##fhGlobalSearch", U(fromUi("Поиск по помощнику: разделы, функции, транспорт...")), globalSearch, 80)
            imgui.PopItemWidth()
            if trim(getBuf(globalSearch)) ~= "" then
                G.searchOpen = true
                drawGlobalSearchResults()
            else
                G.searchOpen = false
                imgui.BeginChild("##workspacePage", V2(0, 0), false, page == pages[12] and noScrollbar or 0)
                local pageOffset = (1 - pageProgress) * math.max(7, fs * 0.70)
                imgui.SetCursorPosY(imgui.GetCursorPosY() + pageOffset)
                renderPageSafely(G.page, page)
                imgui.EndChild()
            end
            imgui.EndChild()

            if childRoundPushed and type(imgui.PopStyleVar) == "function" then
                pcall(imgui.PopStyleVar)
            end
            imgui.PopStyleColor()
        end

        if compact and G.navOpen then drawMobileNav() end
        if not compact then
            drawSidebar()
            imgui.SameLine(0, math.max(16, fs * 1.25))
        end
        drawWorkspace()
    end
    applyStyle = function()
        local st = imgui.GetStyle()
        local c, Col = st.Colors, imgui.Col
        local function set(k, r, g, b, a)
            c[Col[k]] = imgui.ImVec4(r, g, b, a or 1)
        end
        local ar, ag, ab = cfg.accent[1], cfg.accent[2], cfg.accent[3]
        local br, bg_, bb = cfg.bg[1], cfg.bg[2], cfg.bg[3]
        local function lift(v, d) return math.max(0, math.min(1, v + d)) end

        st.WindowPadding = V2(12, 12)
        st.FramePadding = V2(8, 6)
        st.ItemSpacing = V2(8, 8)
        st.ScrollbarSize = 0
        st.WindowBorderSize, st.ChildBorderSize, st.FrameBorderSize = 0, 0, 0

        if not cfg.lite then
            st.WindowRounding, st.ChildRounding = 22, 16
            st.FrameRounding, st.GrabRounding, st.ScrollbarRounding = 12, 10, 12
            set("WindowBg", br, bg_, bb, cfg.alpha * 0.60)
            set("ChildBg", 1, 1, 1, 0.06)
            set("Border", 1, 1, 1, 0.28)
            set("Text", 0.96, 0.97, 1.0)
            set("TextDisabled", 0.62, 0.66, 0.74)
            set("FrameBg", 1, 1, 1, 0.08)
            set("FrameBgHovered", 1, 1, 1, 0.15)
            set("FrameBgActive", 1, 1, 1, 0.20)
            set("TitleBg", br, bg_, bb, 0.35)
            set("TitleBgActive", br, bg_, bb, 0.55)
            set("TitleBgCollapsed", br, bg_, bb, 0.35)
            set("Button", 1, 1, 1, 0.10)
            set("ButtonHovered", ar, ag, ab, 0.55)
            set("ButtonActive", ar, ag, ab, 0.75)
            set("Header", ar, ag, ab, 0.35)
            set("HeaderHovered", ar, ag, ab, 0.50)
            set("HeaderActive", ar, ag, ab, 0.65)
            set("CheckMark", ar, ag, ab)
            set("SliderGrab", ar, ag, ab)
            set("SliderGrabActive", ar * 0.8, ag * 0.8, ab * 0.8)
            set("Separator", 1, 1, 1, 0.18)
            set("ScrollbarBg", 0, 0, 0, 0)
            set("ScrollbarGrab", 1, 1, 1, 0.25)
        else
            st.WindowRounding, st.ChildRounding = 10, 8
            st.FrameRounding, st.GrabRounding, st.ScrollbarRounding = 6, 6, 8
            set("WindowBg", br, bg_, bb, cfg.alpha)
            set("ChildBg", lift(br, 0.03), lift(bg_, 0.03), lift(bb, 0.04))
            set("Border", lift(br, 0.13), lift(bg_, 0.14), lift(bb, 0.18))
            set("Text", 0.92, 0.93, 0.95)
            set("TextDisabled", 0.56, 0.59, 0.66)
            set("FrameBg", lift(br, 0.07), lift(bg_, 0.08), lift(bb, 0.10))
            set("FrameBgHovered", lift(br, 0.11), lift(bg_, 0.13), lift(bb, 0.17))
            set("FrameBgActive", lift(br, 0.13), lift(bg_, 0.16), lift(bb, 0.21))
            set("TitleBg", lift(br, 0.02), lift(bg_, 0.02), lift(bb, 0.03))
            set("TitleBgActive", lift(br, 0.04), lift(bg_, 0.05), lift(bb, 0.08))
            set("Button", lift(br, 0.09), lift(bg_, 0.10), lift(bb, 0.14))
            set("ButtonHovered", ar * 0.85, ag * 0.85, ab * 0.85)
            set("ButtonActive", ar * 0.70, ag * 0.70, ab * 0.70)
            set("Header", ar * 0.75, ag * 0.75, ab * 0.75, 0.60)
            set("HeaderHovered", ar, ag, ab, 0.70)
            set("HeaderActive", ar, ag, ab)
            set("CheckMark", ar, ag, ab)
            set("SliderGrab", ar, ag, ab)
            set("SliderGrabActive", ar * 0.8, ag * 0.8, ab * 0.8)
            set("Separator", lift(br, 0.15), lift(bg_, 0.17), lift(bb, 0.22))
        end
    end

    local function drawGlass()
        if cfg.lite or G.noDeco then return end
        local ok, err = pcall(function()
            local dl = imgui.GetWindowDrawList()
            local p, sz = imgui.GetWindowPos(), imgui.GetWindowSize()
            local w, h = sz.x, sz.y
            local function col(r, g, b, a)
                return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(r, g, b, a))
            end
            local ar, ag, ab = cfg.accent[1], cfg.accent[2], cfg.accent[3]
            local blobs = {
                { 0.78, 0.15, ar, ag, ab },
                { 0.25, 0.90, ab, ar, ag }
            }
            local radius = h * 0.35
            for _, blob in ipairs(blobs) do
                for k = 0, 3 do
                    dl:AddCircleFilled(
                        V2(p.x + w * blob[1], p.y + h * blob[2]),
                        radius * (1 - k * 0.22),
                        col(blob[3], blob[4], blob[5], 0.05),
                        48
                    )
                end
            end
            local top, bottom = col(1, 1, 1, 0.14), col(1, 1, 1, 0)
            dl:AddRectFilledMultiColor(
                V2(p.x + 22, p.y + 2),
                V2(p.x + w - 22, p.y + h * 0.10),
                top, top, bottom, bottom
            )
        end)
        if not ok then
            G.noDeco = true
            print("[FH] glass decoration disabled: " .. tostring(err))
        end
    end

    local function updatePressAnimation()
        local mouseDown, dt = false, 1 / 60
        pcall(function()
            local io = imgui.GetIO()
            dt = tonumber(io.DeltaTime) or dt
            mouseDown = io.MouseDown[0] and true or false
        end)
        dt = math.max(0.001, math.min(0.05, dt))
        local now = os.clock()
        if mouseDown and not G.mouseWasDown then G.clickPulseAt = now end
        G.mouseWasDown = mouseDown

        local clickPulse = 0
        if G.clickPulseAt and G.clickPulseAt > 0 then
            clickPulse = 1 - easeOutCubic(G.clickPulseAt, 0.22)
        end
        local holdPulse = mouseDown and 0.22 or 0
        local pulse = math.max(clickPulse, holdPulse)
        G.pressStrength = pulse

        local ar, ag, ab = cfg.accent[1], cfg.accent[2], cfg.accent[3]
        local colors, Col = imgui.GetStyle().Colors, imgui.Col
        colors[Col.ButtonActive] = imgui.ImVec4(
            math.min(1, ar + (1 - ar) * pulse * 0.22),
            math.min(1, ag + (1 - ag) * pulse * 0.22),
            math.min(1, ab + (1 - ab) * pulse * 0.22), 1)
        colors[Col.ButtonHovered] = imgui.ImVec4(
            math.min(1, ar * 0.88 + 0.08 + pulse * 0.12),
            math.min(1, ag * 0.82 + 0.08 + pulse * 0.12),
            math.min(1, ab * 0.90 + 0.05 + pulse * 0.12), 1)
        colors[Col.HeaderActive] = imgui.ImVec4(ar, ag, ab, 0.80 + pulse * 0.18)
        colors[Col.HeaderHovered] = imgui.ImVec4(ar, ag, ab, 0.52 + pulse * 0.18)
        colors[Col.FrameBgHovered] = imgui.ImVec4(
            math.min(1, cfg.bg[1] + 0.13 + pulse * 0.12),
            math.min(1, cfg.bg[2] + 0.13 + pulse * 0.12),
            math.min(1, cfg.bg[3] + 0.17 + pulse * 0.12), 1)
        colors[Col.FrameBgActive] = imgui.ImVec4(
            math.min(1, cfg.bg[1] + 0.18 + pulse * 0.16),
            math.min(1, cfg.bg[2] + 0.18 + pulse * 0.16),
            math.min(1, cfg.bg[3] + 0.23 + pulse * 0.16), 1)
    end

    imgui.OnInitialize(function()
        local ok, err = pcall(function()
            local io = imgui.GetIO()
            io.Fonts:AddFontFromFileTTF(fontPath, fs, nil, io.Fonts:GetGlyphRangesCyrillic())
            pcall(function() G.big = io.Fonts:AddFontFromFileTTF(fontPath, math.floor(fs * 1.45), nil, io.Fonts:GetGlyphRangesCyrillic()) end)
            applyStyle()
            G.initialized = true
        end)
        if not ok then G.initFailed = true pcall(FH_CTRL.captureError, "GUI initialization", err) end
    end)

    local wasVisible = false
    imgui.OnFrame(function()
        local on = G.show[0] and not G.disabled and not G.initFailed
        if not on then
            wasVisible = false
        elseif not wasVisible then
            G.openStarted = os.clock()
            wasVisible = true
        end
        return on
    end, function(self)
        self.HideCursor = false
        pcall(function() imgui.GetIO().FontGlobalScale = math.max(0.80, math.min(1.35, tonumber(FH_CTRL.prefs.fontScale) or 1.0)) end)
        updatePressAnimation()
        local now = os.clock()
        local openDuration = 0.28
        local openProgress = easeOutCubic(G.openStarted, openDuration)
        local opening = G.openStarted > 0 and (now - G.openStarted) < openDuration
        local targetW, targetH = math.min(sw * 0.98, fs * 44), math.min(sh * 0.94, fs * 60)
        if opening then
            local scale = 0.92 + 0.08 * openProgress
            imgui.SetNextWindowSize(V2(targetW * scale, targetH * scale), imgui.Cond.Always)
            local offset = (1 - openProgress) * math.max(14, fs * 1.15)
            imgui.SetNextWindowPos(V2(G.windowCenterX, G.windowCenterY + offset), imgui.Cond.Always, V2(0.5, 0.5))
        else
            imgui.SetNextWindowSize(V2(targetW, targetH), imgui.Cond.FirstUseEver)
            imgui.SetNextWindowPos(V2(sw / 2, sh / 2), imgui.Cond.FirstUseEver, V2(0.5, 0.5))
        end
        if imgui.Begin("ByFilippHelper##fh", G.show, imgui.WindowFlags.NoCollapse) then
            drawGlass()
            guarded(drawBody)
            if not opening and type(imgui.GetWindowPos) == "function" and type(imgui.GetWindowSize) == "function" then
                local posOk, pos = pcall(imgui.GetWindowPos)
                local sizeOk, size = pcall(imgui.GetWindowSize)
                if posOk and sizeOk and pos and size then
                    G.windowCenterX = pos.x + size.x * 0.5
                    G.windowCenterY = pos.y + size.y * 0.5
                end
            end
        end
        imgui.End()
    end)


    local toastWindows = { imgui.new.bool(true), imgui.new.bool(true), imgui.new.bool(true), imgui.new.bool(true) }
    local toastFlags = 0
    for _, flagName in ipairs({ "NoTitleBar", "NoResize", "NoMove", "NoScrollbar", "AlwaysAutoResize", "NoSavedSettings", "NoFocusOnAppearing", "NoInputs" }) do
        local flagValue = imgui.WindowFlags and imgui.WindowFlags[flagName]
        if type(flagValue) == "number" then toastFlags = toastFlags + flagValue end
    end
    imgui.OnFrame(function()
        return FH_CTRL.prefs.toast and FH_CTRL.data.toasts and #FH_CTRL.data.toasts > 0
    end, function(self)
        -- Notifications are display-only: hide the game cursor unless the main helper is open.
        self.HideCursor = not (G.show and G.show[0])
        local okToast, toastErr = pcall(function()
            local queue = FH_CTRL.data.toasts or {}
            local now = os.clock()
            for i = #queue, 1, -1 do
                if now >= (queue[i].expires or 0) then table.remove(queue, i) end
            end
            local count = math.min(4, #queue)
            for i = 1, count do
                local item = queue[i]
                local created = tonumber(item.created) or now
                local age = math.max(0, now - created)
                local duration = math.max(0.5, (tonumber(item.expires) or (now + 4)) - created)
                local slide = 1 - (1 - math.min(1, age / 0.35)) ^ 3
                local fadeIn = math.min(1, age / 0.22)
                local fadeOut = age > duration - 0.35 and math.max(0, (duration - age) / 0.35) or 1
                local fade = math.min(fadeIn, fadeOut)
                if FH_CTRL.prefs.animations == false then slide, fade = 1, 1 end
                local w = math.max(fs * 12, math.min(sw - fs * 2, fs * 22))
                local position = math.max(1, math.min(3, tonumber(FH_CTRL.prefs.toastPosition) or 1))
                local x
                if position == 2 then
                    x = (sw - w) * 0.5
                elseif position == 3 then
                    x = fs - (w + fs) * (1 - slide)
                else
                    x = sw - (w + fs) * slide
                end
                imgui.SetNextWindowPos(V2(x, fs * 3 + (i - 1) * fs * 5.0), imgui.Cond.Always)
                imgui.SetNextWindowSize(V2(w, 0), imgui.Cond.Always)

                local tint = ACC
                if item.kind == "error" then tint = RED
                elseif item.kind == "success" then tint = GREEN
                elseif item.kind == "warning" then tint = YEL end

                imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(cfg.bg[1] * 0.42, cfg.bg[2] * 0.42, cfg.bg[3] * 0.48, 0.96))
                imgui.PushStyleColor(imgui.Col.Border, imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 0.58))
                imgui.PushStyleColor(imgui.Col.Text, imgui.ImVec4(0.93, 0.95, 0.99, 1.0))
                local styleVar = imgui.StyleVar and imgui.StyleVar.Alpha
                local stylePushed = false
                if styleVar ~= nil and type(imgui.PushStyleVar) == "function" then
                    local styleOk = pcall(imgui.PushStyleVar, styleVar, fade)
                    stylePushed = styleOk
                end
                if imgui.Begin("##ByFilippToast" .. i, toastWindows[i], toastFlags) then
                    local dl = imgui.GetWindowDrawList()
                    local p = imgui.GetWindowPos()
                    imgui.TextColored(tint, EU("●"))
                    imgui.SameLine()
                    imgui.TextColored(imgui.ImVec4(0.67, 0.72, 0.81, 1.0), EU("BYFILIPP HELPER"))
                    imgui.SameLine()
                    imgui.TextColored(imgui.ImVec4(0.48, 0.53, 0.62, 1.0), EU("  /  " .. fromUi("СЕЙЧАС")))
                    imgui.Spacing()
                    imgui.TextColored(tint, EU(item.title or fromUi("Уведомление")))
                    imgui.Spacing()
                    imgui.TextWrapped(EU(item.message or ""))
                    local size = imgui.GetWindowSize()
                    local tintU32 = imgui.ColorConvertFloat4ToU32(tint)
                    dl:AddRectFilled(V2(p.x + 1, p.y + 8), V2(p.x + 5, p.y + size.y - 8), tintU32, 2)
                end
                imgui.End()
                if stylePushed and type(imgui.PopStyleVar) == "function" then
                    pcall(imgui.PopStyleVar)
                end
                imgui.PopStyleColor(3)
            end
        end)
        if not okToast then print("[ByFilippHelper] toast overlay error: " .. tostring(toastErr)) end
    end)

    local spectateKeyWindow = imgui.new.bool(true)
    local spectateKeyboardWindow = imgui.new.bool(true)
    local specUi = FH_CTRL.specUi or { tab = 3, command = nil }
    FH_CTRL.specUi = specUi
    local specBuffers = {
        days = buf(8), reason = buf(128), ip = buf(48), nick = buf(32),
        args = buf(160), search = buf(64)
    }
    local specConfirm = imgui.new.bool(false)
    local specWindowFlags = 0
    for _, flagName in ipairs({ "NoTitleBar", "NoResize", "NoMove", "NoCollapse", "NoSavedSettings" }) do
        local flagValue = imgui.WindowFlags and imgui.WindowFlags[flagName]
        if type(flagValue) == "number" then specWindowFlags = specWindowFlags + flagValue end
    end

    local specCommandGroups = {
        { title = "Уровень 1", commands = { "/mutelist", "/jaillist", "/skin", "/togphone", "/pm", "/re", "/agm", "/flip", "/carhp", "/wantedlist" } },
        { title = "Уровень 2", commands = { "/getstats", "/goto", "/gethere", "/ptp", "/sp", "/freeze", "/unfreeze", "/alock" } },
        { title = "Уровень 3", commands = { "/giveveh", "/slap", "/warehouse", "/mark", "/gotomark", "/fuelcars", "/clear" } },
        { title = "Уровень 4", commands = { "/spveh", "/livep", "/kickpb" } },
        { title = "Уровень 5", commands = { "/mute", "/unmute", "/warmans", "/givegun", "/gm", "/ban", "/warn" } },
        { title = "Уровень 6", commands = { "/jail", "/unjail", "/balance", "/unwarn" } },
        { title = "Уровень 7", commands = { "/getoffstats", "/getban" } },
        { title = "Уровень 8", commands = { "/delveh" } },
        { title = "Уровень 9", commands = { "/offgoto", "/house", "/biz", "/banip", "/getpick", "/agl", "/templeader", "/mp", "/setvw" } },
        { title = "Уровень 10", commands = { "/setmats", "/vmute", "/vunmute", "/lban", "/sban", "/chatsms", "/chat", "/hp", "/sethp", "/makeleader", "/agiverank" } },
        { title = "Уровень 11", commands = { "/uval", "/offhelper", "/avig", "/hcheck", "/money", "/startpb", "/startrace", "/setskin", "/setbizprod", "/adelblock" } },
        { title = "Уровень 12", commands = { "/kick", "/adeldesc", "/checkinv" } },
        { title = "Дополнительно", commands = { "/getip", "/pgetip", "/getbanip" } }
    }

    local specQuickChecks = {
        { label = "Статистика", command = "/getstats", target = true },
        { label = "Оффлайн-стата", command = "/getoffstats", target = true },
        { label = "Причина бана", command = "/getban", target = true },
        { label = "Получить IP", command = "/getip", target = true, captureIp = true },
        { label = "Инвентарь", command = "/checkinv", target = true },
        { label = "Список мутов", command = "/mutelist" },
        { label = "Список деморгана", command = "/jaillist" },
        { label = "Список розыска", command = "/wantedlist" },
        { label = "Предупреждения", command = "/warmans" },
        { label = "Балансы мафий", command = "/balance" },
        { label = "Список хелперов", command = "/hcheck" },
        { label = "Голоса на выборах", command = "/getpick" }
    }

    local function specSelectCommand(command)
        specUi.command = command
        specConfirm[0] = false
        if command == "/ban" or command == "/sban" or command == "/banip" then
            ffi.copy(specBuffers.days, "")
            ffi.copy(specBuffers.reason, "")
        elseif command == "/warn" or command == "/kick" or command == "/avig" then
            ffi.copy(specBuffers.reason, "")
            if command == "/avig" then ffi.copy(specBuffers.nick, "") end
        elseif command == "/pgetip" or command == "/getbanip" then
            if (trim(getBuf(specBuffers.ip)) == "") and FH_CTRL.specLastIp then
                ffi.copy(specBuffers.ip, tostring(FH_CTRL.specLastIp))
            end
        else
            ffi.copy(specBuffers.args, "")
        end
    end

    local function specSendQuick(item)
        local line = item.command
        local targetId = tonumber(FH_CTRL.watchedId)
        if item.target then
            if not targetId then
                FH_CTRL.toast("Спек недоступен", "Не удалось определить ID наблюдаемого игрока.", "warning")
                return
            end
            line = line .. " " .. tostring(math.floor(targetId))
        elseif item.ip then
            local ip = trim(getBuf(specBuffers.ip))
            if ip == "" then ip = tostring(FH_CTRL.specLastIp or "") end
            if ip == "" then
                FH_CTRL.toast("Нужен IP", "Сначала укажи IP или получи его через /getip.", "warning")
                return
            end
            line = line .. " " .. ip
        end
        if FH_CTRL.specSendCommand(line) then
            if item.captureIp then
                FH_CTRL.specAwaitIpUntil = os.clock() + 10
                FH_CTRL.specAwaitIpPlayerId = tostring(targetId)
            end
            FH_CTRL.toast("Команда отправлена", line, "success")
        else
            FH_CTRL.toast("Не удалось отправить", line, "error")
        end
    end

    local function specBuildSelectedCommand()
        local command = tostring(specUi.command or "")
        if command == "" then return nil, "Сначала выбери команду." end
        local targetId = tonumber(FH_CTRL.watchedId)
        local id = targetId and tostring(math.floor(targetId)) or nil
        local days = trim(getBuf(specBuffers.days))
        local reason = trim(getBuf(specBuffers.reason))
        local ip = trim(getBuf(specBuffers.ip))
        local nick = trim(getBuf(specBuffers.nick))
        local args = trim(getBuf(specBuffers.args))
        local line

        if command == "/ban" or command == "/sban" then
            if not id then return nil, "Нет ID наблюдаемого игрока." end
            if not days:match("^%d+$") or tonumber(days) < 1 then return nil, "Укажи количество дней числом." end
            if reason == "" then return nil, "Укажи причину." end
            line = command .. " " .. id .. " " .. days .. " " .. reason
        elseif command == "/banip" then
            if ip == "" then return nil, "Укажи IP-адрес." end
            if not days:match("^%d+$") or tonumber(days) < 1 then return nil, "Укажи количество дней числом." end
            if reason == "" then return nil, "Укажи причину." end
            line = command .. " " .. ip .. " " .. days .. " " .. reason
        elseif command == "/mute" or command == "/jail" or command == "/getstats"
            or command == "/getoffstats" or command == "/getban" or command == "/checkinv"
            or command == "/getip" or command == "/makeleader" then
            if not id then return nil, "Нет ID наблюдаемого игрока." end
            line = command .. " " .. id
        elseif command == "/warn" or command == "/kick" then
            if not id then return nil, "Нет ID наблюдаемого игрока." end
            if reason == "" then return nil, "Укажи причину." end
            line = command .. " " .. id .. " " .. reason
        elseif command == "/avig" then
            if nick == "" then return nil, "Укажи ник игрока." end
            if reason == "" then return nil, "Укажи причину." end
            line = command .. " " .. nick .. " " .. reason
        elseif command == "/pgetip" or command == "/getbanip" then
            if ip == "" then ip = tostring(FH_CTRL.specLastIp or "") end
            if ip == "" then return nil, "Укажи IP-адрес или сначала выполни /getip." end
            line = command .. " " .. ip
        else
            line = command .. (args ~= "" and (" " .. args) or "")
        end

        line = line:gsub("[%c]", " ")
        if #line > 128 then return nil, "Команда длиннее лимита чата (128 символов)." end
        return line
    end

    local function specSendSelectedCommand()
        local line, err = specBuildSelectedCommand()
        if not line then
            FH_CTRL.toast("Проверь параметры", err or "Команда не готова.", "warning")
            return
        end
        if not specConfirm[0] then
            FH_CTRL.toast("Нужно подтверждение", "Отметь подтверждение перед отправкой команды.", "warning")
            return
        end
        if FH_CTRL.specSendCommand(line) then
            if specUi.command == "/getip" then
                FH_CTRL.specAwaitIpUntil = os.clock() + 10
                FH_CTRL.specAwaitIpPlayerId = tostring(FH_CTRL.watchedId or "")
            end
            FH_CTRL.toast("Команда отправлена", line, "success")
            specConfirm[0] = false
        else
            FH_CTRL.toast("Не удалось отправить", line, "error")
        end
    end

    imgui.OnFrame(function()
        return FH_CTRL.watchedId ~= nil
    end, function(self)
        self.HideCursor = false
        local okSpec, specErr = pcall(function()
            local width = math.min(sw - fs * 2, math.max(fs * 16, math.min(sw * 0.48, fs * 23)))
            local height = math.min(sh - fs * 2, math.max(fs * 13, math.min(sh * 0.66, fs * 24)))
            imgui.SetNextWindowPos(V2(math.max(fs, sw - width - fs), math.max(fs, (sh - height) * 0.42)), imgui.Cond.Always)
            imgui.SetNextWindowSize(V2(width, height), imgui.Cond.Always)
            imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(cfg.bg[1] * 0.42, cfg.bg[2] * 0.42, cfg.bg[3] * 0.48, 0.97))
            imgui.PushStyleColor(imgui.Col.Border, imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 0.68))
            imgui.PushStyleColor(imgui.Col.Text, imgui.ImVec4(0.93, 0.95, 0.99, 1.0))

            if imgui.Begin("##ByFilippSpectateConsole", spectateKeyWindow, specWindowFlags) then
                local state = FH_CTRL.spectateKeyState or {}
                local age = (tonumber(state.updated) or 0) > 0 and (os.clock() - state.updated) or 999
                local fresh = age >= 0 and age <= 0.45
                local activeColor = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1.0)
                local idleColor = imgui.ImVec4(0.48, 0.53, 0.62, 0.82)
                local targetId = tonumber(FH_CTRL.watchedId)
                local nick = ""
                if targetId and type(sampGetPlayerNickname) == "function" then
                    local nickOk, nickValue = pcall(sampGetPlayerNickname, targetId)
                    if nickOk and nickValue then nick = tostring(nickValue) end
                end
                local status = fresh and (state.mode == "vehicle" and "ТРАНСПОРТ" or "ПЕШКОМ") or "НЕТ СВЕЖЕЙ СИНХРОНИЗАЦИИ"

                imgui.TextColored(activeColor, EU("SPECTATE  /  ID " .. tostring(FH_CTRL.watchedId)))
                imgui.SameLine()
                imgui.TextColored(fresh and activeColor or idleColor, EU(status))
                local tabWidth = (imgui.GetContentRegionAvail().x - fs * 0.6) / 3
                local tabNames = { "ОБЗОР", "ПРОВЕРКИ", "КОМАНДЫ" }
                local tabValues = { 1, 3, 4 }
                for tabIndex = 1, 3 do
                    if imgui.Button(EU(fromUi(tabNames[tabIndex])) .. "##specTab" .. tabIndex, V2(tabWidth, fs * 1.8)) then
                        specUi.tab = tabValues[tabIndex]
                    end
                    if tabIndex < 3 then imgui.SameLine() end
                end
                imgui.Separator()

                if specUi.tab == 1 then
                    imgui.TextColored(activeColor, EU(fromUi("Наблюдаемый игрок")))
                    imgui.TextWrapped(EU(fromUi((nick ~= "" and nick or "Имя пока недоступно") .. "  |  ID: " .. tostring(FH_CTRL.watchedId))))
                    imgui.Text(EU(fromUi("Режим: " .. status)))
                    if state.health ~= nil then
                        imgui.SameLine()
                        imgui.Text(EU(fromUi("Здоровье: " .. tostring(state.health))))
                    end
                    if state.armor ~= nil then
                        imgui.SameLine()
                        imgui.Text(EU(fromUi("Броня: " .. tostring(state.armor))))
                    end
                    if state.vehicleId ~= nil then
                        imgui.Text(EU(fromUi("ID транспорта: " .. tostring(state.vehicleId))))
                    end
                    if fresh then
                        imgui.TextColored(activeColor, EU(fromUi("Синхронизация: " .. tostring(math.floor(age * 1000)) .. " мс назад")))
                    else
                        imgui.TextColored(idleColor, EU(fromUi("Данные устарели. Показания клавиш не подставляются.")))
                    end
                    imgui.Spacing()
                    if imgui.Button(EU(fromUi("Открыть проверки")) .. "##specOverviewChecks", V2(fs * 13, fs * 1.9)) then specUi.tab = 3 end
                    imgui.SameLine()
                    if imgui.Button(EU(fromUi("Проверить стату")) .. "##specOverviewStats", V2(fs * 13, fs * 2.1)) then
                        specSendQuick({ label = "Статистика", command = "/getstats", target = true })
                    end
                    if FH_CTRL.specLastIp then
                        imgui.TextColored(activeColor, EU(fromUi("Последний IP из /getip: " .. tostring(FH_CTRL.specLastIp))))
                    else
                        imgui.TextColored(idleColor, EU(fromUi("IP ещё не получен через /getip.")))
                    end

                elseif specUi.tab == 3 then
                    imgui.TextColored(activeColor, EU(fromUi("Быстрые проверки текущего игрока")))
                    imgui.TextWrapped(EU(fromUi("Команды проверки отправляются сразу. ID берётся из текущего спека.")))
                    imgui.PushItemWidth(-1)
                    imgui.InputTextWithHint("##specCheckIp", EU(fromUi("IP для /getbanip или /pgetip")), specBuffers.ip, 48)
                    imgui.PopItemWidth()
                    if FH_CTRL.specLastIp then
                        imgui.TextColored(idleColor, EU(fromUi("Последний IP: " .. tostring(FH_CTRL.specLastIp))))
                        imgui.SameLine()
                        if imgui.Button(EU(fromUi("Подставить")) .. "##specUseLastIp") then
                            ffi.copy(specBuffers.ip, tostring(FH_CTRL.specLastIp))
                        end
                    end
                    local quickWidth = (imgui.GetContentRegionAvail().x - fs * 0.6) / 2
                    for checkIndex, item in ipairs(specQuickChecks) do
                        if imgui.Button(EU(fromUi(item.label)) .. "##specQuick" .. checkIndex, V2(quickWidth, fs * 2.15)) then
                            specSendQuick(item)
                        end
                        if checkIndex % 2 == 1 then imgui.SameLine() end
                    end
                    imgui.Separator()
                    if imgui.Button(EU(fromUi("Причина бана IP")) .. "##specGetBanIp", V2(quickWidth, fs * 2.15)) then
                        specSendQuick({ command = "/getbanip", ip = true })
                    end
                    imgui.SameLine()
                    if imgui.Button(EU(fromUi("Найти по IP")) .. "##specPGetIp", V2(quickWidth, fs * 2.15)) then
                        specSendQuick({ command = "/pgetip", ip = true })
                    end

                else
                    imgui.TextColored(activeColor, EU(fromUi("Команды сервера")))
                    imgui.TextWrapped(EU(fromUi("Выбери команду. Для известных форм ID подставляется из текущего спека; неизвестные аргументы вводятся вручную.")))
                    imgui.PushItemWidth(-1)
                    imgui.InputTextWithHint("##specCommandSearch", EU(fromUi("Поиск команды...")), specBuffers.search, 64)
                    imgui.PopItemWidth()
                    local query = trim(getBuf(specBuffers.search)):lower()
                    imgui.BeginChild("##specCommandList", V2(0, fs * 9.0), false)
                    for groupIndex, group in ipairs(specCommandGroups) do
                        local anyMatch = query == ""
                        if not anyMatch then
                            for _, command in ipairs(group.commands) do
                                if command:lower():find(query, 1, true) then anyMatch = true break end
                            end
                        end
                        if anyMatch and imgui.CollapsingHeader(EU(fromUi(group.title)) .. "##specGroup" .. groupIndex) then
                            for _, command in ipairs(group.commands) do
                                if query == "" or command:lower():find(query, 1, true) then
                                    if imgui.Selectable(EU(command) .. "##specCommand" .. command, specUi.command == command) then
                                        specSelectCommand(command)
                                    end
                                end
                            end
                        end
                    end
                    imgui.EndChild()

                    if specUi.command and specUi.command ~= "" then
                        imgui.Separator()
                        imgui.TextColored(activeColor, EU(fromUi("Выбрано: " .. specUi.command)))
                        local command = specUi.command
                        if command == "/ban" or command == "/sban" then
                            imgui.Text(EU(fromUi("ID берётся из текущего спека: " .. tostring(FH_CTRL.watchedId))))
                            imgui.Text(EU(fromUi("Количество дней")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specDays", specBuffers.days, 8) imgui.PopItemWidth()
                            imgui.Text(EU(fromUi("Причина")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specReason", specBuffers.reason, 128) imgui.PopItemWidth()
                        elseif command == "/banip" then
                            imgui.Text(EU(fromUi("IP-адрес")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specBanIp", specBuffers.ip, 48) imgui.PopItemWidth()
                            imgui.Text(EU(fromUi("Количество дней")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specBanIpDays", specBuffers.days, 8) imgui.PopItemWidth()
                            imgui.Text(EU(fromUi("Причина")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specBanIpReason", specBuffers.reason, 128) imgui.PopItemWidth()
                        elseif command == "/warn" or command == "/kick" then
                            imgui.Text(EU(fromUi("ID берётся из текущего спека: " .. tostring(FH_CTRL.watchedId))))
                            imgui.Text(EU(fromUi("Причина")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specTargetReason", specBuffers.reason, 128) imgui.PopItemWidth()
                        elseif command == "/avig" then
                            imgui.Text(EU(fromUi("Ник игрока")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specAvigNick", specBuffers.nick, 32) imgui.PopItemWidth()
                            imgui.Text(EU(fromUi("Причина")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specAvigReason", specBuffers.reason, 128) imgui.PopItemWidth()
                        elseif command == "/mute" or command == "/jail" or command == "/getstats"
                            or command == "/getoffstats" or command == "/getban" or command == "/checkinv"
                            or command == "/getip" or command == "/makeleader" then
                            imgui.Text(EU(fromUi("ID будет взят из текущего спека: " .. tostring(FH_CTRL.watchedId))))
                        elseif command == "/pgetip" or command == "/getbanip" then
                            imgui.Text(EU(fromUi("IP-адрес")))
                            imgui.PushItemWidth(-1) imgui.InputText("##specSelectedIp", specBuffers.ip, 48) imgui.PopItemWidth()
                            if FH_CTRL.specLastIp then imgui.TextColored(idleColor, EU(fromUi("Последний полученный IP: " .. tostring(FH_CTRL.specLastIp)))) end
                        else
                            imgui.Text(EU(fromUi("Аргументы команды (без имени команды)")))
                            imgui.PushItemWidth(-1)
                            imgui.InputTextWithHint("##specRawArgs", EU(fromUi("Введи параметры по подсказке сервера...")), specBuffers.args, 160)
                            imgui.PopItemWidth()
                            if FH_CTRL.watchedId ~= nil and imgui.Button(EU(fromUi("Подставить ID спека")) .. "##specPasteId") then
                                ffi.copy(specBuffers.args, tostring(FH_CTRL.watchedId))
                            end
                        end
                        imgui.Spacing()
                        imgui.Checkbox(EU(fromUi("Подтверждаю отправку команды")), specConfirm)
                        if imgui.Button(EU(fromUi("ОТПРАВИТЬ КОМАНДУ")) .. "##specSendCommand", V2(-1, fs * 2.35)) then
                            specSendSelectedCommand()
                        end
                        local preview, previewError = specBuildSelectedCommand()
                        if preview then
                            imgui.TextWrapped(EU(fromUi("Предпросмотр: " .. preview)))
                        elseif previewError then
                            imgui.TextColored(idleColor, EU(fromUi(previewError)))
                        end
                    end
                end
            end
            imgui.End()
            imgui.PopStyleColor(3)

            -- Компактная клавиатура закреплена в левом нижнем углу.
            local state = FH_CTRL.spectateKeyState or {}
            local age = (tonumber(state.updated) or 0) > 0 and (os.clock() - state.updated) or 999
            local fresh = age >= 0 and age <= 0.45
            local activeColor = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1.0)
            local idleColor = imgui.ImVec4(0.48, 0.53, 0.62, 0.82)
            local keyIdle = imgui.ImVec4(cfg.bg[1] * 0.72, cfg.bg[2] * 0.72, cfg.bg[3] * 0.78, 1.0)
            local keyActive = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1.0)
            local keyboardWidth = math.min(sw - fs * 2, math.max(fs * 17, math.min(sw * 0.52, fs * 22)))
            imgui.SetNextWindowPos(V2(fs, math.max(fs, sh - fs * 13.0)), imgui.Cond.Always)
            imgui.SetNextWindowSize(V2(keyboardWidth, 0), imgui.Cond.Always)
            imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(cfg.bg[1] * 0.42, cfg.bg[2] * 0.42, cfg.bg[3] * 0.48, 0.97))
            imgui.PushStyleColor(imgui.Col.Border, imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 0.68))
            imgui.PushStyleColor(imgui.Col.Text, imgui.ImVec4(0.93, 0.95, 0.99, 1.0))
            if imgui.Begin("##ByFilippSpectateKeyboard", spectateKeyboardWindow, specWindowFlags) then
                imgui.TextColored(activeColor, EU("КЛАВИШИ  /  ID " .. tostring(FH_CTRL.watchedId)))
                imgui.SameLine()
                imgui.TextColored(fresh and activeColor or idleColor, EU(fresh and (state.mode == "vehicle" and "ТРАНСПОРТ" or "ПЕШКОМ") or "НЕТ СИНХРОНИЗАЦИИ"))
                local function drawSpecKey(label, pressed, keyWidth)
                    imgui.PushStyleColor(imgui.Col.Button, fresh and pressed and keyActive or keyIdle)
                    imgui.PushStyleColor(imgui.Col.ButtonHovered, fresh and pressed and keyActive or keyIdle)
                    imgui.PushStyleColor(imgui.Col.ButtonActive, keyActive)
                    imgui.PushStyleColor(imgui.Col.Text, fresh and pressed and imgui.ImVec4(0.04, 0.05, 0.07, 1.0) or imgui.ImVec4(0.91, 0.93, 0.97, 1.0))
                    imgui.Button(EU(label), V2(keyWidth or fs * 2.7, fs * 2.15))
                    imgui.PopStyleColor(4)
                end
                local function keyGap() imgui.SameLine() end
                imgui.SetCursorPosX(imgui.GetCursorPosX() + fs * 6.7)
                drawSpecKey("W", state.w)
                imgui.NewLine()
                imgui.SetCursorPosX(imgui.GetCursorPosX() + fs * 3.5)
                drawSpecKey("A", state.a)
                keyGap()
                drawSpecKey("S", state.s)
                keyGap()
                drawSpecKey("D", state.d)
                imgui.NewLine()
                if state.mode == "vehicle" then
                    drawSpecKey("SPACE", state.space, fs * 4.2)
                    keyGap()
                    drawSpecKey("H", state.horn)
                    keyGap()
                    drawSpecKey("ACT", state.action, fs * 3.0)
                    keyGap()
                    drawSpecKey("Q", state.lookLeft)
                    keyGap()
                    drawSpecKey("E", state.lookRight)
                else
                    drawSpecKey("SHIFT", state.shift, fs * 3.5)
                    keyGap()
                    drawSpecKey("CTRL", state.ctrl, fs * 3.0)
                    keyGap()
                    drawSpecKey("SPACE", state.space, fs * 4.2)
                    keyGap()
                    drawSpecKey("LMB", state.lmb, fs * 2.7)
                    keyGap()
                    drawSpecKey("RMB", state.rmb, fs * 2.7)
                end
                if not fresh then
                    imgui.TextColored(idleColor, EU(fromUi("Ожидание свежего пакета синхронизации...")))
                end
            end
            imgui.End()
            imgui.PopStyleColor(3)
        end)
        if not okSpec then print("[ByFilippHelper] spectate console error: " .. tostring(specErr)) end
    end)

    function G.ready() return not G.disabled and not G.initFailed end
    function G.toggle() G.show[0] = not G.show[0] end
    return G
end

local okG, gs = pcall(setupGui)
if okG then
    guiState = gs
    if not gs and not FH_CTRL.guiSetupError then FH_CTRL.guiSetupError = "GUI setup returned no state" end
else
    FH_CTRL.guiSetupError = tostring(gs)
    pcall(FH_CTRL.captureError, "GUI setup", gs)
end

local function openHelper()
    if not guiState then
        fmsg(fromUi("Интерфейс недоступен: " .. tostring(FH_CTRL.guiSetupError or "причина неизвестна")))
        return false
    end
    if guiState.ready() then
        guiState.toggle()
        return true
    end
    fmsg(fromUi("Интерфейс не прошёл инициализацию. Проверьте лог MoonLoader/MonetLoader."))
    return false
end

local function onServerMessageImpl(color, text)
    if type(text) ~= "string" then return end
    text = fromGame(text)
    pcall(chkCollect, text)
    if AD.expect then pcall(AD.chat, text) end
    local clean = text:gsub("{%x%x%x%x%x%x%x%x}", ""):gsub("{%x%x%x%x%x%x}", ""):gsub("%c", "")
    if (tonumber(FH_CTRL.specAwaitIpUntil) or 0) >= os.clock() then
        local ip = text:match("(%d+%.%d+%.%d+%.%d+)")
        if ip then
            local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
            a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
            if a and b and c and d and a <= 255 and b <= 255 and c <= 255 and d <= 255 then
                FH_CTRL.specLastIp = ip
                FH_CTRL.specAwaitIpUntil = 0
                FH_CTRL.toast("IP получен", ip .. "  |  /pgetip", "success")
            end
        end
    end
    if not clean:find("Репорт", 1, true) then return end

    local name, id, body = clean:match("Репорт от ([A-Za-z0-9_]+)%[(%d+)%]%s*:%s*(.+)")
    if not name then return end
    body = body:gsub("%s*|%s*Уже%s*%d+%s*репорт[^|]*$", "")

    table.insert(reports, 1, { name = name, id = id, text = body })
    FH_CTRL.data.reports = FH_CTRL.data.reports + 1
    FH_CTRL.toast("Новый репорт", name .. "[" .. id .. "]: " .. body, "info")
    FH_CTRL.record("Новый репорт", name .. "[" .. id .. "]: " .. body)
    if #reports > MAX_REPORTS then table.remove(reports) end

    if gw.active and not GW_IGNORE_NAMES[name] and not clean:find(GW_TAG, 1, true)
       and lower1251(trim(body)) == gw.word then
        gwFinish(name, id)
    end
end

function ev.onServerMessage(color, text)
    local ok, err = pcall(onServerMessageImpl, color, text)
    if not ok then pcall(FH_CTRL.captureError, "Server message callback", err) end
end

function ev.onSendCommand(command)
    if type(command) ~= "string" then return end
    local normalized = command:lower()
    local id = normalized:match("^/re%s+(%d+)")
    if id then
        watchedId = id
        FH_CTRL.watchedId = id
        FH_CTRL.resetSpectateKeyState()
    elseif normalized:match("^/re%s+off") or normalized:match("^/reoff") then
        watchedId = nil
        FH_CTRL.watchedId = nil
        FH_CTRL.resetSpectateKeyState()
    end
    local ipTarget = normalized:match("^/getip%s+(%d+)")
    if ipTarget and tostring(ipTarget) == tostring(FH_CTRL.watchedId) then
        FH_CTRL.specAwaitIpUntil = os.clock() + 10
        FH_CTRL.specAwaitIpPlayerId = tostring(ipTarget)
    end
end

function ev.onPlayerSync(playerId, data)
    local ok, err = pcall(FH_CTRL.updateSpectateKeyState, playerId, data, "foot")
    if not ok then pcall(FH_CTRL.captureError, "Spectate player sync", err) end
end

function ev.onVehicleSync(playerId, vehicleId, data)
    local ok, err = pcall(FH_CTRL.updateSpectateKeyState, playerId, data, "vehicle", vehicleId)
    if not ok then pcall(FH_CTRL.captureError, "Spectate vehicle sync", err) end
end


local AUTO_HP_HEALTH_LIMIT = 350
local autoHpState = { vehicle = nil, sentForVehicle = false, retryAt = 0 }

local function autoHpTick()
    if not FH_CTRL or not FH_CTRL.prefs or FH_CTRL.prefs.autoHp == false then
        autoHpState.vehicle = nil
        autoHpState.sentForVehicle = false
        autoHpState.retryAt = 0
        return
    end
    if type(PLAYER_PED) ~= "number"
       or type(isCharInAnyCar) ~= "function"
       or type(getCarCharIsUsing) ~= "function"
       or type(getDriverOfCar) ~= "function"
       or type(getCarHealth) ~= "function" then
        return
    end

    local okInCar, inCar = pcall(isCharInAnyCar, PLAYER_PED)
    if not okInCar or not inCar then
        autoHpState.vehicle = nil
        autoHpState.sentForVehicle = false
        autoHpState.retryAt = 0
        return
    end

    local okVehicle, vehicle = pcall(getCarCharIsUsing, PLAYER_PED)
    if not okVehicle or not vehicle or vehicle == 0 then return end
    if type(doesVehicleExist) == "function" then
        local okExists, exists = pcall(doesVehicleExist, vehicle)
        if not okExists or not exists then return end
    end

    local okDriver, driver = pcall(getDriverOfCar, vehicle)
    if not okDriver or driver ~= PLAYER_PED then return end

    local okHealth, health = pcall(getCarHealth, vehicle)
    health = tonumber(health)
    if not okHealth or not health then return end

    if autoHpState.vehicle ~= vehicle then
        autoHpState.vehicle = vehicle
        autoHpState.sentForVehicle = false
        autoHpState.retryAt = 0
    end
    if health >= 850 then
        autoHpState.sentForVehicle = false
        return
    end

    local now = os.clock()
    if health <= AUTO_HP_HEALTH_LIMIT and health >= 0
       and not autoHpState.sentForVehicle and now >= autoHpState.retryAt then
        autoHpState.retryAt = now + 10
        if safeSend("/hp") then
            autoHpState.sentForVehicle = true
            FH_CTRL.toast("Авто /hp", "Обнаружено сильное повреждение машины. Команда /hp отправлена.", "success")
            FH_CTRL.record("Авто /hp", "Команда отправлена при прочности " .. tostring(math.floor(health)) .. "/1000.")
        end
    end
end

function main()
    if type(isSampAvailable) ~= "function" then
        print("[ByFilippHelper] SA-MP API is unavailable; script stopped.")
        return
    end
    while not isSampAvailable() do wait(100) end

    local rawAdd, rawDialog, rawReg, rawInput = sampAddChatMessage, sampShowDialog, sampRegisterChatCommand, sampSetChatInputText
    sampAddChatMessage = function(t, c)
        t = toGame(tostring(t or ""))
        if #t > 140 then t = t:sub(1, 140) end
        pcall(rawAdd, t, c or -1)
    end
    sampShowDialog = function(id, title, text, b1, b2, style)
        text, title = toGame(tostring(text or "")), toGame(tostring(title or ""))
        if #text > 4000 then text = text:sub(1, 4000) end
        if #title > 60 then title = title:sub(1, 60) end
        pcall(rawDialog, id, title, text, toGame(tostring(b1 or "OK")), toGame(tostring(b2 or "")), style or 0)
    end
    sampSetChatInputText = function(t) pcall(rawInput, toGame(tostring(t or ""))) end
    local function guardedReg(name, fn)
        return rawReg(name, function(arg)
            local ok, err = pcall(fn, type(arg) == "string" and fromGame(arg) or "")
            if not ok then
                pcall(FH_CTRL.captureError, "Command /" .. name, err)
                fmsg("{FF3333}Ошибка в команде /" .. name .. ", подробности в moonloader.log")
            end
        end)
    end

    local builtin = { fh = true }
    bindBuiltin = builtin
    bindReg = function() end -- пользовательские бинды запускаются только кнопкой в GUI

    local okB, errB = pcall(loadBinds)
    if not okB then print("[FH] binder data load error: " .. tostring(errB)) end

    local okFh, errFh = pcall(guardedReg, "fh", function()
        openHelper()
    end)
    if not okFh then print("[FH] GUI launcher registration error: " .. tostring(errFh)) end

    fmsg("{FFD700}ByFilippHelper v" .. VERSION .. " {FFFFFF}- загружен")
    fmsg("{A9A9A9}Окно: {FFFF00}/fh {A9A9A9}| управление кнопками {A9A9A9}| поддержка: {FFFF00}@ByFilipp123")

    local nextAutoHpCheck = 0
    while true do
        wait(100)
        runPosted()
        local now = os.clock()
        if now >= nextAutoHpCheck then
            nextAutoHpCheck = now + 0.5
            local okHp, errHp = pcall(autoHpTick)
            if not okHp then pcall(FH_CTRL.captureError, "Auto /hp", errHp) end
        end
        local okT, errT = pcall(uiTick)
        if not okT then pcall(FH_CTRL.captureError, "Main tick", errT) end
    end
end

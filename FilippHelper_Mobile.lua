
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

local VERSION = "1 release"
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

local function safeSend(text)
    text = toGame(tostring(text or "")):gsub("%c", " ")
    if text == "" then return end
    if #text > MAX_CHAT_LEN then text = text:sub(1, MAX_CHAT_LEN) end
    local ok, err = pcall(sampSendChat, text)
    if not ok then print("[FH] sampSendChat error: " .. tostring(err)) end
end

local function sendSeq(lines, gap, onDone, startDelay)
    return lua_thread.create(function()
        local ok, err = pcall(function()
            if startDelay then wait(startDelay) end
            local n = #lines
            for i = 1, n do
                safeSend(lines[i])
                if i < n or onDone then wait(gap or SEND_GAP) end
            end
        end)
        if not ok then print("[FH] sendSeq error: " .. tostring(err)) end
        if onDone then pcall(onDone) end
    end)
end

local function fmsg(text)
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
    local ok = pcall(function()
        local f = assert(io.open(bindPath(), "wb"))
        for _, n in ipairs(sortedBindNames()) do
            f:write("[", n, "]\r\n", "#delay ", tostring(binds[n].delay), "\r\n")
            for _, l in ipairs(binds[n].lines) do f:write("> ", l, "\r\n") end
        end
        f:close()
    end)
    if not ok then bmsg("ÐÐµ ÑƒÐ´Ð°Ð»Ð¾ÑÑŒ ÑÐ¾Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑŒ Ð±Ð¸Ð½Ð´ÐµÑ€ Ð² Ñ„Ð°Ð¹Ð»!") end
end

local bindStop = false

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
    local b = binds[name]
    if not b then return end
    if bindRunning then bmsg("Ð”Ð¾Ð¶Ð´Ð¸Ñ‚ÐµÑÑŒ Ð¾ÐºÐ¾Ð½Ñ‡Ð°Ð½Ð¸Ñ Ð¿Ñ€ÐµÐ´Ñ‹Ð´ÑƒÑ‰ÐµÐ³Ð¾ Ð±Ð¸Ð½Ð´Ð° (Ð¸Ð»Ð¸ /fstop).") return end
    arg = arg or ""
    local param = tostring((arg ~= "") and arg or (watchedId or ""))
    local src, delay = b.lines, b.delay
    bindRunning, bindStop = true, false
    lua_thread.create(function()
        local ok, err = pcall(function()
            local n = #src
            for i = 1, n do
                if bindStop then break end
                local line = bindTags(src[i], arg, param)
                local w = line:match("{wait%((%d+)%)}")
                line = trim((line:gsub("{wait%(%d+%)}", "")))
                if w then wait(math.min(30000, tonumber(w) or 0)) end
                if bindStop then break end
                if line ~= "" then
                    safeSend(line)
                    if i < n then wait(delay) end
                end
            end
        end)
        bindRunning = false
        if not ok then print("[FH] bind error: " .. tostring(err)) end
    end)
end

local function registerBind(name)
    bindReg(name, function(arg) runBind(name, arg) end)
end

local function loadBindsUnsafe()
    local f = io.open(bindPath(), "rb")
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
    sampShowDialog(4109, "FH | Ð‘Ð¸Ð½Ð´ÐµÑ€",
        "{66CCFF}[ Ð¡Ð’ÐžÐ™ Ð‘Ð˜ÐÐ”Ð•Ð  ]\n\n{33CC33}/fbind {FFFFFF}- Ð¾Ñ‚Ð´ÐµÐ»ÑŒÐ½Ð¾Ðµ Ð¾ÐºÐ½Ð¾ Ð±Ð¸Ð½Ð´ÐµÑ€Ð° (ÑÐ¾Ð·Ð´Ð°Ð½Ð¸Ðµ Ð¸ Ð¿Ñ€Ð°Ð²ÐºÐ° Ð±ÐµÐ· ÐºÐ¾Ð¼Ð°Ð½Ð´).\n\n" ..
        "{FFFFFF}Ð¡Ð¾Ð·Ð´Ð°Ñ‘Ñ‚ ÑÐ²Ð¾Ð¸ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹: Ð½Ð°Ð±Ñ€Ð°Ð»Ð¸ {FFFF00}/Ð¸Ð¼Ñ{FFFFFF} -- Ð¾Ñ‚Ð¿Ñ€Ð°Ð²Ð¸Ð»Ð¸ÑÑŒ Ð²ÑÐµ ÑÑ‚Ñ€Ð¾ÐºÐ¸ Ð±Ð¸Ð½Ð´Ð° Ð¿Ð¾ Ð¾Ñ‡ÐµÑ€ÐµÐ´Ð¸.\n\n" ..
        "{66CCFF}/bnd add Ð¸Ð¼Ñ Ñ‚ÐµÐºÑÑ‚ {FFFFFF}- ÑÐ¾Ð·Ð´Ð°Ñ‚ÑŒ Ð±Ð¸Ð½Ð´ / Ð´Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÑƒ.\n" ..
        "{FFFFFF}  ÐÐµÑÐºÐ¾Ð»ÑŒÐºÐ¾ ÑÑ‚Ñ€Ð¾Ðº ÑÑ€Ð°Ð·Ñƒ Ñ€Ð°Ð·Ð´ÐµÐ»ÑÐ¹Ñ‚Ðµ {FFFF00}&{FFFFFF} (Ð¸Ð»Ð¸ {FFFF00};;{FFFFFF}), Ð½Ð°Ð¿Ñ€Ð¸Ð¼ÐµÑ€:\n" ..
        "{FFFF00}  /bnd add hi /aad ÐŸÑ€Ð¸Ð²ÐµÑ‚! & {wait(2000)} /aad ÐšÐ°Ðº Ð´ÐµÐ»Ð°?\n" ..
        "{66CCFF}/bnd rm Ð¸Ð¼Ñ N {FFFFFF}- ÑƒÐ´Ð°Ð»Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÑƒ N.\n" ..
        "{66CCFF}/bnd del Ð¸Ð¼Ñ {FFFFFF}- ÑƒÐ´Ð°Ð»Ð¸Ñ‚ÑŒ Ð±Ð¸Ð½Ð´ Ñ†ÐµÐ»Ð¸ÐºÐ¾Ð¼.\n" ..
        "{66CCFF}/bnd delay Ð¸Ð¼Ñ Ð¼Ñ {FFFFFF}- Ð¿Ð°ÑƒÐ·Ð° Ð¼ÐµÐ¶Ð´Ñƒ ÑÑ‚Ñ€Ð¾ÐºÐ°Ð¼Ð¸ (300-10000, Ð¿Ð¾ ÑƒÐ¼Ð¾Ð»Ñ‡Ð°Ð½Ð¸ÑŽ 1100).\n" ..
        "{66CCFF}/bnd show Ð¸Ð¼Ñ {FFFFFF}- Ð¿Ð¾ÐºÐ°Ð·Ð°Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÐ¸ Ð±Ð¸Ð½Ð´Ð°.\n" ..
        "{66CCFF}/bnd list {FFFFFF}- ÑÐ¿Ð¸ÑÐ¾Ðº Ð²ÑÐµÑ… Ð±Ð¸Ð½Ð´Ð¾Ð².\n\n" ..
        "{9933FF}ÐŸÐ¾Ð´ÑÑ‚Ð°Ð½Ð¾Ð²ÐºÐ¸ Ð² Ñ‚ÐµÐºÑÑ‚Ðµ: {FFFF00}{id}{FFFFFF} - ID Ð¸Ð· ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹ (/Ð¸Ð¼Ñ 12) Ð¸Ð»Ð¸ ID Ð¸Ð· /re,\n" ..
        "{FFFF00}{arg}{FFFFFF} - Ð²ÑÑ‘ Ð¿Ð¾ÑÐ»Ðµ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹, {FFFF00}{myid}{FFFFFF} Ð¸ {FFFF00}{mynick}{FFFFFF} - Ð²Ð°Ñˆ ID Ð¸ Ð½Ð¸Ðº,\n" ..
        "{FFFF00}{wait(Ð¼Ñ)}{FFFFFF} - Ð¿Ð°ÑƒÐ·Ð° Ð¿ÐµÑ€ÐµÐ´ ÑÑ‚Ñ€Ð¾ÐºÐ¾Ð¹, {FFFF00}/fstop{FFFFFF} - Ð¾ÑÑ‚Ð°Ð½Ð¾Ð²Ð¸Ñ‚ÑŒ Ð±Ð¸Ð½Ð´.\n" ..
        "{9933FF}Ð˜Ð¼Ñ: Ð»Ð°Ñ‚Ð¸Ð½Ð¸Ñ†Ð°, Ñ†Ð¸Ñ„Ñ€Ñ‹ Ð¸ _ (Ð´Ð¾ 20 ÑÐ¸Ð¼Ð²Ð¾Ð»Ð¾Ð²). Ð›Ð¸Ð¼Ð¸Ñ‚: " .. BIND_MAX .. " Ð±Ð¸Ð½Ð´Ð¾Ð² Ð¿Ð¾ " .. BIND_LINES .. " ÑÑ‚Ñ€Ð¾Ðº.",
        "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", "", 0)
end

local function bindAdd(name, text)
    if not name:match("^[%w_]+$") or #name > 20 then return false, "Ð˜Ð¼Ñ: Ð»Ð°Ñ‚Ð¸Ð½Ð¸Ñ†Ð°, Ñ†Ð¸Ñ„Ñ€Ñ‹ Ð¸ _ (Ð´Ð¾ 20 ÑÐ¸Ð¼Ð²Ð¾Ð»Ð¾Ð²)." end
    name = name:lower()
    if bindBuiltin[name] or BIND_RESERVED[name] then return false, "Ð˜Ð¼Ñ /" .. name .. " Ð·Ð°Ð½ÑÑ‚Ð¾ ÐºÐ¾Ð¼Ð°Ð½Ð´Ð¾Ð¹ Ñ…ÐµÐ»Ð¿ÐµÑ€Ð°." end
    local b = binds[name]
    if not b then
        if #sortedBindNames() >= BIND_MAX then return false, "Ð”Ð¾ÑÑ‚Ð¸Ð³Ð½ÑƒÑ‚ Ð»Ð¸Ð¼Ð¸Ñ‚ Ð±Ð¸Ð½Ð´Ð¾Ð²: " .. BIND_MAX end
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
    if added == 0 then return false, "ÐÐ¸Ñ‡ÐµÐ³Ð¾ Ð½Ðµ Ð´Ð¾Ð±Ð°Ð²Ð»ÐµÐ½Ð¾ (Ð¿ÑƒÑÑ‚Ð¾Ð¹ Ñ‚ÐµÐºÑÑ‚ Ð¸Ð»Ð¸ Ð»Ð¸Ð¼Ð¸Ñ‚ ÑÑ‚Ñ€Ð¾Ðº " .. BIND_LINES .. ")." end
    if not binds[name] then binds[name] = b registerBind(name) end
    saveBinds()
    return true, string.format("Ð‘Ð¸Ð½Ð´ /%s: Ð´Ð¾Ð±Ð°Ð²Ð»ÐµÐ½Ð¾ ÑÑ‚Ñ€Ð¾Ðº %d (Ð²ÑÐµÐ³Ð¾ %d).", name, added, #b.lines), name
end

local function bindDelete(name)
    binds[name] = nil
    pcall(sampUnregisterChatCommand, name)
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
    local t = { "{33CC33}[+] Ð¡Ð¾Ð·Ð´Ð°Ñ‚ÑŒ Ð½Ð¾Ð²Ñ‹Ð¹ Ð±Ð¸Ð½Ð´" }
    for _, n in ipairs(ui.names) do
        t[#t + 1] = string.format("{FFFFFF}/%s {A9A9A9}- ÑÑ‚Ñ€Ð¾Ðº: %d, Ð¿Ð°ÑƒÐ·Ð° %d Ð¼Ñ", n, #binds[n].lines, binds[n].delay)
    end
    uiShow(D_MAIN, "FH | Ð‘Ð¸Ð½Ð´ÐµÑ€", table.concat(t, "\n"), "Ð’Ñ‹Ð±Ñ€Ð°Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
end

local function uiBind()
    if not binds[ui.sel] then return uiMain() end
    uiShow(D_BIND, "Ð‘Ð¸Ð½Ð´ /" .. ui.sel,
        "Ð—Ð°Ð¿ÑƒÑÑ‚Ð¸Ñ‚ÑŒ\nÐŸÐ¾ÐºÐ°Ð·Ð°Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÐ¸\nÐ”Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÐ¸\nÐ£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÑƒ\nÐ˜Ð·Ð¼ÐµÐ½Ð¸Ñ‚ÑŒ Ð¿Ð°ÑƒÐ·Ñƒ\n{FF3333}Ð£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ Ð±Ð¸Ð½Ð´\nÐÐ°Ð·Ð°Ð´",
        "Ð’Ñ‹Ð±Ñ€Ð°Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
end

local function uiAddPrompt()
    uiShow(D_ADD, "Ð‘Ð¸Ð½Ð´ /" .. ui.sel .. " | Ð”Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÐ¸",
        "Ð’Ð²ÐµÐ´Ð¸Ñ‚Ðµ Ñ‚ÐµÐºÑÑ‚ ÑÑ‚Ñ€Ð¾ÐºÐ¸ (ÐºÐ¾Ð¼Ð°Ð½Ð´Ð° Ð¸Ð»Ð¸ ÑÐ¾Ð¾Ð±Ñ‰ÐµÐ½Ð¸Ðµ).\nÐÐµÑÐºÐ¾Ð»ÑŒÐºÐ¾ ÑÑ‚Ñ€Ð¾Ðº ÑÑ€Ð°Ð·Ñƒ Ñ€Ð°Ð·Ð´ÐµÐ»ÑÐ¹Ñ‚Ðµ {FFFF00};;\n{A9A9A9}ÐŸÐ¾Ð´ÑÑ‚Ð°Ð½Ð¾Ð²ÐºÐ¸: {id} - ID, {arg} - Ñ‚ÐµÐºÑÑ‚ Ð¿Ð¾ÑÐ»Ðµ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹.",
        "Ð”Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ", "ÐÐ°Ð·Ð°Ð´", 1)
end

uiHandlers[D_MAIN] = function(button, list)
    if button == 0 then return end
    if list == 0 then
        uiShow(D_NAME, "ÐÐ¾Ð²Ñ‹Ð¹ Ð±Ð¸Ð½Ð´", "Ð’Ð²ÐµÐ´Ð¸Ñ‚Ðµ Ð¸Ð¼Ñ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹ (Ð»Ð°Ñ‚Ð¸Ð½Ð¸Ñ†Ð°, Ñ†Ð¸Ñ„Ñ€Ñ‹, _):", "Ð”Ð°Ð»ÐµÐµ", "ÐÐ°Ð·Ð°Ð´", 1)
    else
        ui.sel = ui.names[list]
        uiBind()
    end
end

uiHandlers[D_NAME] = function(button, _, input)
    if button == 0 then return uiMain() end
    local name = trim(input):lower()
    if not name:match("^[%w_]+$") or #name > 20 then
        bmsg("Ð˜Ð¼Ñ: Ð»Ð°Ñ‚Ð¸Ð½Ð¸Ñ†Ð°, Ñ†Ð¸Ñ„Ñ€Ñ‹ Ð¸ _ (Ð´Ð¾ 20 ÑÐ¸Ð¼Ð²Ð¾Ð»Ð¾Ð²).")
        return uiShow(D_NAME, "ÐÐ¾Ð²Ñ‹Ð¹ Ð±Ð¸Ð½Ð´", "{FF3333}ÐÐµÐ²ÐµÑ€Ð½Ð¾Ðµ Ð¸Ð¼Ñ!\n{FFFFFF}Ð›Ð°Ñ‚Ð¸Ð½Ð¸Ñ†Ð°, Ñ†Ð¸Ñ„Ñ€Ñ‹, _ (Ð´Ð¾ 20 ÑÐ¸Ð¼Ð²Ð¾Ð»Ð¾Ð²):", "Ð”Ð°Ð»ÐµÐµ", "ÐÐ°Ð·Ð°Ð´", 1)
    end
    if bindBuiltin[name] or BIND_RESERVED[name] then
        bmsg("Ð˜Ð¼Ñ /" .. name .. " Ð·Ð°Ð½ÑÑ‚Ð¾ ÐºÐ¾Ð¼Ð°Ð½Ð´Ð¾Ð¹ Ñ…ÐµÐ»Ð¿ÐµÑ€Ð°.")
        return uiShow(D_NAME, "ÐÐ¾Ð²Ñ‹Ð¹ Ð±Ð¸Ð½Ð´", "{FF3333}Ð˜Ð¼Ñ Ð·Ð°Ð½ÑÑ‚Ð¾ ÐºÐ¾Ð¼Ð°Ð½Ð´Ð¾Ð¹ Ñ…ÐµÐ»Ð¿ÐµÑ€Ð°!\n{FFFFFF}Ð’Ð²ÐµÐ´Ð¸Ñ‚Ðµ Ð´Ñ€ÑƒÐ³Ð¾Ðµ:", "Ð”Ð°Ð»ÐµÐµ", "ÐÐ°Ð·Ð°Ð´", 1)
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
        uiShow(D_SHOW, "Ð‘Ð¸Ð½Ð´ /" .. ui.sel .. " | Ð¡Ñ‚Ñ€Ð¾ÐºÐ¸", table.concat(t, "\n"), "ÐÐ°Ð·Ð°Ð´", "", 0)
    elseif list == 2 then uiAddPrompt()
    elseif list == 3 then
        local t = {}
        for i, l in ipairs(b.lines) do t[i] = i .. ". " .. l end
        uiShow(D_LINES, "Ð‘Ð¸Ð½Ð´ /" .. ui.sel .. " | ÐšÐ°ÐºÑƒÑŽ ÑÑ‚Ñ€Ð¾ÐºÑƒ ÑƒÐ´Ð°Ð»Ð¸Ñ‚ÑŒ?", table.concat(t, "\n"), "Ð£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ", "ÐÐ°Ð·Ð°Ð´", 2)
    elseif list == 4 then
        uiShow(D_DELAY, "Ð‘Ð¸Ð½Ð´ /" .. ui.sel .. " | ÐŸÐ°ÑƒÐ·Ð°",
            string.format("ÐŸÐ°ÑƒÐ·Ð° Ð¼ÐµÐ¶Ð´Ñƒ ÑÑ‚Ñ€Ð¾ÐºÐ°Ð¼Ð¸ Ð² Ð¼Ñ (300-10000).\nÐ¡ÐµÐ¹Ñ‡Ð°Ñ: %d", b.delay), "Ð“Ð¾Ñ‚Ð¾Ð²Ð¾", "ÐÐ°Ð·Ð°Ð´", 1)
    elseif list == 5 then
        uiShow(D_CONF, "Ð£Ð´Ð°Ð»ÐµÐ½Ð¸Ðµ Ð±Ð¸Ð½Ð´Ð°", "Ð£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ Ð±Ð¸Ð½Ð´ /" .. ui.sel .. " Ñ†ÐµÐ»Ð¸ÐºÐ¾Ð¼?", "Ð”Ð°", "ÐÐµÑ‚", 0)
    else uiMain() end
end

uiHandlers[D_SHOW] = function() uiBind() end

uiHandlers[D_LINES] = function(button, list)
    local b = binds[ui.sel]
    if button == 1 and b and b.lines[list + 1] then
        table.remove(b.lines, list + 1)
        if #b.lines == 0 then
            bindDelete(ui.sel)
            bmsg("Ð¡Ñ‚Ñ€Ð¾Ðº Ð½Ðµ Ð¾ÑÑ‚Ð°Ð»Ð¾ÑÑŒ, Ð±Ð¸Ð½Ð´ ÑƒÐ´Ð°Ð»Ñ‘Ð½.")
            return uiMain()
        end
        saveBinds()
        bmsg("Ð¡Ñ‚Ñ€Ð¾ÐºÐ° ÑƒÐ´Ð°Ð»ÐµÐ½Ð°.")
    end
    uiBind()
end

uiHandlers[D_DELAY] = function(button, _, input)
    local ms = tonumber(trim(input))
    if button == 1 and binds[ui.sel] then
        if ms and ms >= 300 and ms <= 10000 then
            binds[ui.sel].delay = math.floor(ms)
            saveBinds()
            bmsg(string.format("ÐŸÐ°ÑƒÐ·Ð° Ð±Ð¸Ð½Ð´Ð° /%s: %d Ð¼Ñ.", ui.sel, ms))
        else bmsg("ÐÑƒÐ¶Ð½Ð¾ Ñ‡Ð¸ÑÐ»Ð¾ Ð¾Ñ‚ 300 Ð´Ð¾ 10000.") end
    end
    uiBind()
end

uiHandlers[D_CONF] = function(button)
    if button == 1 and binds[ui.sel] then
        bindDelete(ui.sel)
        bmsg("Ð‘Ð¸Ð½Ð´ /" .. ui.sel .. " ÑƒÐ´Ð°Ð»Ñ‘Ð½.")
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

local function setupBinder(builtin, reg)
    bindBuiltin, bindReg = builtin, reg
    builtin.bnd, builtin.binder, builtin.fbind = true, true, true
    loadBinds()

    reg("binder", bindHelp)
    reg("fbind", uiMain)
    reg("bnd", function(param)
        local sub, rest = (param or ""):match("^(%S+)%s*(.*)$")
        if sub == "add" then
            local name, text = rest:match("^(%S+)%s+(.+)$")
            if not name then bmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /bnd add Ð¸Ð¼Ñ Ñ‚ÐµÐºÑÑ‚") return end
            local _, msg = bindAdd(name, text)
            bmsg(msg)
        elseif sub == "del" then
            local name = trim(rest):lower()
            if not binds[name] then bmsg("Ð‘Ð¸Ð½Ð´ Ð½Ðµ Ð½Ð°Ð¹Ð´ÐµÐ½: " .. name) return end
            binds[name] = nil
            pcall(sampUnregisterChatCommand, name)
            saveBinds()
            bmsg("Ð‘Ð¸Ð½Ð´ /" .. name .. " ÑƒÐ´Ð°Ð»Ñ‘Ð½.")
        elseif sub == "rm" then
            local name, n = rest:match("^(%S+)%s+(%d+)$")
            name = name and name:lower()
            local b = name and binds[name]
            n = tonumber(n)
            if not b or not b.lines[n] then bmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /bnd rm Ð¸Ð¼Ñ N (Ð½Ð¾Ð¼ÐµÑ€ ÑÑ‚Ñ€Ð¾ÐºÐ¸ Ð¸Ð· /bnd show)") return end
            table.remove(b.lines, n)
            if #b.lines == 0 then
                binds[name] = nil
                pcall(sampUnregisterChatCommand, name)
                bmsg("Ð¡Ñ‚Ñ€Ð¾Ðº Ð½Ðµ Ð¾ÑÑ‚Ð°Ð»Ð¾ÑÑŒ, Ð±Ð¸Ð½Ð´ /" .. name .. " ÑƒÐ´Ð°Ð»Ñ‘Ð½.")
            else bmsg("Ð¡Ñ‚Ñ€Ð¾ÐºÐ° " .. n .. " ÑƒÐ´Ð°Ð»ÐµÐ½Ð°.") end
            saveBinds()
        elseif sub == "delay" then
            local name, ms = rest:match("^(%S+)%s+(%d+)$")
            name = name and name:lower()
            ms = tonumber(ms)
            if not name or not binds[name] or not ms or ms < 300 or ms > 10000 then
                bmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /bnd delay Ð¸Ð¼Ñ Ð¼Ñ (300-10000)") return
            end
            binds[name].delay = ms
            saveBinds()
            bmsg(string.format("ÐŸÐ°ÑƒÐ·Ð° Ð±Ð¸Ð½Ð´Ð° /%s: %d Ð¼Ñ.", name, ms))
        elseif sub == "show" then
            local name = trim(rest):lower()
            local b = binds[name]
            if not b then bmsg("Ð‘Ð¸Ð½Ð´ Ð½Ðµ Ð½Ð°Ð¹Ð´ÐµÐ½: " .. name) return end
            bmsg(string.format("/%s (Ð¿Ð°ÑƒÐ·Ð° %d Ð¼Ñ):", name, b.delay))
            for i, l in ipairs(b.lines) do sampAddChatMessage(string.format("{FFFF00}%d. {FFFFFF}%s", i, l), -1) end
        elseif sub == "list" then
            local names = sortedBindNames()
            if #names == 0 then bmsg("Ð‘Ð¸Ð½Ð´Ð¾Ð² Ð¿Ð¾ÐºÐ° Ð½ÐµÑ‚. Ð¡Ð¿Ñ€Ð°Ð²ÐºÐ°: /binder") return end
            bmsg("Ð’Ð°ÑˆÐ¸ Ð±Ð¸Ð½Ð´Ñ‹: /" .. table.concat(names, ", /"))
        else
            bindHelp()
        end
    end)
end

local LITE_DEFAULT = true
local cfg = {
    automp = true,
    accent = { 0.26, 0.62, 0.96 },
    bg = { 0.07, 0.08, 0.10 },
    alpha = 0.97,
    lite = LITE_DEFAULT,
    aiUrl = "https://api.openai.com/v1/chat/completions",
    aiKey = "",
    aiModel = "gpt-4o-mini",
    aiPrompt = "Ð¢Ñ‹ Ð¿Ð¾Ð¼Ð¾Ñ‰Ð½Ð¸Ðº Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ‚Ð¾Ñ€Ð° SA-MP ÑÐµÑ€Ð²ÐµÑ€Ð°. ÐžÑ‚Ð²ÐµÑ‚ÑŒ Ð¸Ð³Ñ€Ð¾ÐºÑƒ Ð½Ð° Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚ Ð²ÐµÐ¶Ð»Ð¸Ð²Ð¾ Ð¸ Ð¿Ð¾ Ð´ÐµÐ»Ñƒ Ð¾Ð´Ð½Ð¸Ð¼ ÐºÐ¾Ñ€Ð¾Ñ‚ÐºÐ¸Ð¼ ÑÐ¾Ð¾Ð±Ñ‰ÐµÐ½Ð¸ÐµÐ¼ (Ð´Ð¾ 100 ÑÐ¸Ð¼Ð²Ð¾Ð»Ð¾Ð²), Ð±ÐµÐ· markdown. Ð•ÑÐ»Ð¸ Ð´Ð°Ð½Ð½Ñ‹Ñ… Ð¼Ð°Ð»Ð¾ - Ð¿Ð¾Ð¿Ñ€Ð¾ÑÐ¸ ÑƒÑ‚Ð¾Ñ‡Ð½Ð¸Ñ‚ÑŒ ID Ð½Ð°Ñ€ÑƒÑˆÐ¸Ñ‚ÐµÐ»Ñ. ÐÐµ Ð²Ñ‹Ð´ÑƒÐ¼Ñ‹Ð²Ð°Ð¹ Ð¿Ñ€Ð°Ð²Ð¸Ð»Ð° Ð¸ Ð½Ðµ Ð¾Ð±ÐµÑ‰Ð°Ð¹ Ð½Ð°ÐºÐ°Ð·Ð°Ð½Ð¸Ð¹.",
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
    pcall(function()
        local f = assert(io.open(configDir() .. "/FilippHelper_settings.txt", "wb"))
        f:write("automp=", cfg.automp and "1" or "0", "\r\n")
        f:write(string.format("accent=%.3f,%.3f,%.3f\r\n", cfg.accent[1], cfg.accent[2], cfg.accent[3]))
        f:write(string.format("bg=%.3f,%.3f,%.3f\r\n", cfg.bg[1], cfg.bg[2], cfg.bg[3]))
        f:write(string.format("alpha=%.3f\r\n", cfg.alpha))
        f:write("lite=", cfg.lite and "1" or "0", "\r\n")
        f:write("aiurl=", cfg.aiUrl, "\r\n", "aikey=", cfg.aiKey, "\r\n", "aimodel=", cfg.aiModel, "\r\n")
        f:write("aiprompt=", (cfg.aiPrompt:gsub("[\r\n]+", " ")), "\r\n")
        f:close()
    end)
end

local function loadCfg()
    local ok, err = pcall(function()
        local f = io.open(configDir() .. "/FilippHelper_settings.txt", "rb")
        if not f then return end
        for line in f:lines() do
            line = line:gsub("\r$", "")
            local k, v = line:match("^(%w+)=(.+)$")
            if k == "automp" then cfg.automp = (v == "1")
            elseif k == "lite" then cfg.lite = (v == "1")
            elseif k == "aiurl" then cfg.aiUrl = v
            elseif k == "aikey" then cfg.aiKey = v
            elseif k == "aimodel" then cfg.aiModel = v
            elseif k == "aiprompt" then cfg.aiPrompt = v
            elseif k == "alpha" then cfg.alpha = math.max(0.5, clamp01(v, cfg.alpha))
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
    "Ð—Ð´Ñ€Ð°Ð²ÑÑ‚Ð²ÑƒÐ¹Ñ‚Ðµ! Ð’Ð°ÑˆÐ° Ð¶Ð°Ð»Ð¾Ð±Ð° Ð¿Ñ€Ð¸Ð½ÑÑ‚Ð°, Ñ€Ð°Ð·Ð±Ð¸Ñ€Ð°ÐµÐ¼ÑÑ.",
    "ÐŸÐµÑ€ÐµÐ´Ð°Ð½Ð¾ Ð½Ð° Ñ€Ð°ÑÑÐ¼Ð¾Ñ‚Ñ€ÐµÐ½Ð¸Ðµ ÑÑ‚Ð°Ñ€ÑˆÐµÐ¹ Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ†Ð¸Ð¸.",
    "Ð£Ñ‚Ð¾Ñ‡Ð½Ð¸Ñ‚Ðµ, Ð¿Ð¾Ð¶Ð°Ð»ÑƒÐ¹ÑÑ‚Ð°: ID Ð½Ð°Ñ€ÑƒÑˆÐ¸Ñ‚ÐµÐ»Ñ Ð¸ Ñ‡Ñ‚Ð¾ Ð¿Ñ€Ð¾Ð¸Ð·Ð¾ÑˆÐ»Ð¾.",
    "ÐÐ°Ñ€ÑƒÑˆÐµÐ½Ð¸Ð¹ Ð½Ðµ Ð¾Ð±Ð½Ð°Ñ€ÑƒÐ¶ÐµÐ½Ð¾.",
    "Ð˜Ð³Ñ€Ð¾Ðº Ð½Ð°ÐºÐ°Ð·Ð°Ð½, ÑÐ¿Ð°ÑÐ¸Ð±Ð¾ Ð·Ð° Ð¾Ð±Ñ€Ð°Ñ‰ÐµÐ½Ð¸Ðµ!",
    "Ð¡ Ñ‚Ð°ÐºÐ¸Ð¼ Ð²Ð¾Ð¿Ñ€Ð¾ÑÐ¾Ð¼ Ð¾Ð±Ñ€Ð°Ñ‚Ð¸Ñ‚ÐµÑÑŒ Ð½Ð° Ñ„Ð¾Ñ€ÑƒÐ¼ Ð¿Ñ€Ð¾ÐµÐºÑ‚Ð°.",
    "ÐŸÑ€Ð¸ÑÑ‚Ð½Ð¾Ð¹ Ð¸Ð³Ñ€Ñ‹ Ð½Ð° Ð½Ð°ÑˆÐµÐ¼ ÑÐµÑ€Ð²ÐµÑ€Ðµ!",
}

local function saveTemplates()
    pcall(function()
        local f = assert(io.open(configDir() .. "/FilippHelper_templates.txt", "wb"))
        for _, t in ipairs(templates) do f:write("> ", t, "\r\n") end
        f:close()
    end)
end

local function loadTemplates()
    local ok, err = pcall(function()
        local f = io.open(configDir() .. "/FilippHelper_templates.txt", "rb")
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
    if text == "" then return false, "ÐŸÑƒÑÑ‚Ð¾Ð¹ ÑˆÐ°Ð±Ð»Ð¾Ð½." end
    if #templates >= TPL_MAX then return false, "Ð›Ð¸Ð¼Ð¸Ñ‚ ÑˆÐ°Ð±Ð»Ð¾Ð½Ð¾Ð²: " .. TPL_MAX end
    templates[#templates + 1] = text:sub(1, TPL_LEN)
    saveTemplates()
    return true, "Ð¨Ð°Ð±Ð»Ð¾Ð½ Ð´Ð¾Ð±Ð°Ð²Ð»ÐµÐ½ (Ð²ÑÐµÐ³Ð¾ " .. #templates .. ")."
end

local autoMp = { armed = false, t0 = 0 }
local function armAutoMp(force)
    if not force and not cfg.automp then return end
    autoMp.armed, autoMp.t0 = true, os.clock()
    safeSend("/mp")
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
    lua_thread.create(function()
        wait(150)
        pcall(sampSendDialogResponse, id, 1, 0, "")
    end)
    return false
end

loadCfg()
loadTemplates()

local D_MENU, D_RLIST, D_RREPLY, D_GWSTART = 4120, 4121, 4122, 4123

local function replyTo(id, text)
    text = trim(text or "")
    if text == "" then return false end
    safeSend(string.format("/pm %s %s", id, text))
    return true
end

local AI = { busy = false, status = "", result = nil }

function AI.ready() return trim(cfg.aiKey or "") ~= "" and trim(cfg.aiUrl or "") ~= "" end

local function aiClean(text)
    text = tostring(text or ""):gsub("[\r\n]+", " "):gsub("%s+", " ")
    return trim(text)
end

local function u8char(cp)
    if cp < 0x80 then return string.char(cp)
    elseif cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
    elseif cp < 0x10000 then return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
    end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64, 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local JSON_ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

function AI.jsonEncode(v)
    local t = type(v)
    if t == "string" then
        return '"' .. (v:gsub('[%c"\\]', function(c) return JSON_ESC[c] or string.format("\\u%04x", c:byte()) end)) .. '"'
    elseif t == "number" or t == "boolean" then return tostring(v)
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
    local pos = 1
    local function ws() pos = s:find("[^ \t\r\n]", pos) or (#s + 1) end
    local val
    local function str()
        local out, i = {}, pos + 1
        while true do
            local j = s:find('["\\]', i)
            if not j then error("bad json string") end
            out[#out + 1] = s:sub(i, j - 1)
            if s:sub(j, j) == '"' then pos = j + 1 return table.concat(out) end
            local e = s:sub(j + 1, j + 1)
            if e == "u" then
                local cp = tonumber(s:sub(j + 2, j + 5), 16) or error("bad json escape")
                i = j + 6
                if cp >= 0xD800 and cp <= 0xDBFF and s:sub(i, i + 1) == "\\u" then
                    local lo = tonumber(s:sub(i + 2, i + 5), 16)
                    if lo and lo >= 0xDC00 and lo <= 0xDFFF then cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00) i = i + 6 end
                end
                out[#out + 1] = u8char(cp)
            else
                out[#out + 1] = ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[e] or e
                i = j + 2
            end
        end
    end
    function val()
        ws()
        local c = s:sub(pos, pos)
        if c == "{" then
            local o = {}
            pos = pos + 1 ws()
            if s:sub(pos, pos) == "}" then pos = pos + 1 return o end
            while true do
                ws()
                local k = str() ws()
                if s:sub(pos, pos) ~= ":" then error("bad json object") end
                pos = pos + 1
                o[k] = val() ws()
                local d = s:sub(pos, pos) pos = pos + 1
                if d == "}" then return o elseif d ~= "," then error("bad json object") end
            end
        elseif c == "[" then
            local a = {}
            pos = pos + 1 ws()
            if s:sub(pos, pos) == "]" then pos = pos + 1 return a end
            while true do
                a[#a + 1] = val() ws()
                local d = s:sub(pos, pos) pos = pos + 1
                if d == "]" then return a elseif d ~= "," then error("bad json array") end
            end
        elseif c == '"' then return str()
        elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
        elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
        elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil end
        local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        if not num or num == "" then error("bad json value") end
        pos = pos + #num
        return tonumber(num)
    end
    return val()
end

function AI.http(url, key, body, method)
    method = method or "POST"
    body = body or ""
    local function mkHeaders()
        local h = {}
        if method ~= "GET" then h["Content-Type"] = "application/json" end
        if key ~= "" then h["Authorization"] = "Bearer " .. key end
        return h
    end
    local okE, effil = pcall(require, "effil")
    if okE and type(effil) == "table" and pcall(require, "requests") then
        local runner = effil.thread(function(u, k, payload, m)
            local requests = require "requests"
            local h = {}
            if m ~= "GET" then h["Content-Type"] = "application/json" end
            if k ~= "" then h["Authorization"] = "Bearer " .. k end
            local opts = { headers = h }
            if payload ~= "" then opts.data = payload end
            local okR, res = pcall(requests.request, m, u, opts)
            if not okR then return 0, tostring(res) end
            return res.status_code or 0, res.text or ""
        end)
        local h = runner(url, key, body, method)
        local t0 = os.clock()
        while true do
            local st = h:status()
            if st == "completed" then break end
            if st == "failed" or st == "canceled" then return nil, "Ð·Ð°Ð¿Ñ€Ð¾Ñ Ð½Ðµ Ð²Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½" end
            if os.clock() - t0 > 40 then pcall(function() h:cancel() end) return nil, "Ñ‚Ð°Ð¹Ð¼Ð°ÑƒÑ‚ Ð¾Ñ‚Ð²ÐµÑ‚Ð° (40 Ñ)" end
            wait(100)
        end
        return h:get()
    end
    local okR, requests = pcall(require, "requests")
    if okR and type(requests) == "table" and requests.request then
        local opts = { headers = mkHeaders() }
        if body ~= "" then opts.data = body end
        local ok, res = pcall(requests.request, method, url, opts)
        if ok and type(res) == "table" then return res.status_code or 0, res.text or "" end
    end
    local okS, https = pcall(require, "ssl.https")
    local okL, ltn12 = pcall(require, "ltn12")
    if okS and okL and type(https) == "table" and https.request then
        local chunks = {}
        local headers = mkHeaders()
        local req = { url = url, method = method, headers = headers, sink = ltn12.sink.table(chunks) }
        if body ~= "" then
            headers["Content-Length"] = tostring(#body)
            req.source = ltn12.source.string(body)
        end
        local ok, r1, code = pcall(https.request, req)
        if ok and r1 then return tonumber(code) or 0, table.concat(chunks) end
    end
    if io.popen and not url:find('[%c"\\%s]') and not key:find('[%c"\\%s]') then
        local tmp = configDir() .. "/fh_ai_req.json"
        local cmd
        if method == "GET" then
            cmd = string.format('curl -s -L -m 40 -w "\\n%%{http_code}" "%s"', url)
        else
            local f = io.open(tmp, "wb")
            if f then
                f:write(body) f:close()
                cmd = string.format(
                    'curl -s -L -m 40 -w "\\n%%{http_code}" -X POST "%s" -H "Content-Type: application/json" -H "Authorization: Bearer %s" --data-binary @"%s"',
                    url, key, tmp)
            end
        end
        if cmd then
            local okP, p = pcall(io.popen, cmd)
            if okP and p then
                local out = p:read("*a") or "" p:close()
                pcall(os.remove, tmp)
                local text, code = out:match("^(.*)\n(%d+)%s*$")
                if code then return tonumber(code), text end
            end
            pcall(os.remove, tmp)
        end
    end
    return nil, "Ð½ÐµÑ‚ ÑÐ¿Ð¾ÑÐ¾Ð±Ð° Ð¾Ñ‚Ð¿Ñ€Ð°Ð²Ð¸Ñ‚ÑŒ Ð·Ð°Ð¿Ñ€Ð¾Ñ (Ð½ÑƒÐ¶Ð½Ñ‹ effil+requests, ssl.https Ð¸Ð»Ð¸ curl). ÐšÐ¾Ð¼Ð°Ð½Ð´Ð° /aidiag Ð¿Ð¾ÐºÐ°Ð¶ÐµÑ‚, Ñ‡Ñ‚Ð¾ ÐµÑÑ‚ÑŒ"
end

function AI.ask(system, user, cb)
    if AI.busy then cb(false, "Ð¿Ñ€ÐµÐ´Ñ‹Ð´ÑƒÑ‰Ð¸Ð¹ Ð·Ð°Ð¿Ñ€Ð¾Ñ ÐµÑ‰Ñ‘ Ð¸Ð´Ñ‘Ñ‚") return end
    if not AI.ready() then cb(false, "Ð½Ðµ Ð·Ð°Ð¿Ð¾Ð»Ð½ÐµÐ½Ñ‹ Ð°Ð´Ñ€ÐµÑ API Ð¸ ÐºÐ»ÑŽÑ‡ (/fh - ÐÐ°ÑÑ‚Ñ€Ð¾Ð¹ÐºÐ¸ Ð¸Ð»Ð¸ /aiset)") return end
    AI.busy = true
    lua_thread.create(function()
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
            if code == 0 then return false, "Ð½ÐµÑ‚ ÑÐ²ÑÐ·Ð¸: " .. tostring(text):sub(1, 80) end
            local okJ, data = pcall(dec, text)
            if not okJ or type(data) ~= "table" then return false, "Ð¾Ñ‚Ð²ÐµÑ‚ Ð½Ðµ JSON (ÐºÐ¾Ð´ " .. tostring(code) .. ")" end
            if type(data.error) == "table" and data.error.message then return false, "API: " .. tostring(data.error.message):sub(1, 100) end
            local msg = data.choices and data.choices[1] and data.choices[1].message
            local content = msg and msg.content
            if type(content) ~= "string" or content == "" then return false, "Ð¿ÑƒÑÑ‚Ð¾Ð¹ Ð¾Ñ‚Ð²ÐµÑ‚ (ÐºÐ¾Ð´ " .. tostring(code) .. ")" end
            return true, aiClean(fromUi(content))
        end)
        AI.busy = false
        if not ok then a, b = false, tostring(a) end
        pcall(cb, a, b)
    end)
end

function AI.diag()
    local names = { "effil", "requests", "ssl.https", "ltn12", "socket", "copas", "cjson", "dkjson", "lib.requests" }
    local have, miss = {}, {}
    for _, n in ipairs(names) do
        if pcall(require, n) then have[#have + 1] = n else miss[#miss + 1] = n end
    end
    fmsg("Ð•ÑÑ‚ÑŒ: " .. (#have > 0 and table.concat(have, ", ") or "Ð½Ð¸Ñ‡ÐµÐ³Ð¾"))
    fmsg("ÐÐµÑ‚: " .. table.concat(miss, ", "))
    fmsg("encodeJson: " .. (encodeJson and "Ð´Ð°" or "Ð½ÐµÑ‚ (Ð¼Ð¸Ð½Ð¸-JSON)") .. ", io.popen: " .. (io.popen and "Ð´Ð°" or "Ð½ÐµÑ‚"))
end

function AI.suggest(r, cb)
    AI.status = "Ð˜Ð˜ Ð´ÑƒÐ¼Ð°ÐµÑ‚..."
    AI.ask(cfg.aiPrompt, "Ð ÐµÐ¿Ð¾Ñ€Ñ‚ Ð¾Ñ‚ Ð¸Ð³Ñ€Ð¾ÐºÐ° " .. r.name .. ": " .. r.text, function(ok, text)
        AI.status = ok and "ÐžÑ‚Ð²ÐµÑ‚ Ð³Ð¾Ñ‚Ð¾Ð², Ð¿Ñ€Ð¾Ð²ÐµÑ€ÑŒÑ‚Ðµ Ð¸ Ð¾Ñ‚Ð¿Ñ€Ð°Ð²ÑŒÑ‚Ðµ." or ("ÐžÑˆÐ¸Ð±ÐºÐ°: " .. tostring(text))
        if ok then AI.result = { id = r.id, text = text } end
        cb(ok, text)
    end)
end

function AI.test()
    AI.status = "ÐŸÑ€Ð¾Ð²ÐµÑ€ÑÑŽ ÑÐ²ÑÐ·ÑŒ..."
    AI.ask(cfg.aiPrompt, "ÐŸÑ€Ð¸Ð²ÐµÑ‚! ÐžÑ‚Ð²ÐµÑ‚ÑŒ Ð¾Ð´Ð½Ð¸Ð¼ ÐºÐ¾Ñ€Ð¾Ñ‚ÐºÐ¸Ð¼ Ð¿Ñ€ÐµÐ´Ð»Ð¾Ð¶ÐµÐ½Ð¸ÐµÐ¼.", function(ok, text)
        AI.status = ok and ("Ð Ð°Ð±Ð¾Ñ‚Ð°ÐµÑ‚: " .. text) or ("ÐžÑˆÐ¸Ð±ÐºÐ°: " .. tostring(text))
    end)
end

function AI.cmdAsk(p)
    local id = (p or ""):match("^(%d+)")
    local r
    for _, x in ipairs(reports) do
        if not id or x.id == id then r = x break end
    end
    if not r then fmsg("Ð ÐµÐ¿Ð¾Ñ€Ñ‚ Ð½Ðµ Ð½Ð°Ð¹Ð´ÐµÐ½. Ð¡Ð¿Ð¸ÑÐ¾Ðº: /reports") return end
    fmsg("Ð¡Ð¿Ñ€Ð°ÑˆÐ¸Ð²Ð°ÑŽ Ð˜Ð˜ Ð¿Ñ€Ð¾ Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚ Ð¾Ñ‚ " .. r.name .. "...")
    AI.suggest(r, function(ok, text)
        fmsg("Ð˜Ð˜: " .. tostring(text))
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
        fmsg("/aiset url|key|model|prompt Ð·Ð½Ð°Ñ‡ÐµÐ½Ð¸Ðµ. Ð¡ÐµÐ¹Ñ‡Ð°Ñ: ÐºÐ»ÑŽÑ‡ " .. (trim(cfg.aiKey) ~= "" and "Ð·Ð°Ð´Ð°Ð½" or "Ð½Ðµ Ð·Ð°Ð´Ð°Ð½") ..
            ", Ð¼Ð¾Ð´ÐµÐ»ÑŒ " .. cfg.aiModel .. ". ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ°: /ai ID")
        return
    end
    cfg[f] = v:gsub("[\r\n]+", " ")
    saveCfg()
    fmsg("Ð˜Ð˜: " .. k .. " ÑÐ¾Ñ…Ñ€Ð°Ð½ÐµÐ½Ð¾.")
end

local function uiReports()
    if #reports == 0 then
        fmsg("Ð ÐµÐ¿Ð¾Ñ€Ñ‚Ð¾Ð² Ð¿Ð¾ÐºÐ° Ð½ÐµÑ‚.")
        return
    end
    local t = {}
    for i, r in ipairs(reports) do
        t[i] = string.format("{FFFF00}[%s] {FFFFFF}%s: {A9A9A9}%s", r.id, r.name, r.text)
    end
    uiShow(D_RLIST, "FH | ÐŸÐ¾ÑÐ»ÐµÐ´Ð½Ð¸Ðµ Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚Ñ‹", table.concat(t, "\n"), "ÐžÑ‚Ð²ÐµÑ‚Ð¸Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
end

local D_RTPL = 4147
local function findReport(id)
    for _, r in ipairs(reports) do if r.id == id then return r end end
end

local function uiTemplatesFor(r)
    local t = { "{33CC33}ÐÐ°Ð¿Ð¸ÑÐ°Ñ‚ÑŒ ÑÐ²Ð¾Ð¹ Ð¾Ñ‚Ð²ÐµÑ‚" }
    for _, x in ipairs(templates) do t[#t + 1] = "{FFFFFF}" .. x end
    uiShow(D_RTPL, "ÐžÑ‚Ð²ÐµÑ‚: " .. r.name .. "[" .. r.id .. "]", table.concat(t, "\n"), "ÐžÑ‚Ð¿Ñ€Ð°Ð²Ð¸Ñ‚ÑŒ", "ÐÐ°Ð·Ð°Ð´", 2)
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
        uiShow(D_RREPLY, "ÐžÑ‚Ð²ÐµÑ‚ Ð¸Ð³Ñ€Ð¾ÐºÑƒ " .. r.name .. "[" .. r.id .. "]",
            "Ð–Ð°Ð»Ð¾Ð±Ð°: " .. r.text .. "\n\nÐ’Ð²ÐµÐ´Ð¸Ñ‚Ðµ Ð¾Ñ‚Ð²ÐµÑ‚ (ÑƒÐ¹Ð´Ñ‘Ñ‚ Ñ‡ÐµÑ€ÐµÐ· /pm):", "ÐžÑ‚Ð¿Ñ€Ð°Ð²Ð¸Ñ‚ÑŒ", "ÐÐ°Ð·Ð°Ð´", 1)
    elseif templates[list] then
        replyTo(r.id, templates[list])
    end
end

uiHandlers[D_RREPLY] = function(button, _, input)
    if button == 1 and ui.replyId and replyTo(ui.replyId, input) then return end
    uiReports()
end

local gw = { active = false, last = false, word = "", prize = "", stat = nil, amount = nil, t0 = 0 }
local GW_TAG = "[Ð Ð°Ð·Ð´Ð°Ñ‡Ð°]"
local GW_IGNORE_NAMES = { Admin = true, Utka_News = true }

local PRIZE_TYPES = {
    { 7,  "bank", "Ð±Ð°Ð½Ðº", "Ð´ÐµÐ½ÑŒÐ³Ð¸", "money", "Ñ€ÑƒÐ±" },
    { 1,  "lvl", "Ð»Ð²Ð»", "ÑƒÑ€Ð¾Ð²ÐµÐ½ÑŒ", "level" },
    { 3,  "mat", "Ð¼Ð°Ñ‚" },
    { 6,  "exp", "Ð¾Ð¿Ñ‹Ñ‚" },
    { 2,  "Ð·Ð°ÐºÐ¾Ð½" },
    { 5,  "sim", "ÑÐ¸Ð¼", "Ð½Ð¾Ð¼ÐµÑ€" },
    { 12, "box", "Ð±Ð¾ÐºÑ" },
    { 13, "kung", "ÐºÑƒÐ½Ð³" },
    { 14, "kick", "ÐºÐ¸Ðº" },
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
    local lines = { string.format("/aad %s ÐŸÐ¾Ð±ÐµÐ´Ð¸Ñ‚ÐµÐ»ÑŒ - %s! Ð’Ñ€ÐµÐ¼Ñ: %d ÑÐµÐº.", GW_TAG, name, sec) }
    if gw.stat then
        lines[#lines + 1] = string.format("/pm %s ÐŸÐ¾Ð·Ð´Ñ€Ð°Ð²Ð»ÑÑŽ, Ð²Ñ‹ Ð¿ÐµÑ€Ð²Ñ‹Ð¹! ÐŸÑ€Ð¸Ð· ÑÐµÐ¹Ñ‡Ð°Ñ Ð±ÑƒÐ´ÐµÑ‚ Ð²Ñ‹Ð´Ð°Ð½.", id)
        lines[#lines + 1] = string.format("/setstat %s %d %s", id, gw.stat, gw.amount)
        lines[#lines + 1] = string.format("/pm %s ÐŸÑ€Ð¸Ð· Ð²Ñ‹Ð´Ð°Ð½, Ð¿Ñ€Ð¸ÑÑ‚Ð½Ð¾Ð¹ Ð¸Ð³Ñ€Ñ‹!", id)
    else
        fmsg(string.format("{FFFF00}Ð’Ñ‹Ð´Ð°Ð¹Ñ‚Ðµ Ð¿Ñ€Ð¸Ð· Ð²Ñ€ÑƒÑ‡Ð½ÑƒÑŽ: %s [%s] -> %s", name, id, gw.prize))
        lines[#lines + 1] = string.format("/pm %s ÐŸÐ¾Ð·Ð´Ñ€Ð°Ð²Ð»ÑÑŽ, Ð²Ñ‹ Ð¿ÐµÑ€Ð²Ñ‹Ð¹! ÐŸÑ€Ð¸Ð· Ð²Ñ‹Ð´Ð°Ð¼ Ð² Ð±Ð»Ð¸Ð¶Ð°Ð¹ÑˆÐµÐµ Ð²Ñ€ÐµÐ¼Ñ.", id)
    end
    if isLast then lines[#lines + 1] = "/aad " .. GW_TAG .. " Ð Ð°Ð·Ð´Ð°Ñ‡Ð° Ð·Ð°Ð²ÐµÑ€ÑˆÐµÐ½Ð°, ÑÐ¿Ð°ÑÐ¸Ð±Ð¾ Ð²ÑÐµÐ¼ Ð·Ð° ÑƒÑ‡Ð°ÑÑ‚Ð¸Ðµ!" end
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
        fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /" .. (isLast and "gwlast" or "gw") .. " ÑÐ»Ð¾Ð²Ð¾ | Ð¿Ñ€Ð¸Ð·   (Ð½Ð°Ð¿Ñ€Ð¸Ð¼ÐµÑ€: /gw ÐºÐ¾Ñ‚Ð¸Ðº | Ð±Ð°Ð½Ðº 500000)")
        return
    end
    gw.word, gw.prize, gw.last = lower1251(word), prize, isLast
    gw.stat, gw.amount = parsePrize(prize)
    gw.t0 = os.clock()
    gw.active = true
    local head = isLast and "Ð¤Ð˜ÐÐÐ›! " or ""
    sendSeq({
        string.format("/aad %s %sÐŸÑ€Ð¸Ð·: %s", GW_TAG, head, prize),
        string.format("/aad %s ÐšÑ‚Ð¾ Ð¿ÐµÑ€Ð²Ñ‹Ð¼ Ð¾Ñ‚Ð¿Ñ€Ð°Ð²Ð¸Ñ‚ Ð² /rep ÑÐ»Ð¾Ð²Ð¾ Â«%sÂ» - Ñ‚Ð¾Ñ‚ Ð¿Ð¾Ð±ÐµÐ´Ð¸Ð»!", GW_TAG, word),
    }, SEND_GAP)
    if gw.stat then
        fmsg(string.format("Ð Ð°Ð·Ð´Ð°Ñ‡Ð° Ð·Ð°Ð¿ÑƒÑ‰ÐµÐ½Ð°. Ð¡Ð»Ð¾Ð²Ð¾: {FFFF00}%s{FFFFFF}. ÐŸÑ€Ð¸Ð· Ð²Ñ‹Ð´Ð°ÑÑ‚ÑÑ ÑÐ°Ð¼ (ÑÑ‚Ð°Ñ‚Ð° %d, ÐºÐ¾Ð»-Ð²Ð¾ %s).", word, gw.stat, gw.amount))
    else
        fmsg(string.format("Ð Ð°Ð·Ð´Ð°Ñ‡Ð° Ð·Ð°Ð¿ÑƒÑ‰ÐµÐ½Ð°. Ð¡Ð»Ð¾Ð²Ð¾: {FFFF00}%s{FFFFFF}. Ð¢Ð¸Ð¿ Ð¿Ñ€Ð¸Ð·Ð° Ð½Ðµ Ñ€Ð°ÑÐ¿Ð¾Ð·Ð½Ð°Ð½ - Ð²Ñ‹Ð´Ð°Ð²Ð°Ñ‚ÑŒ Ð¿Ñ€Ð¸Ð´Ñ‘Ñ‚ÑÑ Ð²Ñ€ÑƒÑ‡Ð½ÑƒÑŽ.", word))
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
    uiShow(D_Z, "FH | Ð—Ð°Ð½ÑÑ‚ÑŒ", table.concat(t, "\n"), "Ð—Ð°Ð½ÑÑ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
end

uiHandlers[D_Z] = function(button, list)
    if button == 0 then return end
    local c = CLAIMS[list + 1]
    if c then claim(c[2]) end
end

local D_EV, D_FR, D_FRACT, D_NOTES, D_NOTE, D_NOTEADD = 4140, 4141, 4142, 4144, 4145, 4146
local D_EVPRIZE = 4149

local EVENTS = {
    { "svet", "Ð¡Ð²ÐµÑ‚Ð¾Ñ„Ð¾Ñ€", "Ð‘ÐµÐ¶Ð¸Ð¼ Ðº Ñ„Ð¸Ð½Ð¸ÑˆÑƒ Ð½Ð° Â«Ð—ÐµÐ»Ñ‘Ð½Ñ‹Ð¹Â» Ð¸ Ð·Ð°Ð¼Ð¸Ñ€Ð°ÐµÐ¼ Ð½Ð° Â«ÐšÑ€Ð°ÑÐ½Ñ‹Ð¹Â».", "ÐšÑ‚Ð¾ Ð´Ð²Ð¸Ð½ÑƒÐ»ÑÑ Ð½Ð° ÐºÑ€Ð°ÑÐ½Ñ‹Ð¹ - Ð²Ñ‹Ð»ÐµÑ‚Ð°ÐµÑ‚. ÐŸÐ¾Ð±ÐµÐ¶Ð´Ð°ÐµÑ‚ Ð¿ÐµÑ€Ð²Ñ‹Ð¹ Ð½Ð° Ñ„Ð¸Ð½Ð¸ÑˆÐµ." },
    { "poliv", "ÐŸÐ¾Ð»Ð¸Ð²Ð°Ð»ÐºÐ°", "ÐÑƒÐ¶Ð½Ð¾ ÑƒÐ´ÐµÑ€Ð¶Ð°Ñ‚ÑŒÑÑ Ð½Ð° ÐºÑ€Ñ‹ÑˆÐµ, Ð¿Ð¾ÐºÐ° Ð²Ð°Ñ Ð¿Ð¾Ð»Ð¸Ð²Ð°ÑŽÑ‚ Ð¸Ð· Ð‘Ð¢Ð .", "ÐžÑ€ÑƒÐ¶Ð¸Ðµ Ð¸ Ñ‚Ð¾Ð»Ñ‡ÐºÐ¸ Ð·Ð°Ð¿Ñ€ÐµÑ‰ÐµÐ½Ñ‹. ÐŸÐ¾Ð±ÐµÐ¶Ð´Ð°ÐµÑ‚ Ð¿Ð¾ÑÐ»ÐµÐ´Ð½Ð¸Ð¹ Ð¾ÑÑ‚Ð°Ð²ÑˆÐ¸Ð¹ÑÑ." },
    { "derbi", "Ð”ÐµÑ€Ð±Ð¸", "Ð¡Ð°Ð´Ð¸Ð¼ÑÑ Ð² Ð¼Ð°ÑˆÐ¸Ð½Ñ‹ Ð¸ Ñ‚Ð°Ñ€Ð°Ð½Ð¸Ñ‚ÐµÑÑŒ Ð½Ð° Ð°Ñ€ÐµÐ½Ðµ.", "ÐŸÐ¾Ð±ÐµÐ¶Ð´Ð°ÐµÑ‚ Ñ‚Ð¾Ñ‚, Ñ‡ÑŒÑ Ð¼Ð°ÑˆÐ¸Ð½Ð° Ð¾ÑÑ‚Ð°Ð»Ð°ÑÑŒ Ð½Ð° Ñ…Ð¾Ð´Ñƒ Ð¿Ð¾ÑÐ»ÐµÐ´Ð½ÐµÐ¹." },
    { "pryat", "ÐŸÑ€ÑÑ‚ÐºÐ¸", "ÐŸÑ€ÑÑ‡ÑŒÑ‚ÐµÑÑŒ Ð¾Ñ‚ Ð²ÐµÐ´ÑƒÑ‰ÐµÐ³Ð¾ Ð³Ð´Ðµ ÑƒÐ³Ð¾Ð´Ð½Ð¾ Ð½Ð° Ð»Ð¾ÐºÐ°Ñ†Ð¸Ð¸.", "ÐŸÐ¾ ÐºÐ¾Ð¼Ð°Ð½Ð´Ðµ Ð¼Ð¾Ð¶Ð½Ð¾ Ð¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ñ‚ÑŒÑÑ Ð¼Ð°ÑÐºÐ°Ð¼Ð¸ Ð¸ Ð°Ð½Ð¸Ð¼Ð°Ñ†Ð¸ÑÐ¼Ð¸." },
    { "parkur", "ÐŸÐ°Ñ€ÐºÑƒÑ€", "ÐšÑ‚Ð¾ Ð±Ñ‹ÑÑ‚Ñ€ÐµÐµ Ð²ÑÐµÑ… Ð´Ð¾Ð±ÐµÑ€Ñ‘Ñ‚ÑÑ Ð´Ð¾ Ð²ÐµÑ€ÑˆÐ¸Ð½Ñ‹ Ð¿Ð°Ñ€ÐºÑƒÑ€-Ð·Ð¾Ð½Ñ‹?", "Ð‘ÐµÐ· Ð¾Ñ€ÑƒÐ¶Ð¸Ñ, Ð¿Ð¾Ð¼ÐµÑ… Ð´Ñ€ÑƒÐ³Ð¸Ð¼ Ð¸ Ð±Ð°Ð³Ð¾Ð²." },
    { "rulet", "Ð ÑƒÑÑÐºÐ°Ñ Ñ€ÑƒÐ»ÐµÑ‚ÐºÐ°", "Ð’ÑÑ‚Ð°Ñ‘Ð¼ Ð² ÑÑ‚Ñ€Ð¾Ð¹ Ð¸ Ð¿Ð¾ Ð¾Ñ‡ÐµÑ€ÐµÐ´Ð¸ Ð¿Ñ‹Ñ‚Ð°ÐµÐ¼ ÑƒÐ´Ð°Ñ‡Ñƒ.", "Ð¡Ñ‚Ñ€Ð¾Ð¹ Ð½Ðµ Ð½Ð°Ñ€ÑƒÑˆÐ°Ñ‚ÑŒ, Ð¾Ñ€ÑƒÐ¶Ð¸Ðµ Ð¸ Ð°Ð½Ð¸Ð¼Ð°Ñ†Ð¸Ð¸ Ð½Ðµ Ð¸ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ñ‚ÑŒ." },
    { "kovsh", "Ð“Ð¾Ð½ÐºÐ¸ Ð¾Ñ‚ ÐšÐ¾Ð²ÑˆÐ°", "Ð˜Ð³Ñ€Ð¾ÐºÐ¸ Ð½Ð° ÐºÐ²Ð°Ð´Ñ€Ð¾Ñ†Ð¸ÐºÐ»Ð°Ñ… ÑƒÐ²Ð¾Ñ€Ð°Ñ‡Ð¸Ð²Ð°ÑŽÑ‚ÑÑ Ð¾Ñ‚ Ð“ÐµÐ»Ð¸ÐºÐ° Ñ ÐºÐ¾Ð²ÑˆÐ¾Ð¼.", "Ð‘Ð°Ð³Ð¸, Ñ€ÐµÐ¼Ð¾Ð½Ñ‚ Ð¼Ð°ÑˆÐ¸Ð½ Ð¸ ÑÑ‚Ð¾Ñ€Ð¾Ð½Ð½Ð¸Ð¹ ÑÐ¾Ñ„Ñ‚ Ð·Ð°Ð¿Ñ€ÐµÑ‰ÐµÐ½Ñ‹. Ð’Ñ‹Ð¶Ð¸Ð²Ð°ÐµÑ‚ Ð¿Ð¾ÑÐ»ÐµÐ´Ð½Ð¸Ð¹." },
    { "myaso", "ÐœÑÑÐ¾Ñ€ÑƒÐ±ÐºÐ°", "Ð‘ÐµÐ³Ð°ÐµÐ¼ Ð¿Ð¾ Ð»Ð¾ÐºÐ°Ñ†Ð¸Ð¸ Ð¸ ÑƒÑ…Ð¾Ð´Ð¸Ð¼ Ð¾Ñ‚ Ð±ÐµÐ½Ð·Ð¾Ð¿Ð¸Ð»Ñ‹ Ð²ÐµÐ´ÑƒÑ‰ÐµÐ³Ð¾.", "Ð‘ÐµÐ· Ð¾Ñ€ÑƒÐ¶Ð¸Ñ, Ð±Ñ€Ð¾Ð½Ð¸ Ð¸ Ð¼Ð°ÑÐ¾Ðº. ÐŸÐ¾Ð±ÐµÐ¶Ð´Ð°ÐµÑ‚ Ð¿Ð¾ÑÐ»ÐµÐ´Ð½Ð¸Ð¹ Ð²Ñ‹Ð¶Ð¸Ð²ÑˆÐ¸Ð¹." },
    { "dogon", "Ð”Ð¾Ð³Ð¾Ð½ÑÐ»ÐºÐ¸", "Ð’ÐµÐ´ÑƒÑ‰Ð¸Ð¹ Ð³Ð¾Ð½Ð¸Ñ‚ÑÑ Ð·Ð° Ð¸Ð³Ñ€Ð¾ÐºÐ°Ð¼Ð¸.", "ÐšÐ¾Ð³Ð¾ ÑƒÐ´Ð°Ñ€Ð¸Ð»Ð¸ ÐºÑƒÐ»Ð°ÐºÐ¾Ð¼ - Ñ‚Ð¾Ñ‚ Ð²Ñ‹Ð±Ñ‹Ð». ÐÐ½Ð¸Ð¼Ð°Ñ†Ð¸Ð¸ Ð¸ Ð±Ð°Ð³Ð¸ Ð·Ð°Ð¿Ñ€ÐµÑ‰ÐµÐ½Ñ‹." },
    { "car", "Ð¦Ð°Ñ€ÑŒ Ð³Ð¾Ñ€Ñ‹", "Ð—Ð°Ð±ÐµÑ€Ð¸Ñ‚ÐµÑÑŒ Ð½Ð° Ð²ÐµÑ€ÑˆÐ¸Ð½Ñƒ Ð³Ð¾Ñ€Ñ‹ Ð¸Ð· Ð¾Ð±ÑŠÐµÐºÑ‚Ð¾Ð² Ð¸ Ð´ÐµÑ€Ð¶Ð¸Ñ‚ÐµÑÑŒ.", "Ð¢Ð¾Ð»ÑŒÐºÐ¾ ÐºÑƒÐ»Ð°ÐºÐ¸, Ð±ÐµÐ· Ð¾Ñ€ÑƒÐ¶Ð¸Ñ Ð¸ Ð¼Ð°ÑÐ¾Ðº. ÐŸÐ¾Ð±ÐµÐ¶Ð´Ð°ÐµÑ‚ Ñ‚Ð¾Ñ‚, ÐºÑ‚Ð¾ Ð¾ÑÑ‚Ð°Ð»ÑÑ Ð½Ð°Ð²ÐµÑ€Ñ…Ñƒ." },
    { "parash", "ÐŸÑ€Ñ‹Ð¶ÐºÐ¸ Ñ Ð¿Ð°Ñ€Ð°ÑˆÑŽÑ‚Ð¾Ð¼", "Ð’ÑÐµ Ð¿Ð¾Ð»ÑƒÑ‡Ð°ÑŽÑ‚ Ð¿Ð°Ñ€Ð°ÑˆÑŽÑ‚Ñ‹ Ð¸ Ð¿Ñ€Ð¸Ð·ÐµÐ¼Ð»ÑÑŽÑ‚ÑÑ Ð½Ð° Ð¼ÐµÑ‚ÐºÑƒ Ð²ÐµÐ´ÑƒÑ‰ÐµÐ³Ð¾.", "ÐŸÑ€Ð¾Ð¼Ð°Ð·Ð°Ð» Ð¸Ð»Ð¸ Ñ€Ð°Ð·Ð±Ð¸Ð»ÑÑ - Ð²Ñ‹Ð±Ñ‹Ð». Ð’Ð°Ð¶Ð½Ð° Ñ‚Ð¾Ñ‡Ð½Ð¾ÑÑ‚ÑŒ." },
    { "digl", "ÐšÐ¾Ñ€Ð¾Ð»ÑŒ Ð”Ð¸Ð³Ð»Ð°", "ÐšÐ°Ð¶Ð´Ð¾Ð¼Ñƒ Ð²Ñ‹Ð´Ð°Ñ‘Ñ‚ÑÑ Deagle.", "ÐÑƒÐ¶Ð½Ð¾ ÑƒÐ±Ñ€Ð°Ñ‚ÑŒ Ð²ÑÐµÑ… ÑÐ¾Ð¿ÐµÑ€Ð½Ð¸ÐºÐ¾Ð². ÐŸÐ¾Ð±ÐµÐ¶Ð´Ð°ÐµÑ‚ Ð¿Ð¾ÑÐ»ÐµÐ´Ð½Ð¸Ð¹ Ð¶Ð¸Ð²Ð¾Ð¹." },
    { "sultan", "Ð£Ð²ÐµÑ€Ð½Ð¸ÑÑŒ Ð¾Ñ‚ Ð¡ÑƒÐ»Ñ‚Ð°Ð½Ð°", "Ð˜Ð³Ñ€Ð¾ÐºÐ¸ Ð² ÑÑ‚Ñ€Ð¾ÑŽ, Ð²ÐµÐ´ÑƒÑ‰Ð¸Ð¹ ÐµÐ´ÐµÑ‚ Ð½Ð° Ð¼Ð°ÑˆÐ¸Ð½Ðµ.", "ÐšÐ¾Ð³Ð¾ Ð·Ð°Ð´ÐµÐ»Ð¸ - Ñ‚Ð¾Ñ‚ Ð²Ñ‹Ð±Ñ‹Ð». ÐÑƒÐ¶Ð½Ð¾ Ð²Ð¾Ð²Ñ€ÐµÐ¼Ñ Ð¿Ð¾Ð´Ð¿Ñ€Ñ‹Ð³Ð½ÑƒÑ‚ÑŒ." },
    { "paint", "ÐŸÐµÐ¹Ð½Ñ‚Ð±Ð¾Ð»", "ÐšÐ°Ð¶Ð´Ñ‹Ð¹ ÑÐ°Ð¼ Ð·Ð° ÑÐµÐ±Ñ, ÑÑ‡Ð¸Ñ‚Ð°ÑŽÑ‚ÑÑ ÑƒÐ±Ð¸Ð¹ÑÑ‚Ð²Ð°.", "ÐŸÐ¾Ð±ÐµÐ¶Ð´Ð°ÐµÑ‚ Ñ‚Ð¾Ñ‚, Ñƒ ÐºÐ¾Ð³Ð¾ Ð² ÐºÐ¾Ð½Ñ†Ðµ Ð±Ð¾Ð»ÑŒÑˆÐµ Ñ„Ñ€Ð°Ð³Ð¼ÐµÐ½Ñ‚Ð¾Ð²." },
    { "krug", "ÐšÑ€ÑƒÐ³ Ð¡Ð¼ÐµÑ€Ñ‚Ð¸", "Ð˜Ð³Ñ€Ð¾ÐºÐ¸ Ð²ÑÑ‚Ð°ÑŽÑ‚ ÐºÑ€ÑƒÐ³Ð¾Ð¼, Ð²ÐµÐ´ÑƒÑ‰Ð¸Ð¹ Ð²Ñ‹Ð´Ð°Ñ‘Ñ‚ Deagle Ñ Ð¾Ð´Ð½Ð¸Ð¼ Ð¿Ð°Ñ‚Ñ€Ð¾Ð½Ð¾Ð¼.", "Ð—Ð°Ð´Ð°Ñ‡Ð° - Ð²Ñ‹ÑÑ‚Ñ€ÐµÐ»Ð¸Ñ‚ÑŒ Ð² Ð¾Ð¿Ð¿Ð¾Ð½ÐµÐ½Ñ‚Ð°." },
    { "infern", "Ð”Ð¾Ð³Ð¾Ð½Ð¸ Ð˜Ð½Ñ„ÐµÑ€Ð½ÑƒÑ", "ÐÐ°Ð¹Ð´Ð¸Ñ‚Ðµ Ð½Ð° ÐºÐ°Ñ€Ñ‚Ðµ Ð§ÐÐ ÐÐ«Ð™ INFERNUS Ð²ÐµÐ´ÑƒÑ‰ÐµÐ³Ð¾ Ð¸ Ð¿ÐµÑ€ÐµÐ´Ð°Ð¹Ñ‚Ðµ ÐµÐ¼Ñƒ 1 Ñ€ÑƒÐ±Ð»ÑŒ: /pay {id} 1.", "Ð§Ð¸Ñ‚Ñ‹ Ð¸ Ð¿Ð¾Ð¼ÐµÑ…Ð¸ Ð·Ð°Ð¿Ñ€ÐµÑ‰ÐµÐ½Ñ‹. ÐŸÐ¾Ð±ÐµÐ¶Ð´Ð°ÐµÑ‚ Ð¿ÐµÑ€Ð²Ñ‹Ð¹, ÐºÑ‚Ð¾ Ð¿ÐµÑ€ÐµÐ´Ð°Ð»." },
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
        if not id then fmsg("ÐÑƒÐ¶ÐµÐ½ ID Ð²ÐµÐ´ÑƒÑ‰ÐµÐ³Ð¾: /ev " .. e[1] .. " ID [Ð¿Ñ€Ð¸Ð·]") return end
    end
    prize = trim(prize or "")
    local lines = {
        string.format("/aad [ÐœÐŸ] Ð’Ð½Ð¸Ð¼Ð°Ð½Ð¸Ðµ, Ð¸Ð³Ñ€Ð¾ÐºÐ¸! Ð¡ÐºÐ¾Ñ€Ð¾ ÑÑ‚Ð°Ñ€Ñ‚ÑƒÐµÑ‚ Ð¼ÐµÑ€Ð¾Ð¿Ñ€Ð¸ÑÑ‚Ð¸Ðµ Â«%sÂ».", e[2]),
    }
    for k = 3, #e do
        lines[#lines + 1] = "/aad [ÐœÐŸ] " .. e[k]:gsub("{id}", id or "")
    end
    if prize ~= "" then lines[#lines + 1] = "/aad [ÐœÐŸ] ÐŸÑ€Ð¸Ð· Ð¿Ð¾Ð±ÐµÐ´Ð¸Ñ‚ÐµÐ»ÑŽ: " .. prize .. "." end
    lines[#lines + 1] = "/aad [ÐœÐŸ] Ð£Ñ‡Ð°ÑÑ‚Ð¸Ðµ ÑÐ²Ð¾Ð±Ð¾Ð´Ð½Ð¾Ðµ Ð´Ð»Ñ Ð²ÑÐµÑ…. Ð–Ð´Ð¸Ñ‚Ðµ Ð¾Ñ‚ÐºÑ€Ñ‹Ñ‚Ð¸Ñ Ñ‚ÐµÐ»ÐµÐ¿Ð¾Ñ€Ñ‚Ð°."
    lines[#lines + 1] = "/aad [ÐœÐŸ] ÐÐ°Ñ€ÑƒÑˆÐ¸Ñ‚ÐµÐ»Ð¸ Ð¿Ñ€Ð°Ð²Ð¸Ð» ÐœÐŸ Ð±ÑƒÐ´ÑƒÑ‚ ÑƒÐ´Ð°Ð»ÐµÐ½Ñ‹ Ð±ÐµÐ· Ð¿Ñ€Ð°Ð²Ð° Ð½Ð° Ð¿Ñ€Ð¸Ð·."
    sendSeq(lines, SEND_GAP, cfg.automp and function() armAutoMp() end or nil)
end

local function uiEvents()
    local t = {}
    for i, e in ipairs(EVENTS) do t[i] = string.format("{FFFFFF}%s {A9A9A9}(/ev %s)", e[2], e[1]) end
    uiShow(D_EV, "FH | ÐœÐµÑ€Ð¾Ð¿Ñ€Ð¸ÑÑ‚Ð¸Ñ", table.concat(t, "\n"), "ÐžÐ±ÑŠÑÐ²Ð¸Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
end

uiHandlers[D_EV] = function(button, list)
    if button == 0 then return end
    local e = EVENTS[list + 1]
    if not e then return end
    ui.evPick = e
    uiShow(D_EVPRIZE, "FH | ÐŸÑ€Ð¸Ð· Ð´Ð»Ñ ÐœÐŸ Â«" .. e[2] .. "Â»",
        "{FFFFFF}Ð’Ð²ÐµÐ´Ð¸Ñ‚Ðµ Ð¿Ñ€Ð¸Ð· (Ð¼Ð¾Ð¶Ð½Ð¾ Ð¾ÑÑ‚Ð°Ð²Ð¸Ñ‚ÑŒ Ð¿ÑƒÑÑ‚Ñ‹Ð¼).\n" ..
        (e[1] == "infern" and "{FFCC00}Ð”Ð»Ñ ÑÑ‚Ð¾Ð³Ð¾ ÐœÐŸ: ID Ð²ÐµÐ´ÑƒÑ‰ÐµÐ³Ð¾, Ð·Ð°Ñ‚ÐµÐ¼ Ð¿Ñ€Ð¸Ð·. ÐŸÑ€Ð¸Ð¼ÐµÑ€: 55 5ÐºÐº\n" or "{A9A9A9}ÐŸÑ€Ð¸Ð¼ÐµÑ€: 5ÐºÐº"),
        "ÐžÐ±ÑŠÑÐ²Ð¸Ñ‚ÑŒ", "ÐÐ°Ð·Ð°Ð´", 1)
end

uiHandlers[D_EVPRIZE] = function(button, _, input)
    local e = ui.evPick
    ui.evPick = nil
    if button == 0 or not e then return uiEvents() end
    announceEvent(e, input or "")
end

local FRACTIONS = {
    { "rus", "Ð ÑƒÑÑÐºÐ°Ñ Ð¼Ð°Ñ„Ð¸Ñ", 14, "mafia" }, { "jap", "Ð¯Ð¿Ð¾Ð½ÑÐºÐ°Ñ Ð¼Ð°Ñ„Ð¸Ñ", 6, "mafia" }, { "ita", "Ð˜Ñ‚Ð°Ð»ÑŒÑÐ½ÑÐºÐ°Ñ Ð¼Ð°Ñ„Ð¸Ñ", 5, "mafia" },
    { "fun", "ÐŸÐ¾Ñ…Ð¾Ñ€Ð¾Ð½Ð½Ð¾Ðµ Ð±ÑŽÑ€Ð¾", 23, "mafia" }, { "out", "Outlaws MC", 28, "mafia" },
    { "rif", "Rifa Gang", 18, "gang" }, { "bal", "Ballas Gang", 12, "gang" }, { "azt", "Aztec Gang", 17, "gang" },
    { "gro", "Grove Street", 15, "gang" }, { "vag", "LS Vagos", 13, "gang" },
    { "arm", "ÐÑ€Ð¼Ð¸Ñ Ð›Ð¡", 3, "gov" }, { "hos", "Ð‘Ð¾Ð»ÑŒÐ½Ð¸Ñ†Ð° Ð›Ð¡", 4, "gov" }, { "mer", "ÐœÑÑ€Ð¸Ñ", 7, "gov" },
    { "rad", "Ð Ð°Ð´Ð¸Ð¾Ñ†ÐµÐ½Ñ‚Ñ€", 16, "gov" }, { "swt", "S.W.A.T", 25, "gov" }, { "gov", "ÐŸÑ€Ð°Ð²Ð¸Ñ‚ÐµÐ»ÑŒÑÑ‚Ð²Ð¾", 26, "gov" },
    { "lsp", "LSPD", 1, "gov" }, { "fbi", "FBI", 2, "gov" }, { "rcp", "RCPD", 27, "gov" }, { "sud", "Ð’ÐµÑ€Ñ…Ð¾Ð²Ð½Ñ‹Ð¹ ÑÑƒÐ´", 29, "gov" },
}
local RULES_BY_KIND = { mafia = "Ð¿Ñ€Ð°Ð²Ð¸Ð» Ð±Ð¸Ð·Ð²Ð°Ñ€Ð¾Ð²", gang = "Ð¿Ñ€Ð°Ð²Ð¸Ð» ÐºÐ°Ð¿Ñ‚Ð¾Ð²", gov = "Ð¾Ð±Ñ‰Ð¸Ñ… Ð¿Ñ€Ð°Ð²Ð¸Ð» Ð»Ð¸Ð´ÐµÑ€Ð¾Ð²" }

local function fractionByKey(key)
    key = lower1251(key or "")
    for _, f in ipairs(FRACTIONS) do if f[1] == key then return f end end
end

local function recruit(f)
    sendSeq({
        "/o [ÐÐ°Ð±Ð¾Ñ€] Ð’Ð½Ð¸Ð¼Ð°Ð½Ð¸Ðµ! ÐžÑ‚ÐºÑ€Ñ‹Ñ‚ Ð½Ð°Ð±Ð¾Ñ€ Ð² Â«" .. f[2] .. "Â».",
        "/o [ÐÐ°Ð±Ð¾Ñ€] ÐŸÐ¾Ð´Ð°Ð¹Ñ‚Ðµ Ð·Ð°ÑÐ²ÐºÑƒ Ñ‡ÐµÑ€ÐµÐ· /rep +.",
    }, 2500)
end

local function tryoutAad(f)
    sendSeq({
        "/aad [ÐžÑ‚Ð±Ð¾Ñ€] Ð’Ð½Ð¸Ð¼Ð°Ð½Ð¸Ðµ! ÐŸÑ€Ð¾Ñ…Ð¾Ð´Ð¸Ñ‚ Ð¾Ñ‚Ð±Ð¾Ñ€ Ð½Ð° Ð¿Ð¾ÑÑ‚ Ð»Ð¸Ð´ÐµÑ€Ð°: " .. f[2] .. ".",
        "/aad [ÐžÑ‚Ð±Ð¾Ñ€] Ð¢Ñ€ÐµÐ±Ð¾Ð²Ð°Ð½Ð¸Ñ: Ð²Ð¾Ð·Ñ€Ð°ÑÑ‚ 13+, ÑÐ²ÑÐ·ÑŒ Ð’Ðš, Ð·Ð½Ð°Ð½Ð¸Ðµ " .. RULES_BY_KIND[f[4]] .. ".",
        "/aad [ÐžÑ‚Ð±Ð¾Ñ€] Ð–Ð´Ð¸Ñ‚Ðµ Ð¾Ñ‚ÐºÑ€Ñ‹Ñ‚Ð¸Ñ Ñ‚ÐµÐ»ÐµÐ¿Ð¾Ñ€Ñ‚Ð°.",
    }, SEND_GAP, function()
        if cfg.automp then armAutoMp() else sampSetChatInputText("/mp ") sampSetChatInputEnabled(true) end
    end)
end

local function tryoutO(f)
    sendSeq({
        "/o [ÐžÑ‚Ð±Ð¾Ñ€] Ð˜Ð´Ñ‘Ñ‚ Ð¾Ñ‚Ð±Ð¾Ñ€ Ð½Ð° Ð¿Ð¾ÑÑ‚ Ð»Ð¸Ð´ÐµÑ€Ð°: " .. f[2] .. ".",
        "/o [ÐžÑ‚Ð±Ð¾Ñ€] ÐÑƒÐ¶Ð½Ð¾: 13+, ÑÐ²ÑÐ·ÑŒ Ð’Ðš, Ð·Ð½Ð°Ð½Ð¸Ðµ " .. RULES_BY_KIND[f[4]] .. ".",
        "/o [ÐžÑ‚Ð±Ð¾Ñ€] Ð–ÐµÐ»Ð°ÑŽÑ‰Ð¸Ðµ - Ð¿Ð¸ÑˆÐ¸Ñ‚Ðµ /gomp.",
    }, 2500, function()
        if cfg.automp then armAutoMp() else sampSetChatInputText("/mp ") sampSetChatInputEnabled(true) end
    end)
end

local function tempLeader(f) safeSend("/templeader " .. f[3]) end

local function uiFractions()
    local t = {}
    for i, f in ipairs(FRACTIONS) do t[i] = string.format("{FFFFFF}%s {A9A9A9}(%s)", f[2], f[1]) end
    uiShow(D_FR, "FH | Ð¤Ñ€Ð°ÐºÑ†Ð¸Ð¸", table.concat(t, "\n"), "Ð’Ñ‹Ð±Ñ€Ð°Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
end

uiHandlers[D_FR] = function(button, list)
    if button == 0 then return end
    local f = FRACTIONS[list + 1]
    if not f then return uiFractions() end
    ui.fr = list + 1
    uiShow(D_FRACT, f[2],
        "ÐÐ°Ð±Ð¾Ñ€ (Ð² Ð¾Ð±Ñ‰Ð¸Ð¹ Ñ‡Ð°Ñ‚ /o)\nÐžÑ‚Ð±Ð¾Ñ€ Ð½Ð° Ð»Ð¸Ð´ÐµÑ€Ð° (/aad)\nÐžÑ‚Ð±Ð¾Ñ€ Ð½Ð° Ð»Ð¸Ð´ÐµÑ€Ð° (Ð¾Ð±Ñ‰Ð¸Ð¹ Ñ‡Ð°Ñ‚ /o)\nÐ’Ð·ÑÑ‚ÑŒ Ð²Ñ€ÐµÐ¼ÐµÐ½Ð½ÑƒÑŽ Ð»Ð¸Ð´ÐµÑ€ÐºÑƒ ÑÐµÐ±Ðµ\nÐÐ°Ð·Ð°Ð´",
        "Ð’Ñ‹Ð±Ñ€Ð°Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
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
    local ok = pcall(function()
        local f = assert(io.open(notesPath(), "wb"))
        for _, n in ipairs(notes) do
            f:write("[", n.title, "]\r\n")
            for _, l in ipairs(n.lines) do f:write("> ", l, "\r\n") end
        end
        f:close()
    end)
    if not ok then fmsg("ÐÐµ ÑƒÐ´Ð°Ð»Ð¾ÑÑŒ ÑÐ¾Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑŒ Ð·Ð°Ð¼ÐµÑ‚ÐºÐ¸ Ð² Ñ„Ð°Ð¹Ð»!") end
end

local function loadNotes()
    local ok, err = pcall(function()
        local f = io.open(notesPath(), "rb")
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

local function findNote(title)
    title = lower1251(trim(title or ""))
    for i, n in ipairs(notes) do if lower1251(n.title) == title then return n, i end end
end

local function noteAdd(title, text)
    title = trim(title:gsub("[%[%]]", ""))
    if title == "" or #title > 40 then return false, "ÐÐ°Ð·Ð²Ð°Ð½Ð¸Ðµ: Ð´Ð¾ 40 ÑÐ¸Ð¼Ð²Ð¾Ð»Ð¾Ð²." end
    local n = findNote(title)
    if not n then
        if #notes >= NOTE_MAX then return false, "Ð›Ð¸Ð¼Ð¸Ñ‚ Ð·Ð°Ð¼ÐµÑ‚Ð¾Ðº: " .. NOTE_MAX end
        n = { title = title, lines = {} }
        notes[#notes + 1] = n
    end
    local added = 0
    for piece in (text .. ";;"):gmatch("(.-);;") do
        piece = trim(piece)
        if piece ~= "" and #n.lines < NOTE_LINES then n.lines[#n.lines + 1] = piece added = added + 1 end
    end
    if added == 0 then
        if #n.lines == 0 then table.remove(notes) end
        return false, "ÐŸÑƒÑÑ‚Ð¾Ð¹ Ñ‚ÐµÐºÑÑ‚, Ð½Ð¸Ñ‡ÐµÐ³Ð¾ Ð½Ðµ Ð´Ð¾Ð±Ð°Ð²Ð»ÐµÐ½Ð¾."
    end
    saveNotes()
    return true, string.format("Ð—Ð°Ð¼ÐµÑ‚ÐºÐ° Â«%sÂ»: Ð´Ð¾Ð±Ð°Ð²Ð»ÐµÐ½Ð¾ ÑÑ‚Ñ€Ð¾Ðº %d (Ð²ÑÐµÐ³Ð¾ %d).", n.title, added, #n.lines)
end

local function uiNotes()
    local t = { "{33CC33}[+] ÐÐ¾Ð²Ð°Ñ Ð·Ð°Ð¼ÐµÑ‚ÐºÐ°" }
    for _, n in ipairs(notes) do t[#t + 1] = string.format("{FFFFFF}%s {A9A9A9}- ÑÑ‚Ñ€Ð¾Ðº: %d", n.title, #n.lines) end
    uiShow(D_NOTES, "FH | Ð¨Ð¿Ð°Ñ€Ð³Ð°Ð»ÐºÐ¸", table.concat(t, "\n"), "ÐžÑ‚ÐºÑ€Ñ‹Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
end

uiHandlers[D_NOTES] = function(button, list)
    if button == 0 then return end
    if list == 0 then
        uiShow(D_NOTEADD, "ÐÐ¾Ð²Ð°Ñ Ð·Ð°Ð¼ÐµÑ‚ÐºÐ°",
            "Ð¤Ð¾Ñ€Ð¼Ð°Ñ‚: Ð½Ð°Ð·Ð²Ð°Ð½Ð¸Ðµ | Ñ‚ÐµÐºÑÑ‚\nÐÐµÑÐºÐ¾Ð»ÑŒÐºÐ¾ ÑÑ‚Ñ€Ð¾Ðº Ñ€Ð°Ð·Ð´ÐµÐ»ÑÐ¹Ñ‚Ðµ {FFFF00};;\n{A9A9A9}ÐŸÑ€Ð¸Ð¼ÐµÑ€: ÐÐ¾Ñ€Ð¼Ñ‹ | Ð‘ÑƒÐ´Ð½Ð¸ - 1 Ñ‡Ð°Ñ ;; Ð’Ñ‹Ñ…Ð¾Ð´Ð½Ñ‹Ðµ - 1.5 Ñ‡Ð°ÑÐ°",
            "Ð¡Ð¾Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑŒ", "ÐÐ°Ð·Ð°Ð´", 1)
    else
        local n = notes[list]
        if not n then return uiNotes() end
        ui.note = list
        uiShow(D_NOTE, n.title, table.concat(n.lines, "\n"), "ÐÐ°Ð·Ð°Ð´", "Ð£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ", 0)
    end
end

uiHandlers[D_NOTEADD] = function(button, _, input)
    if button == 0 then return uiNotes() end
    local title, text = input:match("^(.-)%s*|%s*(.+)$")
    if not title then fmsg("Ð¤Ð¾Ñ€Ð¼Ð°Ñ‚: Ð½Ð°Ð·Ð²Ð°Ð½Ð¸Ðµ | Ñ‚ÐµÐºÑÑ‚") return uiNotes() end
    local _, msg = noteAdd(title, text)
    fmsg(msg)
    uiNotes()
end

uiHandlers[D_NOTE] = function(button)
    if button == 0 and ui.note and notes[ui.note] then
        fmsg("Ð—Ð°Ð¼ÐµÑ‚ÐºÐ° Â«" .. notes[ui.note].title .. "Â» ÑƒÐ´Ð°Ð»ÐµÐ½Ð°.")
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
            if not id then fmsg("Ð£ÐºÐ°Ð¶Ð¸Ñ‚Ðµ ID: /" .. short .. " ID") return end
            if mode == "idin" then
                sampSetChatInputText(string.format("/%s %s ", full, id)) sampSetChatInputEnabled(true)
            else safeSend(string.format("/%s %s", full, id)) end
            return
        end
        if p == "" then fmsg("Ð£ÐºÐ°Ð¶Ð¸Ñ‚Ðµ Ð¿Ð°Ñ€Ð°Ð¼ÐµÑ‚Ñ€Ñ‹: /" .. short .. " ...") return end
        safeSend("/" .. full .. " " .. p)
    end)
end

local function cmdAr(id)
    if not id then fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /ar ID") return end
    local text
    local name = "ID " .. id
    for _, r in ipairs(reports) do
        if r.id == id then text = r.text name = r.name .. "[" .. id .. "]" break end
    end
    sendSeq({
        string.format("/pm %s Ð—Ð´Ñ€Ð°Ð²ÑÑ‚Ð²ÑƒÐ¹Ñ‚Ðµ, Ð²Ð°ÑˆÐ° Ð¶Ð°Ð»Ð¾Ð±Ð° Ð¿Ñ€Ð¸Ð½ÑÑ‚Ð°, Ð¿ÐµÑ€ÐµÐ´Ð°ÑŽ ÐµÑ‘ Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ†Ð¸Ð¸.", id),
        "/a ÐšÐ¾Ð»Ð»ÐµÐ³Ð¸, Ð¾Ñ‚Ð²ÐµÑ‡Ð°ÐµÐ¼ Ð½Ð° Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚!",
        string.format("/a %s | Ð–Ð°Ð»Ð¾Ð±Ð°: %s", name, text or "Ñ‚ÐµÐºÑÑ‚ Ð½Ðµ Ð½Ð°Ð¹Ð´ÐµÐ½, ÑÐ¼Ð¾Ñ‚Ñ€Ð¸Ñ‚Ðµ /report"),
    }, SEND_GAP)
end

local D_RULES = 4150

local D_CHK, D_CHKRES = 4151, 4152
local ROLES = {
    { "io", "Ð˜Ðž", "Ð˜.Ðž. ÐžÑÐ½Ð¾Ð²Ð°Ñ‚ÐµÐ»Ñ" }, { "zo", "Ð—Ðž", "Ð—Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ ÐžÑÐ½Ð¾Ð²Ð°Ñ‚ÐµÐ»Ñ" }, { "po", "ÐŸÐž", "ÐŸÐ¾Ð¼Ð¾Ñ‰Ð½Ð¸Ðº ÐžÑÐ½Ð¾Ð²Ð°Ñ‚ÐµÐ»Ñ" },
    { "ks", "ÐšÐ¡", "ÐšÑƒÑ€Ð°Ñ‚Ð¾Ñ€ ÑÐµÑ€Ð²ÐµÑ€Ð°" }, { "zks", "Ð—ÐšÐ¡", "Ð—Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ ÐšÑƒÑ€Ð°Ñ‚Ð¾Ñ€Ð° ÑÐµÑ€Ð²ÐµÑ€Ð°" },
    { "ga", "Ð“Ð", "Ð“Ð»Ð°Ð²Ð½Ñ‹Ð¹ Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ‚Ð¾Ñ€" }, { "zga", "Ð—Ð“Ð", "Ð—Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ Ð“Ð»Ð°Ð²Ð½Ð¾Ð³Ð¾ Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ‚Ð¾Ñ€Ð°" },
    { "gsg", "Ð“Ð¡ Ð³Ð¾ÑÑ", "Ð“Ð»Ð°Ð²Ð½Ñ‹Ð¹ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ð¹ Ð·Ð° Ð³Ð¾ÑÑ. ÑÑ‚Ñ€ÑƒÐºÑ‚ÑƒÑ€Ð°Ð¼Ð¸" }, { "gsgh", "Ð“Ð¡ Ð³ÐµÑ‚Ñ‚Ð¾", "Ð“Ð»Ð°Ð²Ð½Ñ‹Ð¹ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ð¹ Ð·Ð° Ð³ÐµÑ‚Ñ‚Ð¾" },
    { "gsm", "Ð“Ð¡ Ð¼Ð°Ñ„Ð¸Ð¸", "Ð“Ð»Ð°Ð²Ð½Ñ‹Ð¹ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ð¹ Ð·Ð° Ð¼Ð°Ñ„Ð¸ÑÐ¼Ð¸" },
    { "zgsg", "Ð—Ð“Ð¡ Ð³Ð¾ÑÑ", "Ð—Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ Ð“Ð»Ð°Ð²Ð½Ð¾Ð³Ð¾ ÑÐ»ÐµÐ´ÑÑ‰ÐµÐ³Ð¾ Ð·Ð° Ð³Ð¾ÑÑ. ÑÑ‚Ñ€ÑƒÐºÑ‚ÑƒÑ€Ð°Ð¼Ð¸" },
    { "zgsgh", "Ð—Ð“Ð¡ Ð³ÐµÑ‚Ñ‚Ð¾", "Ð—Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ Ð“Ð»Ð°Ð²Ð½Ð¾Ð³Ð¾ ÑÐ»ÐµÐ´ÑÑ‰ÐµÐ³Ð¾ Ð·Ð° Ð³ÐµÑ‚Ñ‚Ð¾" },
    { "zgsm", "Ð—Ð“Ð¡ Ð¼Ð°Ñ„Ð¸Ð¸", "Ð—Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ Ð“Ð»Ð°Ð²Ð½Ð¾Ð³Ð¾ ÑÐ»ÐµÐ´ÑÑ‰ÐµÐ³Ð¾ Ð·Ð° Ð¼Ð°Ñ„Ð¸ÑÐ¼Ð¸" },
    { "pgsg", "ÐŸÐ“Ð¡ Ð³Ð¾ÑÑ", "ÐŸÐ¾Ð¼Ð¾Ñ‰Ð½Ð¸Ðº Ð“Ð»Ð°Ð²Ð½Ð¾Ð³Ð¾ ÑÐ»ÐµÐ´ÑÑ‰ÐµÐ³Ð¾ Ð·Ð° Ð³Ð¾ÑÑ. ÑÑ‚Ñ€ÑƒÐºÑ‚ÑƒÑ€Ð°Ð¼Ð¸" },
    { "pgsgh", "ÐŸÐ“Ð¡ Ð³ÐµÑ‚Ñ‚Ð¾", "ÐŸÐ¾Ð¼Ð¾Ñ‰Ð½Ð¸Ðº Ð“Ð»Ð°Ð²Ð½Ð¾Ð³Ð¾ ÑÐ»ÐµÐ´ÑÑ‰ÐµÐ³Ð¾ Ð·Ð° Ð³ÐµÑ‚Ñ‚Ð¾" },
    { "pgsm", "ÐŸÐ“Ð¡ Ð¼Ð°Ñ„Ð¸Ð¸", "ÐŸÐ¾Ð¼Ð¾Ñ‰Ð½Ð¸Ðº Ð“Ð»Ð°Ð²Ð½Ð¾Ð³Ð¾ ÑÐ»ÐµÐ´ÑÑ‰ÐµÐ³Ð¾ Ð·Ð° Ð¼Ð°Ñ„Ð¸ÑÐ¼Ð¸" },
}

local CHK_PRESETS = {
    { "Ð ÑƒÐºÐ¾Ð²Ð¾Ð´ÑÑ‚Ð²Ð¾", { "io", "zo", "po", "ks", "zks" } },
    { "Ð¡Ð»ÐµÐ´ÑÑ‰Ð¸Ðµ", { "gsg", "gsgh", "gsm", "zgsg", "zgsgh", "zgsm", "pgsg", "pgsgh", "pgsm" } },
    { "Ð“Ð Ð¸ Ð—Ð“Ð", { "ga", "zga" } },
    { "Ð“Ð»Ð°Ð²Ð½Ñ‹Ðµ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ðµ", { "gsg", "gsgh", "gsm" } },
    { "Ð—Ð“Ð¡", { "zgsg", "zgsgh", "zgsm" } },
    { "ÐŸÐ“Ð¡", { "pgsg", "pgsgh", "pgsm" } },
    { "Ð’ÑÐµ", { "io", "zo", "po", "ks", "zks", "ga", "zga", "gsg", "gsgh", "gsm", "zgsg", "zgsgh", "zgsm", "pgsg", "pgsgh", "pgsm" } },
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
    local answer = (word == "1") and "Ñ†Ð¸Ñ„Ñ€Ñƒ 1" or ("ÑÐ»Ð¾Ð²Ð¾ Â«" .. word .. "Â»")
    local tail = secs > 0 and (" Ð’Ñ€ÐµÐ¼Ñ: " .. math.floor(secs) .. " ÑÐµÐº.") or ""
    local lines = { "/a ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð°ÐºÑ‚Ð¸Ð²Ð½Ð¾ÑÑ‚Ð¸ Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ†Ð¸Ð¸!" }
    if sel and #sel > 0 then

        local function clen(x)
            if #"Ñ" == 2 then return #x - select(2, x:gsub("[\128-\191]", "")) end
            return #x
        end
        local cur, first = {}, true
        local function flush(last)
            if #cur == 0 then return end
            lines[#lines + 1] = "/a " .. (first and "ÐžÑ‚Ð·Ñ‹Ð²Ð°ÑŽÑ‚ÑÑ: " or "") .. table.concat(cur, ", ") .. (last and "." or ",")
            first, cur = false, {}
        end
        local used = 0
        for _, name in ipairs(sel) do
            if #cur > 0 and used + 2 + clen(name) > 95 then flush(false) used = 0 end
            used = used + (#cur > 0 and 2 or 0) + clen(name)
            cur[#cur + 1] = name
        end
        flush(true)
        lines[#lines + 1] = "/a ÐŸÐ¾ÑÑ‚Ð°Ð²ÑŒÑ‚Ðµ ÑÐ²Ð¾Ð¹ Ñ‚ÐµÐ³ Ð¸ Ð½Ð°Ð¿Ð¸ÑˆÐ¸Ñ‚Ðµ Ð² /a " .. answer .. "." .. tail
    else
        lines[#lines + 1] = "/a Ð“Ð»Ð°Ð²Ð½Ñ‹Ðµ Ð¸ Ð·Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»Ð¸ Ð³Ð»Ð°Ð²Ð½Ñ‹Ñ… ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ñ… - Ð¿Ð¾ÑÑ‚Ð°Ð²ÑŒÑ‚Ðµ ÑÐ²Ð¾Ð¹ Ñ‚ÐµÐ³."
        lines[#lines + 1] = "/a ÐŸÐ¾Ð´Ñ‚Ð²ÐµÑ€Ð´Ð¸Ñ‚Ðµ Ð¿Ñ€Ð¸ÑÑƒÑ‚ÑÑ‚Ð²Ð¸Ðµ: Ð½Ð°Ð¿Ð¸ÑˆÐ¸Ñ‚Ðµ Ð² /a " .. answer .. "." .. tail
    end
    return lines, word, secs
end

local function chkResultText()
    local t = { string.format("{FFFFFF}ÐžÑ‚Ð¼ÐµÑ‚Ð¸Ð»Ð¸ÑÑŒ: {33CC33}%d", #CHK.list) }
    t[#t + 1] = "{A9A9A9}ÐžÑ‚Ð²ÐµÑ‚: " .. CHK.word .. (CHK.active and "   (Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð¸Ð´Ñ‘Ñ‚)" or "   (Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð·Ð°ÐºÐ¾Ð½Ñ‡ÐµÐ½Ð°)")
    t[#t + 1] = ""
    if #CHK.list == 0 then t[#t + 1] = "{A9A9A9}ÐŸÐ¾ÐºÐ° Ð½Ð¸ÐºÑ‚Ð¾ Ð½Ðµ Ð¾Ñ‚Ð²ÐµÑ‚Ð¸Ð»." end
    for i, e in ipairs(CHK.list) do
        t[#t + 1] = string.format("{FFFFFF}%d. %s{A9A9A9}%s  - Ñ‡ÐµÑ€ÐµÐ· %d ÑÐµÐº.", i, e.name, e.id and ("[" .. e.id .. "]") or "", e.sec)
    end
    return table.concat(t, "\n")
end

local function chkShow()
    uiShow(D_CHKRES, "FH | Ð˜Ñ‚Ð¾Ð³ Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ¸ Ð°ÐºÑ‚Ð¸Ð²Ð½Ð¾ÑÑ‚Ð¸", chkResultText(), "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", "", 0)
end
uiHandlers[D_CHKRES] = function() end

local function chkEnd(announce)
    if not CHK.active then fmsg("ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð½Ðµ Ð·Ð°Ð¿ÑƒÑ‰ÐµÐ½Ð°.") return end
    CHK.active = false
    CHK.token = CHK.token + 1
    if CHK.thread then pcall(function() CHK.thread:terminate() end) CHK.thread = nil end
    fmsg(string.format("ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð·Ð°ÐºÐ¾Ð½Ñ‡ÐµÐ½Ð°. ÐžÑ‚Ð¼ÐµÑ‚Ð¸Ð»Ð¸ÑÑŒ: %d (ÑÐ¿Ð¸ÑÐ¾Ðº: /chkres).", #CHK.list))
    if announce then safeSend(string.format("/a ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð°ÐºÑ‚Ð¸Ð²Ð½Ð¾ÑÑ‚Ð¸ Ð·Ð°Ð²ÐµÑ€ÑˆÐµÐ½Ð°. ÐžÑ‚Ð¼ÐµÑ‚Ð¸Ð»Ð¸ÑÑŒ: %d.", #CHK.list)) end
end

local function chkCollect(text)
    if not CHK.active then return end
    local clean = text:gsub("{%x%x%x%x%x%x}", ""):gsub("%c", "")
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
    sendSeq(lines, SEND_GAP, function()
        if CHK.token ~= my then return end
        CHK.active, CHK.t0 = true, os.clock()
        if secs > 0 then
            CHK.thread = lua_thread.create(function()
                wait(secs * 1000)
                if CHK.token == my and CHK.active then
                    pcall(function() chkEnd(false) chkShow() end)
                end
            end)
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
        fmsg("ÐÐµ Ð·Ð½Ð°ÑŽ: " .. table.concat(bad, ", ") .. ". ÐšÐ»ÑŽÑ‡Ð¸: " .. table.concat(keys, " ") .. " | t=60 w=ÑÐ»Ð¾Ð²Ð¾")
        return
    end
    sayA1(sel, opts)
end

local function uiChk()
    local t = { "{33CC33}ÐžÐ±Ñ‰Ð°Ñ Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ° (Ð±ÐµÐ· Ð´Ð¾Ð»Ð¶Ð½Ð¾ÑÑ‚ÐµÐ¹)" }
    for _, p in ipairs(CHK_PRESETS) do t[#t + 1] = "{66CCFF}ÐÐ°Ð±Ð¾Ñ€: {FFFFFF}" .. p[1] end
    for _, r in ipairs(ROLES) do t[#t + 1] = "{FFFFFF}" .. r[2] end
    uiShow(D_CHK, "FH | ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð°ÐºÑ‚Ð¸Ð²Ð½Ð¾ÑÑ‚Ð¸", table.concat(t, "\n"), "ÐŸÑ€Ð¾Ð²ÐµÑ€Ð¸Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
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
        "ÐÐ¾Ñ€Ð¼Ð° Ð¾Ð½Ð»Ð°Ð¹Ð½Ð° Ð»Ð¸Ð´ÐµÑ€Ð°: Ð² Ð±ÑƒÐ´Ð½Ð¸ 1 Ñ‡Ð°Ñ, Ð² Ð²Ñ‹Ñ…Ð¾Ð´Ð½Ñ‹Ðµ 1 Ñ‡Ð°Ñ 30 Ð¼Ð¸Ð½ÑƒÑ‚.",
        "ÐÐµ Ð¾Ñ‚Ñ‹Ð³Ñ€Ð°Ð»Ð¸ Ð½Ð¾Ñ€Ð¼Ñƒ - Ð¿Ð¾Ð»ÑƒÑ‡Ð°ÐµÑ‚Ðµ Ð²Ñ‹Ð³Ð¾Ð²Ð¾Ñ€.",
        "3/3 Ð²Ñ‹Ð³Ð¾Ð²Ð¾Ñ€Ð¾Ð² - ÑÐ½ÑÑ‚Ð¸Ðµ Ñ Ð¿Ð¾ÑÑ‚Ð° Ð»Ð¸Ð´ÐµÑ€Ð° Ð¸ Ð§Ð¡Ð›.",
        "Ð§Ð°Ñ Ð¿Ð¸Ðº Ð² Ð±ÑƒÐ´Ð½Ð¸: Ñ 17:00 Ð´Ð¾ 20:00.",
        "Ð§Ð°Ñ Ð¿Ð¸Ðº Ð² Ð²Ñ‹Ñ…Ð¾Ð´Ð½Ñ‹Ðµ: Ñ 16:00 Ð´Ð¾ 19:00.",
        "ÐžÑ‚ÑÑƒÑ‚ÑÑ‚Ð²Ð¸Ðµ Ð² Ñ‡Ð°Ñ Ð¿Ð¸Ðº Ñ‚Ð¾Ð¶Ðµ ÐºÐ°Ñ€Ð°ÐµÑ‚ÑÑ Ð²Ñ‹Ð³Ð¾Ð²Ð¾Ñ€Ð¾Ð¼.",
        "Ð’Ð¾Ð¿Ñ€Ð¾ÑÑ‹ - Ðº ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ð¼ Ð²Ð°ÑˆÐµÐ¹ ÑÑ‚Ñ€ÑƒÐºÑ‚ÑƒÑ€Ñ‹.",
    }, 3500)
end

local function sayInfo()
    sendSeq({
        "/aad [INFO] Ð£Ð²Ð°Ð¶Ð°ÐµÐ¼Ñ‹Ðµ Ð¸Ð³Ñ€Ð¾ÐºÐ¸, Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ†Ð¸Ñ Ð²ÑÐµÐ³Ð´Ð° Ð½Ð° ÑÐ²ÑÐ·Ð¸!",
        "/aad [INFO] ÐÐ°ÑˆÐ»Ð¸ Ð±Ð°Ð³ Ð¸Ð»Ð¸ Ð½Ð°Ñ€ÑƒÑˆÐµÐ½Ð¸Ðµ - Ð¿Ð¸ÑˆÐ¸Ñ‚Ðµ Ð² /rep.",
        "/aad [INFO] Ð¤Ð¾Ñ€Ð¼ÑƒÐ»Ð¸Ñ€ÑƒÐ¹Ñ‚Ðµ Ð²Ð¾Ð¿Ñ€Ð¾Ñ Ð¸Ð»Ð¸ Ð¶Ð°Ð»Ð¾Ð±Ñƒ ÐºÐ¾Ñ€Ð¾Ñ‚ÐºÐ¾ Ð¸ Ð¿Ð¾Ð½ÑÑ‚Ð½Ð¾.",
        "/aad [INFO] Ð—Ð° Ñ„Ð»ÑƒÐ´, Ð¾Ñ„Ñ„Ñ‚Ð¾Ð¿ Ð¸ Ð¾ÑÐºÐ¾Ñ€Ð±Ð»ÐµÐ½Ð¸Ñ Ð² Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚Ðµ Ð²Ñ‹Ð´Ð°Ñ‘Ñ‚ÑÑ Ð½Ð°ÐºÐ°Ð·Ð°Ð½Ð¸Ðµ.",
        "/aad [INFO] ÐŸÑ€Ð¸ÑÑ‚Ð½Ð¾Ð¹ Ð¸Ð³Ñ€Ñ‹!",
    }, SEND_GAP)
end

local function sayTimeInfo()
    sendSeq({
        "/aad [INFO] Ð˜Ð³Ñ€Ð¾ÐºÐ¸, Ð½Ð°Ð¿Ð¾Ð¼Ð¸Ð½Ð°ÐµÐ¼ Ð¾Ð± Ð°ÐºÑ†Ð¸Ð¸ Ð·Ð° Ð¾Ð½Ð»Ð°Ð¹Ð½!",
        "/aad [INFO] ÐžÑ‚Ñ‹Ð³Ñ€Ð°Ð¹Ñ‚Ðµ Ñ‡Ð°Ñ Ð½Ð° ÑÐµÑ€Ð²ÐµÑ€Ðµ Ð¸ Ð¿Ð¾Ð»ÑƒÑ‡Ð¸Ñ‚Ðµ Ð¿Ñ€Ð¸Ð·.",
        "/aad [INFO] ÐÐ°Ð³Ñ€Ð°Ð´Ñƒ Ð¼Ð¾Ð¶Ð½Ð¾ Ð¿Ð¾Ð»ÑƒÑ‡Ð°Ñ‚ÑŒ Ð´Ð¾ 5 Ñ€Ð°Ð· Ð² Ð´ÐµÐ½ÑŒ.",
        "/aad [INFO] ÐŸÑ€Ð¾Ð²ÐµÑ€Ð¸Ñ‚ÑŒ Ð²Ñ€ÐµÐ¼Ñ Ð¸ Ð·Ð°Ð±Ñ€Ð°Ñ‚ÑŒ Ð¿Ñ€Ð¸Ð·: /rep time",
        "/aad [INFO] Ð¡ ÑƒÐ²Ð°Ð¶ÐµÐ½Ð¸ÐµÐ¼, Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ†Ð¸Ñ Ð¿Ñ€Ð¾ÐµÐºÑ‚Ð°.",
    }, SEND_GAP)
end

local function sayGwIntro(prize)
    prize = trim(prize or "")
    local lines = {
        "/aad [Ð Ð°Ð·Ð´Ð°Ñ‡Ð°] Ð’Ð½Ð¸Ð¼Ð°Ð½Ð¸Ðµ, Ð¸Ð³Ñ€Ð¾ÐºÐ¸! Ð¡ÐµÐ¹Ñ‡Ð°Ñ Ð¿Ñ€Ð¾Ð¹Ð´Ñ‘Ñ‚ Ð±Ñ‹ÑÑ‚Ñ€Ð°Ñ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ð° Ð¿Ñ€Ð¸Ð·Ð¾Ð².",
        "/aad [Ð Ð°Ð·Ð´Ð°Ñ‡Ð°] ÐŸÑ€Ð¸Ð³Ð¾Ñ‚Ð¾Ð²ÑŒÑ‚ÐµÑÑŒ Ð¿Ð¸ÑÐ°Ñ‚ÑŒ ÐºÐ¾Ð´Ð¾Ð²Ð¾Ðµ ÑÐ»Ð¾Ð²Ð¾ Ð² Ñ‡Ð°Ñ‚!",
    }
    if prize ~= "" then lines[#lines + 1] = "/aad [Ð Ð°Ð·Ð´Ð°Ñ‡Ð°] ÐŸÑ€Ð¸Ð·: " .. prize .. "." end
    sendSeq(lines, SEND_GAP)
end

local RULES_TEXT = {
    capt = {
        "FH | ÐŸÑ€Ð°Ð²Ð¸Ð»Ð° ÐºÐ°Ð¿Ñ‚Ð¾Ð²",
        "{66CCFF}Ð Ð°Ð·Ñ€ÐµÑˆÐµÐ½Ð¾\n" ..
        "{FFFFFF}- ÑÐ»Ð°Ð¹Ð´Ñ‹, Ð¿Ð¾Ð»ÑƒÑÐ»Ð°Ð¹Ð´Ñ‹, +C, ÑÐ±Ð¸Ð² Ð¿ÐµÑ€ÐµÐºÐ°Ñ‚Ð°\n" ..
        "- ÐºÑ€Ñ‹ÑˆÐ¸, Ð½Ð° ÐºÐ¾Ñ‚Ð¾Ñ€Ñ‹Ðµ Ð¿Ð¾Ð¿Ð°Ð´Ð°ÑŽÑ‚ Ð² 2 Ð¿Ñ€Ñ‹Ð¶ÐºÐ° Ð¸Ð»Ð¸ Ð¿Ð¾ Ð»ÐµÑÑ‚Ð½Ð¸Ñ†Ðµ\n" ..
        "- ÑÐ»Ð¸Ð² Ð²Ð½Ðµ ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚Ð° Ð¿Ð¾ÑÐ»Ðµ 5 Ð¼Ð¸Ð½ÑƒÑ‚ ÐºÐ°Ð¿Ñ‚Ð°\n" ..
        "- ÐºÐ°Ð¿Ñ‚ ÐºÑƒÑÐºÐ¾Ð¼ Ð¸Ð»Ð¸ Ð¾Ð±Ñ€ÐµÐ·Ð¾Ð¼, Ð¼Ð°ÑˆÐ¸Ð½Ñ‹ Ð´Ð»Ñ Ð±Ð°Ñ€Ñ€Ð¸ÐºÐ°Ð´\n\n" ..
        "{FF6666}ÐÐµÐ»ÑŒÐ·Ñ (1/3, ÑÐ¿Ð°Ð²Ð½, Ð´Ð¶ÐµÐ¹Ð» Ð¸Ð»Ð¸ Ð²Ð°Ñ€Ð½)\n" ..
        "{FFFFFF}- ÑƒÐ±Ð¸Ð¹ÑÑ‚Ð²Ð¾ Ð¸Ð»Ð¸ Ð·Ð°Ð¿Ñ€ÐµÑ‚ Ð²Ñ…Ð¾Ð´Ð° Ð² ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚ Ð´Ð¾ 5 Ð¼Ð¸Ð½ÑƒÑ‚\n" ..
        "- ÐºÑ€Ñ‹ÑˆÐ¸ Ð²Ñ‹ÑˆÐµ 2 Ð¿Ñ€Ñ‹Ð¶ÐºÐ¾Ð²\n" ..
        "- Ð·Ð°Ñ…Ð¾Ð´Ð¸Ñ‚ÑŒ Ð² Ð¸Ð½Ñ‚ÐµÑ€ÑŒÐµÑ€ Ð² Ð±Ð¾ÑŽ, Ð¡Ðš Ð² Ð¸Ð½Ñ‚ÐµÑ€ÑŒÐµÑ€Ðµ Ð±Ð°Ð½Ð´Ñ‹\n" ..
        "- Ð¾Ð±ÑÑ‚Ñ€ÐµÐ» Ñ€ÐµÑÐ¿Ð°Ð²Ð½Ð° ÑÐ¾Ð¿ÐµÑ€Ð½Ð¸ÐºÐ°\n" ..
        "- Ð¼Ð°ÑÐºÐ°, Ð±Ñ€Ð¾Ð½Ñ, Ð°Ð¿Ñ‚ÐµÑ‡ÐºÐ¸, Ð½Ð°Ñ€ÐºÐ¾Ñ‚Ð¸ÐºÐ¸ Ð² Ð±Ð¾ÑŽ\n" ..
        "- Ñ‡ÑƒÐ¶Ð¾Ð¹ ÑÐºÐ¸Ð½, ÐµÑÐ»Ð¸ ÐºÐ»Ð¸ÑÑ‚ Ð±Ð°Ð½Ð´Ñ‹ Ð½Ðµ ÑÐ¾Ð²Ð¿Ð°Ð´Ð°ÐµÑ‚ ÑÐ¾ ÑÐºÐ¸Ð½Ð¾Ð¼ Ñ„Ñ€Ð°ÐºÑ†Ð¸Ð¸\n\n" ..
        "{FF6666}Ð¢ÑÐ¶Ñ‘Ð»Ñ‹Ðµ Ð½Ð°Ñ€ÑƒÑˆÐµÐ½Ð¸Ñ\n" ..
        "{FFFFFF}- Ð”ÐÐš, Ð´Ð¶ÐµÑ‚Ð¿Ð°Ðº, Ð´Ð¾Ð¼ Ð½Ð° ÐºÐ¾Ð»Ñ‘ÑÐ°Ñ… Ð² ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚Ðµ: 1/3\n" ..
        "- Ð°Ð½Ñ‚Ð¸Ñ„Ñ€Ð°Ð³ (ÑÑƒÐ¸Ñ†Ð¸Ð´, Ñ€ÐµÐ»Ð¾Ð³, Ð¿Ð¾Ð´ÑÑ‚Ð°Ð² Ð¿Ð¾Ð´ Ð³Ð¾ÑÐ½Ð¸ÐºÐ¾Ð²): 1/3\n" ..
        "- Ð¾Ñ‚ÐºÐ°Ð· Ð´Ð°Ñ‚ÑŒ Ð¾Ð¿Ñ€Ñƒ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ð¼ Ð¸Ð»Ð¸ ÑÐºÑ€Ñ‹Ñ‚Ð¸Ðµ Ñ‡Ð¸Ñ‚Ð¾Ð²: Ð²Ð°Ñ€Ð½ Ð¸ Ð¼Ð¸Ð½ÑƒÑ ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚\n" ..
        "- Ð±Ð°Ð³Ð¾ÑŽÐ· Double Kill, ÑÑ‚Ñ€ÐµÐ»ÑŒÐ±Ð° Ð¿Ð¾ ÐºÐ¾Ð»Ñ‘ÑÐ°Ð¼: 2/3\n" ..
        "- Ð¿Ñ€Ð¾Ð²Ð¾ÐºÐ°Ñ†Ð¸Ñ Ð½Ð° ÑÐ»Ð¸Ð² Ð¸Ð»Ð¸ Ð¡Ðš Ñƒ Ñ€ÐµÑÐ¿Ð°Ð²Ð½Ð°: Ð´Ð¶ÐµÐ¹Ð» 10 Ð¼Ð¸Ð½ÑƒÑ‚\n\n" ..
        "{FFCC00}Ð›Ð¸Ð´ÐµÑ€Ð°Ð¼ Ð±Ð°Ð½Ð´\n" ..
        "{FFFFFF}- Ð² ÐºÐ°Ð¿Ñ‚Ðµ 1-3 Ñ€Ð°Ð½Ð³Ð¸ Ñ„Ñ€Ð°ÐºÑ†Ð¸Ð¸ Ð¸Ð»Ð¸ Ð¿Ð¾Ð¼ÐµÑ…Ð° Ñ‚Ñ€ÐµÑ‚ÑŒÐµÐ¹ Ð±Ð°Ð½Ð´Ñ‹: 1/3 Ð»Ð¸Ð´ÐµÑ€Ñƒ\n" ..
        "- ÐºÐ°Ð¿Ñ‚ Ñ€ÐµÑÐ¿Ñ‹ Ð»ÑŽÐ±Ð¾Ð¹ Ð±Ð°Ð½Ð´Ñ‹: Ð²Ñ‹Ð³Ð¾Ð²Ð¾Ñ€, Ð¾Ñ‚Ð¼ÐµÐ½Ð° ÐºÐ°Ð¿Ñ‚Ð°, Ð¼Ð¸Ð½ÑƒÑ 3 ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚Ð°\n" ..
        "- Ð¸Ð³Ð½Ð¾Ñ€ ÐºÐ°Ð¿Ñ‚Ð° Ð¸Ð»Ð¸ Ð½ÐµÐ¿Ñ€Ð¸ÐµÐ·Ð´ ÑÐ¾ÑÑ‚Ð°Ð²Ð° Ð½Ð° Ð·Ð°Ð±Ð¸Ð²: 1/3 Ð»Ð¸Ð´ÐµÑ€Ñƒ",
    },
    biz = {
        "FH | ÐŸÑ€Ð°Ð²Ð¸Ð»Ð° Ð±Ð¸Ð·Ð²Ð°Ñ€Ð¾Ð²",
        "{66CCFF}ÐžÐ±Ñ‰ÐµÐµ\n" ..
        "{FFFFFF}- Ð·Ð°Ð±Ð¸Ð²Ð°Ñ‚ÑŒ ÑÑ‚Ñ€ÐµÐ»Ñƒ Ð¼Ð¾Ð³ÑƒÑ‚ Ñ‚Ð¾Ð»ÑŒÐºÐ¾ Ð»Ð¸Ð´ÐµÑ€ Ð¸Ð»Ð¸ Ð·Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ, Ð·Ð° 30+ Ð¼Ð¸Ð½ÑƒÑ‚ Ñ‡ÐµÑ€ÐµÐ· Ð’Ðš\n" ..
        "- Ð²Ñ€ÐµÐ¼Ñ ÑÑ‚Ñ€ÐµÐ»: Ñ 12:00 Ð´Ð¾ 22:00 Ð¿Ð¾ ÐœÐ¾ÑÐºÐ²Ðµ, Ð¼Ð¸Ð½Ð¸Ð¼ÑƒÐ¼ 2 Ð½Ð° 2\n" ..
        "- Ð´Ð»Ð¸Ñ‚ÐµÐ»ÑŒÐ½Ð¾ÑÑ‚ÑŒ 10 Ð¼Ð¸Ð½ÑƒÑ‚, Ð½ÑƒÐ¶Ð½Ð° Ð¾Ð¿Ñ€Ð° Ð¾Ñ‚ Ð»Ð¸Ð´ÐµÑ€Ð° Ð¸ Ð·Ð°Ð¼Ð°, ÐµÑÐ»Ð¸ Ð½ÐµÑ‚ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ñ…\n" ..
        "- 3/3 Ñƒ Ð¼Ð°Ñ„Ð¸Ð¸: Ñ„Ñ€Ð°ÐºÑ†Ð¸Ñ Ñ‚ÐµÑ€ÑÐµÑ‚ 1 Ð±Ð¸Ð·Ð½ÐµÑ\n\n" ..
        "{FF6666}ÐÐµÐ»ÑŒÐ·Ñ (1/3)\n" ..
        "{FFFFFF}- ÐºÑ€Ñ‹ÑˆÐ¸ Ð¸ Ð³Ð¾Ñ€Ñ‹, ÑÑ‚Ñ€ÐµÐ»ÑŒÐ±Ð° Ð¿Ð¾ Ð¼Ð°ÑˆÐ¸Ð½Ðµ Ð¿Ñ€Ð¸ Ð²ÑŠÐµÐ·Ð´Ðµ Ð²Ñ€Ð°Ð³Ð°\n" ..
        "- Ñ‚ÑÐ½ÑƒÑ‚ÑŒ Ð²Ñ€ÐµÐ¼Ñ Ð²Ð½Ðµ ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚Ð°, ÐºÐ°Ñ‚Ð°Ñ‚ÑŒÑÑ Ð² ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚Ðµ Ð½Ð° Ð¼Ð°ÑˆÐ¸Ð½Ðµ Ð´Ð¾Ð»ÑŒÑˆÐµ 10 ÑÐµÐºÑƒÐ½Ð´ (1/3 Ð¸ ÑÐ¿Ð°Ð²Ð½)\n" ..
        "- Ñ‡ÑƒÐ¶Ð¾Ð¹ ÑÐºÐ¸Ð½, Ð¿Ð¾Ð¼Ð¾Ñ‰ÑŒ Ð¿Ð¾ÑÑ‚Ð¾Ñ€Ð¾Ð½Ð½Ð¸Ñ… (Ð¼Ð°Ñ„Ð¸Ð¸ ÑÑ€Ð°Ð·Ñƒ 3/3)\n" ..
        "- ÐÐ¤Ðš Ð±Ð¾Ð»ÑŒÑˆÐµ 30 ÑÐµÐºÑƒÐ½Ð´, Ð²ÐµÑ€Ñ‚Ð¾Ð»Ñ‘Ñ‚ Ð¸Ð»Ð¸ Ð»Ð¸Ñ‡Ð½Ñ‹Ð¹ Ñ‚Ñ€Ð°Ð½ÑÐ¿Ð¾Ñ€Ñ‚, Ð½Ðµ Ð²Ð¿ÑƒÑÐºÐ°Ñ‚ÑŒ Ð²Ñ€Ð°Ð³Ð° Ð² ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚\n" ..
        "- Ð²Ñ‹Ñ…Ð¾Ð´ Ð¸Ð· ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚Ð°, Ð¼Ð°ÑÐºÐ°, Ð±Ñ€Ð¾Ð½Ñ, Ð¾Ñ€ÑƒÐ¶Ð¸Ðµ ÐºÑ€Ð¾Ð¼Ðµ Desert Eagle, M4, Shotgun, Rifle\n" ..
        "- SK, DB, TK, ÑÐ»Ð¸Ð² Ð¸Ð»Ð¸ ÑÑ‚Ñ€ÐµÐ»ÑŒÐ±Ð° Ð²Ð½Ðµ ÐºÐ²Ð°Ð´Ñ€Ð°Ñ‚Ð°, Ð¸Ð³Ð½Ð¾Ñ€ ÑÑ‚Ñ€ÐµÐ»Ñ‹ Ð¸ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ñ…\n" ..
        "- Ð°Ð½Ñ‚Ð¸Ñ„Ñ€Ð°Ð³: Ð¿Ñ€Ñ‹Ð¶Ð¾Ðº Ñ Ð¼Ð¾ÑÑ‚Ð° Ð¸Ð»Ð¸ Ð³Ð¾Ñ€Ñ‹, ÑÑƒÐ¸Ñ†Ð¸Ð´\n\n" ..
        "{FF6666}Ð¢ÑÐ¶Ñ‘Ð»Ñ‹Ðµ Ð½Ð°Ñ€ÑƒÑˆÐµÐ½Ð¸Ñ\n" ..
        "{FFFFFF}- Ð±Ð°Ð³Ð¸, ÑÐ±Ð¸Ð² Ð°Ð½Ð¸Ð¼Ð°Ñ†Ð¸Ð¹ Ð² Ð±Ð¾ÑŽ: 2/3\n" ..
        "- ÑÑ‚Ñ€ÐµÐ»ÑŒÐ±Ð° Ñ Ð¿Ð°ÑÑÐ°Ð¶Ð¸Ñ€ÑÐºÐ¾Ð³Ð¾ ÑÐ¸Ð´ÐµÐ½ÑŒÑ: 1/3 Ð¸ Ð´Ð¶ÐµÐ¹Ð» 10 Ð¼Ð¸Ð½ÑƒÑ‚\n" ..
        "- ÑÑ‚Ñ€ÐµÐ»Ð° Ð²Ð½Ðµ 12:00-22:00: Ð¾ÑÑ‚Ð°Ð½Ð¾Ð²ÐºÐ° ÑÑ‚Ñ€ÐµÐ»Ñ‹ Ð¸ Ð²Ñ‹Ð³Ð¾Ð²Ð¾Ñ€ Ð»Ð¸Ð´ÐµÑ€Ñƒ",
    },
}

local function showRules(kind)
    local r = RULES_TEXT[kind]
    if r then uiShow(D_RULES, r[1], r[2], "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", "", 0) end
end
uiHandlers[D_RULES] = function() end

local VOPROS = {
    { "Ð§Ñ‚Ð¾ Ñ‚Ð°ÐºÐ¾Ðµ Ð§ÐŸ?", "Ð§ÐŸ - Ñ‡Ð°Ñ Ð¿Ð¸Ðº, Ð¾Ð±ÑÐ·Ð°Ñ‚ÐµÐ»ÑŒÐ½Ð¾Ðµ Ð²Ñ€ÐµÐ¼Ñ Ð¾Ð½Ð»Ð°Ð¹Ð½Ð° Ð»Ð¸Ð´ÐµÑ€Ð¾Ð²." },
    { "ÐšÐ°ÐºÐ°Ñ Ð½Ð¾Ñ€Ð¼Ð° Ð¾Ð½Ð»Ð°Ð¹Ð½Ð° Ñƒ Ð»Ð¸Ð´ÐµÑ€Ð° Ð² Ð±ÑƒÐ´Ð½Ð¸?", "Ð’ Ð±ÑƒÐ´Ð½Ð¸ Ð½Ð¾Ñ€Ð¼Ð° - 1 Ñ‡Ð°Ñ." },
    { "ÐšÐ°ÐºÐ°Ñ Ð½Ð¾Ñ€Ð¼Ð° Ð¾Ð½Ð»Ð°Ð¹Ð½Ð° Ñƒ Ð»Ð¸Ð´ÐµÑ€Ð° Ð² Ð²Ñ‹Ñ…Ð¾Ð´Ð½Ñ‹Ðµ?", "Ð’ Ð²Ñ‹Ñ…Ð¾Ð´Ð½Ñ‹Ðµ Ð½Ð¾Ñ€Ð¼Ð° - 1 Ñ‡Ð°Ñ 30 Ð¼Ð¸Ð½ÑƒÑ‚." },
    { "Ð§Ñ‚Ð¾ Ð¾Ð±ÑÐ·Ð°Ð½ Ð´ÐµÐ»Ð°Ñ‚ÑŒ Ð»Ð¸Ð´ÐµÑ€ Ñ„Ñ€Ð°ÐºÑ†Ð¸Ð¸?", "Ð¡Ð»ÐµÐ´Ð¸Ñ‚ÑŒ Ð·Ð° Ñ„Ñ€Ð°ÐºÑ†Ð¸ÐµÐ¹, Ñ„Ð¾Ñ€ÑƒÐ¼Ð¾Ð¼ Ð¸ ÑÐ¾ÑÑ‚Ð°Ð²Ð¾Ð¼." },
    { "Ð§Ñ‚Ð¾ Ñ‚Ð°ÐºÐ¾Ðµ Ð±Ð»Ð°Ñ‚?", "Ð‘Ð»Ð°Ñ‚ - Ð²Ñ‹Ð´Ð°Ñ‡Ð° Ð²Ñ‹ÑÐ¾ÐºÐ¾Ð¹ Ð´Ð¾Ð»Ð¶Ð½Ð¾ÑÑ‚Ð¸ Ð±ÐµÐ· Ð¾Ñ‚Ñ‡Ñ‘Ñ‚Ð¾Ð² Ð¸ Ð¾Ð±Ð·Ð²Ð¾Ð½Ð°." },
    { "Ð¡Ð¾ ÑÐºÐ¾Ð»ÑŒÐºÐ¸ Ð´Ð¾ ÑÐºÐ¾Ð»ÑŒÐºÐ¸ Ð§ÐŸ Ð² Ð±ÑƒÐ´Ð½Ð¸?", "Ð’ Ð±ÑƒÐ´Ð½Ð¸ Ð§ÐŸ Ñ 17:00 Ð´Ð¾ 20:00." },
    { "Ð¡Ð¾ ÑÐºÐ¾Ð»ÑŒÐºÐ¸ Ð´Ð¾ ÑÐºÐ¾Ð»ÑŒÐºÐ¸ Ð§ÐŸ Ð² Ð²Ñ‹Ñ…Ð¾Ð´Ð½Ñ‹Ðµ?", "Ð’ Ð²Ñ‹Ñ…Ð¾Ð´Ð½Ñ‹Ðµ Ð§ÐŸ Ñ 16:00 Ð´Ð¾ 19:00." },
}

local function askVopros(p)
    local n = tonumber((p or ""):match("^%d+"))
    local v = n and VOPROS[n]
    if not v then fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /vopros 1-" .. #VOPROS .. " (Ð²Ð¾Ð¿Ñ€Ð¾Ñ Ð»Ð¸Ð´ÐµÑ€Ñƒ Ð² Ñ‡Ð°Ñ‚, Ð¾Ñ‚Ð²ÐµÑ‚ Ð¿Ð¾ÐºÐ°Ð¶Ñƒ Ð²Ð°Ð¼).") return end
    safeSend(v[1])
    fmsg("ÐžÑ‚Ð²ÐµÑ‚: " .. v[2])
end

local INFO = {
    a1 = sayA1, a1args = sayA1Args, chk = uiChk, chkres = chkShow, chkend = function() chkEnd(true) end, chkfin = function() chkEnd(false) end, rules = sayRules, inf = sayInfo, time = sayTimeInfo, intro = sayGwIntro,
    capt = function() showRules("capt") end, biz = function() showRules("biz") end, q = askVopros,
}
local vrThread

local function dvTimer(spawn)
    if vrThread then fmsg("Ð¢Ð°Ð¹Ð¼ÐµÑ€ ÑƒÐ¶Ðµ Ð¸Ð´Ñ‘Ñ‚ (Ð¾ÑÑ‚Ð°Ð½Ð¾Ð²Ð¸Ñ‚ÑŒ: /vrstop).") return end
    vrThread = lua_thread.create(function()
        pcall(function()
            safeSend("/a Ð§ÐµÑ€ÐµÐ· 15 ÑÐµÐºÑƒÐ½Ð´ Ð°Ð´Ð¼Ð¸Ð½-Ñ‚Ñ€Ð°Ð½ÑÐ¿Ð¾Ñ€Ñ‚ Ð±ÑƒÐ´ÐµÑ‚ ÑƒÐ´Ð°Ð»Ñ‘Ð½" .. (spawn and " Ð¸ Ð²ÐµÑÑŒ Ñ‚Ñ€Ð°Ð½ÑÐ¿Ð¾Ñ€Ñ‚ ÑÐµÑ€Ð²ÐµÑ€Ð° Ð²Ð¾Ð·Ð²Ñ€Ð°Ñ‰Ñ‘Ð½ Ð½Ð° Ð¼ÐµÑÑ‚Ð°!" or "!"))
            wait(15000)
            safeSend("/dvall")
            if spawn then wait(1500) safeSend("/spawncars") end
        end)
        vrThread = nil
    end)
end
local function registerExtra(reg)
    reg("ev", function(p)
        local key, arg = p:match("^(%S+)%s*(.*)$")
        local e = key and eventByKey(key)
        if e then announceEvent(e, arg) elseif key then fmsg("ÐÐµÑ‚ Ñ‚Ð°ÐºÐ¾Ð³Ð¾ ÐœÐŸ: " .. key .. ". Ð¡Ð¿Ð¸ÑÐ¾Ðº: /ev") else uiEvents() end
    end)
    local function byKey(cmd, fn)
        reg(cmd, function(p)
            local f = fractionByKey(trim(p))
            if f then fn(f) else fmsg("Ð£ÐºÐ°Ð¶Ð¸Ñ‚Ðµ Ñ„Ñ€Ð°ÐºÑ†Ð¸ÑŽ: /" .. cmd .. " ÐºÐ»ÑŽÑ‡ (ÑÐ¿Ð¸ÑÐ¾Ðº ÐºÐ»ÑŽÑ‡ÐµÐ¹: /fr)") end
        end)
    end
    byKey("nab", recruit) byKey("otb", tryoutAad) byKey("otbo", tryoutO) byKey("tlead", tempLeader)
    reg("fr", uiFractions)

    reg("note", function(p)
        local sub, rest = p:match("^(%S+)%s*(.*)$")
        if sub == "add" then
            local title, text = rest:match("^(.-)%s*|%s*(.+)$")
            if not title then fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /note add Ð½Ð°Ð·Ð²Ð°Ð½Ð¸Ðµ | Ñ‚ÐµÐºÑÑ‚") return end
            local _, msg = noteAdd(title, text) fmsg(msg)
        elseif sub == "del" then
            local n, i = findNote(rest)
            if not n then fmsg("Ð—Ð°Ð¼ÐµÑ‚ÐºÐ° Ð½Ðµ Ð½Ð°Ð¹Ð´ÐµÐ½Ð°.") return end
            table.remove(notes, i) saveNotes() fmsg("Ð—Ð°Ð¼ÐµÑ‚ÐºÐ° ÑƒÐ´Ð°Ð»ÐµÐ½Ð°.")
        elseif sub == "show" then
            local n = findNote(rest)
            if not n then fmsg("Ð—Ð°Ð¼ÐµÑ‚ÐºÐ° Ð½Ðµ Ð½Ð°Ð¹Ð´ÐµÐ½Ð°.") return end
            uiShow(D_NOTE, n.title, table.concat(n.lines, "\n"), "ÐÐ°Ð·Ð°Ð´", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 0)
        else uiNotes() end
    end)
    reg("notes", uiNotes)

    for _, a in ipairs(ALIASES) do regAlias(reg, a) end

    reg("poll", function(p)
        local who = trim(p)
        if who == "" then fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /poll Ð´Ð¾Ð»Ð¶Ð½Ð¾ÑÑ‚ÑŒ Ð¸ Ð½Ð¸Ðº (Ð½Ð°Ð¿Ñ€Ð¸Ð¼ÐµÑ€: /poll Ð“Ð Ivan_Ivanov)") return end
        sendSeq({
            "/aad [ÐžÐ¿Ñ€Ð¾Ñ] Ð˜Ð³Ñ€Ð¾ÐºÐ¸, ÑƒÐ´ÐµÐ»Ð¸Ñ‚Ðµ Ð¼Ð¸Ð½ÑƒÑ‚Ñƒ!",
            "/aad [ÐžÐ¿Ñ€Ð¾Ñ] ÐžÑ†ÐµÐ½Ð¸Ñ‚Ðµ Ñ€Ð°Ð±Ð¾Ñ‚Ñƒ: " .. who .. ". ÐžÑ‚Ð¿Ñ€Ð°Ð²ÑŒÑ‚Ðµ Ð² /rep Ñ†Ð¸Ñ„Ñ€Ñƒ Ð¾Ñ‚ 1 Ð´Ð¾ 5.",
        }, SEND_GAP)
    end)

    reg("ar", function(p) cmdAr(p:match("^(%d+)") or watchedId) end)

    reg("z", function(p)
        local key, rest = p:match("^(%S+)%s*(.*)$")
        if not key then uiClaims() return end
        local lk = lower1251(key)
        for _, c in ipairs(CLAIMS) do
            if c[1] == lk then claim(c[2], rest) return end
        end
        claim(p)
    end)
    reg("vr", function() dvTimer(true) end)
    reg("dva", function() dvTimer(false) end)
    reg("dvs", function() dvTimer(true) end)
    reg("ai", function(p) AI.cmdAsk(p) end)
    reg("aiset", function(p) AI.cmdSet(p) end)
    reg("aidiag", function() AI.diag() end)
    reg("chkres", function() INFO.chkres() end)
    reg("chkend", function() INFO.chkend() end)
    reg("a1", function(p) if (p or "") == "" then INFO.a1() else INFO.a1args(p) end end)
    reg("chk", function(p) if (p or "") == "" then INFO.chk() else INFO.a1args(p) end end)
    reg("pravila", function() INFO.rules() end)
    reg("inf", function() INFO.inf() end)
    reg("timeinfo", function() INFO.time() end)
    reg("razdintro", function(p) INFO.intro(p) end)
    reg("captlist", function() INFO.capt() end)
    reg("bizwarlist", function() INFO.biz() end)
    reg("vopros", function(p) INFO.q(p) end)
    reg("vrstop", function()
        if vrThread then
            pcall(function() vrThread:terminate() end)
            vrThread = nil
            fmsg("Ð¢Ð°Ð¹Ð¼ÐµÑ€ Ñ€ÐµÑÐ¿Ð°Ð²Ð½Ð° Ð¾ÑÑ‚Ð°Ð½Ð¾Ð²Ð»ÐµÐ½.")
        else fmsg("Ð¢Ð°Ð¹Ð¼ÐµÑ€ Ð½Ðµ Ð·Ð°Ð¿ÑƒÑ‰ÐµÐ½.") end
    end)

    reg("tpl", function(p)
        local sub, rest = p:match("^(%S+)%s*(.*)$")
        if sub == "add" then
            local _, msg = tplAdd(rest) fmsg(msg)
        elseif sub == "del" then
            local n = tonumber(rest)
            if n and templates[n] then table.remove(templates, n) saveTemplates() fmsg("Ð¨Ð°Ð±Ð»Ð¾Ð½ ÑƒÐ´Ð°Ð»Ñ‘Ð½.")
            else fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /tpl del N") end
        else
            fmsg("Ð¨Ð°Ð±Ð»Ð¾Ð½Ñ‹ Ð¾Ñ‚Ð²ÐµÑ‚Ð¾Ð² (Ð¾Ñ‚Ð¿Ñ€Ð°Ð²Ð¸Ñ‚ÑŒ: /rt [ID] N; Ð´Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ: /tpl add Ñ‚ÐµÐºÑÑ‚; ÑƒÐ´Ð°Ð»Ð¸Ñ‚ÑŒ: /tpl del N):")
            for i, t in ipairs(templates) do sampAddChatMessage(string.format("{FFFF00}%d. {FFFFFF}%s", i, t), -1) end
        end
    end)
    reg("rt", function(p)
        local id, n = p:match("^(%d+)%s+(%d+)$")
        if not id then n = p:match("^(%d+)$") id = watchedId end
        n = tonumber(n)
        if not id or not n or not templates[n] then fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /rt [ID] Ð½Ð¾Ð¼ÐµÑ€_ÑˆÐ°Ð±Ð»Ð¾Ð½Ð° (ÑÐ¿Ð¸ÑÐ¾Ðº: /tpl)") return end
        replyTo(id, templates[n])
    end)
    reg("mpa", function() armAutoMp(true) end)
    reg("fhset", function(p)
        local k, v = p:match("^(%S+)%s+(%S+)$")
        if k == "automp" and (v == "on" or v == "off") then
            cfg.automp = (v == "on") saveCfg()
            fmsg("ÐÐ²Ñ‚Ð¾-/mp Ð¿Ð¾ÑÐ»Ðµ Ð°Ð½Ð¾Ð½ÑÐ° ÐœÐŸ: " .. (cfg.automp and "Ð²ÐºÐ»ÑŽÑ‡ÐµÐ½Ð¾" or "Ð²Ñ‹ÐºÐ»ÑŽÑ‡ÐµÐ½Ð¾"))
        else fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /fhset automp on|off (ÑÐµÐ¹Ñ‡Ð°Ñ: " .. (cfg.automp and "on" or "off") .. ")") end
    end)
    loadNotes()
end

local D_CMDS, D_CMDPAGE = 4130, 4131
local CMD_PAGES = {
    { "Ð Ð°Ð·Ð´Ð°Ñ‡Ð¸",
      "{66CCFF}/gw ÑÐ»Ð¾Ð²Ð¾ | Ð¿Ñ€Ð¸Ð· {FFFFFF}- Ð·Ð°Ð¿ÑƒÑÑ‚Ð¸Ñ‚ÑŒ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ñƒ\n" ..
      "{66CCFF}/gwlast ÑÐ»Ð¾Ð²Ð¾ | Ð¿Ñ€Ð¸Ð· {FFFFFF}- Ñ„Ð¸Ð½Ð°Ð»ÑŒÐ½Ñ‹Ð¹ Ñ€Ð°ÑƒÐ½Ð´, ÑÐ°Ð¼ Ð·Ð°ÐºÑ€Ð¾ÐµÑ‚ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ñƒ\n" ..
      "{66CCFF}/gwstop {FFFFFF}- Ð¾Ñ‚Ð¼ÐµÐ½Ð¸Ñ‚ÑŒ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ñƒ\n\n" ..
      "{A9A9A9}ÐŸÑ€Ð¸Ð·: Ñ‚Ð¸Ð¿ Ð¸ Ñ‡Ð¸ÑÐ»Ð¾. ÐŸÑ€Ð¸Ð¼ÐµÑ€Ñ‹: {FFFF00}Ð±Ð°Ð½Ðº 500000{A9A9A9}, {FFFF00}Ð»Ð²Ð» 3{A9A9A9}, {FFFF00}#9 15{A9A9A9} (Ð½Ð¾Ð¼ÐµÑ€ ÑÑ‚Ð°Ñ‚Ñ‹).\n" ..
      "Ð¢Ð¸Ð¿Ñ‹: Ð±Ð°Ð½Ðº, Ð»Ð²Ð», Ð¼Ð°Ñ‚, Ð¾Ð¿Ñ‹Ñ‚, Ð·Ð°ÐºÐ¾Ð½, ÑÐ¸Ð¼, Ð±Ð¾ÐºÑ, ÐºÑƒÐ½Ð³, ÐºÐ¸Ðº." },
    { "Ð ÐµÐ¿Ð¾Ñ€Ñ‚Ñ‹",
      "{66CCFF}/reports {FFFFFF}- Ð¿Ð¾ÑÐ»ÐµÐ´Ð½Ð¸Ðµ 15 Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚Ð¾Ð², Ð²Ñ‹Ð±Ñ€Ð°Ð»Ð¸ - Ð¾Ñ‚Ð²ÐµÑ‚Ð¸Ð»Ð¸\n" ..
      "{66CCFF}/rr [ID] Ñ‚ÐµÐºÑÑ‚ {FFFFFF}- Ð¾Ñ‚Ð²ÐµÑ‚ Ð¸Ð³Ñ€Ð¾ÐºÑƒ Ñ‡ÐµÑ€ÐµÐ· /pm\n\n" ..
      "{A9A9A9}Ð•ÑÐ»Ð¸ ID Ð½Ðµ ÑƒÐºÐ°Ð·Ð°Ð½, Ð±ÐµÑ€Ñ‘Ñ‚ÑÑ Ð¸Ð³Ñ€Ð¾Ðº Ð¸Ð· Ð¿Ð¾ÑÐ»ÐµÐ´Ð½ÐµÐ¹ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹ /re." },
    { "Ð‘Ð¸Ð½Ð´ÐµÑ€",
      "{66CCFF}/fbind {FFFFFF}- Ð¾ÐºÐ½Ð¾ Ð±Ð¸Ð½Ð´ÐµÑ€Ð°\n" ..
      "{66CCFF}/bnd add Ð¸Ð¼Ñ Ñ‚ÐµÐºÑÑ‚ {FFFFFF}- ÑÐ¾Ð·Ð´Ð°Ñ‚ÑŒ Ð±Ð¸Ð½Ð´ / Ð´Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÑƒ (Ð½ÐµÑÐºÐ¾Ð»ÑŒÐºÐ¾ Ñ‡ÐµÑ€ÐµÐ· ;;)\n" ..
      "{66CCFF}/bnd rm Ð¸Ð¼Ñ N {FFFFFF}- ÑƒÐ´Ð°Ð»Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÑƒ\n" ..
      "{66CCFF}/bnd del Ð¸Ð¼Ñ {FFFFFF}- ÑƒÐ´Ð°Ð»Ð¸Ñ‚ÑŒ Ð±Ð¸Ð½Ð´\n" ..
      "{66CCFF}/bnd delay Ð¸Ð¼Ñ Ð¼Ñ {FFFFFF}- Ð¿Ð°ÑƒÐ·Ð° Ð¼ÐµÐ¶Ð´Ñƒ ÑÑ‚Ñ€Ð¾ÐºÐ°Ð¼Ð¸\n" ..
      "{66CCFF}/bnd show Ð¸Ð¼Ñ, /bnd list {FFFFFF}- Ð¿Ñ€Ð¾ÑÐ¼Ð¾Ñ‚Ñ€\n\n" ..
      "{A9A9A9}Ð’ Ñ‚ÐµÐºÑÑ‚Ðµ: {FFFF00}{id}{A9A9A9} - ID Ð¸Ð³Ñ€Ð¾ÐºÐ°, {FFFF00}{arg}{A9A9A9} - Ñ‚ÐµÐºÑÑ‚ Ð¿Ð¾ÑÐ»Ðµ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹.\n" ..
      "Ð¡Ñ‚Ñ€Ð¾ÐºÐ° Ñ / ÑƒÑ…Ð¾Ð´Ð¸Ñ‚ ÐºÐ°Ðº ÐºÐ¾Ð¼Ð°Ð½Ð´Ð°, Ð¾ÑÑ‚Ð°Ð»ÑŒÐ½Ð¾Ðµ - Ð² Ð¾Ð±Ñ‹Ñ‡Ð½Ñ‹Ð¹ Ñ‡Ð°Ñ‚." },
    { "ÐœÐµÑ€Ð¾Ð¿Ñ€Ð¸ÑÑ‚Ð¸Ñ",
      "{66CCFF}/ev {FFFFFF}- ÑÐ¿Ð¸ÑÐ¾Ðº ÐœÐŸ, Ð²Ñ‹Ð±Ñ€Ð°Ð»Ð¸ - Ð¾Ð±ÑŠÑÐ²Ð»ÐµÐ½Ð¸Ðµ ÑƒÑˆÐ»Ð¾ Ð² /aad\n" ..
      "{66CCFF}/ev ÐºÐ»ÑŽÑ‡ {FFFFFF}- ÑÑ€Ð°Ð·Ñƒ Ð¾Ð±ÑŠÑÐ²Ð¸Ñ‚ÑŒ (Ð½Ð°Ð¿Ñ€Ð¸Ð¼ÐµÑ€ /ev svet). Ð”Ð»Ñ Â«infernÂ»: /ev infern ID. ÐŸÑ€Ð¸Ð·: /ev svet 5ÐºÐº Ð¸Ð»Ð¸ /ev infern ID 5ÐºÐº\n\n" ..
      "{A9A9A9}ÐšÐ»ÑŽÑ‡Ð¸: svet poliv derbi pryat parkur rulet kovsh myaso dogon car parash digl sultan paint krug infern" },
    { "Ð¤Ñ€Ð°ÐºÑ†Ð¸Ð¸",
      "{66CCFF}/fr {FFFFFF}- Ð¾ÐºÐ½Ð¾ Ñ„Ñ€Ð°ÐºÑ†Ð¸Ð¹: Ð½Ð°Ð±Ð¾Ñ€, Ð¾Ñ‚Ð±Ð¾Ñ€, Ð²Ñ€ÐµÐ¼ÐµÐ½Ð½Ð°Ñ Ð»Ð¸Ð´ÐµÑ€ÐºÐ°\n" ..
      "{66CCFF}/nab ÐºÐ»ÑŽÑ‡ {FFFFFF}- Ð½Ð°Ð±Ð¾Ñ€ Ð² /o\n" ..
      "{66CCFF}/otb ÐºÐ»ÑŽÑ‡ {FFFFFF}- Ð¾Ñ‚Ð±Ð¾Ñ€ Ð½Ð° Ð»Ð¸Ð´ÐµÑ€Ð° Ð² /aad (Ð¿Ð¾Ñ‚Ð¾Ð¼ Ð¾Ñ‚ÐºÑ€Ð¾ÐµÑ‚ÑÑ Ð²Ð²Ð¾Ð´ /mp)\n" ..
      "{66CCFF}/otbo ÐºÐ»ÑŽÑ‡ {FFFFFF}- Ð¾Ñ‚Ð±Ð¾Ñ€ Ð½Ð° Ð»Ð¸Ð´ÐµÑ€Ð° Ð² /o\n" ..
      "{66CCFF}/tlead ÐºÐ»ÑŽÑ‡ {FFFFFF}- Ð²Ð·ÑÑ‚ÑŒ Ð²Ñ€ÐµÐ¼ÐµÐ½Ð½ÑƒÑŽ Ð»Ð¸Ð´ÐµÑ€ÐºÑƒ (/templeader)\n\n" ..
      "{A9A9A9}ÐšÐ»ÑŽÑ‡Ð¸: rus jap ita fun out rif bal azt gro vag arm hos mer rad swt gov lsp fbi rcp sud" },
    { "ÐÐ°ÐºÐ°Ð·Ð°Ð½Ð¸Ñ",
      "{FFFFFF}Ð’ÑÑ‚Ð°Ð²Ð»ÑÑŽÑ‚ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñƒ Ñ ID Ð² ÑÑ‚Ñ€Ð¾ÐºÑƒ Ð²Ð²Ð¾Ð´Ð°: {66CCFF}/jj /mut /ww {A9A9A9}(jail, mute, warn)\n" ..
      "{FFFFFF}Ð¡ Ð¿Ð°Ñ€Ð°Ð¼ÐµÑ‚Ñ€Ð°Ð¼Ð¸: {66CCFF}/bb /uw /uj /unm /ub /ib /ip /bip /ofl /mkl /gzc /bp\n" ..
      "{FFFFFF}ÐŸÐ¾ ID Ð¸Ð»Ð¸ Ð¸Ð· /re: {66CCFF}/gs /inv {A9A9A9}(getstats, checkinv)\n" ..
      "{FFFFFF}Ð‘ÐµÐ· Ð¿Ð°Ñ€Ð°Ð¼ÐµÑ‚Ñ€Ð¾Ð²: {66CCFF}/fuel /gh /wh\n\n" ..
      "{A9A9A9}Ð Ð°ÑÑˆÐ¸Ñ„Ñ€Ð¾Ð²ÐºÐ°: bb-ban, uw-unwarn, uj-unjail, unm-unmute, ub-unban, ib-iban, ip-pgetip,\nbip-banip, ofl-offleader, mkl-makeleader, gzc-gzcolor, bp-setbizprod, wh-warehouse." },
    { "ÐŸÑ€Ð¾Ñ‡ÐµÐµ",
      "{66CCFF}/ar ID {FFFFFF}- Ð¾Ñ‚Ð²ÐµÑ‚ Ð½Ð° Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚: /pm Ð¸Ð³Ñ€Ð¾ÐºÑƒ + Ñ‚ÐµÐºÑÑ‚ Ð¶Ð°Ð»Ð¾Ð±Ñ‹ Ð² /a\n" ..
      "{66CCFF}/poll Ð´Ð¾Ð»Ð¶Ð½Ð¾ÑÑ‚ÑŒ Ð½Ð¸Ðº {FFFFFF}- Ð¾Ð¿Ñ€Ð¾Ñ Ð¸Ð³Ñ€Ð¾ÐºÐ¾Ð² Ð¾Ð± Ð¾Ñ†ÐµÐ½ÐºÐµ Ñ€Ð°Ð±Ð¾Ñ‚Ñ‹ Ð°Ð´Ð¼Ð¸Ð½Ð°\n" ..
      "{66CCFF}/vr {FFFFFF}- Ñ‡ÐµÑ€ÐµÐ· 15 ÑÐµÐº ÑƒÐ´Ð°Ð»Ð¸Ñ‚ÑŒ Ð¸ Ð²ÐµÑ€Ð½ÑƒÑ‚ÑŒ Ð²ÐµÑÑŒ Ñ‚Ñ€Ð°Ð½ÑÐ¿Ð¾Ñ€Ñ‚, {66CCFF}/vrstop {FFFFFF}- Ð¾Ñ‚Ð¼ÐµÐ½Ð°\n" ..
      "{66CCFF}/notes {FFFFFF}- ÑˆÐ¿Ð°Ñ€Ð³Ð°Ð»ÐºÐ¸; {66CCFF}/note add Ð½Ð°Ð·Ð²Ð°Ð½Ð¸Ðµ | Ñ‚ÐµÐºÑÑ‚{FFFFFF}, {66CCFF}/note del Ð½Ð°Ð·Ð²Ð°Ð½Ð¸Ðµ" },
    { "ÐžÐ±Ñ‰ÐµÐµ",
      "{66CCFF}/fh {FFFFFF}- Ð³Ð»Ð°Ð²Ð½Ð¾Ðµ Ð¼ÐµÐ½ÑŽ\n" ..
      "{66CCFF}/fcmd {FFFFFF}- ÑÑ‚Ð¾ Ð¾ÐºÐ½Ð¾ ÑÐ¾ ÑÐ¿Ð¸ÑÐºÐ¾Ð¼ ÐºÐ¾Ð¼Ð°Ð½Ð´\n" ..
      "{66CCFF}/binder {FFFFFF}- ÑÐ¿Ñ€Ð°Ð²ÐºÐ° Ð¿Ð¾ Ð±Ð¸Ð½Ð´ÐµÑ€Ñƒ\n\n" ..
      "{A9A9A9}Ð¡Ð²Ð¾Ð¸ ÑÐ¾ÐºÑ€Ð°Ñ‰ÐµÐ½Ð¸Ñ ÑÐ¾Ð·Ð´Ð°Ð²Ð°Ð¹Ñ‚Ðµ Ð² Ð±Ð¸Ð½Ð´ÐµÑ€Ðµ, Ð½Ð°Ð¿Ñ€Ð¸Ð¼ÐµÑ€:\n{FFFF00}/bnd add jl /jail {id} {arg}" },
}

local function uiCommands()
    local t = {}
    for i, p in ipairs(CMD_PAGES) do t[i] = "{FFFFFF}" .. p[1] end
    uiShow(D_CMDS, "FH | ÐšÐ¾Ð¼Ð°Ð½Ð´Ñ‹", table.concat(t, "\n"), "ÐžÑ‚ÐºÑ€Ñ‹Ñ‚ÑŒ", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 2)
end

uiHandlers[D_CMDS] = function(button, list)
    if button == 0 then return end
    local p = CMD_PAGES[list + 1]
    if not p then return uiCommands() end
    uiShow(D_CMDPAGE, "FH | " .. p[1], p[2], "ÐÐ°Ð·Ð°Ð´", "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", 0)
end

uiHandlers[D_CMDPAGE] = function(button)
    if button == 1 then uiCommands() end
end

local function carsDo(kind)
    if kind == "spawn" then safeSend("/spawncars")
    elseif kind == "dv" then dvTimer(false)
    elseif kind == "fuel" then safeSend("/fuelcars")
    elseif kind == "dvs" then dvTimer(true)
    end
end

local function infoDo(kind, arg) local f = INFO[kind] if f then f(arg) end end

local MENU_ROWS = {
    { "#", "Ð Ð°Ð·Ð´Ð°Ñ‡Ð¸" },
    { "/gw ÑÐ»Ð¾Ð²Ð¾ | Ð¿Ñ€Ð¸Ð·", "Ð·Ð°Ð¿ÑƒÑÑ‚Ð¸Ñ‚ÑŒ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ñƒ (Ð±Ð°Ð½Ðº 500000, Ð»Ð²Ð» 3, #9 15)" },
    { "/gwlast ÑÐ»Ð¾Ð²Ð¾ | Ð¿Ñ€Ð¸Ð·", "Ñ„Ð¸Ð½Ð°Ð»ÑŒÐ½Ñ‹Ð¹ Ñ€Ð°ÑƒÐ½Ð´, ÑÐ°Ð¼ Ð·Ð°ÐºÑ€Ð¾ÐµÑ‚ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ñƒ" },
    { "/gwstop", "Ð¾Ñ‚Ð¼ÐµÐ½Ð¸Ñ‚ÑŒ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ñƒ" },
    { "#", "Ð ÐµÐ¿Ð¾Ñ€Ñ‚Ñ‹" },
    { "/reports", "Ð¿Ð¾ÑÐ»ÐµÐ´Ð½Ð¸Ðµ 15 Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚Ð¾Ð², Ð±Ñ‹ÑÑ‚Ñ€Ñ‹Ð¹ Ð¾Ñ‚Ð²ÐµÑ‚" },
    { "/rr [ID] Ñ‚ÐµÐºÑÑ‚", "Ð¾Ñ‚Ð²ÐµÑ‚Ð¸Ñ‚ÑŒ Ð¸Ð³Ñ€Ð¾ÐºÑƒ Ñ‡ÐµÑ€ÐµÐ· /pm" },
    { "/ai [ID]  /aiset  /aidiag", "Ð˜Ð˜-Ð¿Ð¾Ð´ÑÐºÐ°Ð·ÐºÐ° Ð¾Ñ‚Ð²ÐµÑ‚Ð° Ð½Ð° Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚; Ð½Ð°ÑÑ‚Ñ€Ð¾Ð¹ÐºÐ° API (/aiset url|key|model|prompt); /aidiag - Ñ‡Ñ‚Ð¾ Ð´Ð¾ÑÑ‚ÑƒÐ¿Ð½Ð¾ Ð´Ð»Ñ Ð·Ð°Ð¿Ñ€Ð¾ÑÐ¾Ð²" },
    { "/ar ID", "Ð¾Ñ‚Ð²ÐµÑ‚ + Ñ‚ÐµÐºÑÑ‚ Ð¶Ð°Ð»Ð¾Ð±Ñ‹ Ð² /a" },
    { "/tpl  /rt [ID] N", "ÑˆÐ°Ð±Ð»Ð¾Ð½Ñ‹ Ð¾Ñ‚Ð²ÐµÑ‚Ð¾Ð²: ÑÐ¿Ð¸ÑÐ¾Ðº, Ð¾Ñ‚Ð¿Ñ€Ð°Ð²ÐºÐ°" },
    { "#", "ÐœÐµÑ€Ð¾Ð¿Ñ€Ð¸ÑÑ‚Ð¸Ñ Ð¸ Ð¾Ð¿Ñ€Ð¾ÑÑ‹" },
    { "/ev [ÐºÐ»ÑŽÑ‡] [ID] [Ð¿Ñ€Ð¸Ð·]", "Ð°Ð½Ð¾Ð½Ñ ÐœÐŸ Ð² /aad Ñ Ð¿Ñ€Ð¸Ð·Ð¾Ð¼ (ÑÐ¿Ð¸ÑÐ¾Ðº: /ev)" },
    { "/poll Ð´Ð¾Ð»Ð¶Ð½Ð¾ÑÑ‚ÑŒ Ð½Ð¸Ðº", "Ð¾Ð¿Ñ€Ð¾Ñ Ð¾Ð± Ð¾Ñ†ÐµÐ½ÐºÐµ Ñ€Ð°Ð±Ð¾Ñ‚Ñ‹ Ð°Ð´Ð¼Ð¸Ð½Ð°" },
    { "#", "Ð¤Ñ€Ð°ÐºÑ†Ð¸Ð¸" },
    { "/fr", "Ð¾ÐºÐ½Ð¾: Ð½Ð°Ð±Ð¾Ñ€, Ð¾Ñ‚Ð±Ð¾Ñ€, Ð»Ð¸Ð´ÐµÑ€ÐºÐ°" },
    { "/nab /otb /otbo /tlead ÐºÐ»ÑŽÑ‡", "Ð½Ð°Ð±Ð¾Ñ€ /o, Ð¾Ñ‚Ð±Ð¾Ñ€ /aad, Ð¾Ñ‚Ð±Ð¾Ñ€ /o, Ð»Ð¸Ð´ÐµÑ€ÐºÐ°" },
    { "#", "\207\208\206\194\197\208\202\192 \192\202\210\200\194\205\206\209\210\200" },
    { "/a1  /chk [Ð¸Ð¾ Ð·Ð¾ gsg t=60 w=ÑÐ»Ð¾Ð²Ð¾]", "Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð°ÐºÑ‚Ð¸Ð²Ð½Ð¾ÑÑ‚Ð¸ Ð¿Ð¾ Ð´Ð¾Ð»Ð¶Ð½Ð¾ÑÑ‚ÑÐ¼, Ñ‚Ð°Ð¹Ð¼ÐµÑ€ Ð¸ ÑÐ»Ð¾Ð²Ð¾ Ð¾Ñ‚Ð²ÐµÑ‚Ð°" },
    { "/chkres  /chkend", "ÐºÑ‚Ð¾ Ð¾Ñ‚Ð¼ÐµÑ‚Ð¸Ð»ÑÑ; Ð·Ð°ÐºÐ¾Ð½Ñ‡Ð¸Ñ‚ÑŒ Ð¸ Ð¾Ð±ÑŠÑÐ²Ð¸Ñ‚ÑŒ Ð¸Ñ‚Ð¾Ð³ Ð² /a" },
    { "#", "\206\193\218\223\194\203\197\205\200\223 \200 \209\207\208\192\194\202\192" },
    { "/pravila", "Ð½Ð¾Ñ€Ð¼Ñ‹ Ð¾Ð½Ð»Ð°Ð¹Ð½Ð° Ð¸ Ñ‡Ð°Ñ Ð¿Ð¸Ðº Ð»Ð¸Ð´ÐµÑ€Ð°Ð¼ Ð² Ñ‡Ð°Ñ‚" },
    { "/inf  /timeinfo", "Ð¸Ð½Ñ„Ð¾ Ð´Ð»Ñ Ð¸Ð³Ñ€Ð¾ÐºÐ¾Ð² Ð¸ Ð°ÐºÑ†Ð¸Ñ Ð·Ð° Ð¾Ð½Ð»Ð°Ð¹Ð½ Ð² /aad" },
    { "/razdintro [Ð¿Ñ€Ð¸Ð·]", "Ð²ÑÑ‚ÑƒÐ¿Ð»ÐµÐ½Ð¸Ðµ Ð¿ÐµÑ€ÐµÐ´ Ñ€Ð°Ð·Ð´Ð°Ñ‡ÐµÐ¹ Ð² /aad" },
    { "/captlist  /bizwarlist", "Ð¿Ð°Ð¼ÑÑ‚ÐºÐ¸ Ð¿Ð¾ Ð¿Ñ€Ð°Ð²Ð¸Ð»Ð°Ð¼ ÐºÐ°Ð¿Ñ‚Ð¾Ð² Ð¸ Ð±Ð¸Ð·Ð²Ð°Ñ€Ð¾Ð²" },
    { "/vopros 1-7", "Ð²Ð¾Ð¿Ñ€Ð¾Ñ Ð»Ð¸Ð´ÐµÑ€Ñƒ Ð² Ñ‡Ð°Ñ‚, Ð¾Ñ‚Ð²ÐµÑ‚ Ð¿Ð¾ÐºÐ°Ð¶ÐµÑ‚ Ð²Ð°Ð¼" },
    { "#", "ÐÐ°ÐºÐ°Ð·Ð°Ð½Ð¸Ñ" },
    { "/jj /mut /ww [ID]", "jail, mute, warn - Ð²ÑÑ‚Ð°Ð²ÑÑ‚ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñƒ Ð² Ð²Ð²Ð¾Ð´" },
    { "/bb /uw /uj /unm /ub", "ban, unwarn, unjail, unmute, unban" },
    { "/ib /ip /bip /ofl /mkl", "iban, pgetip, banip, offleader, makeleader" },
    { "/admnorm /admcheck [Ð½Ð¸Ðº]", "Ð½Ð¾Ñ€Ð¼Ð° Ð°Ð´Ð¼Ð¸Ð½Ð¾Ð²: Ð¾ÐºÐ½Ð¾ (Ð½Ð»Ð¸ÑÑ‚ Ð¸Ð· Ð’Ðš), Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ° Ñ‡ÐµÑ€ÐµÐ· /getoffstats" },
    { "/lds /ldrefresh /ldnorm [ghetto|mafia|gov|all]", "Ð»Ð¸Ð´ÐµÑ€Ñ‹: Ð¾ÐºÐ½Ð¾, Ð¾Ð±Ð½Ð¾Ð²Ð¸Ñ‚ÑŒ Ð¸Ð· /aleaders Ð¸ /leaders, Ð½Ð¾Ñ€Ð¼Ð° Ð² Ñ„Ð°Ð¹Ð» (list - Ð¿Ñ€Ð¾ÑÑ‚Ð¾Ð¹ ÑÐ¿Ð¸ÑÐ¾Ðº, Ð¸Ð½Ð°Ñ‡Ðµ BBCode)" },
    { "/gs /inv [ID]", "getstats, checkinv (ID Ð¸Ð»Ð¸ Ð¸Ð· /re)" },
    { "/fuel /fc /gh /wh /gzc /bp", "fuelcars, ghetto, warehouse, gzcolor, setbizprod" },
    { "/spc /dva /dvs", "spawncars; ÑƒÐ´Ð°Ð»ÐµÐ½Ð¸Ðµ Ð°Ð´Ð¼Ð¸Ð½-ÐºÐ°Ñ€Ð¾Ð² (Ñ‚Ð°Ð¹Ð¼ÐµÑ€ 15 Ñ Ð² /a); Ñ‚Ð¾ Ð¶Ðµ + spawncars" },
    { "/vr  /vrstop", "Ñ‚Ð¾ Ð¶Ðµ, Ñ‡Ñ‚Ð¾ /dvs; Ð¾Ñ‚Ð¼ÐµÐ½Ð° Ñ‚Ð°Ð¹Ð¼ÐµÑ€Ð°" },
    { "#", "ÐŸÑ€Ð¾Ñ‡ÐµÐµ" },
    { "/z [ÐºÐ»ÑŽÑ‡]", "Ð·Ð°Ð½ÑÑ‚ÑŒ Ð·Ð°Ð´Ð°Ñ‡Ñƒ: 3 Ñ€Ð°Ð·Ð° Â«z ...Â» Ð² /a (ÑÐ¿Ð¸ÑÐ¾Ðº: /z)" },
    { "/vr  /vrstop", "Ñ€ÐµÑÐ¿Ð°Ð²Ð½ Ñ‚Ñ€Ð°Ð½ÑÐ¿Ð¾Ñ€Ñ‚Ð° Ñ‡ÐµÑ€ÐµÐ· 15 ÑÐµÐº / Ð¾Ñ‚Ð¼ÐµÐ½Ð°" },
    { "/mpa  /fhset automp on|off", "Ð²Ð²ÐµÑÑ‚Ð¸ /mp Ð¸ Ð½Ð°Ð¶Ð°Ñ‚ÑŒ 1-ÑŽ ÑÑ‚Ñ€Ð¾ÐºÑƒ / Ð°Ð²Ñ‚Ð¾-Ñ€ÐµÐ¶Ð¸Ð¼" },
    { "/fbind  /bnd", "ÑÐ²Ð¾Ð¹ Ð±Ð¸Ð½Ð´ÐµÑ€: Ð¾ÐºÐ½Ð¾ Ð¸ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹ (ÑÐ¿Ñ€Ð°Ð²ÐºÐ° /binder)" },
    { "/notes", "ÑˆÐ¿Ð°Ñ€Ð³Ð°Ð»ÐºÐ¸ (ÑÐ²Ð¾Ð¸ Ð·Ð°Ð¼ÐµÑ‚ÐºÐ¸)" },
}

local function uiMenu()
    local t = { "{A9A9A9}ÐšÐ¾Ð¼Ð°Ð½Ð´Ð°\t{A9A9A9}Ð§Ñ‚Ð¾ Ð´ÐµÐ»Ð°ÐµÑ‚" }
    for _, r in ipairs(MENU_ROWS) do
        if r[1] == "#" then t[#t + 1] = "{66CCFF}" .. r[2] .. "\t"
        else t[#t + 1] = "{FFFF00}" .. r[1] .. "\t{FFFFFF}" .. r[2] end
    end
    uiShow(D_MENU, "FH " .. VERSION .. " | ÐšÐ¾Ð¼Ð°Ð½Ð´Ñ‹", table.concat(t, "\n"), "Ð—Ð°ÐºÑ€Ñ‹Ñ‚ÑŒ", "", 5)
end

uiHandlers[D_MENU] = function() end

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
        if not ok then print("[FH] gui action error: " .. tostring(err)) end
    end
    if postedHead > postedTail then
        postedActions = {}
        postedHead, postedTail = 1, 0
    end
end

local guiState

local LD_GHETTO = {
    { key = "ballas", name = "Southside Ballas", color = "FF1493" },
    { key = "vagos", name = "LS Vagos", color = "FFD700" },
    { key = "grove", name = "Grove Street", color = "3FB950" },
    { key = "aztecas", name = "Varios Los Aztecas", color = "87CEEB" },
    { key = "rifa", name = "Rifa Gang", color = "4169E1" },
}
local LD_CATCOL = { mafia = "FF8C00", gov = "1E90FF" }
local LD_ORDER = { ghetto = 1, mafia = 2, gov = 3 }

local function ldCat(fr)
    local low = fr:lower()
    for _, g in ipairs(LD_GHETTO) do
        if low:find(g.key, 1, true) then return "ghetto" end
    end
    if fr:find("Ð°Ñ„Ð¸Ñ", 1, true) or low:find("yakuza", 1, true) then return "mafia" end
    return "gov"
end

local function ldHM(min)
    return string.format("%d:%02d", math.floor(min / 60), min % 60)
end

local function ldParse(text)
    local list = {}
    text = fromGame(tostring(text or "")):gsub("{%x%x%x%x%x%x}", ""):gsub("\r", "")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        line = trim(line:gsub("\t", " "))
        local fr, nick, rest = line:match("^Ð›Ð¸Ð´ÐµÑ€%s+(.-):%s*([%w_%.%[%]]+)(.*)$")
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
        if not (ttl:find("Ð¸Ð´ÐµÑ€", 1, true) or body:find("Ð¸Ð´ÐµÑ€", 1, true)) then return false end
        LD.rawMiss[LD.expect] = body
    else
        LD.raw[LD.expect] = body
        if LD.expect == "all" then LD.all = list else LD.online = list end
    end
    LD.got = true
    lua_thread.create(function()
        wait(200)
        pcall(sampSendDialogResponse, id, 0, 0, "")
    end)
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
        if a.cat ~= b.cat then return LD_ORDER[a.cat] < LD_ORDER[b.cat] end
        if a.fr ~= b.fr then return a.fr < b.fr end
        return a.nick < b.nick
    end)
    LD.rows = rows
end

function LD.saveRaw()
    pcall(function()
        local f = assert(io.open(ldDir() .. "/FilippHelper_leaders_raw.txt", "wb"))
        for _, k in ipairs { "all", "online" } do
            f:write("=== ", k == "all" and "/aleaders" or "/leaders", " ===\r\n")
            f:write(((LD.raw[k] or LD.rawMiss[k] or "(Ð´Ð¸Ð°Ð»Ð¾Ð³ Ð½Ðµ Ð¿Ñ€Ð¸ÑˆÑ‘Ð»)"):gsub("\r?\n", "\r\n")), "\r\n")
        end
        f:close()
    end)
end

function LD.refresh()
    if LD.busy then return end
    LD.busy = true
    LD.status = "Ð—Ð°Ð¿Ñ€Ð°ÑˆÐ¸Ð²Ð°ÑŽ /aleaders..."
    LD.raw, LD.rawMiss = {}, {}
    lua_thread.create(function()
        local ok, err = pcall(function()
            local function ask(cmd, kind)
                LD.expect, LD.got = kind, false
                safeSend(cmd)
                local t0 = os.clock()
                while not LD.got and os.clock() - t0 < 5 do wait(100) end
                LD.expect = nil
                return LD.got
            end
            ask("/aleaders", "all")
            LD.status = "Ð—Ð°Ð¿Ñ€Ð°ÑˆÐ¸Ð²Ð°ÑŽ /leaders..."
            wait(2000)
            ask("/leaders", "online")
            LD.merge()
            LD.saveRaw()
        end)
        LD.busy, LD.expect = false, nil
        if not ok then
            print("[FH] leaders error: " .. tostring(err))
            LD.status = "ÐžÑˆÐ¸Ð±ÐºÐ°, ÑÐ¼Ð¾Ñ‚Ñ€Ð¸Ñ‚Ðµ moonloader.log"
            return
        end
        if #LD.rows == 0 then
            LD.status = "Ð›Ð¸Ð´ÐµÑ€Ñ‹ Ð½Ðµ Ð½Ð°Ð¹Ð´ÐµÐ½Ñ‹ (Ñ„Ð¾Ñ€Ð¼Ð°Ñ‚ Ð´Ð¸Ð°Ð»Ð¾Ð³Ð° Ð½Ðµ Ñ€Ð°ÑÐ¿Ð¾Ð·Ð½Ð°Ð½)."
            fmsg("{FF6666}ÐÐµ ÑƒÐ´Ð°Ð»Ð¾ÑÑŒ Ñ€Ð°Ð·Ð¾Ð±Ñ€Ð°Ñ‚ÑŒ Ð´Ð¸Ð°Ð»Ð¾Ð³Ð¸. Ð¡Ñ‹Ñ€Ð¾Ð¹ Ñ‚ÐµÐºÑÑ‚ ÑÐ¾Ñ…Ñ€Ð°Ð½Ñ‘Ð½: {FFFFFF}moonloader/config/FilippHelper_leaders_raw.txt")
        else
            LD.status = string.format("Ð›Ð¸Ð´ÐµÑ€Ð¾Ð²: %d (Ð² ÑÐµÑ‚Ð¸: %d)", #LD.rows, #LD.online)
            fmsg("{66FF66}" .. LD.status .. ". {A9A9A9}ÐžÐºÐ½Ð¾: {FFFF00}/lds")
        end
    end)
end

function LD.report(scope)
    local out = { "[CENTER][SIZE=4][B][COLOR=#FFD700]ÐžÐÐ›ÐÐ™Ð Ð¡Ð¢Ð Ð£ÐšÐ¢Ð£Ð  ÐÐ " .. os.date("%d.%m") .. "[/COLOR][/B][/SIZE][/CENTER]", "" }
    local function block(name, color, items, cat)
        out[#out + 1] = string.format("[COLOR=#%s][B]%s:[/B][/COLOR]", color, name)
        if #items == 0 then
            out[#out + 1] = "[COLOR=#C9D1D9]Ð›Ð¸Ð´ÐµÑ€: Ð¾Ñ‚ÑÑƒÑ‚ÑÑ‚Ð²ÑƒÐµÑ‚[/COLOR]"
        else
            for _, r in ipairs(items) do
                out[#out + 1] = string.format("[COLOR=#C9D1D9]Ð›Ð¸Ð´ÐµÑ€: %s | ÐžÐ½Ð»Ð°Ð¹Ð½: %s | %s[/COLOR]", r.nick, ldHM(r.min),
                    r.min >= LD.norm[cat] and "Ð’Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½Ð¾" or "ÐÐµ Ð²Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½Ð¾")
            end
        end
        out[#out + 1] = ""
    end
    if scope == "all" or scope == "ghetto" then
        for _, g in ipairs(LD_GHETTO) do
            local items = {}
            for _, r in ipairs(LD.rows) do
                if r.cat == "ghetto" and r.fr:lower():find(g.key, 1, true) then items[#items + 1] = r end
            end
            block(g.name, g.color, items, "ghetto")
        end
    end
    for _, cat in ipairs { "mafia", "gov" } do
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
            out[#out + 1] = name .. ": Ð¾Ñ‚ÑÑƒÑ‚ÑÑ‚Ð²ÑƒÐµÑ‚"
        else
            for _, r in ipairs(items) do out[#out + 1] = string.format("%s: %s | %s", name, r.nick, ldHM(r.min)) end
        end
    end
    if scope == "all" or scope == "ghetto" then
        for _, g in ipairs(LD_GHETTO) do
            local items = {}
            for _, r in ipairs(LD.rows) do
                if r.cat == "ghetto" and r.fr:lower():find(g.key, 1, true) then items[#items + 1] = r end
            end
            add(g.name, items)
        end
    end
    for _, cat in ipairs { "mafia", "gov" } do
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
    local ok = pcall(function()
        local f = assert(io.open(path, "wb"))
        f:write((text:gsub("\n", "\r\n")))
        f:close()
    end)
    return ok and path or nil
end

function LD.saveNorm()
    pcall(function()
        local f = assert(io.open(ldDir() .. "/FilippHelper_norm_cfg.txt", "wb"))
        f:write("ghetto=", LD.norm.ghetto, "\r\nmafia=", LD.norm.mafia, "\r\ngov=", LD.norm.gov, "\r\n")
        f:close()
    end)
end

function LD.loadNorm()
    local f = io.open(ldDir() .. "/FilippHelper_norm_cfg.txt", "rb")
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
        elseif ({ ghetto = true, mafia = true, gov = true, all = true, lead = true })[w] then scope = w end
    end
    if #LD.rows == 0 and not (fmt == "struct" and #AD.list > 0) then fmsg("Ð¡Ð¿Ð¸ÑÐ¾Ðº Ð»Ð¸Ð´ÐµÑ€Ð¾Ð² Ð¿ÑƒÑÑ‚. Ð¡Ð½Ð°Ñ‡Ð°Ð»Ð° /ldrefresh.") return end
    local text = LD.build(scope, fmt)
    if scope == "lead" then text = nrOut(text) end
    local path = LD.saveReport(text)
    if path then fmsg("{66FF66}ÐÐ¾Ñ€Ð¼Ð° ÑÐ¾Ñ…Ñ€Ð°Ð½ÐµÐ½Ð° Ð² Ñ„Ð°Ð¹Ð»: {FFFFFF}" .. path)
    else fmsg("{FF6666}ÐÐµ ÑƒÐ´Ð°Ð»Ð¾ÑÑŒ ÑÐ¾Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑŒ Ñ„Ð°Ð¹Ð» Ð½Ð¾Ñ€Ð¼Ñ‹.") end
end

local IS_UTF8 = ("Ñ"):byte(1) == 209
local function lowAny(s)
    s = tostring(s or ""):lower()
    if IS_UTF8 then return lower1251(s) end
    return (s:gsub("[\192-\223]", function(c) return string.char(c:byte() + 32) end))
end

AD = { list = {}, res = {}, expect = nil, cap = nil, busy = false, status = "", norm = 120, key = "Ð¾Ð½Ð»Ð°Ð¹Ð½", pageIdx = 14 }

function AD.parse(text)
    local out = {}
    text = tostring(text or ""):gsub("{%x%x%x%x%x%x}", ""):gsub("\r", "")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        line = trim(line:gsub("\t", " "))
        local nick, rest = line:match("^%d+%.%s*.-%s%-%s+([%a][%w%.%[%]]*_[%w_%.%[%]]+)(.*)$")
        if not nick then nick, rest = line:match("^.-%s%-%s+([%a][%w%.%[%]]*_[%w_%.%[%]]+)(.*)$") end
        if nick then
            rest = rest:gsub("^%s*|%s*", ""):gsub("^%s+I%s+", "")
            local role = rest:match("^(.-)%s*|") or rest
            role = role:match("^(.-)%s+I%s") or role
            role = trim(role:gsub("%s+%d+%.%d+.*$", ""))
            out[#out + 1] = { nick = nick, role = role }
        end
    end
    return out
end

function AD.save()
    pcall(function()
        local f = assert(io.open(ldDir() .. "/FilippHelper_admins.txt", "wb"))
        for _, a in ipairs(AD.list) do f:write(a.nick, "|", a.role, "\r\n") end
        f:close()
    end)
end

function AD.saveCfg()
    pcall(function()
        local f = assert(io.open(ldDir() .. "/FilippHelper_adm_cfg.txt", "wb"))
        f:write("norm=", AD.norm, "\r\nkey=", AD.key, "\r\n")
        f:close()
    end)
end

function AD.load()
    local f = io.open(ldDir() .. "/FilippHelper_admins.txt", "rb")
    if f then
        for line in f:lines() do
            local n, r = line:gsub("\r", ""):match("^([^|]+)|(.*)$")
            if n then AD.list[#AD.list + 1] = { nick = n, role = r } end
        end
        f:close()
    end
    f = io.open(ldDir() .. "/FilippHelper_adm_cfg.txt", "rb")
    if f then
        for line in f:lines() do
            line = line:gsub("\r", "")
            local k, v = line:match("^(%a+)=(.*)$")
            if k == "norm" and tonumber(v) then AD.norm = math.min(100000, tonumber(v)) end
            if k == "key" then AD.key = v end
        end
        f:close()
    end
end
pcall(AD.load)

function AD.add(text)
    local added, upd = 0, 0
    for _, p in ipairs(AD.parse(text)) do
        local found
        for _, a in ipairs(AD.list) do
            if a.nick:lower() == p.nick:lower() then found = a break end
        end
        if found then
            if p.role ~= "" and found.role ~= p.role then found.role = p.role upd = upd + 1 end
        else
            AD.list[#AD.list + 1] = p
            added = added + 1
        end
    end
    if added + upd > 0 then AD.save() end
    return added, upd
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
    if not (body:lower():find(nl, 1, true) or ttl:lower():find(nl, 1, true) or lowAny(ttl):find("ÑÑ‚Ð°Ñ‚", 1, true)) then return false end
    body = body:gsub("{%x%x%x%x%x%x}", ""):gsub("\r", "")
    for line in (body .. "\n"):gmatch("(.-)\n") do
        line = trim(line:gsub("\t", " "))
        if line ~= "" and #cap.lines < 80 then cap.lines[#cap.lines + 1] = line end
    end
    cap.dialog = true
    cap.last = os.clock()
    lua_thread.create(function()
        wait(200)
        pcall(sampSendDialogResponse, id, 0, 0, "")
    end)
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
            local h, m = tail:match("(%d+)%s*Ñ‡%D-(%d+)%s*Ð¼")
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
    pcall(function()
        local f = assert(io.open(ldDir() .. "/FilippHelper_getoffstats_raw.txt", "wb"))
        for _, a in ipairs(AD.list) do
            local r = AD.res[a.nick:lower()]
            if r then
                f:write("=== ", a.nick, " ===\r\n")
                if #r.lines == 0 then f:write("(Ð¾Ñ‚Ð²ÐµÑ‚Ð° Ð½Ðµ Ð±Ñ‹Ð»Ð¾)\r\n") end
                for _, ln in ipairs(r.lines) do f:write(ln, "\r\n") end
            end
        end
        f:close()
    end)
end

function AD.run(nicks)
    if AD.busy then return end
    if #nicks == 0 then AD.status = "Ð¡Ð¿Ð¸ÑÐ¾Ðº Ð°Ð´Ð¼Ð¸Ð½Ð¾Ð² Ð¿ÑƒÑÑ‚." return end
    local queue = {}
    for i, a in ipairs(nicks) do queue[i] = a end
    AD.busy = true
    lua_thread.create(function()
        local ok, err = pcall(function()
            for i, a in ipairs(queue) do
                AD.status = string.format("ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ° %d/%d: %s", i, #queue, a.nick)
                local cap = { lines = {}, last = nil, dialog = false }
                AD.cap, AD.expect = cap, a.nick
                safeSend("/getoffstats " .. a.nick)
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
            AD.status = "ÐžÑˆÐ¸Ð±ÐºÐ°, ÑÐ¼Ð¾Ñ‚Ñ€Ð¸Ñ‚Ðµ moonloader.log"
        else
            local got = 0
            for _, a in ipairs(queue) do
                local r = AD.res[a.nick:lower()]
                if r and r.value then got = got + 1 end
            end
            AD.status = string.format("ÐŸÑ€Ð¾Ð²ÐµÑ€ÐµÐ½Ð¾: %d, Ð½Ð¾Ñ€Ð¼Ð° Ð½Ð°Ð¹Ð´ÐµÐ½Ð° Ñƒ %d", #queue, got)
            pcall(AD.saveRaw)
            fmsg("{66FF66}" .. AD.status .. ". {A9A9A9}ÐžÐºÐ½Ð¾: {FFFF00}/admnorm")
        end
    end)
end

function AD.report()
    local lines = { "ÐÐ¾Ñ€Ð¼Ð° Ð°Ð´Ð¼Ð¸Ð½Ð¾Ð² (" .. AD.key .. " >= " .. AD.norm .. ")" }
    for _, a in ipairs(AD.list) do
        local r = AD.res[a.nick:lower()]
        local st
        if r and r.value then st = r.value .. " | " .. (r.value >= AD.norm and "Ð’Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½Ð¾" or "ÐÐµ Ð²Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½Ð¾")
        else st = "Ð½ÐµÑ‚ Ð´Ð°Ð½Ð½Ñ‹Ñ…" end
        lines[#lines + 1] = a.nick .. " | " .. a.role .. " | " .. st
    end
    return table.concat(lines, "\n")
end

function AD.saveReport()
    local path = ldDir() .. "/FilippHelper_adm_norm.txt"
    local ok = pcall(function()
        local f = assert(io.open(path, "wb"))
        f:write((AD.report():gsub("\n", "\r\n")))
        f:close()
    end)
    return ok and path or nil
end

local NR_TAG = { ghetto = "#ghetto", mafia = "#mafia", gov = "#goss" }

local function nrHM(min)
    return string.format("%dÑ‡ %dÐ¼Ð¸Ð½", math.floor(min / 60), min % 60)
end

function AD.cat(role)
    local low = lowAny(role)
    if low:find("ÐºÑƒÑ€Ð°Ñ‚Ð¾Ñ€", 1, true) then return nil end
    if low:find("goss", 1, true) or low:find("gov", 1, true) or low:find("Ð³Ð¾ÑÑ", 1, true) then return "gov" end
    if low:find("mafia", 1, true) or low:find("Ð¼Ð°Ñ„Ð¸", 1, true) then return "mafia" end
    if low:find("ghetto", 1, true) or low:find("Ð³ÐµÑ‚Ñ‚Ð¾", 1, true) then return "ghetto" end
    return nil
end

function LD.struct(scope)
    local out = {}
    for _, cat in ipairs { "ghetto", "mafia", "gov" } do
        if scope == "all" or scope == cat then
            out[#out + 1] = NR_TAG[cat]
            out[#out + 1] = ""
            out[#out + 1] = "Ð¡Ð»ÐµÐ´ÑÑ‰Ð¸Ðµ :"
            local n = 0
            for _, a in ipairs(AD.list) do
                if AD.cat(a.role) == cat then
                    n = n + 1
                    local r = AD.res[a.nick:lower()]
                    out[#out + 1] = string.format("%d. %s | %s | %s", n, a.nick, a.role, (r and r.value) and nrHM(r.value) or "Ð½ÐµÑ‚ Ð´Ð°Ð½Ð½Ñ‹Ñ…")
                end
            end
            if n == 0 then out[#out + 1] = "Ð¾Ñ‚ÑÑƒÑ‚ÑÑ‚Ð²ÑƒÑŽÑ‚" end
            out[#out + 1] = ""
            out[#out + 1] = "Ð›Ð¸Ð´ÐµÑ€Ñ‹ :"
            local m = 0
            for _, r in ipairs(LD.rows) do
                if r.cat == cat then
                    m = m + 1
                    out[#out + 1] = string.format("%s | %s | %s", r.nick, r.fr, nrHM(r.min or 0))
                end
            end
            if m == 0 then out[#out + 1] = "Ð¾Ñ‚ÑÑƒÑ‚ÑÑ‚Ð²ÑƒÑŽÑ‚" end
            out[#out + 1] = ""
        end
    end
    return table.concat(out, "\n")
end

function LD.updateAll()
    lua_thread.create(function()
        LD.refresh()
        local t0 = os.clock()
        while LD.busy and os.clock() - t0 < 25 do wait(200) end
        wait(2500)
        AD.run(AD.list)
    end)
end

local NR_EMO = { R = "\240\159\141\146", L = "\240\159\140\153", G = "\240\159\148\174", P = "\240\159\147\140" }

local function nrOut(s)
    return (toUi(s):gsub("<<(%a)>>", NR_EMO))
end

function AD.rank(role)
    local low = " " .. lowAny(role) .. " "
    if low:find("ÐºÑƒÑ€Ð°Ñ‚Ð¾Ñ€", 1, true) and (low:find("ÑÐµÑ€Ð²ÐµÑ€", 1, true) or low:find(" ÐºÑ ", 1, true)) or (low:find(" ÐºÑ ", 1, true) and low:find("Ð·Ð°Ð¼", 1, true)) then
        if low:find("Ð·Ð°Ð¼", 1, true) then return "R", 2, "Ð—Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ ÐšÑƒÑ€Ð°Ñ‚Ð¾Ñ€Ð° Ð¡ÐµÑ€Ð²ÐµÑ€Ð°" end
        return "R", 1, "ÐšÑƒÑ€Ð°Ñ‚Ð¾Ñ€ Ð¡ÐµÑ€Ð²ÐµÑ€"
    end
    if low:find(" Ð·Ð³Ð° ", 1, true) or (low:find("Ð³Ð»Ð°Ð²Ð½", 1, true) and low:find("Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ‚Ð¾Ñ€", 1, true) and low:find("Ð·Ð°Ð¼", 1, true)) then
        return "L", 2, "Ð—Ð°Ð¼ÐµÑÑ‚Ð¸Ñ‚ÐµÐ»ÑŒ Ð“Ð»Ð°Ð²Ð½Ð¾Ð³Ð¾ ÐÐ´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ‚Ð¾Ñ€Ð°"
    end
    if low:find(" Ð³Ð° ", 1, true) or (low:find("Ð³Ð»Ð°Ð²Ð½", 1, true) and low:find("Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ‚Ð¾Ñ€", 1, true)) then
        return "L", 1, "Ð“Ð»Ð°Ð²Ð½Ñ‹Ð¹ ÐÐ´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ‚Ð¾Ñ€"
    end
    if low:find(" gs ", 1, true) or low:find(" Ð³Ñ ", 1, true) then
        local c = AD.cat(role)
        if c == "ghetto" then return "G", 1, "Ð“Ð»Ð°Ð²Ð½Ñ‹Ð¹ Ð¡Ð»ÐµÐ´ÑÑ‰Ð¸Ð¹ Ð·Ð° ÐÐµÐ»ÐµÐ³Ð°Ð»ÑŒÐ½Ñ‹Ð¼Ð¸ Ð“Ñ€ÑƒÐ¿Ð¿Ð¸Ñ€Ð¾Ð²ÐºÐ°Ð¼Ð¸" end
        if c == "gov" then return "G", 2, "Ð“Ð»Ð°Ð²Ð½Ñ‹Ð¹ Ð¡Ð»ÐµÐ´ÑÑ‰Ð¸Ð¹ Ð·Ð° Ð“Ð¾ÑÑƒÐ´Ð°Ñ€ÑÑ‚Ð²ÐµÐ½Ð½Ñ‹Ð¼Ð¸ Ð¡Ñ‚Ñ€ÑƒÐºÑ‚ÑƒÑ€Ð°Ð¼Ð¸" end
        if c == "mafia" then return "G", 3, "Ð“Ð»Ð°Ð²Ð½Ñ‹Ð¹ Ð¡Ð»ÐµÐ´ÑÑ‰Ð¸Ð¹ Ð·Ð° ÐŸÑ€ÐµÑÑ‚ÑƒÐ¿Ð½Ñ‹Ð¼Ð¸ Ð“Ñ€ÑƒÐ¿Ð¿Ð¸Ñ€Ð¾Ð²ÐºÐ°Ð¼Ð¸" end
    end
    return nil
end

function LD.lead()
    local date = os.date("%d.%m")
    local out = { "Ð½Ð¾Ñ€Ð¼Ð° " .. date, "" }
    for _, g in ipairs { { "R", "ÐšÐ ÐÐ¡ÐÐÐ¯ ÐÐ”ÐœÐ˜ÐÐ˜Ð¡Ð¢Ð ÐÐ¦Ð˜Ð¯" }, { "L", "Ð’Ð•Ð”Ð£Ð©ÐÐ¯ ÐÐ”ÐœÐ˜ÐÐ˜Ð¡Ð¢Ð ÐÐ¦Ð˜Ð¯" }, { "G", "Ð“Ð›ÐÐ’ÐÐ«Ð• Ð¡Ð›Ð•Ð”Ð¯Ð©Ð˜Ð•" } } do
        local items = {}
        for i, a in ipairs(AD.list) do
            local k, ord, ttl = AD.rank(a.role)
            if k == g[1] then
                local r = AD.res[a.nick:lower()]
                local t = (r and r.value) and string.format("%dÑ‡ %dÐ¼", math.floor(r.value / 60), r.value % 60) or "Ð½ÐµÑ‚ Ð´Ð°Ð½Ð½Ñ‹Ñ…"
                items[#items + 1] = { ord = ord, i = i, line = string.format("<<%s>> %s â€” %s â€” %s", k, ttl, a.nick, t) }
            end
        end
        table.sort(items, function(x, y) if x.ord ~= y.ord then return x.ord < y.ord end return x.i < y.i end)
        out[#out + 1] = "<<P>> " .. g[2] .. ":"
        out[#out + 1] = ""
        if #items == 0 then out[#out + 1] = "Ð¾Ñ‚ÑÑƒÑ‚ÑÑ‚Ð²ÑƒÑŽÑ‚" out[#out + 1] = "" end
        for _, it in ipairs(items) do out[#out + 1] = it.line out[#out + 1] = "" end
        out[#out + 1] = "#Ð½Ð¾Ñ€Ð¼Ð° " .. date
        out[#out + 1] = ""
    end
    return table.concat(out, "\n")
end

local function setupGui()
    if not GUI_ENCODING_OK then return nil end
    local okI, imgui = pcall(require, 'mimgui')
    if not okI or type(imgui) ~= "table" then return nil end
    local okF, ffi = pcall(require, 'ffi')
    if not okF then return nil end

    local sw, sh = 1280, 720
    pcall(function() sw, sh = getScreenResolution() end)
    local fs = math.max(14, math.min(26, math.floor(math.min(sh / 55, sw / 29))))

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
    if not fontPath then return nil end

    local G = { show = imgui.new.bool(false), page = 12, navOpen = false, errors = 0, disabled = false, initFailed = false, fs = fs }
    local ACC = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1)
    local YEL = imgui.ImVec4(1, 0.85, 0.35, 1)
    local GRAY = imgui.ImVec4(0.62, 0.65, 0.70, 1)
    local GREEN = imgui.ImVec4(0.40, 0.85, 0.50, 1)
    local RED = imgui.ImVec4(0.95, 0.40, 0.40, 1)
    local V2 = imgui.ImVec2

    local function buf(n) return imgui.new.char[n]() end
    local B = {
        gwWord = buf(64), gwPrize = buf(96), reply = buf(512), evId = buf(12),
        bindName = buf(24), bindText = buf(256), noteTitle = buf(48), noteText = buf(256), tpl = buf(160), claim = buf(64), evPrize = buf(96), chkWord = buf(24), chkSecs = buf(8), search = buf(48),
        aiUrl = buf(200), aiKey = buf(200), aiModel = buf(64), aiPrompt = buf(700),
    }
    local accBuf = imgui.new.float[3](cfg.accent[1], cfg.accent[2], cfg.accent[3])
    local bgBuf = imgui.new.float[3](cfg.bg[1], cfg.bg[2], cfg.bg[3])
    local alphaBuf = imgui.new.float(cfg.alpha)
    local autoBuf = imgui.new.bool(cfg.automp)
    local liteBuf = imgui.new.bool(cfg.lite)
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
    local sel = { report = 0, fraction = 0, bind = "", note = 0, roles = {} }

    local ucache = {}
    local function U(s)
        local c = ucache[s]
        if not c then c = toUi(s) ucache[s] = c end
        return c
    end
    local function EU(s) return (toUi(tostring(s)):gsub("%%", "%%%%")) end

    local function bigText(s, color)
        local pushed = G.big and pcall(imgui.PushFont, G.big)
        imgui.TextColored(color or ACC, U(s))
        if pushed then imgui.PopFont() end
    end
    local function title(s, sub)
        imgui.Spacing()
        bigText(s, ACC)
        if sub then imgui.TextColored(GRAY, U(sub)) end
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

    local function hint(s) return imgui.TextColored(GRAY, U(s)) end
    local pages = {}

    pages[1] = { "ÐšÐ¾Ð¼Ð°Ð½Ð´Ñ‹", function()
        title("Ð’ÑÐµ ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹")
        imgui.Text(U("ÐŸÐ¾Ð¸ÑÐº")) imgui.SameLine()
        imgui.PushItemWidth(fs * 16) imgui.InputText("##cmdsearch", B.search, 40) imgui.PopItemWidth()
        local q = lower1251(trim(getBuf(B.search)))
        local head
        for _, r in ipairs(MENU_ROWS) do
            if r[1] == "#" then
                head = r[2]
                if q == "" then imgui.Spacing() imgui.TextColored(ACC, U(r[2])) head = nil end
            elseif q == "" or lower1251(r[1]):find(q, 1, true) or lower1251(r[2]):find(q, 1, true) then
                if head then imgui.Spacing() imgui.TextColored(ACC, U(head)) head = nil end
                imgui.TextColored(YEL, U(r[1])) imgui.SameLine(fs * 15) imgui.TextWrapped(U(r[2]))
            end
        end
    end }

    pages[2] = { "Ð Ð°Ð·Ð´Ð°Ñ‡Ð¸", function()
        title("Ð Ð°Ð·Ð´Ð°Ñ‡Ð° Ð¿Ñ€Ð¸Ð·Ð¾Ð²")
        imgui.Text(U("ÐšÐ¾Ð´Ð¾Ð²Ð¾Ðµ ÑÐ»Ð¾Ð²Ð¾")) imgui.PushItemWidth(-1) imgui.InputText("##gwword", B.gwWord, 64) imgui.PopItemWidth()
        imgui.Text(U("ÐŸÑ€Ð¸Ð·")) imgui.PushItemWidth(-1) imgui.InputText("##gwprize", B.gwPrize, 96) imgui.PopItemWidth()
        hint("Ð¤Ð¾Ñ€Ð¼Ð°Ñ‚ Ð¿Ñ€Ð¸Ð·Ð°: Ñ‚Ð¸Ð¿ Ð¸ Ñ‡Ð¸ÑÐ»Ð¾. ÐÐ°Ð¿Ñ€Ð¸Ð¼ÐµÑ€: Ð±Ð°Ð½Ðº 500000, Ð»Ð²Ð» 3, #9 15 (Ð½Ð¾Ð¼ÐµÑ€ ÑÑ‚Ð°Ñ‚Ñ‹).")
        imgui.Spacing()
        local function start(isLast)
            local w, p = getBuf(B.gwWord), getBuf(B.gwPrize)
            post(function() gwStart(w .. " | " .. p, isLast) end)
        end
        if imgui.Button(U("Ð¡Ñ‚Ð°Ñ€Ñ‚"), V2(fs * 7, fs * 2)) then start(false) end
        imgui.SameLine()
        if imgui.Button(U("Ð¤Ð¸Ð½Ð°Ð»ÑŒÐ½Ñ‹Ð¹ Ñ€Ð°ÑƒÐ½Ð´"), V2(fs * 10, fs * 2)) then start(true) end
        imgui.SameLine()
        if imgui.Button(U("Ð¡Ñ‚Ð¾Ð¿"), V2(fs * 6, fs * 2)) then post(function() gw.active = false gw.last = false fmsg("Ð Ð°Ð·Ð´Ð°Ñ‡Ð° Ð¾Ñ‚Ð¼ÐµÐ½ÐµÐ½Ð°.") end) end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        if gw.active then
            imgui.TextColored(GREEN, U("Ð˜Ð´Ñ‘Ñ‚ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ð°"))
            imgui.Text(U("Ð¡Ð»Ð¾Ð²Ð¾: " .. gw.word))
            imgui.Text(U("ÐŸÑ€Ð¸Ð·: " .. gw.prize))
            if not gw.stat then imgui.TextColored(RED, U("Ð¢Ð¸Ð¿ Ð¿Ñ€Ð¸Ð·Ð° Ð½Ðµ Ñ€Ð°ÑÐ¿Ð¾Ð·Ð½Ð°Ð½ - Ð²Ñ‹Ð´Ð°Ð²Ð°Ñ‚ÑŒ Ð²Ñ€ÑƒÑ‡Ð½ÑƒÑŽ.")) end
        else
            imgui.TextColored(GRAY, U("Ð Ð°Ð·Ð´Ð°Ñ‡Ð° Ð½Ðµ Ð·Ð°Ð¿ÑƒÑ‰ÐµÐ½Ð°."))
        end
    end }

    pages[3] = { "Ð ÐµÐ¿Ð¾Ñ€Ñ‚Ñ‹", function()
        title("ÐŸÐ¾ÑÐ»ÐµÐ´Ð½Ð¸Ðµ Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚Ñ‹")
        if #reports == 0 then
            hint("Ð ÐµÐ¿Ð¾Ñ€Ñ‚Ð¾Ð² Ð¿Ð¾ÐºÐ° Ð½ÐµÑ‚.")
        else
            imgui.BeginChild("##replist", V2(0, fs * 9), true)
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
                imgui.PushItemWidth(-1) imgui.InputTextWithHint("##reply", U("ÐžÑ‚Ð²ÐµÑ‚ Ð¸Ð³Ñ€Ð¾ÐºÑƒ (ÑƒÐ¹Ð´Ñ‘Ñ‚ Ñ‡ÐµÑ€ÐµÐ· /pm)"), B.reply, 512) imgui.PopItemWidth()
                if imgui.Button(U("ÐžÑ‚Ð²ÐµÑ‚Ð¸Ñ‚ÑŒ"), V2(fs * 8, fs * 2)) then
                    local text, id = getBuf(B.reply), r.id
                    post(function() if replyTo(id, text) then clearBuf(B.reply) end end)
                end
                imgui.SameLine()
                if imgui.Button(U("ÐŸÑ€Ð¸Ð½ÑÑ‚ÑŒ Ð² /a"), V2(fs * 9, fs * 2)) then
                    local id = r.id
                    post(function() cmdAr(id) end)
                end
                imgui.SameLine()
                if primary("Ð˜Ð˜ Ð¾Ñ‚Ð²ÐµÑ‚##aibtn", V2(fs * 8, fs * 2)) then
                    local rr = r
                    post(function() AI.suggest(rr, function() end) end)
                end
                if AI.status ~= "" then imgui.TextColored(GRAY, toUi(AI.status)) end
            else hint("Ð’Ñ‹Ð±ÐµÑ€Ð¸Ñ‚Ðµ Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚ Ð¸Ð· ÑÐ¿Ð¸ÑÐºÐ°.") end
        end
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, U("Ð¨Ð°Ð±Ð»Ð¾Ð½Ñ‹ Ð¾Ñ‚Ð²ÐµÑ‚Ð¾Ð² (Ð½Ð°Ð¶Ð¼Ð¸Ñ‚Ðµ - Ñ‚ÐµÐºÑÑ‚ Ð¿Ð¾Ð¿Ð°Ð´Ñ‘Ñ‚ Ð² Ð¿Ð¾Ð»Ðµ Ð¾Ñ‚Ð²ÐµÑ‚Ð°)"))
        for i, t in ipairs(templates) do
            if imgui.SmallButton(U("x") .. "##td" .. i) then
                local idx = i
                post(function() table.remove(templates, idx) saveTemplates() end)
            end
            imgui.SameLine()
            if imgui.Selectable(toUi(t) .. "##tp" .. i, false) then ffi.copy(B.reply, toUi(t):sub(1, 500)) end
        end
        imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##tplnew", U("Ð½Ð¾Ð²Ñ‹Ð¹ ÑˆÐ°Ð±Ð»Ð¾Ð½"), B.tpl, 160) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("Ð”Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ ÑˆÐ°Ð±Ð»Ð¾Ð½"), V2(fs * 8, 0)) then
            local text = getBuf(B.tpl)
            post(function()
                local ok, msg = tplAdd(text)
                fmsg(msg)
                if ok then clearBuf(B.tpl) end
            end)
        end
    end }

    pages[4] = { "ÐœÐµÑ€Ð¾Ð¿Ñ€Ð¸ÑÑ‚Ð¸Ñ", function()
        title("ÐÐ½Ð¾Ð½ÑÑ‹ ÐœÐŸ Ð² /aad")
        imgui.Text(U("ID Ð²ÐµÐ´ÑƒÑ‰ÐµÐ³Ð¾ (Ð´Ð»Ñ Â«Ð”Ð¾Ð³Ð¾Ð½Ð¸ Ð˜Ð½Ñ„ÐµÑ€Ð½ÑƒÑÂ»)")) imgui.SameLine()
        imgui.PushItemWidth(fs * 5) imgui.InputText("##evid", B.evId, 12) imgui.PopItemWidth()
        imgui.Text(U("ÐŸÑ€Ð¸Ð· (Ð½ÐµÐ¾Ð±ÑÐ·Ð°Ñ‚ÐµÐ»ÑŒÐ½Ð¾)")) imgui.SameLine()
        imgui.PushItemWidth(fs * 14) imgui.InputText("##evprize", B.evPrize, 90) imgui.PopItemWidth()
        imgui.Spacing()
        for i, e in ipairs(EVENTS) do
            if imgui.Button(U(e[2]) .. "##e" .. i, V2(fs * 11, fs * 2)) then
                local key, arg = e, (getBuf(B.evId) .. " " .. getBuf(B.evPrize))
                post(function() announceEvent(key, arg) end)
            end
            if i % 3 ~= 0 then imgui.SameLine() end
        end
    end }

    pages[10] = { "Ð¢Ñ€Ð°Ð½ÑÐ¿Ð¾Ñ€Ñ‚", function()
        title("Ð¢Ñ€Ð°Ð½ÑÐ¿Ð¾Ñ€Ñ‚ ÑÐµÑ€Ð²ÐµÑ€Ð°")
        local bw = V2(fs * 14, fs * 2)
        if imgui.Button(U("Ð—Ð°ÑÐ¿Ð°Ð²Ð½Ð¸Ñ‚ÑŒ ÐºÐ°Ñ€Ñ‹ ÑÐµÑ€Ð²ÐµÑ€Ð°") .. "##cs", bw) then post(function() carsDo("spawn") end) end
        imgui.SameLine()
        if imgui.Button(U("Ð£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ Ð°Ð´Ð¼Ð¸Ð½-ÐºÐ°Ñ€Ñ‹") .. "##cd", bw) then post(function() carsDo("dv") end) end
        if imgui.Button(U("Ð£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ + Ð·Ð°ÑÐ¿Ð°Ð²Ð½Ð¸Ñ‚ÑŒ") .. "##cds", bw) then post(function() carsDo("dvs") end) end
        imgui.SameLine()
        if imgui.Button(U("Ð—Ð°Ð¿Ñ€Ð°Ð²Ð¸Ñ‚ÑŒ ÐºÐ°Ñ€Ñ‹") .. "##cf", bw) then post(function() carsDo("fuel") end) end
        imgui.Spacing()
        imgui.Spacing()
        hint("Ð£Ð´Ð°Ð»ÐµÐ½Ð¸Ðµ Ð°Ð´Ð¼Ð¸Ð½-ÐºÐ°Ñ€Ð¾Ð²: ÑÐ½Ð°Ñ‡Ð°Ð»Ð° Ð¿Ñ€ÐµÐ´ÑƒÐ¿Ñ€ÐµÐ¶Ð´ÐµÐ½Ð¸Ðµ Ð² /a, Ñ‡ÐµÑ€ÐµÐ· 15 ÑÐµÐºÑƒÐ½Ð´ /dvall.")
        if imgui.Button(U("ÐžÑ‚Ð¼ÐµÐ½Ð¸Ñ‚ÑŒ ÑƒÐ´Ð°Ð»ÐµÐ½Ð¸Ðµ") .. "##cvs", bw) then post(function() pcall(sampProcessChatInput, "/vrstop") end) end
    end }

    local function selNames()
        local names = {}
        for i, r in ipairs(ROLES) do if sel.roles[i] then names[#names + 1] = r[3] end end
        return names
    end

    pages[12] = { "\208\147\208\187\208\176\208\178\208\189\208\176\209\143", function()
        title("\208\160\208\176\208\177\208\190\209\135\208\184\208\185\032\209\129\209\130\208\190\208\187", "\208\161\208\178\208\190\208\180\208\186\208\176\032\209\129\208\190\209\129\209\130\208\190\209\143\208\189\208\184\209\143\032\208\184\032\208\177\209\139\209\129\209\130\209\128\209\139\208\185\032\208\180\208\190\209\129\209\130\209\131\208\191\032\208\186\032\209\132\209\131\208\189\208\186\209\134\208\184\209\143\208\188")
        local active = CHK and CHK.active
        local cardW = math.max(fs * 8, math.min(fs * 18, (sw - fs * 8) / 2))
        local function metric(id, label, value, color)
            imgui.BeginChild("##metric" .. id, V2(cardW, fs * 4.8), true)
            hint(label)
            bigText(value, color or ACC)
            imgui.EndChild()
        end
        metric(1, "\208\160\208\149\208\159\208\158\208\160\208\162\208\171\032\208\146\032\208\161\208\159\208\152\208\161\208\154\208\149", tostring(#reports), ACC) imgui.SameLine()
        metric(2, "\208\144\208\146\208\162\208\158\032\047\109\112", cfg.automp and "\208\146\208\154\208\155\208\174\208\167\208\149\208\157\208\158" or "\208\146\208\171\208\154\208\155\208\174\208\167\208\149\208\157\208\158", cfg.automp and GREEN or GRAY)
        metric(3, "\208\159\208\160\208\158\208\146\208\149\208\160\208\154\208\144\032\208\144\208\154\208\162\208\152\208\146\208\157\208\158\208\161\208\162\208\152", active and ("\208\152\208\148\208\129\208\162\058\032" .. #CHK.list) or "\208\157\208\149\032\208\144\208\154\208\162\208\152\208\146\208\157\208\144", active and GREEN or GRAY) imgui.SameLine()
        metric(4, "\208\159\208\158\208\161\208\155\208\149\208\148\208\157\208\152\208\153\032\073\068\032\208\152\208\151\032\047\114\101", tostring(watchedId or "-"), YEL)

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, U("\208\145\208\171\208\161\208\162\208\160\208\171\208\153\032\208\148\208\158\208\161\208\162\208\163\208\159"))
        local actionW = cardW
        local function jump(id, label, page, primaryAction)
            local clicked
            if primaryAction then clicked = primary(label .. "##home" .. id, V2(actionW, fs * 2.4))
            else clicked = imgui.Button(U(label) .. "##home" .. id, V2(actionW, fs * 2.4)) end
            if clicked then G.page = page end
        end
        jump(1, "\208\159\209\128\208\190\208\178\208\181\209\128\208\186\208\176\032\208\176\208\186\209\130\208\184\208\178\208\189\208\190\209\129\209\130\208\184", 13, true) imgui.SameLine()
        jump(2, "\208\158\209\130\208\186\209\128\209\139\209\130\209\140\032\209\128\208\181\208\191\208\190\209\128\209\130\209\139", 3, false)
        jump(3, "\208\158\209\130\208\186\209\128\209\139\209\130\209\140\032\209\128\208\176\208\183\208\180\208\176\209\135\208\184", 2, false) imgui.SameLine()
        jump(4, "\208\156\208\181\209\128\208\190\208\191\209\128\208\184\209\143\209\130\208\184\209\143", 4, false)
        jump(5, "\208\162\209\128\208\176\208\189\209\129\208\191\208\190\209\128\209\130", 10, false) imgui.SameLine()
        if imgui.Button(U("\208\157\208\176\209\129\209\130\209\128\208\190\208\185\208\186\208\184") .. "##homeSettings", V2(actionW, fs * 2.4)) then G.page = 8 end

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, U("\208\148\208\149\208\153\208\161\208\162\208\146\208\152\208\175"))
        local function action(id, label, fn)
            if imgui.Button(U(label) .. "##homeAction" .. id, V2(actionW, fs * 2.4)) then post(fn) end
        end
        action(1, "\208\157\208\176\208\182\208\176\209\130\209\140\032\047\109\112", function() armAutoMp(true) end) imgui.SameLine()
        action(2, "\208\159\209\128\208\176\208\178\208\184\208\187\208\176\032\208\187\208\184\208\180\208\181\209\128\208\176\208\188", function() INFO.rules() end)
        action(3, "\208\152\208\189\209\132\208\190\209\128\208\188\208\176\209\134\208\184\209\143\032\208\184\208\179\209\128\208\190\208\186\208\176\208\188", function() INFO.inf() end)
        imgui.Spacing()
        hint("\208\146\209\129\208\181\032\208\186\208\190\208\188\208\176\208\189\208\180\209\139\032\208\184\032\208\191\208\190\208\184\209\129\208\186\032\208\191\208\190\032\208\189\208\184\208\188\032\208\189\208\176\209\133\208\190\208\180\209\143\209\130\209\129\209\143\032\208\178\032\209\128\208\176\208\183\208\180\208\181\208\187\208\181\032\194\171\208\154\208\190\208\188\208\176\208\189\208\180\209\139\194\187\046")
    end }

    pages[13] = { "ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ°", function()
        title("ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð°ÐºÑ‚Ð¸Ð²Ð½Ð¾ÑÑ‚Ð¸")
        hint("Ð’Ñ‹Ð±ÐµÑ€Ð¸Ñ‚Ðµ Ð´Ð¾Ð»Ð¶Ð½Ð¾ÑÑ‚Ð¸ Ð¸Ð»Ð¸ Ð½Ð°Ð±Ð¾Ñ€. Ð•ÑÐ»Ð¸ Ð½Ð¸ÐºÐ¾Ð³Ð¾ Ð½Ðµ Ð²Ñ‹Ð±Ñ€Ð°Ñ‚ÑŒ - Ð¾Ð±Ñ‰Ð°Ñ Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ°.")
        for i, p in ipairs(CHK_PRESETS) do
            if imgui.Button(U(p[1]) .. "##pre" .. i, V2(fs * 9, fs * 1.8)) then
                sel.roles = {}
                for _, k in ipairs(p[2]) do
                    for ri, r in ipairs(ROLES) do if r[1] == k then sel.roles[ri] = true end end
                end
            end
            imgui.SameLine()
        end
        if imgui.Button(U("Ð¡Ð±Ñ€Ð¾ÑÐ¸Ñ‚ÑŒ") .. "##prer", V2(fs * 7, fs * 1.8)) then sel.roles = {} end
        imgui.Spacing()
        local function roleBtn(i)
            if imgui.Selectable(U(ROLES[i][2]) .. "##crole" .. i, sel.roles[i] == true, 0, V2(fs * 6, fs * 1.4)) then sel.roles[i] = not sel.roles[i] end
        end
        imgui.TextColored(ACC, U("Ð ÑƒÐºÐ¾Ð²Ð¾Ð´ÑÑ‰Ð¸Ðµ"))
        for i = 1, 7 do
            roleBtn(i)
            if i ~= 4 and i < 7 then imgui.SameLine() end
        end
        imgui.Spacing() imgui.TextColored(ACC, U("Ð¡Ð»ÐµÐ´ÑÑ‰Ð¸Ðµ (Ð“Ð¡, Ð—Ð“Ð¡, ÐŸÐ“Ð¡ Ð¿Ð¾ ÑÑ‚Ñ€ÑƒÐºÑ‚ÑƒÑ€Ð°Ð¼)"))
        for i = 8, #ROLES do
            roleBtn(i)
            if (i - 7) % 3 ~= 0 and i < #ROLES then imgui.SameLine() end
        end
        imgui.Spacing()
        imgui.Text(U("ÐžÑ‚Ð²ÐµÑ‚")) imgui.SameLine()
        imgui.PushItemWidth(fs * 6) imgui.InputText("##chkword", B.chkWord, 20) imgui.PopItemWidth()
        imgui.SameLine() imgui.Text(U("Ð¡ÐµÐºÑƒÐ½Ð´")) imgui.SameLine()
        imgui.PushItemWidth(fs * 4) imgui.InputText("##chksecs", B.chkSecs, 6) imgui.PopItemWidth()
        imgui.SameLine() hint("(0 - Ð±ÐµÐ· Ñ‚Ð°Ð¹Ð¼ÐµÑ€Ð°)")
        local word = trim(getBuf(B.chkWord))
        local secs = tonumber(getBuf(B.chkSecs)) or 0
        imgui.Spacing()
        imgui.TextColored(YEL, U("Ð§Ñ‚Ð¾ ÑƒÐ¹Ð´Ñ‘Ñ‚ Ð² /a:"))
        local lines = chkLines(selNames(), word, secs)
        for _, l in ipairs(lines) do imgui.TextWrapped(U(l)) end
        imgui.Spacing()
        local bw = V2(fs * 11, fs * 2.2)
        if primary("ÐÐ°Ñ‡Ð°Ñ‚ÑŒ Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÑƒ##chkgo", bw) then
            local names = selNames()
            post(function() sayA1(names, { word = word, seconds = secs }) end)
        end
        imgui.SameLine()
        if imgui.Button(U("Ð—Ð°Ð²ÐµÑ€ÑˆÐ¸Ñ‚ÑŒ Ð¸ Ð¾Ð±ÑŠÑÐ²Ð¸Ñ‚ÑŒ") .. "##chkfin", bw) then post(function() chkEnd(true) end) end
        imgui.SameLine()
        if imgui.Button(U("Ð˜Ñ‚Ð¾Ð³ Ð¾ÐºÐ½Ð¾Ð¼") .. "##chkres", bw) then post(chkShow) end
        imgui.Spacing()
        if CHK.active then imgui.TextColored(GREEN, U("Ð˜Ð´Ñ‘Ñ‚ Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ°. ÐžÑ‚Ð¼ÐµÑ‚Ð¸Ð»Ð¸ÑÑŒ: " .. #CHK.list))
        else imgui.TextColored(GRAY, U("ÐŸÑ€Ð¾Ð²ÐµÑ€ÐºÐ° Ð½Ðµ Ð¸Ð´Ñ‘Ñ‚. ÐŸÐ¾ÑÐ»ÐµÐ´Ð½Ð¸Ð¹ Ñ€ÐµÐ·ÑƒÐ»ÑŒÑ‚Ð°Ñ‚: " .. #CHK.list)) end
        imgui.BeginChild("##chkans", V2(0, fs * 7), true)
        if #CHK.list == 0 then hint("ÐŸÐ¾ÐºÐ° Ð½Ð¸ÐºÑ‚Ð¾ Ð½Ðµ Ð¾Ñ‚Ð²ÐµÑ‚Ð¸Ð».") end
        for i, e in ipairs(CHK.list) do
            imgui.Text(U(i .. ". " .. e.name .. (e.id and ("[" .. e.id .. "]") or "")))
            imgui.SameLine(fs * 16) imgui.TextColored(GRAY, U("Ñ‡ÐµÑ€ÐµÐ· " .. e.sec .. " ÑÐµÐº."))
        end
        imgui.EndChild()
    end }

    pages[11] = { "\208\152\208\189\209\132\208\190\209\128\208\188\208\176\209\134\208\184\209\143", function()
        title("\208\152\208\189\209\132\208\190\209\128\208\188\208\176\209\134\208\184\209\143", "\208\158\208\177\209\138\209\143\208\178\208\187\208\181\208\189\208\184\209\143\044\032\208\191\209\128\208\176\208\178\208\184\208\187\208\176\032\208\184\032\208\190\209\130\208\178\208\181\209\130\209\139\032\208\187\208\184\208\180\208\181\209\128\208\176\208\188")
        local bw = V2(fs * 14, fs * 2.2)
        local function action(id, label, fn)
            if imgui.Button(U(label) .. "##info" .. id, bw) then post(fn) end
        end

        imgui.TextColored(ACC, U("\208\158\208\145\208\170\208\175\208\146\208\155\208\149\208\157\208\152\208\175"))
        action(1, "\208\159\209\128\208\176\208\178\208\184\208\187\208\176\032\208\187\208\184\208\180\208\181\209\128\208\176\208\188", function() infoDo("rules") end)
        action(2, "\208\152\208\189\209\132\208\190\209\128\208\188\208\176\209\134\208\184\209\143\032\208\184\208\179\209\128\208\190\208\186\208\176\208\188", function() infoDo("inf") end)
        action(3, "\208\144\208\186\209\134\208\184\209\143\032\208\183\208\176\032\208\190\208\189\208\187\208\176\208\185\208\189", function() infoDo("time") end)
        if imgui.Button(U("\208\146\209\129\209\130\209\131\208\191\208\187\208\181\208\189\208\184\208\181\032\208\186\032\209\128\208\176\208\183\208\180\208\176\209\135\208\181") .. "##info4", bw) then
            post(function() infoDo("intro", getBuf(B.gwPrize)) end)
        end
        hint("\208\159\209\128\208\184\208\183\032\208\180\208\187\209\143\032\208\178\209\129\209\130\209\131\208\191\208\187\208\181\208\189\208\184\209\143\032\208\177\208\181\209\128\209\145\209\130\209\129\209\143\032\208\184\208\183\032\208\191\208\190\208\187\209\143\032\209\128\208\176\208\183\208\180\208\176\209\135\208\184\032\208\189\208\176\032\209\129\209\130\209\128\208\176\208\189\208\184\209\134\208\181\032\194\171\208\160\208\176\208\183\208\180\208\176\209\135\208\184\194\187\046")

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, U("\208\159\208\144\208\156\208\175\208\162\208\154\208\152\032\208\152\032\208\159\208\160\208\144\208\146\208\152\208\155\208\144"))
        action(5, "\208\159\209\128\208\176\208\178\208\184\208\187\208\176\032\208\186\208\176\208\191\209\130\208\190\208\178", function() infoDo("capt") end)
        action(6, "\208\159\209\128\208\176\208\178\208\184\208\187\208\176\032\208\177\208\184\208\183\208\178\208\176\209\128\208\190\208\178", function() infoDo("biz") end)

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, U("\208\146\208\158\208\159\208\160\208\158\208\161\208\171\032\208\155\208\152\208\148\208\149\208\160\208\144\208\156"))
        hint("\208\146\209\139\208\177\208\181\209\128\208\184\209\130\208\181\032\208\189\208\190\208\188\208\181\209\128\032\208\178\208\190\208\191\209\128\208\190\209\129\208\176\046\032\208\158\209\130\208\178\208\181\209\130\032\208\191\208\190\209\143\208\178\208\184\209\130\209\129\209\143\032\209\130\208\190\208\187\209\140\208\186\208\190\032\209\131\032\208\178\208\176\209\129\032\208\178\032\209\135\208\176\209\130\208\181\046")
        for i = 1, #VOPROS do
            if imgui.Button(tostring(i) .. "##infoq" .. i, V2(fs * 3, fs * 2)) then
                local n = i
                post(function() infoDo("q", tostring(n)) end)
            end
            if i % 5 ~= 0 and i < #VOPROS then imgui.SameLine() end
        end
    end }

    pages[5] = { "Ð¤Ñ€Ð°ÐºÑ†Ð¸Ð¸", function()
        title("ÐÐ°Ð±Ð¾Ñ€Ñ‹, Ð¾Ñ‚Ð±Ð¾Ñ€Ñ‹, Ð»Ð¸Ð´ÐµÑ€ÐºÐ¸")
        imgui.BeginChild("##frlist", V2(0, fs * 11), true)
        for i, f in ipairs(FRACTIONS) do
            if imgui.Selectable(U(f[2]) .. "##f" .. i, sel.fraction == i) then sel.fraction = i end
        end
        imgui.EndChild()
        local f = FRACTIONS[sel.fraction]
        imgui.Spacing()
        if not f then hint("Ð’Ñ‹Ð±ÐµÑ€Ð¸Ñ‚Ðµ Ñ„Ñ€Ð°ÐºÑ†Ð¸ÑŽ.") return end
        imgui.TextColored(YEL, U(f[2]))
        if imgui.Button(U("ÐÐ°Ð±Ð¾Ñ€ (/o)"), V2(fs * 9, fs * 2)) then post(function() recruit(f) end) end
        imgui.SameLine()
        if imgui.Button(U("ÐžÑ‚Ð±Ð¾Ñ€ (/aad)"), V2(fs * 9, fs * 2)) then post(function() tryoutAad(f) end) end
        imgui.SameLine()
        if imgui.Button(U("ÐžÑ‚Ð±Ð¾Ñ€ (/o)"), V2(fs * 9, fs * 2)) then post(function() tryoutO(f) end) end
        if imgui.Button(U("Ð’Ð·ÑÑ‚ÑŒ Ð»Ð¸Ð´ÐµÑ€ÐºÑƒ"), V2(fs * 9, fs * 2)) then post(function() tempLeader(f) end) end
    end }

    pages[6] = { "Ð‘Ð¸Ð½Ð´ÐµÑ€", function()
        title("Ð¡Ð²Ð¾Ð¸ Ð±Ð¸Ð½Ð´Ñ‹")
        local names = sortedBindNames()
        imgui.BeginChild("##bindlist", V2(fs * 12, fs * 10), true)
        for _, n in ipairs(names) do
            if imgui.Selectable(U("/" .. n) .. "##b" .. n, sel.bind == n) then sel.bind = n end
        end
        imgui.EndChild()
        imgui.SameLine()
        imgui.BeginChild("##bindinfo", V2(0, fs * 10), true)
        local b = binds[sel.bind]
        if b then
            imgui.TextColored(YEL, U("/" .. sel.bind .. "  (Ð¿Ð°ÑƒÐ·Ð° " .. b.delay .. " Ð¼Ñ)"))
            for i, l in ipairs(b.lines) do imgui.TextWrapped(toUi(i .. ". " .. l)) end
        else hint("Ð’Ñ‹Ð±ÐµÑ€Ð¸Ñ‚Ðµ Ð±Ð¸Ð½Ð´ ÑÐ»ÐµÐ²Ð° Ð¸Ð»Ð¸ ÑÐ¾Ð·Ð´Ð°Ð¹Ñ‚Ðµ Ð½Ð¾Ð²Ñ‹Ð¹ Ð½Ð¸Ð¶Ðµ.") end
        imgui.EndChild()
        if b then
            local name = sel.bind
            if imgui.Button(U("Ð—Ð°Ð¿ÑƒÑÑ‚Ð¸Ñ‚ÑŒ"), V2(fs * 8, fs * 2)) then post(function() runBind(name, "") end) end
            imgui.SameLine()
            if imgui.Button(U("Ð£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ Ð±Ð¸Ð½Ð´"), V2(fs * 9, fs * 2)) then post(function() bindDelete(name) sel.bind = "" end) end
        end
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, U("ÐÐ¾Ð²Ñ‹Ð¹ Ð±Ð¸Ð½Ð´ / Ð´Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÑƒ"))
        imgui.PushItemWidth(fs * 10) imgui.InputTextWithHint("##bname", U("Ð¸Ð¼Ñ"), B.bindName, 24) imgui.PopItemWidth()
        imgui.SameLine() imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##btext", U("Ñ‚ÐµÐºÑÑ‚; Ð½ÐµÑÐºÐ¾Ð»ÑŒÐºÐ¾ ÑÑ‚Ñ€Ð¾Ðº Ñ‡ÐµÑ€ÐµÐ· ;;"), B.bindText, 256) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("Ð”Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ"), V2(fs * 6, 0)) then
            local name, text = trim(getBuf(B.bindName)):lower(), getBuf(B.bindText)
            post(function()
                local ok, msg, n2 = bindAdd(name, text)
                bmsg(msg)
                if ok then sel.bind = n2 clearBuf(B.bindText) end
            end)
        end
    end }

    pages[7] = { "Ð¨Ð¿Ð°Ñ€Ð³Ð°Ð»ÐºÐ¸", function()
        title("Ð¡Ð²Ð¾Ð¸ Ð·Ð°Ð¼ÐµÑ‚ÐºÐ¸")
        imgui.BeginChild("##notelist", V2(fs * 12, fs * 10), true)
        for i, n in ipairs(notes) do
            if imgui.Selectable(toUi(n.title) .. "##n" .. i, sel.note == i) then sel.note = i end
        end
        imgui.EndChild()
        imgui.SameLine()
        imgui.BeginChild("##noteinfo", V2(0, fs * 10), true)
        local n = notes[sel.note]
        if n then for _, l in ipairs(n.lines) do imgui.TextWrapped(toUi(l)) end
        else hint("Ð’Ñ‹Ð±ÐµÑ€Ð¸Ñ‚Ðµ Ð·Ð°Ð¼ÐµÑ‚ÐºÑƒ ÑÐ»ÐµÐ²Ð° Ð¸Ð»Ð¸ ÑÐ¾Ð·Ð´Ð°Ð¹Ñ‚Ðµ Ð½Ð¾Ð²ÑƒÑŽ Ð½Ð¸Ð¶Ðµ.") end
        imgui.EndChild()
        if n and imgui.Button(U("Ð£Ð´Ð°Ð»Ð¸Ñ‚ÑŒ Ð·Ð°Ð¼ÐµÑ‚ÐºÑƒ"), V2(fs * 10, fs * 2)) then
            local idx = sel.note
            post(function() table.remove(notes, idx) saveNotes() sel.note = 0 end)
        end
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, U("ÐÐ¾Ð²Ð°Ñ Ð·Ð°Ð¼ÐµÑ‚ÐºÐ° / Ð´Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ ÑÑ‚Ñ€Ð¾ÐºÑƒ"))
        imgui.PushItemWidth(fs * 10) imgui.InputTextWithHint("##ntitle", U("Ð½Ð°Ð·Ð²Ð°Ð½Ð¸Ðµ"), B.noteTitle, 48) imgui.PopItemWidth()
        imgui.SameLine() imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##ntext", U("Ñ‚ÐµÐºÑÑ‚; Ð½ÐµÑÐºÐ¾Ð»ÑŒÐºÐ¾ ÑÑ‚Ñ€Ð¾Ðº Ñ‡ÐµÑ€ÐµÐ· ;;"), B.noteText, 256) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("Ð¡Ð¾Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑŒ"), V2(fs * 6, 0)) then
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
        cfg.alpha = math.max(0.5, math.min(1, alphaBuf[0]))
        ACC = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1)
        applyStyle()
        post(saveCfg)
    end
    local PRESETS = {
        { "Ð¡Ð¸Ð½ÑÑ", 0.26, 0.62, 0.96 }, { "ÐšÑ€Ð°ÑÐ½Ð°Ñ", 0.92, 0.30, 0.30 }, { "Ð—ÐµÐ»Ñ‘Ð½Ð°Ñ", 0.30, 0.78, 0.45 },
        { "Ð¤Ð¸Ð¾Ð»ÐµÑ‚Ð¾Ð²Ð°Ñ", 0.62, 0.40, 0.95 }, { "ÐžÑ€Ð°Ð½Ð¶ÐµÐ²Ð°Ñ", 0.98, 0.58, 0.20 },
    }

    pages[8] = { "ÐÐ°ÑÑ‚Ñ€Ð¾Ð¹ÐºÐ¸", function()
        title("ÐžÑ„Ð¾Ñ€Ð¼Ð»ÐµÐ½Ð¸Ðµ Ð¾ÐºÐ½Ð°")
        imgui.Text(U("Ð¦Ð²ÐµÑ‚ Ð°ÐºÑ†ÐµÐ½Ñ‚Ð°")) imgui.PushItemWidth(fs * 16)
        if imgui.ColorEdit3("##acc", accBuf) then applyColors() end
        imgui.PopItemWidth()
        imgui.Text(U("Ð¦Ð²ÐµÑ‚ Ñ„Ð¾Ð½Ð°")) imgui.PushItemWidth(fs * 16)
        if imgui.ColorEdit3("##bg", bgBuf) then applyColors() end
        imgui.PopItemWidth()
        imgui.Text(U("ÐŸÑ€Ð¾Ð·Ñ€Ð°Ñ‡Ð½Ð¾ÑÑ‚ÑŒ Ñ„Ð¾Ð½Ð°")) imgui.PushItemWidth(fs * 16)
        if imgui.SliderFloat("##alpha", alphaBuf, 0.5, 1.0) then applyColors() end
        imgui.PopItemWidth()
        imgui.Spacing() imgui.Text(U("Ð“Ð¾Ñ‚Ð¾Ð²Ñ‹Ðµ Ñ†Ð²ÐµÑ‚Ð° Ð°ÐºÑ†ÐµÐ½Ñ‚Ð°:"))
        for i, p in ipairs(PRESETS) do
            if imgui.Button(U(p[1]) .. "##pr" .. i, V2(fs * 8, fs * 1.8)) then
                accBuf[0], accBuf[1], accBuf[2] = p[2], p[3], p[4]
                applyColors()
            end
            if i < #PRESETS then imgui.SameLine() end
        end
        if imgui.Button(U("Ð¡Ð±Ñ€Ð¾ÑÐ¸Ñ‚ÑŒ Ñ†Ð²ÐµÑ‚Ð°"), V2(fs * 10, fs * 1.8)) then
            accBuf[0], accBuf[1], accBuf[2] = 0.26, 0.62, 0.96
            bgBuf[0], bgBuf[1], bgBuf[2] = 0.07, 0.08, 0.10
            alphaBuf[0] = 0.97
            applyColors()
        end
        imgui.Spacing()
        if imgui.Checkbox(U("Ð›Ñ‘Ð³ÐºÐ¸Ð¹ Ñ€ÐµÐ¶Ð¸Ð¼ (ÐµÑÐ»Ð¸ Ð¾ÐºÐ½Ð¾ Ð»Ð°Ð³Ð°ÐµÑ‚)"), liteBuf) then
            cfg.lite = liteBuf[0] and true or false
            applyStyle()
            post(saveCfg)
        end
        hint("Ð£Ð±Ð¸Ñ€Ð°ÐµÑ‚ Ð±Ð»Ð¸ÐºÐ¸ Ð¸ Ð¿Ñ€Ð¾Ð·Ñ€Ð°Ñ‡Ð½Ð¾ÑÑ‚ÑŒ Ð¾ÐºÐ½Ð° - Ð·Ð°Ð¼ÐµÑ‚Ð½Ð¾ Ð¼ÐµÐ½ÑŒÑˆÐµ Ð½Ð°Ð³Ñ€ÑƒÐ·ÐºÐ° Ð½Ð° Ñ‚ÐµÐ»ÐµÑ„Ð¾Ð½Ðµ.")
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("ÐœÐµÑ€Ð¾Ð¿Ñ€Ð¸ÑÑ‚Ð¸Ñ")
        if imgui.Checkbox(U("ÐŸÐ¾ÑÐ»Ðµ Ð°Ð½Ð¾Ð½ÑÐ° ÐœÐŸ Ð²Ð²Ð¾Ð´Ð¸Ñ‚ÑŒ /mp Ð¸ Ð½Ð°Ð¶Ð¸Ð¼Ð°Ñ‚ÑŒ 1-ÑŽ ÑÑ‚Ñ€Ð¾ÐºÑƒ"), autoBuf) then
            cfg.automp = autoBuf[0] and true or false
            post(saveCfg)
        end
        hint("Ð¢Ð¾ Ð¶Ðµ Ð²Ñ€ÑƒÑ‡Ð½ÑƒÑŽ: /mpa. ÐŸÐµÑ€ÐµÐºÐ»ÑŽÑ‡Ð°Ñ‚ÐµÐ»ÑŒ ÐºÐ¾Ð¼Ð°Ð½Ð´Ð¾Ð¹: /fhset automp on|off.")
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("Ð˜Ð˜-Ð¾Ñ‚Ð²ÐµÑ‚Ñ‹ Ð½Ð° Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚Ñ‹")
        hint("Ð›ÑŽÐ±Ð¾Ð¹ ÑÐµÑ€Ð²Ð¸Ñ Ñ OpenAI-ÑÐ¾Ð²Ð¼ÐµÑÑ‚Ð¸Ð¼Ñ‹Ð¼ API (chat/completions). ÐÑƒÐ¶Ð½Ñ‹ Ð±Ð¸Ð±Ð»Ð¸Ð¾Ñ‚ÐµÐºÐ¸ effil Ð¸ requests.")
        hint("ÐšÐ»ÑŽÑ‡ Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑÑ Ð² moonloader/config/FilippHelper_settings.txt - Ð½Ðµ Ð²Ñ‹ÐºÐ»Ð°Ð´Ñ‹Ð²Ð°Ð¹Ñ‚Ðµ ÑÑ‚Ð¾Ñ‚ Ñ„Ð°Ð¹Ð».")
        local pw = (imgui.InputTextFlags and imgui.InputTextFlags.Password) or 0
        imgui.Text(U("ÐÐ´Ñ€ÐµÑ API")) imgui.PushItemWidth(-1) imgui.InputText("##aiurl", B.aiUrl, 200) imgui.PopItemWidth()
        imgui.Text(U("ÐšÐ»ÑŽÑ‡ API")) imgui.PushItemWidth(-1) imgui.InputText("##aikey", B.aiKey, 200, pw) imgui.PopItemWidth()
        imgui.Text(U("ÐœÐ¾Ð´ÐµÐ»ÑŒ")) imgui.PushItemWidth(-1) imgui.InputText("##aimodel", B.aiModel, 60) imgui.PopItemWidth()
        imgui.Text(U("Ð˜Ð½ÑÑ‚Ñ€ÑƒÐºÑ†Ð¸Ñ Ð´Ð»Ñ Ð˜Ð˜ (Ð¿Ñ€Ð°Ð²Ð¸Ð»Ð° Ð²Ð°ÑˆÐµÐ³Ð¾ ÑÐµÑ€Ð²ÐµÑ€Ð°, ÑÑ‚Ð¸Ð»ÑŒ Ð¾Ñ‚Ð²ÐµÑ‚Ð°)"))
        imgui.PushItemWidth(-1) imgui.InputText("##aiprompt", B.aiPrompt, 690) imgui.PopItemWidth()
        if imgui.Button(U("Ð¡Ð¾Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑŒ") .. "##aisave", V2(fs * 9, fs * 2)) then post(function() saveAi() fmsg("ÐÐ°ÑÑ‚Ñ€Ð¾Ð¹ÐºÐ¸ Ð˜Ð˜ ÑÐ¾Ñ…Ñ€Ð°Ð½ÐµÐ½Ñ‹.") end) end
        imgui.SameLine()
        if imgui.Button(U("Ð¡Ð¾Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑŒ Ð¸ Ð¿Ñ€Ð¾Ð²ÐµÑ€Ð¸Ñ‚ÑŒ") .. "##aitest", V2(fs * 12, fs * 2)) then post(function() saveAi() AI.test() end) end
        if AI.status ~= "" then imgui.TextWrapped(toUi(AI.status)) end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("Ðž ÑÐºÑ€Ð¸Ð¿Ñ‚Ðµ")
        imgui.Text(U("FilippHelper - ÐºÑ€ÑƒÑ‚Ð¾Ð¹ Ð¿Ð¾Ð¼Ð¾Ñ‰Ð½Ð¸Ðº Ð°Ð´Ð¼Ð¸Ð½Ð¸ÑÑ‚Ñ€Ð°Ñ‚Ð¾Ñ€Ð°: Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚Ñ‹, Ñ€Ð°Ð·Ð´Ð°Ñ‡Ð¸, Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐºÐ¸,"))
        imgui.Text(U("Ð±Ð¸Ð½Ð´ÐµÑ€, Ð½Ð¾Ñ€Ð¼Ð° Ð»Ð¸Ð´ÐµÑ€Ð¾Ð² Ð¸ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ñ…. Ð’ÐµÑ€ÑÐ¸Ñ " .. VERSION .. "."))
        imgui.Spacing()
        imgui.Text("Author: ByFilipp")
    end }

    pages[9] = { "Ð—Ð°Ð½ÑÑ‚ÑŒ", function()
        title("Ð—Ð°Ð½ÑÑ‚ÑŒ Ð·Ð°Ð´Ð°Ñ‡Ñƒ")
        hint("ÐÐ°Ð¶Ð¼Ð¸Ñ‚Ðµ ÐºÐ½Ð¾Ð¿ÐºÑƒ - Ð² /a Ñ‚Ñ€Ð¸ Ñ€Ð°Ð·Ð° Ð¿Ð¾Ð´Ñ€ÑÐ´ ÑƒÐ¹Ð´Ñ‘Ñ‚ Â«z ...Â».")
        imgui.Spacing()
        for i, c in ipairs(CLAIMS) do
            if imgui.Button(toUi("z " .. c[2]) .. "##z" .. i, V2(fs * 11, fs * 2)) then
                local txt = c[2]
                post(function() claim(txt) end)
            end
            if i % 3 ~= 0 then imgui.SameLine() end
        end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        imgui.Text(U("Ð¡Ð²Ð¾Ð¹ Ñ‚ÐµÐºÑÑ‚ (Ð¿Ð¾ÑÐ»Ðµ Â«z Â»)"))
        imgui.PushItemWidth(-fs * 7) imgui.InputText("##claimtext", B.claim, 64) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("Ð—Ð°Ð½ÑÑ‚ÑŒ") .. "##claimgo", V2(fs * 6, 0)) then
            local txt = getBuf(B.claim)
            post(function() claim(txt) end)
        end
    end }

    local function guarded(fn)
        local ok, err = pcall(fn)
        if not ok then
            G.errors = G.errors + 1
            print("[FH] gui error: " .. tostring(err))
            if G.errors >= 3 then G.disabled = true G.show[0] = false end
        end
    end

    local ldBuf = { ghetto = imgui.new.int(LD.norm.ghetto), mafia = imgui.new.int(LD.norm.mafia), gov = imgui.new.int(LD.norm.gov) }
    local ldScope, ldFmt = "all", "struct"
    local LD_SCOPES = { { "all", "Ð’ÑÐµ" }, { "ghetto", "Ð“ÐµÑ‚Ñ‚Ð¾" }, { "mafia", "ÐœÐ°Ñ„Ð¸Ð¸" }, { "gov", "Ð“Ð¾ÑÑ (Ð¢Ð”)" }, { "lead", "Ð’ÐµÐ´ÑƒÑ‰Ð¸Ðµ" } }
    local adNorm = imgui.new.int(AD.norm)
    local adKey = buf(40)
    ffi.copy(adKey, cutUtf8(toUi(AD.key), 39))
    local adPaste = buf(8192)

    local function nrSettings()
        hint("ÐÐ¾Ñ€Ð¼Ð° Ð»Ð¸Ð´ÐµÑ€Ð¾Ð², Ð¼Ð¸Ð½ÑƒÑ‚ Ð¾Ð½Ð»Ð°Ð¹Ð½:")
        for i, k in ipairs { "ghetto", "mafia", "gov" } do
            if i > 1 then imgui.SameLine() end
            imgui.Text(U(k == "ghetto" and "Ð“ÐµÑ‚Ñ‚Ð¾" or (k == "mafia" and "ÐœÐ°Ñ„Ð¸Ð¸" or "Ð“Ð¾ÑÑ")))
            imgui.SameLine() imgui.PushItemWidth(fs * 5)
            if imgui.InputInt("##ldn" .. k, ldBuf[k], 0) then
                LD.norm[k] = math.max(0, math.min(1440, ldBuf[k][0]))
                post(LD.saveNorm)
            end
            imgui.PopItemWidth()
        end
        imgui.Spacing()
        hint("ÐÐ¾Ñ€Ð¼Ð° ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ñ…: ÑÐ»Ð¾Ð²Ð¾ Ð¸Ð· Ð¾Ñ‚Ð²ÐµÑ‚Ð° /getoffstats Ð¸ Ð¼Ð¸Ð½Ð¸Ð¼ÑƒÐ¼:")
        imgui.PushItemWidth(fs * 10)
        if imgui.InputText("##adkey", adKey, 40) then
            AD.key = getBuf(adKey)
            post(function() AD.recalc() AD.saveCfg() end)
        end
        imgui.PopItemWidth()
        imgui.SameLine() imgui.Text(U("Ð¼Ð¸Ð½Ð¸Ð¼ÑƒÐ¼"))
        imgui.SameLine() imgui.PushItemWidth(fs * 5)
        if imgui.InputInt("##adnorm", adNorm, 0) then
            AD.norm = math.max(0, math.min(100000, adNorm[0]))
            post(AD.saveCfg)
        end
        imgui.PopItemWidth()
        imgui.Spacing()
        hint("Ð’ÑÑ‚Ð°Ð²ÑŒÑ‚Ðµ Ð½Ð»Ð¸ÑÑ‚ Ð¸Ð· Ð’Ðš (Ð±ÐµÑ€ÑƒÑ‚ÑÑ Ñ‚Ð¾Ð»ÑŒÐºÐ¾ Ð½Ð¸Ðº Ð¸ Ð´Ð¾Ð»Ð¶Ð½Ð¾ÑÑ‚ÑŒ):")
        imgui.InputTextMultiline("##adpaste", adPaste, 8192, V2(-1, fs * 6))
        if imgui.Button(U("Ð”Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ Ð¸Ð· Ð¿Ð¾Ð»Ñ") .. "##adaddf", V2(fs * 10, fs * 1.9)) then
            local text = getBuf(adPaste)
            post(function()
                local a, u = AD.add(text)
                AD.status = string.format("Ð”Ð¾Ð±Ð°Ð²Ð»ÐµÐ½Ð¾: %d, Ð¾Ð±Ð½Ð¾Ð²Ð»ÐµÐ½Ð¾: %d, Ð²ÑÐµÐ³Ð¾: %d", a, u, #AD.list)
                ffi.fill(adPaste, ffi.sizeof(adPaste), 0)
            end)
        end
        imgui.SameLine()
        if imgui.Button(U("Ð”Ð¾Ð±Ð°Ð²Ð¸Ñ‚ÑŒ Ð¸Ð· Ð±ÑƒÑ„ÐµÑ€Ð°") .. "##adaddc", V2(fs * 11, fs * 1.9)) then
            local okc, clip = pcall(function() return ffi.string(imgui.GetClipboardText()) end)
            if okc and clip then
                clip = fromUi(clip)
                post(function()
                    local a, u = AD.add(clip)
                    AD.status = string.format("Ð”Ð¾Ð±Ð°Ð²Ð»ÐµÐ½Ð¾: %d, Ð¾Ð±Ð½Ð¾Ð²Ð»ÐµÐ½Ð¾: %d, Ð²ÑÐµÐ³Ð¾: %d", a, u, #AD.list)
                end)
            else
                AD.status = "Ð‘ÑƒÑ„ÐµÑ€ Ð¾Ð±Ð¼ÐµÐ½Ð° Ð¿ÑƒÑÑ‚."
            end
        end
        imgui.SameLine()
        local armedClr = AD.armClear and os.clock() - AD.armClear < 5
        if armedClr then imgui.PushStyleColor(imgui.Col.Button, RED) end
        if imgui.Button(U(armedClr and "Ð¢Ð¾Ñ‡Ð½Ð¾?" or "ÐžÑ‡Ð¸ÑÑ‚Ð¸Ñ‚ÑŒ ÑÐ¿Ð¸ÑÐ¾Ðº") .. "##adclr", V2(fs * 9, fs * 1.9)) then
            if armedClr then
                AD.armClear = nil
                post(function() AD.list, AD.res = {}, {} AD.save() AD.status = "Ð¡Ð¿Ð¸ÑÐ¾Ðº ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ñ… Ð¾Ñ‡Ð¸Ñ‰ÐµÐ½." end)
            else
                AD.armClear = os.clock()
            end
        end
        if armedClr then imgui.PopStyleColor() end
    end

    pages[14] = { "ÐÐ¾Ñ€Ð¼Ð°", function()
        title("ÐÐ¾Ñ€Ð¼Ð°", "Ð›Ð¸Ð´ÐµÑ€Ñ‹ (/aleaders, /leaders) Ð¸ ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ðµ (Ð½Ð»Ð¸ÑÑ‚, /getoffstats) Ð¿Ð¾ ÑÑ‚Ñ€ÑƒÐºÑ‚ÑƒÑ€Ð°Ð¼")
        if primary("ÐžÐ±Ð½Ð¾Ð²Ð¸Ñ‚ÑŒ Ð²ÑÑ‘##nrall", V2(fs * 9, fs * 2)) then post(LD.updateAll) end
        imgui.SameLine()
        local st = (AD.busy and AD.status) or (LD.busy and LD.status) or (AD.status ~= "" and AD.status) or LD.status
        imgui.TextColored((AD.busy or LD.busy) and YEL or GRAY, EU(st ~= "" and st or "ÐÐ°Ð¶Ð¼Ð¸Ñ‚Ðµ Â«ÐžÐ±Ð½Ð¾Ð²Ð¸Ñ‚ÑŒ Ð²ÑÑ‘Â»."))
        imgui.Spacing()
        for i, sc in ipairs(LD_SCOPES) do
            if i > 1 then imgui.SameLine() end
            local act = ldScope == sc[1]
            if act then imgui.PushStyleColor(imgui.Col.Button, ACC) end
            if imgui.Button(U(sc[2]) .. "##ldsc" .. i, V2(fs * 7, fs * 1.8)) then ldScope = sc[1] end
            if act then imgui.PopStyleColor() end
        end
        imgui.Spacing()
        for i, f in ipairs { { "struct", "Ð¡Ñ‚Ñ€ÑƒÐºÑ‚ÑƒÑ€Ñ‹" }, { "forum", "Ð”Ð»Ñ Ñ„Ð¾Ñ€ÑƒÐ¼Ð°" }, { "list", "ÐŸÑ€Ð¾ÑÑ‚Ð¾Ð¹ ÑÐ¿Ð¸ÑÐ¾Ðº" } } do
            if i > 1 then imgui.SameLine() end
            local act = ldFmt == f[1]
            if act then imgui.PushStyleColor(imgui.Col.Button, ACC) end
            if imgui.Button(U(f[2]) .. "##ldfmt" .. i, V2(fs * 9, fs * 1.8)) then ldFmt = f[1] end
            if act then imgui.PopStyleColor() end
        end
        imgui.Spacing()
        if imgui.CollapsingHeader(U("ÐÐ°ÑÑ‚Ñ€Ð¾Ð¹ÐºÐ¸ Ð½Ð¾Ñ€Ð¼Ñ‹ Ð¸ ÑÐ¿Ð¸ÑÐ¾Ðº ÑÐ»ÐµÐ´ÑÑ‰Ð¸Ñ…") .. "##nrset") then nrSettings() end
        imgui.Spacing() imgui.Separator() imgui.Spacing()

        if ldScope ~= "lead" then
            imgui.TextColored(ACC, U("Ð›Ð¸Ð´ÐµÑ€Ñ‹"))
            imgui.Spacing()
            local shown = 0
            for i, r in ipairs(LD.rows) do
                if ldScope == "all" or r.cat == ldScope then
                    shown = shown + 1
                    local done = r.min >= LD.norm[r.cat]
                    local w = imgui.GetContentRegionAvail().x
                    imgui.TextColored(GRAY, EU(r.fr))
                    imgui.SameLine(w * 0.30) imgui.Text(EU(r.nick))
                    imgui.SameLine(w * 0.58) imgui.TextColored(r.online and GREEN or GRAY, U(ldHM(r.min)))
                    imgui.SameLine(w * 0.70) imgui.TextColored(done and GREEN or RED, U(done and "Ð’Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½Ð¾" or "ÐÐµ Ð²Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½Ð¾"))
                    imgui.Indent(fs * 1.5)
                    local armed = LD.arm and LD.arm.nick == r.nick and os.clock() - LD.arm.t < 5
                    if armed then imgui.PushStyleColor(imgui.Col.Button, RED) end
                    local clicked = imgui.Button(U(armed and "Ð¢Ð¾Ñ‡Ð½Ð¾?" or "Ð¡Ð½ÑÑ‚ÑŒ") .. "##ldoff" .. i, V2(fs * 5, 0))
                    if armed then imgui.PopStyleColor() end
                    if clicked then
                        if armed then
                            LD.arm = nil
                            local cmd = LD.press("off", r.nick)
                            post(function() safeSend(cmd) fmsg("{FFFF00}" .. cmd) end)
                        else
                            LD.arm = { nick = r.nick, t = os.clock(), kind = "off" }
                        end
                    end
                    imgui.Unindent(fs * 1.5)
                    imgui.Spacing()
                end
            end
            if shown == 0 then hint("Ð›Ð¸Ð´ÐµÑ€Ð¾Ð² Ð½ÐµÑ‚. ÐÐ°Ð¶Ð¼Ð¸Ñ‚Ðµ Â«ÐžÐ±Ð½Ð¾Ð²Ð¸Ñ‚ÑŒ Ð²ÑÑ‘Â».") end
            imgui.Spacing() imgui.Separator() imgui.Spacing()
        end

        if ldFmt ~= "forum" or ldScope == "lead" then
            imgui.TextColored(ACC, U("Ð¡Ð»ÐµÐ´ÑÑ‰Ð¸Ðµ"))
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
                        imgui.TextColored(done and GREEN or RED, U(nrHM(r.value) .. "  " .. (done and "Ð’Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½Ð¾" or "ÐÐµ Ð²Ñ‹Ð¿Ð¾Ð»Ð½ÐµÐ½Ð¾")))
                    else
                        imgui.TextColored(GRAY, U(r and "Ð½ÐµÑ‚ Ð´Ð°Ð½Ð½Ñ‹Ñ…" or "Ð½Ðµ Ð¿Ñ€Ð¾Ð²ÐµÑ€ÐµÐ½"))
                    end
                    imgui.Indent(fs * 1.5)
                    if imgui.Button(U("ÐŸÑ€Ð¾Ð²ÐµÑ€Ð¸Ñ‚ÑŒ") .. "##adck" .. i, V2(fs * 6, 0)) then
                        local one = { a }
                        post(function() AD.run(one) end)
                    end
                    imgui.SameLine()
                    if imgui.Button(U("Ð£Ð±Ñ€Ð°Ñ‚ÑŒ") .. "##addel" .. i, V2(fs * 5, 0)) then
                        local nk = a.nick
                        post(function() AD.remove(nk) end)
                    end
                    imgui.Unindent(fs * 1.5)
                    imgui.Spacing()
                end
            end
            if shownA == 0 then hint("Ð¡Ð»ÐµÐ´ÑÑ‰Ð¸Ñ… Ð½ÐµÑ‚. Ð”Ð¾Ð±Ð°Ð²ÑŒÑ‚Ðµ Ð½Ð»Ð¸ÑÑ‚ Ð² Ð½Ð°ÑÑ‚Ñ€Ð¾Ð¹ÐºÐ°Ñ… Ð²Ñ‹ÑˆÐµ.") end
            imgui.Spacing() imgui.Separator() imgui.Spacing()
        end

        if primary("Ð¡ÐºÐ¾Ð¿Ð¸Ñ€Ð¾Ð²Ð°Ñ‚ÑŒ Ð½Ð¾Ñ€Ð¼Ñƒ##ldcopy", V2(fs * 11, fs * 2)) then
            imgui.SetClipboardText(nrOut(LD.build(ldScope, ldFmt)))
            LD.status = "ÐÐ¾Ñ€Ð¼Ð° ÑÐºÐ¾Ð¿Ð¸Ñ€Ð¾Ð²Ð°Ð½Ð° Ð² Ð±ÑƒÑ„ÐµÑ€."
        end
        imgui.SameLine()
        if imgui.Button(U("Ð¡Ð¾Ñ…Ñ€Ð°Ð½Ð¸Ñ‚ÑŒ Ð² Ñ„Ð°Ð¹Ð»") .. "##ldsave", V2(fs * 11, fs * 2)) then
            post(function() LD.cmdNorm(ldScope .. " " .. ldFmt) end)
        end
        hint("Â«Ð¡Ð½ÑÑ‚ÑŒÂ» (/offleader): Ð½Ð°Ð¶Ð¼Ð¸Ñ‚Ðµ, Ð·Ð°Ñ‚ÐµÐ¼ Â«Ð¢Ð¾Ñ‡Ð½Ð¾?Â» Ð² Ñ‚ÐµÑ‡ÐµÐ½Ð¸Ðµ 5 ÑÐµÐºÑƒÐ½Ð´. ÐžÑ‚Ð²ÐµÑ‚ /getoffstats ÑÐ¾Ñ…Ñ€Ð°Ð½ÑÐµÑ‚ÑÑ Ð² config/FilippHelper_getoffstats_raw.txt.")
    end }

    local function drawBody()
        local compact = sw < 900 or sw < sh * 0.9
        local groups = {
            { "\208\160\208\144\208\145\208\158\208\167\208\152\208\153\032\208\161\208\162\208\158\208\155", { 12, 3, 13, 14 } },
            { "\208\144\208\148\208\156\208\152\208\157\208\152\208\161\208\162\208\160\208\152\208\160\208\158\208\146\208\144\208\157\208\152\208\149", { 5, 9, 10 } },
            { "\208\161\208\158\208\145\208\171\208\162\208\152\208\175", { 2, 4 } },
            { "\208\161\208\159\208\160\208\144\208\146\208\158\208\167\208\157\208\152\208\154", { 11, 1 } },
            { "\208\152\208\157\208\161\208\162\208\160\208\163\208\156\208\149\208\157\208\162\208\171", { 6, 7 } }
        }

        local function drawNavButton(index, width)
            local page = pages[index]
            if not page then return end
            local active = G.page == index
            if active then
                imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(cfg.accent[1] * 0.72, cfg.accent[2] * 0.72, cfg.accent[3] * 0.72, 1))
            end
            local clicked = imgui.Button(U(page[1]) .. "##nav" .. index, V2(width, fs * 2.25))
            if active then imgui.PopStyleColor() end
            if clicked then G.page = index G.navOpen = false end
        end

        local function drawSidebar()
            local sideW = math.min(math.max(fs * 12, sw * 0.19), fs * 16)
            imgui.BeginChild("##sidebar", V2(sideW, 0), true)
            bigText("FilippHelper", ACC)
            hint("ADMIN PANEL  /  v" .. VERSION)
            imgui.Separator()
            for _, group in ipairs(groups) do
                imgui.Spacing()
                imgui.TextColored(GRAY, U(group[1]))
                for _, index in ipairs(group[2]) do
                    drawNavButton(index, -1)
                end
            end
            imgui.Spacing()
            imgui.Separator()
            drawNavButton(8, -1)
            imgui.Spacing()
            hint("BYFILIPP  ·  INFERNO HELPER")
            imgui.EndChild()
        end

        local function drawMobileNav()
            local navH = math.min(sh * 0.48, fs * 24)
            local navW = math.max(fs * 7, (sw - fs * 4) * 0.47)
            imgui.BeginChild("##mobileNav", V2(0, navH), true)
            for _, group in ipairs(groups) do
                imgui.Spacing()
                imgui.TextColored(GRAY, U(group[1]))
                local count = 0
                for _, index in ipairs(group[2]) do
                    drawNavButton(index, navW)
                    count = count + 1
                    if count % 2 == 1 then imgui.SameLine() end
                end
            end
            imgui.Separator()
            drawNavButton(8, -1)
            imgui.EndChild()
        end

        local function drawWorkspace()
            imgui.BeginChild("##workspace", V2(0, 0), true)
            imgui.BeginChild("##workspaceHead", V2(0, fs * 3.8), false)
            bigText("FilippHelper", ACC)
            imgui.SameLine()
            hint("v" .. VERSION)
            imgui.SameLine()
            if CHK and CHK.active then
                imgui.TextColored(GREEN, U("\208\159\208\160\208\158\208\146\208\149\208\160\208\154\208\144\032\208\144\208\154\208\162\208\152\208\146\208\157\208\144"))
            else
                imgui.TextColored(GRAY, U("\208\147\208\158\208\162\208\158\208\146\032\208\154\032\208\160\208\144\208\145\208\158\208\162\208\149"))
            end
            imgui.EndChild()
            imgui.Separator()
            imgui.BeginChild("##workspacePage", V2(0, 0), false)
            local page = pages[G.page] or pages[12]
            guarded(function() page[2]() end)
            imgui.EndChild()
            imgui.EndChild()
        end

        if compact then
            imgui.BeginChild("##mobileHeader", V2(0, fs * 3.8), true)
            if imgui.Button(U("\208\160\208\144\208\151\208\148\208\149\208\155\208\171") .. "##navToggle", V2(fs * 8.5, fs * 2.25)) then
                G.navOpen = not G.navOpen
            end
            imgui.SameLine()
            bigText("FilippHelper", ACC)
            imgui.EndChild()
            if G.navOpen then drawMobileNav() end
            drawWorkspace()
        else
            drawSidebar()
            imgui.SameLine()
            drawWorkspace()
        end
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
        st.WindowPadding = V2(10, 10)
        st.FramePadding = V2(9, 7)
        st.ItemSpacing = V2(8, 7)
        st.WindowRounding, st.ChildRounding = 12, 10
        st.FrameRounding, st.GrabRounding, st.ScrollbarRounding = 8, 7, 8
        st.WindowBorderSize, st.ChildBorderSize, st.FrameBorderSize = 1, 1, 0
        set("WindowBg", br, bg_, bb, cfg.lite and 1 or cfg.alpha)
        set("ChildBg", lift(br, 0.025), lift(bg_, 0.03), lift(bb, 0.04))
        set("PopupBg", lift(br, 0.06), lift(bg_, 0.07), lift(bb, 0.09), 0.98)
        set("Border", lift(br, 0.15), lift(bg_, 0.16), lift(bb, 0.19))
        set("Text", 0.93, 0.94, 0.96)
        set("TextDisabled", 0.56, 0.59, 0.64)
        set("FrameBg", lift(br, 0.08), lift(bg_, 0.09), lift(bb, 0.12))
        set("FrameBgHovered", lift(br, 0.13), lift(bg_, 0.14), lift(bb, 0.18))
        set("FrameBgActive", lift(br, 0.16), lift(bg_, 0.18), lift(bb, 0.22))
        set("TitleBg", lift(br, 0.02), lift(bg_, 0.02), lift(bb, 0.03))
        set("TitleBgActive", lift(br, 0.05), lift(bg_, 0.06), lift(bb, 0.08))
        set("Button", lift(br, 0.10), lift(bg_, 0.11), lift(bb, 0.15))
        set("ButtonHovered", ar * 0.85, ag * 0.85, ab * 0.85)
        set("ButtonActive", ar * 0.70, ag * 0.70, ab * 0.70)
        set("Header", ar * 0.60, ag * 0.60, ab * 0.60, 0.42)
        set("HeaderHovered", ar, ag, ab, 0.58)
        set("HeaderActive", ar, ag, ab, 0.76)
        set("CheckMark", ar, ag, ab)
        set("SliderGrab", ar, ag, ab)
        set("SliderGrabActive", ar * 0.8, ag * 0.8, ab * 0.8)
        set("Separator", lift(br, 0.18), lift(bg_, 0.19), lift(bb, 0.23))
    end

    imgui.OnInitialize(function()
        local ok, err = pcall(function()
            local io = imgui.GetIO()
            io.Fonts:AddFontFromFileTTF(fontPath, fs, nil, io.Fonts:GetGlyphRangesCyrillic())
            pcall(function() G.big = io.Fonts:AddFontFromFileTTF(fontPath, math.floor(fs * 1.45), nil, io.Fonts:GetGlyphRangesCyrillic()) end)
            applyStyle()
        end)
        if not ok then G.initFailed = true print("[FH] gui init error: " .. tostring(err)) end
    end)

    imgui.OnFrame(function()
        local on = G.show[0] and not G.disabled and not G.initFailed
        return on
    end, function(self)
        self.HideCursor = false
        imgui.SetNextWindowSize(V2(math.min(sw * 0.96, fs * 60), math.min(sh * 0.92, fs * 45)), imgui.Cond.FirstUseEver)
        imgui.SetNextWindowPos(V2(sw / 2, sh / 2), imgui.Cond.FirstUseEver, V2(0.5, 0.5))
        if imgui.Begin("FilippHelper##fh", G.show, imgui.WindowFlags.NoCollapse) then
            guarded(drawBody)
        end
        imgui.End()
    end)

    function G.ready() return not G.disabled and not G.initFailed end
    function G.toggle() G.show[0] = not G.show[0] end
    return G
end

local okG, gs = pcall(setupGui)
if okG then guiState = gs else print("[FH] gui setup error: " .. tostring(gs)) end

local function onServerMessageImpl(color, text)
    if type(text) ~= "string" then return end
    text = fromGame(text)
    pcall(chkCollect, text)
    if AD.expect then pcall(AD.chat, text) end
    if not text:find("Ð ÐµÐ¿Ð¾Ñ€Ñ‚", 1, true) then return end

    local clean = text:gsub("{%x%x%x%x%x%x}", ""):gsub("%c", "")
    local name, id, body = clean:match("Ð ÐµÐ¿Ð¾Ñ€Ñ‚ Ð¾Ñ‚ ([A-Za-z0-9_]+)%[(%d+)%]%s*:%s*(.+)")
    if not name then return end
    body = body:gsub("%s*|%s*Ð£Ð¶Ðµ%s*%d+%s*Ñ€ÐµÐ¿Ð¾Ñ€Ñ‚[^|]*$", "")

    table.insert(reports, 1, { name = name, id = id, text = body })
    if #reports > MAX_REPORTS then table.remove(reports) end

    if gw.active and not GW_IGNORE_NAMES[name] and not clean:find(GW_TAG, 1, true)
       and lower1251(trim(body)) == gw.word then
        gwFinish(name, id)
    end
end

function ev.onServerMessage(color, text)
    local ok, err = pcall(onServerMessageImpl, color, text)
    if not ok then print("[FH] onServerMessage error: " .. tostring(err)) end
end

function ev.onSendCommand(command)
    if type(command) ~= "string" then return end
    local id = command:match("^/re%s+(%d+)")
    if id then watchedId = id
    elseif command:match("^/re%s+off") or command:match("^/reoff") then watchedId = nil end
end

local function registerCommands(reg)
    registerExtra(reg)
    reg("ldrefresh", function() LD.refresh() end)
    reg("normall", function() LD.updateAll() end)
    reg("ldnorm", function(p) LD.cmdNorm(p) end)
    reg("lds", function()
        if guiState and guiState.ready() then guiState.page = LD.pageIdx guiState.show[0] = true else LD.cmdNorm("all") end
    end)
    reg("admnorm", function()
        if guiState and guiState.ready() then guiState.page = AD.pageIdx guiState.show[0] = true else fmsg("ÐžÐºÐ½Ð¾ Ð½ÐµÐ´Ð¾ÑÑ‚ÑƒÐ¿Ð½Ð¾.") end
    end)
    reg("admcheck", function(p)
        p = trim(p or "")
        if p == "" then AD.run(AD.list) return end
        for _, a in ipairs(AD.list) do
            if a.nick:lower() == p:lower() then AD.run({ a }) return end
        end
        AD.run({ { nick = p, role = "" } })
    end)
    reg("fstop", function() bindStop = true bmsg("Ð‘Ð¸Ð½Ð´ Ð¾ÑÑ‚Ð°Ð½Ð¾Ð²Ð»ÐµÐ½.") end)
    reg("fh", function()
        if guiState and guiState.ready() then guiState.toggle() else uiMenu() end
    end)
    reg("reports", uiReports)
    reg("fcmd", uiMenu)
    reg("gw", function(p) gwStart(p, false) end)
    reg("gwlast", function(p) gwStart(p, true) end)
    reg("gwstop", function()
        if gw.active then gw.active = false gw.last = false fmsg("Ð Ð°Ð·Ð´Ð°Ñ‡Ð° Ð¾Ñ‚Ð¼ÐµÐ½ÐµÐ½Ð°.")
        else fmsg("Ð¡ÐµÐ¹Ñ‡Ð°Ñ Ð½ÐµÑ‚ Ð°ÐºÑ‚Ð¸Ð²Ð½Ð¾Ð¹ Ñ€Ð°Ð·Ð´Ð°Ñ‡Ð¸.") end
    end)
    reg("rr", function(p)
        local id, text = p:match("^(%d+)%s+(.+)$")
        if not id then id, text = watchedId, p end
        if not id or not replyTo(id, text) then fmsg("Ð˜ÑÐ¿Ð¾Ð»ÑŒÐ·Ð¾Ð²Ð°Ð½Ð¸Ðµ: /rr [ID] Ñ‚ÐµÐºÑÑ‚") end
    end)
end

function main()
    if isSampLoaded and not isSampLoaded() then return end
    if isSampfuncsLoaded and not isSampfuncsLoaded() then return end
    while isSampAvailable and not isSampAvailable() do wait(100) end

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
                print("[FH] command /" .. name .. " error: " .. tostring(err))
                fmsg("{FF3333}ÐžÑˆÐ¸Ð±ÐºÐ° Ð² ÐºÐ¾Ð¼Ð°Ð½Ð´Ðµ /" .. name .. ", Ð¿Ð¾Ð´Ñ€Ð¾Ð±Ð½Ð¾ÑÑ‚Ð¸ Ð² moonloader.log")
            end
        end)
    end

    local builtin = {}
    local function trackedReg(n, f) builtin[n] = true return guardedReg(n, f) end
    local okReg, errReg = pcall(registerCommands, trackedReg)
    if not okReg then print("[FH] register error: " .. tostring(errReg)) end
    local okB, errB = pcall(setupBinder, builtin, guardedReg)
    if not okB then print("[FH] binder setup error: " .. tostring(errB)) end

    fmsg("{FFD700}FilippHelper v" .. VERSION .. " {FFFFFF}- Ð·Ð°Ð³Ñ€ÑƒÐ¶ÐµÐ½")
    fmsg("{A9A9A9}ÐœÐµÐ½ÑŽ: {FFFF00}/fh {A9A9A9}| ÐºÐ¾Ð¼Ð°Ð½Ð´Ñ‹: {FFFF00}/fcmd {A9A9A9}| Ð¿Ð¾Ð´Ð´ÐµÑ€Ð¶ÐºÐ°: {FFFF00}@ByFilipp123")

    while true do
        wait(100)
        runPosted()
        local okT, errT = pcall(uiTick)
        if not okT then print("[FH] tick error: " .. tostring(errT)) end
    end
end

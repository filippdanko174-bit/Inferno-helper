
local okEv, ev = pcall(require, 'samp.events')
if not okEv then ev = require 'lib.samp.events' end

local encOk, encoding = pcall(require, 'encoding')
local enc8
if encOk and encoding then
    encoding.default = 'CP1251'
    enc8 = encoding.UTF8
end
local GUI_ENCODING_OK = enc8 ~= nil
local function toUi(s) if enc8 then return enc8:encode(s) end return s end
local function fromUi(s) if enc8 then return enc8:decode(s) end return s end
local function toGame(s) return s end
local function fromGame(s) return s end

local VERSION = "1 release"
local MAX_CHAT_LEN = 128
local SEND_GAP = 1100
local MAX_REPORTS = 15

local watchedId = nil
local reports = {}

local LOWER_MAP = {}
for b = 192, 223 do LOWER_MAP[string.char(b)] = string.char(b + 32) end
LOWER_MAP[string.char(168)] = string.char(184)
local function lower1251(s)
    return (s:lower():gsub("[\192-\223\168]", LOWER_MAP))
end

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
    if not ok then bmsg("�疇 籀瓣�禱簾簽羹 簽簾繭簸�穩癡簷羹 獺癡穩瓣疇簸 璽 繫�矇禱!") end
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
    if bindRunning then bmsg("�簾疆瓣癡簷疇簽羹 簾礙簾穩繩�穩癡藩 簿簸疇瓣羶瓣籀羅疇瓊簾 獺癡穩瓣� (癡禱癡 /fstop).") return end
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
    sampShowDialog(4109, "FH | �癡穩瓣疇簸",
        "{66CCFF}[ ���� ������ ]\n\n{33CC33}/fbind {FFFFFF}- 簾簷瓣疇禱羹穩簾疇 簾礙穩簾 獺癡穩瓣疇簸� (簽簾癟瓣�穩癡疇 癡 簿簸�璽礙� 獺疇癟 礙簾穫�穩瓣).\n\n" ..
        "{FFFFFF}�簾癟瓣�繡簷 簽璽簾癡 礙簾穫�穩瓣羶: 穩�獺簸�禱癡 {FFFF00}/癡穫藩{FFFFFF} -- 簾簷簿簸�璽癡禱癡簽羹 璽簽疇 簽簷簸簾礙癡 獺癡穩瓣� 簿簾 簾繩疇簸疇瓣癡.\n\n" ..
        "{66CCFF}/bnd add 癡穫藩 簷疇礙簽簷 {FFFFFF}- 簽簾癟瓣�簷羹 獺癡穩瓣 / 瓣簾獺�璽癡簷羹 簽簷簸簾礙籀.\n" ..
        "{FFFFFF}  �疇簽礙簾禱羹礙簾 簽簷簸簾礙 簽簸�癟籀 簸�癟瓣疇禱藩矇簷疇 {FFFF00}&{FFFFFF} (癡禱癡 {FFFF00};;{FFFFFF}), 穩�簿簸癡穫疇簸:\n" ..
        "{FFFF00}  /bnd add hi /aad �簸癡璽疇簷! & {wait(2000)} /aad ��礙 瓣疇禱�?\n" ..
        "{66CCFF}/bnd rm 癡穫藩 N {FFFFFF}- 籀瓣�禱癡簷羹 簽簷簸簾礙籀 N.\n" ..
        "{66CCFF}/bnd del 癡穫藩 {FFFFFF}- 籀瓣�禱癡簷羹 獺癡穩瓣 繹疇禱癡礙簾穫.\n" ..
        "{66CCFF}/bnd delay 癡穫藩 穫簽 {FFFFFF}- 簿�籀癟� 穫疇疆瓣籀 簽簷簸簾礙�穫癡 (300-10000, 簿簾 籀穫簾禱繩�穩癡臘 1100).\n" ..
        "{66CCFF}/bnd show 癡穫藩 {FFFFFF}- 簿簾礙�癟�簷羹 簽簷簸簾礙癡 獺癡穩瓣�.\n" ..
        "{66CCFF}/bnd list {FFFFFF}- 簽簿癡簽簾礙 璽簽疇繭 獺癡穩瓣簾璽.\n\n" ..
        "{9933FF}�簾瓣簽簷�穩簾璽礙癡 璽 簷疇礙簽簷疇: {FFFF00}{id}{FFFFFF} - ID 癡癟 礙簾穫�穩瓣羶 (/癡穫藩 12) 癡禱癡 ID 癡癟 /re,\n" ..
        "{FFFF00}{arg}{FFFFFF} - 璽簽繡 簿簾簽禱疇 礙簾穫�穩瓣羶, {FFFF00}{myid}{FFFFFF} 癡 {FFFF00}{mynick}{FFFFFF} - 璽�繪 ID 癡 穩癡礙,\n" ..
        "{FFFF00}{wait(穫簽)}{FFFFFF} - 簿�籀癟� 簿疇簸疇瓣 簽簷簸簾礙簾矇, {FFFF00}/fstop{FFFFFF} - 簾簽簷�穩簾璽癡簷羹 獺癡穩瓣.\n" ..
        "{9933FF}�穫藩: 禱�簷癡穩癡繹�, 繹癡繫簸羶 癡 _ (瓣簾 20 簽癡穫璽簾禱簾璽). �癡穫癡簷: " .. BIND_MAX .. " 獺癡穩瓣簾璽 簿簾 " .. BIND_LINES .. " 簽簷簸簾礙.",
        "��礙簸羶簷羹", "", 0)
end

local function bindAdd(name, text)
    if not name:match("^[%w_]+$") or #name > 20 then return false, "�穫藩: 禱�簷癡穩癡繹�, 繹癡繫簸羶 癡 _ (瓣簾 20 簽癡穫璽簾禱簾璽)." end
    name = name:lower()
    if bindBuiltin[name] or BIND_RESERVED[name] then return false, "�穫藩 /" .. name .. " 癟�穩藩簷簾 礙簾穫�穩瓣簾矇 繭疇禱簿疇簸�." end
    local b = binds[name]
    if not b then
        if #sortedBindNames() >= BIND_MAX then return false, "�簾簽簷癡瓊穩籀簷 禱癡穫癡簷 獺癡穩瓣簾璽: " .. BIND_MAX end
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
    if added == 0 then return false, "�癡繩疇瓊簾 穩疇 瓣簾獺�璽禱疇穩簾 (簿籀簽簷簾矇 簷疇礙簽簷 癡禱癡 禱癡穫癡簷 簽簷簸簾礙 " .. BIND_LINES .. ")." end
    if not binds[name] then binds[name] = b registerBind(name) end
    saveBinds()
    return true, string.format("�癡穩瓣 /%s: 瓣簾獺�璽禱疇穩簾 簽簷簸簾礙 %d (璽簽疇瓊簾 %d).", name, added, #b.lines), name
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
    local t = { "{33CC33}[+] �簾癟瓣�簷羹 穩簾璽羶矇 獺癡穩瓣" }
    for _, n in ipairs(ui.names) do
        t[#t + 1] = string.format("{FFFFFF}/%s {A9A9A9}- 簽簷簸簾礙: %d, 簿�籀癟� %d 穫簽", n, #binds[n].lines, binds[n].delay)
    end
    uiShow(D_MAIN, "FH | �癡穩瓣疇簸", table.concat(t, "\n"), "�羶獺簸�簷羹", "��礙簸羶簷羹", 2)
end

local function uiBind()
    if not binds[ui.sel] then return uiMain() end
    uiShow(D_BIND, "�癡穩瓣 /" .. ui.sel,
        "��簿籀簽簷癡簷羹\n�簾礙�癟�簷羹 簽簷簸簾礙癡\n�簾獺�璽癡簷羹 簽簷簸簾礙癡\n�瓣�禱癡簷羹 簽簷簸簾礙籀\n�癟穫疇穩癡簷羹 簿�籀癟籀\n{FF3333}�瓣�禱癡簷羹 獺癡穩瓣\n��癟�瓣",
        "�羶獺簸�簷羹", "��礙簸羶簷羹", 2)
end

local function uiAddPrompt()
    uiShow(D_ADD, "�癡穩瓣 /" .. ui.sel .. " | �簾獺�璽癡簷羹 簽簷簸簾礙癡",
        "�璽疇瓣癡簷疇 簷疇礙簽簷 簽簷簸簾礙癡 (礙簾穫�穩瓣� 癡禱癡 簽簾簾獺羅疇穩癡疇).\n�疇簽礙簾禱羹礙簾 簽簷簸簾礙 簽簸�癟籀 簸�癟瓣疇禱藩矇簷疇 {FFFF00};;\n{A9A9A9}�簾瓣簽簷�穩簾璽礙癡: {id} - ID, {arg} - 簷疇礙簽簷 簿簾簽禱疇 礙簾穫�穩瓣羶.",
        "�簾獺�璽癡簷羹", "��癟�瓣", 1)
end

uiHandlers[D_MAIN] = function(button, list)
    if button == 0 then return end
    if list == 0 then
        uiShow(D_NAME, "�簾璽羶矇 獺癡穩瓣", "�璽疇瓣癡簷疇 癡穫藩 礙簾穫�穩瓣羶 (禱�簷癡穩癡繹�, 繹癡繫簸羶, _):", "��禱疇疇", "��癟�瓣", 1)
    else
        ui.sel = ui.names[list]
        uiBind()
    end
end

uiHandlers[D_NAME] = function(button, _, input)
    if button == 0 then return uiMain() end
    local name = trim(input):lower()
    if not name:match("^[%w_]+$") or #name > 20 then
        bmsg("�穫藩: 禱�簷癡穩癡繹�, 繹癡繫簸羶 癡 _ (瓣簾 20 簽癡穫璽簾禱簾璽).")
        return uiShow(D_NAME, "�簾璽羶矇 獺癡穩瓣", "{FF3333}�疇璽疇簸穩簾疇 癡穫藩!\n{FFFFFF}��簷癡穩癡繹�, 繹癡繫簸羶, _ (瓣簾 20 簽癡穫璽簾禱簾璽):", "��禱疇疇", "��癟�瓣", 1)
    end
    if bindBuiltin[name] or BIND_RESERVED[name] then
        bmsg("�穫藩 /" .. name .. " 癟�穩藩簷簾 礙簾穫�穩瓣簾矇 繭疇禱簿疇簸�.")
        return uiShow(D_NAME, "�簾璽羶矇 獺癡穩瓣", "{FF3333}�穫藩 癟�穩藩簷簾 礙簾穫�穩瓣簾矇 繭疇禱簿疇簸�!\n{FFFFFF}�璽疇瓣癡簷疇 瓣簸籀瓊簾疇:", "��禱疇疇", "��癟�瓣", 1)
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
        uiShow(D_SHOW, "�癡穩瓣 /" .. ui.sel .. " | �簷簸簾礙癡", table.concat(t, "\n"), "��癟�瓣", "", 0)
    elseif list == 2 then uiAddPrompt()
    elseif list == 3 then
        local t = {}
        for i, l in ipairs(b.lines) do t[i] = i .. ". " .. l end
        uiShow(D_LINES, "�癡穩瓣 /" .. ui.sel .. " | ��礙籀臘 簽簷簸簾礙籀 籀瓣�禱癡簷羹?", table.concat(t, "\n"), "�瓣�禱癡簷羹", "��癟�瓣", 2)
    elseif list == 4 then
        uiShow(D_DELAY, "�癡穩瓣 /" .. ui.sel .. " | ��籀癟�",
            string.format("��籀癟� 穫疇疆瓣籀 簽簷簸簾礙�穫癡 璽 穫簽 (300-10000).\n�疇矇繩�簽: %d", b.delay), "�簾簷簾璽簾", "��癟�瓣", 1)
    elseif list == 5 then
        uiShow(D_CONF, "�瓣�禱疇穩癡疇 獺癡穩瓣�", "�瓣�禱癡簷羹 獺癡穩瓣 /" .. ui.sel .. " 繹疇禱癡礙簾穫?", "��", "�疇簷", 0)
    else uiMain() end
end

uiHandlers[D_SHOW] = function() uiBind() end

uiHandlers[D_LINES] = function(button, list)
    local b = binds[ui.sel]
    if button == 1 and b and b.lines[list + 1] then
        table.remove(b.lines, list + 1)
        if #b.lines == 0 then
            bindDelete(ui.sel)
            bmsg("�簷簸簾礙 穩疇 簾簽簷�禱簾簽羹, 獺癡穩瓣 籀瓣�禱繡穩.")
            return uiMain()
        end
        saveBinds()
        bmsg("�簷簸簾礙� 籀瓣�禱疇穩�.")
    end
    uiBind()
end

uiHandlers[D_DELAY] = function(button, _, input)
    local ms = tonumber(trim(input))
    if button == 1 and binds[ui.sel] then
        if ms and ms >= 300 and ms <= 10000 then
            binds[ui.sel].delay = math.floor(ms)
            saveBinds()
            bmsg(string.format("��籀癟� 獺癡穩瓣� /%s: %d 穫簽.", ui.sel, ms))
        else bmsg("�籀疆穩簾 繩癡簽禱簾 簾簷 300 瓣簾 10000.") end
    end
    uiBind()
end

uiHandlers[D_CONF] = function(button)
    if button == 1 and binds[ui.sel] then
        bindDelete(ui.sel)
        bmsg("�癡穩瓣 /" .. ui.sel .. " 籀瓣�禱繡穩.")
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
            if not name then bmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /bnd add 癡穫藩 簷疇礙簽簷") return end
            local _, msg = bindAdd(name, text)
            bmsg(msg)
        elseif sub == "del" then
            local name = trim(rest):lower()
            if not binds[name] then bmsg("�癡穩瓣 穩疇 穩�矇瓣疇穩: " .. name) return end
            binds[name] = nil
            pcall(sampUnregisterChatCommand, name)
            saveBinds()
            bmsg("�癡穩瓣 /" .. name .. " 籀瓣�禱繡穩.")
        elseif sub == "rm" then
            local name, n = rest:match("^(%S+)%s+(%d+)$")
            name = name and name:lower()
            local b = name and binds[name]
            n = tonumber(n)
            if not b or not b.lines[n] then bmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /bnd rm 癡穫藩 N (穩簾穫疇簸 簽簷簸簾礙癡 癡癟 /bnd show)") return end
            table.remove(b.lines, n)
            if #b.lines == 0 then
                binds[name] = nil
                pcall(sampUnregisterChatCommand, name)
                bmsg("�簷簸簾礙 穩疇 簾簽簷�禱簾簽羹, 獺癡穩瓣 /" .. name .. " 籀瓣�禱繡穩.")
            else bmsg("�簷簸簾礙� " .. n .. " 籀瓣�禱疇穩�.") end
            saveBinds()
        elseif sub == "delay" then
            local name, ms = rest:match("^(%S+)%s+(%d+)$")
            name = name and name:lower()
            ms = tonumber(ms)
            if not name or not binds[name] or not ms or ms < 300 or ms > 10000 then
                bmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /bnd delay 癡穫藩 穫簽 (300-10000)") return
            end
            binds[name].delay = ms
            saveBinds()
            bmsg(string.format("��籀癟� 獺癡穩瓣� /%s: %d 穫簽.", name, ms))
        elseif sub == "show" then
            local name = trim(rest):lower()
            local b = binds[name]
            if not b then bmsg("�癡穩瓣 穩疇 穩�矇瓣疇穩: " .. name) return end
            bmsg(string.format("/%s (簿�籀癟� %d 穫簽):", name, b.delay))
            for i, l in ipairs(b.lines) do sampAddChatMessage(string.format("{FFFF00}%d. {FFFFFF}%s", i, l), -1) end
        elseif sub == "list" then
            local names = sortedBindNames()
            if #names == 0 then bmsg("�癡穩瓣簾璽 簿簾礙� 穩疇簷. �簿簸�璽礙�: /binder") return end
            bmsg("��繪癡 獺癡穩瓣羶: /" .. table.concat(names, ", /"))
        else
            bindHelp()
        end
    end)
end

local LITE_DEFAULT = false
local cfg = {
    automp = true,
    accent = { 0.26, 0.62, 0.96 },
    bg = { 0.07, 0.08, 0.10 },
    alpha = 0.97,
    lite = LITE_DEFAULT,
    aiUrl = "https://api.openai.com/v1/chat/completions",
    aiKey = "",
    aiModel = "gpt-4o-mini",
    aiPrompt = "�羶 簿簾穫簾羅穩癡礙 �瓣穫癡穩癡簽簷簸�簷簾簸� SA-MP 簽疇簸璽疇簸�. �簷璽疇簷羹 癡瓊簸簾礙籀 穩� 簸疇簿簾簸簷 璽疇疆禱癡璽簾 癡 簿簾 瓣疇禱籀 簾瓣穩癡穫 礙簾簸簾簷礙癡穫 簽簾簾獺羅疇穩癡疇穫 (瓣簾 100 簽癡穫璽簾禱簾璽), 獺疇癟 markdown. �簽禱癡 瓣�穩穩羶繭 穫�禱簾 - 簿簾簿簸簾簽癡 籀簷簾繩穩癡簷羹 ID 穩�簸籀繪癡簷疇禱藩. �疇 璽羶瓣籀穫羶璽�矇 簿簸�璽癡禱� 癡 穩疇 簾獺疇羅�矇 穩�礙�癟�穩癡矇.",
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
    "�瓣簸�璽簽簷璽籀矇簷疇! ��繪� 疆�禱簾獺� 簿簸癡穩藩簷�, 簸�癟獺癡簸�疇穫簽藩.",
    "�疇簸疇瓣�穩簾 穩� 簸�簽簽穫簾簷簸疇穩癡疇 簽簷�簸繪疇矇 �瓣穫癡穩癡簽簷簸�繹癡癡.",
    "�簷簾繩穩癡簷疇, 簿簾疆�禱籀矇簽簷�: ID 穩�簸籀繪癡簷疇禱藩 癡 繩簷簾 簿簸簾癡癟簾繪禱簾.",
    "��簸籀繪疇穩癡矇 穩疇 簾獺穩�簸籀疆疇穩簾.",
    "�瓊簸簾礙 穩�礙�癟�穩, 簽簿�簽癡獺簾 癟� 簾獺簸�羅疇穩癡疇!",
    "� 簷�礙癡穫 璽簾簿簸簾簽簾穫 簾獺簸�簷癡簷疇簽羹 穩� 繫簾簸籀穫 簿簸簾疇礙簷�.",
    "�簸癡藩簷穩簾矇 癡瓊簸羶 穩� 穩�繪疇穫 簽疇簸璽疇簸疇!",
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
    if text == "" then return false, "�籀簽簷簾矇 繪�獺禱簾穩." end
    if #templates >= TPL_MAX then return false, "�癡穫癡簷 繪�獺禱簾穩簾璽: " .. TPL_MAX end
    templates[#templates + 1] = text:sub(1, TPL_LEN)
    saveTemplates()
    return true, "��獺禱簾穩 瓣簾獺�璽禱疇穩 (璽簽疇瓊簾 " .. #templates .. ")."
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
            if st == "failed" or st == "canceled" then return nil, "癟�簿簸簾簽 穩疇 璽羶簿簾禱穩疇穩" end
            if os.clock() - t0 > 40 then pcall(function() h:cancel() end) return nil, "簷�矇穫�籀簷 簾簷璽疇簷� (40 簽)" end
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
    return nil, "穩疇簷 簽簿簾簽簾獺� 簾簷簿簸�璽癡簷羹 癟�簿簸簾簽 (穩籀疆穩羶 effil+requests, ssl.https 癡禱癡 curl). �簾穫�穩瓣� /aidiag 簿簾礙�疆疇簷, 繩簷簾 疇簽簷羹"
end

function AI.ask(system, user, cb)
    if AI.busy then cb(false, "簿簸疇瓣羶瓣籀羅癡矇 癟�簿簸簾簽 疇羅繡 癡瓣繡簷") return end
    if not AI.ready() then cb(false, "穩疇 癟�簿簾禱穩疇穩羶 �瓣簸疇簽 API 癡 礙禱臘繩 (/fh - ��簽簷簸簾矇礙癡 癡禱癡 /aiset)") return end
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
            if code == 0 then return false, "穩疇簷 簽璽藩癟癡: " .. tostring(text):sub(1, 80) end
            local okJ, data = pcall(dec, text)
            if not okJ or type(data) ~= "table" then return false, "簾簷璽疇簷 穩疇 JSON (礙簾瓣 " .. tostring(code) .. ")" end
            if type(data.error) == "table" and data.error.message then return false, "API: " .. tostring(data.error.message):sub(1, 100) end
            local msg = data.choices and data.choices[1] and data.choices[1].message
            local content = msg and msg.content
            if type(content) ~= "string" or content == "" then return false, "簿籀簽簷簾矇 簾簷璽疇簷 (礙簾瓣 " .. tostring(code) .. ")" end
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
    fmsg("�簽簷羹: " .. (#have > 0 and table.concat(have, ", ") or "穩癡繩疇瓊簾"))
    fmsg("�疇簷: " .. table.concat(miss, ", "))
    fmsg("encodeJson: " .. (encodeJson and "瓣�" or "穩疇簷 (穫癡穩癡-JSON)") .. ", io.popen: " .. (io.popen and "瓣�" or "穩疇簷"))
end

function AI.suggest(r, cb)
    AI.status = "�� 瓣籀穫�疇簷..."
    AI.ask(cfg.aiPrompt, "�疇簿簾簸簷 簾簷 癡瓊簸簾礙� " .. r.name .. ": " .. r.text, function(ok, text)
        AI.status = ok and "�簷璽疇簷 瓊簾簷簾璽, 簿簸簾璽疇簸羹簷疇 癡 簾簷簿簸�璽羹簷疇." or ("�繪癡獺礙�: " .. tostring(text))
        if ok then AI.result = { id = r.id, text = text } end
        cb(ok, text)
    end)
end

function AI.test()
    AI.status = "�簸簾璽疇簸藩臘 簽璽藩癟羹..."
    AI.ask(cfg.aiPrompt, "�簸癡璽疇簷! �簷璽疇簷羹 簾瓣穩癡穫 礙簾簸簾簷礙癡穫 簿簸疇瓣禱簾疆疇穩癡疇穫.", function(ok, text)
        AI.status = ok and ("��獺簾簷�疇簷: " .. text) or ("�繪癡獺礙�: " .. tostring(text))
    end)
end

function AI.cmdAsk(p)
    local id = (p or ""):match("^(%d+)")
    local r
    for _, x in ipairs(reports) do
        if not id or x.id == id then r = x break end
    end
    if not r then fmsg("�疇簿簾簸簷 穩疇 穩�矇瓣疇穩. �簿癡簽簾礙: /reports") return end
    fmsg("�簿簸�繪癡璽�臘 �� 簿簸簾 簸疇簿簾簸簷 簾簷 " .. r.name .. "...")
    AI.suggest(r, function(ok, text)
        fmsg("��: " .. tostring(text))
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
        fmsg("/aiset url|key|model|prompt 癟穩�繩疇穩癡疇. �疇矇繩�簽: 礙禱臘繩 " .. (trim(cfg.aiKey) ~= "" and "癟�瓣�穩" or "穩疇 癟�瓣�穩") ..
            ", 穫簾瓣疇禱羹 " .. cfg.aiModel .. ". �簸簾璽疇簸礙�: /ai ID")
        return
    end
    cfg[f] = v:gsub("[\r\n]+", " ")
    saveCfg()
    fmsg("��: " .. k .. " 簽簾繭簸�穩疇穩簾.")
end

local function uiReports()
    if #reports == 0 then
        fmsg("�疇簿簾簸簷簾璽 簿簾礙� 穩疇簷.")
        return
    end
    local t = {}
    for i, r in ipairs(reports) do
        t[i] = string.format("{FFFF00}[%s] {FFFFFF}%s: {A9A9A9}%s", r.id, r.name, r.text)
    end
    uiShow(D_RLIST, "FH | �簾簽禱疇瓣穩癡疇 簸疇簿簾簸簷羶", table.concat(t, "\n"), "�簷璽疇簷癡簷羹", "��礙簸羶簷羹", 2)
end

local D_RTPL = 4147
local function findReport(id)
    for _, r in ipairs(reports) do if r.id == id then return r end end
end

local function uiTemplatesFor(r)
    local t = { "{33CC33}��簿癡簽�簷羹 簽璽簾矇 簾簷璽疇簷" }
    for _, x in ipairs(templates) do t[#t + 1] = "{FFFFFF}" .. x end
    uiShow(D_RTPL, "�簷璽疇簷: " .. r.name .. "[" .. r.id .. "]", table.concat(t, "\n"), "�簷簿簸�璽癡簷羹", "��癟�瓣", 2)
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
        uiShow(D_RREPLY, "�簷璽疇簷 癡瓊簸簾礙籀 " .. r.name .. "[" .. r.id .. "]",
            "��禱簾獺�: " .. r.text .. "\n\n�璽疇瓣癡簷疇 簾簷璽疇簷 (籀矇瓣繡簷 繩疇簸疇癟 /pm):", "�簷簿簸�璽癡簷羹", "��癟�瓣", 1)
    elseif templates[list] then
        replyTo(r.id, templates[list])
    end
end

uiHandlers[D_RREPLY] = function(button, _, input)
    if button == 1 and ui.replyId and replyTo(ui.replyId, input) then return end
    uiReports()
end

local gw = { active = false, last = false, word = "", prize = "", stat = nil, amount = nil, t0 = 0 }
local GW_TAG = "[��癟瓣�繩�]"
local GW_IGNORE_NAMES = { Admin = true, Utka_News = true }

local PRIZE_TYPES = {
    { 7,  "bank", "獺�穩礙", "瓣疇穩羹瓊癡", "money", "簸籀獺" },
    { 1,  "lvl", "禱璽禱", "籀簸簾璽疇穩羹", "level" },
    { 3,  "mat", "穫�簷" },
    { 6,  "exp", "簾簿羶簷" },
    { 2,  "癟�礙簾穩" },
    { 5,  "sim", "簽癡穫", "穩簾穫疇簸" },
    { 12, "box", "獺簾礙簽" },
    { 13, "kung", "礙籀穩瓊" },
    { 14, "kick", "礙癡礙" },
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
    local lines = { string.format("/aad %s �簾獺疇瓣癡簷疇禱羹 - %s! �簸疇穫藩: %d 簽疇礙.", GW_TAG, name, sec) }
    if gw.stat then
        lines[#lines + 1] = string.format("/pm %s �簾癟瓣簸�璽禱藩臘, 璽羶 簿疇簸璽羶矇! �簸癡癟 簽疇矇繩�簽 獺籀瓣疇簷 璽羶瓣�穩.", id)
        lines[#lines + 1] = string.format("/setstat %s %d %s", id, gw.stat, gw.amount)
        lines[#lines + 1] = string.format("/pm %s �簸癡癟 璽羶瓣�穩, 簿簸癡藩簷穩簾矇 癡瓊簸羶!", id)
    else
        fmsg(string.format("{FFFF00}�羶瓣�矇簷疇 簿簸癡癟 璽簸籀繩穩籀臘: %s [%s] -> %s", name, id, gw.prize))
        lines[#lines + 1] = string.format("/pm %s �簾癟瓣簸�璽禱藩臘, 璽羶 簿疇簸璽羶矇! �簸癡癟 璽羶瓣�穫 璽 獺禱癡疆�矇繪疇疇 璽簸疇穫藩.", id)
    end
    if isLast then lines[#lines + 1] = "/aad " .. GW_TAG .. " ��癟瓣�繩� 癟�璽疇簸繪疇穩�, 簽簿�簽癡獺簾 璽簽疇穫 癟� 籀繩�簽簷癡疇!" end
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
        fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /" .. (isLast and "gwlast" or "gw") .. " 簽禱簾璽簾 | 簿簸癡癟   (穩�簿簸癡穫疇簸: /gw 礙簾簷癡礙 | 獺�穩礙 500000)")
        return
    end
    gw.word, gw.prize, gw.last = lower1251(word), prize, isLast
    gw.stat, gw.amount = parsePrize(prize)
    gw.t0 = os.clock()
    gw.active = true
    local head = isLast and "�����! " or ""
    sendSeq({
        string.format("/aad %s %s�簸癡癟: %s", GW_TAG, head, prize),
        string.format("/aad %s �簷簾 簿疇簸璽羶穫 簾簷簿簸�璽癡簷 璽 /rep 簽禱簾璽簾 竄%s罈 - 簷簾簷 簿簾獺疇瓣癡禱!", GW_TAG, word),
    }, SEND_GAP)
    if gw.stat then
        fmsg(string.format("��癟瓣�繩� 癟�簿籀羅疇穩�. �禱簾璽簾: {FFFF00}%s{FFFFFF}. �簸癡癟 璽羶瓣�簽簷簽藩 簽�穫 (簽簷�簷� %d, 礙簾禱-璽簾 %s).", word, gw.stat, gw.amount))
    else
        fmsg(string.format("��癟瓣�繩� 癟�簿籀羅疇穩�. �禱簾璽簾: {FFFF00}%s{FFFFFF}. �癡簿 簿簸癡癟� 穩疇 簸�簽簿簾癟穩�穩 - 璽羶瓣�璽�簷羹 簿簸癡瓣繡簷簽藩 璽簸籀繩穩籀臘.", word))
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
    uiShow(D_Z, "FH | ��穩藩簷羹", table.concat(t, "\n"), "��穩藩簷羹", "��礙簸羶簷羹", 2)
end

uiHandlers[D_Z] = function(button, list)
    if button == 0 then return end
    local c = CLAIMS[list + 1]
    if c then claim(c[2]) end
end

local D_EV, D_FR, D_FRACT, D_NOTES, D_NOTE, D_NOTEADD = 4140, 4141, 4142, 4144, 4145, 4146
local D_EVPRIZE = 4149

local EVENTS = {
    { "svet", "�璽疇簷簾繫簾簸", "�疇疆癡穫 礙 繫癡穩癡繪籀 穩� 竄�疇禱繡穩羶矇罈 癡 癟�穫癡簸�疇穫 穩� 竄�簸�簽穩羶矇罈.", "�簷簾 瓣璽癡穩籀禱簽藩 穩� 礙簸�簽穩羶矇 - 璽羶禱疇簷�疇簷. �簾獺疇疆瓣�疇簷 簿疇簸璽羶矇 穩� 繫癡穩癡繪疇." },
    { "poliv", "�簾禱癡璽�禱礙�", "�籀疆穩簾 籀瓣疇簸疆�簷羹簽藩 穩� 礙簸羶繪疇, 簿簾礙� 璽�簽 簿簾禱癡璽�臘簷 癡癟 ���.", "�簸籀疆癡疇 癡 簷簾禱繩礙癡 癟�簿簸疇羅疇穩羶. �簾獺疇疆瓣�疇簷 簿簾簽禱疇瓣穩癡矇 簾簽簷�璽繪癡矇簽藩." },
    { "derbi", "�疇簸獺癡", "��瓣癡穫簽藩 璽 穫�繪癡穩羶 癡 簷�簸�穩癡簷疇簽羹 穩� �簸疇穩疇.", "�簾獺疇疆瓣�疇簷 簷簾簷, 繩羹藩 穫�繪癡穩� 簾簽簷�禱�簽羹 穩� 繭簾瓣籀 簿簾簽禱疇瓣穩疇矇." },
    { "pryat", "�簸藩簷礙癡", "�簸藩繩羹簷疇簽羹 簾簷 璽疇瓣籀羅疇瓊簾 瓊瓣疇 籀瓊簾瓣穩簾 穩� 禱簾礙�繹癡癡.", "�簾 礙簾穫�穩瓣疇 穫簾疆穩簾 簿簾禱羹癟簾璽�簷羹簽藩 穫�簽礙�穫癡 癡 �穩癡穫�繹癡藩穫癡." },
    { "parkur", "��簸礙籀簸", "�簷簾 獺羶簽簷簸疇疇 璽簽疇繭 瓣簾獺疇簸繡簷簽藩 瓣簾 璽疇簸繪癡穩羶 簿�簸礙籀簸-癟簾穩羶?", "�疇癟 簾簸籀疆癡藩, 簿簾穫疇繭 瓣簸籀瓊癡穫 癡 獺�瓊簾璽." },
    { "rulet", "�籀簽簽礙�藩 簸籀禱疇簷礙�", "�簽簷�繡穫 璽 簽簷簸簾矇 癡 簿簾 簾繩疇簸疇瓣癡 簿羶簷�疇穫 籀瓣�繩籀.", "�簷簸簾矇 穩疇 穩�簸籀繪�簷羹, 簾簸籀疆癡疇 癡 �穩癡穫�繹癡癡 穩疇 癡簽簿簾禱羹癟簾璽�簷羹." },
    { "kovsh", "�簾穩礙癡 簾簷 �簾璽繪�", "�瓊簸簾礙癡 穩� 礙璽�瓣簸簾繹癡礙禱�繭 籀璽簾簸�繩癡璽�臘簷簽藩 簾簷 �疇禱癡礙� 簽 礙簾璽繪簾穫.", "��瓊癡, 簸疇穫簾穩簷 穫�繪癡穩 癡 簽簷簾簸簾穩穩癡矇 簽簾繫簷 癟�簿簸疇羅疇穩羶. �羶疆癡璽�疇簷 簿簾簽禱疇瓣穩癡矇." },
    { "myaso", "�藩簽簾簸籀獺礙�", "�疇瓊�疇穫 簿簾 禱簾礙�繹癡癡 癡 籀繭簾瓣癡穫 簾簷 獺疇穩癟簾簿癡禱羶 璽疇瓣籀羅疇瓊簾.", "�疇癟 簾簸籀疆癡藩, 獺簸簾穩癡 癡 穫�簽簾礙. �簾獺疇疆瓣�疇簷 簿簾簽禱疇瓣穩癡矇 璽羶疆癡璽繪癡矇." },
    { "dogon", "�簾瓊簾穩藩禱礙癡", "�疇瓣籀羅癡矇 瓊簾穩癡簷簽藩 癟� 癡瓊簸簾礙�穫癡.", "�簾瓊簾 籀瓣�簸癡禱癡 礙籀禱�礙簾穫 - 簷簾簷 璽羶獺羶禱. �穩癡穫�繹癡癡 癡 獺�瓊癡 癟�簿簸疇羅疇穩羶." },
    { "car", "��簸羹 瓊簾簸羶", "��獺疇簸癡簷疇簽羹 穩� 璽疇簸繪癡穩籀 瓊簾簸羶 癡癟 簾獺繳疇礙簷簾璽 癡 瓣疇簸疆癡簷疇簽羹.", "�簾禱羹礙簾 礙籀禱�礙癡, 獺疇癟 簾簸籀疆癡藩 癡 穫�簽簾礙. �簾獺疇疆瓣�疇簷 簷簾簷, 礙簷簾 簾簽簷�禱簽藩 穩�璽疇簸繭籀." },
    { "parash", "�簸羶疆礙癡 簽 簿�簸�繪臘簷簾穫", "�簽疇 簿簾禱籀繩�臘簷 簿�簸�繪臘簷羶 癡 簿簸癡癟疇穫禱藩臘簷簽藩 穩� 穫疇簷礙籀 璽疇瓣籀羅疇瓊簾.", "�簸簾穫�癟�禱 癡禱癡 簸�癟獺癡禱簽藩 - 璽羶獺羶禱. ��疆穩� 簷簾繩穩簾簽簷羹." },
    { "digl", "�簾簸簾禱羹 �癡瓊禱�", "��疆瓣簾穫籀 璽羶瓣�繡簷簽藩 Deagle.", "�籀疆穩簾 籀獺簸�簷羹 璽簽疇繭 簽簾簿疇簸穩癡礙簾璽. �簾獺疇疆瓣�疇簷 簿簾簽禱疇瓣穩癡矇 疆癡璽簾矇." },
    { "sultan", "�璽疇簸穩癡簽羹 簾簷 �籀禱簷�穩�", "�瓊簸簾礙癡 璽 簽簷簸簾臘, 璽疇瓣籀羅癡矇 疇瓣疇簷 穩� 穫�繪癡穩疇.", "�簾瓊簾 癟�瓣疇禱癡 - 簷簾簷 璽羶獺羶禱. �籀疆穩簾 璽簾璽簸疇穫藩 簿簾瓣簿簸羶瓊穩籀簷羹." },
    { "paint", "�疇矇穩簷獺簾禱", "��疆瓣羶矇 簽�穫 癟� 簽疇獺藩, 簽繩癡簷�臘簷簽藩 籀獺癡矇簽簷璽�.", "�簾獺疇疆瓣�疇簷 簷簾簷, 籀 礙簾瓊簾 璽 礙簾穩繹疇 獺簾禱羹繪疇 繫簸�瓊穫疇穩簷簾璽." },
    { "krug", "�簸籀瓊 �穫疇簸簷癡", "�瓊簸簾礙癡 璽簽簷�臘簷 礙簸籀瓊簾穫, 璽疇瓣籀羅癡矇 璽羶瓣�繡簷 Deagle 簽 簾瓣穩癡穫 簿�簷簸簾穩簾穫.", "��瓣�繩� - 璽羶簽簷簸疇禱癡簷羹 璽 簾簿簿簾穩疇穩簷�." },
    { "infern", "�簾瓊簾穩癡 �穩繫疇簸穩籀簽", "��矇瓣癡簷疇 穩� 礙�簸簷疇 �穡���� INFERNUS 璽疇瓣籀羅疇瓊簾 癡 簿疇簸疇瓣�矇簷疇 疇穫籀 1 簸籀獺禱羹: /pay {id} 1.", "�癡簷羶 癡 簿簾穫疇繭癡 癟�簿簸疇羅疇穩羶. �簾獺疇疆瓣�疇簷 簿疇簸璽羶矇, 礙簷簾 簿疇簸疇瓣�禱." },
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
        if not id then fmsg("�籀疆疇穩 ID 璽疇瓣籀羅疇瓊簾: /ev " .. e[1] .. " ID [簿簸癡癟]") return end
    end
    prize = trim(prize or "")
    local lines = {
        string.format("/aad [��] �穩癡穫�穩癡疇, 癡瓊簸簾礙癡! �礙簾簸簾 簽簷�簸簷籀疇簷 穫疇簸簾簿簸癡藩簷癡疇 竄%s罈.", e[2]),
    }
    for k = 3, #e do
        lines[#lines + 1] = "/aad [��] " .. e[k]:gsub("{id}", id or "")
    end
    if prize ~= "" then lines[#lines + 1] = "/aad [��] �簸癡癟 簿簾獺疇瓣癡簷疇禱臘: " .. prize .. "." end
    lines[#lines + 1] = "/aad [��] �繩�簽簷癡疇 簽璽簾獺簾瓣穩簾疇 瓣禱藩 璽簽疇繭. �瓣癡簷疇 簾簷礙簸羶簷癡藩 簷疇禱疇簿簾簸簷�."
    lines[#lines + 1] = "/aad [��] ��簸籀繪癡簷疇禱癡 簿簸�璽癡禱 �� 獺籀瓣籀簷 籀瓣�禱疇穩羶 獺疇癟 簿簸�璽� 穩� 簿簸癡癟."
    sendSeq(lines, SEND_GAP, cfg.automp and function() armAutoMp() end or nil)
end

local function uiEvents()
    local t = {}
    for i, e in ipairs(EVENTS) do t[i] = string.format("{FFFFFF}%s {A9A9A9}(/ev %s)", e[2], e[1]) end
    uiShow(D_EV, "FH | �疇簸簾簿簸癡藩簷癡藩", table.concat(t, "\n"), "�獺繳藩璽癡簷羹", "��礙簸羶簷羹", 2)
end

uiHandlers[D_EV] = function(button, list)
    if button == 0 then return end
    local e = EVENTS[list + 1]
    if not e then return end
    ui.evPick = e
    uiShow(D_EVPRIZE, "FH | �簸癡癟 瓣禱藩 �� 竄" .. e[2] .. "罈",
        "{FFFFFF}�璽疇瓣癡簷疇 簿簸癡癟 (穫簾疆穩簾 簾簽簷�璽癡簷羹 簿籀簽簷羶穫).\n" ..
        (e[1] == "infern" and "{FFCC00}�禱藩 羸簷簾瓊簾 ��: ID 璽疇瓣籀羅疇瓊簾, 癟�簷疇穫 簿簸癡癟. �簸癡穫疇簸: 55 5礙礙\n" or "{A9A9A9}�簸癡穫疇簸: 5礙礙"),
        "�獺繳藩璽癡簷羹", "��癟�瓣", 1)
end

uiHandlers[D_EVPRIZE] = function(button, _, input)
    local e = ui.evPick
    ui.evPick = nil
    if button == 0 or not e then return uiEvents() end
    announceEvent(e, input or "")
end

local FRACTIONS = {
    { "rus", "�籀簽簽礙�藩 穫�繫癡藩", 14, "mafia" }, { "jap", "�簿簾穩簽礙�藩 穫�繫癡藩", 6, "mafia" }, { "ita", "�簷�禱羹藩穩簽礙�藩 穫�繫癡藩", 5, "mafia" },
    { "fun", "�簾繭簾簸簾穩穩簾疇 獺臘簸簾", 23, "mafia" }, { "out", "Outlaws MC", 28, "mafia" },
    { "rif", "Rifa Gang", 18, "gang" }, { "bal", "Ballas Gang", 12, "gang" }, { "azt", "Aztec Gang", 17, "gang" },
    { "gro", "Grove Street", 15, "gang" }, { "vag", "LS Vagos", 13, "gang" },
    { "arm", "�簸穫癡藩 ��", 3, "gov" }, { "hos", "�簾禱羹穩癡繹� ��", 4, "gov" }, { "mer", "�羸簸癡藩", 7, "gov" },
    { "rad", "��瓣癡簾繹疇穩簷簸", 16, "gov" }, { "swt", "S.W.A.T", 25, "gov" }, { "gov", "�簸�璽癡簷疇禱羹簽簷璽簾", 26, "gov" },
    { "lsp", "LSPD", 1, "gov" }, { "fbi", "FBI", 2, "gov" }, { "rcp", "RCPD", 27, "gov" }, { "sud", "�疇簸繭簾璽穩羶矇 簽籀瓣", 29, "gov" },
}
local RULES_BY_KIND = { mafia = "簿簸�璽癡禱 獺癡癟璽�簸簾璽", gang = "簿簸�璽癡禱 礙�簿簷簾璽", gov = "簾獺羅癡繭 簿簸�璽癡禱 禱癡瓣疇簸簾璽" }

local function fractionByKey(key)
    key = lower1251(key or "")
    for _, f in ipairs(FRACTIONS) do if f[1] == key then return f end end
end

local function recruit(f)
    sendSeq({
        "/o [��獺簾簸] �穩癡穫�穩癡疇! �簷礙簸羶簷 穩�獺簾簸 璽 竄" .. f[2] .. "罈.",
        "/o [��獺簾簸] �簾瓣�矇簷疇 癟�藩璽礙籀 繩疇簸疇癟 /rep +.",
    }, 2500)
end

local function tryoutAad(f)
    sendSeq({
        "/aad [�簷獺簾簸] �穩癡穫�穩癡疇! �簸簾繭簾瓣癡簷 簾簷獺簾簸 穩� 簿簾簽簷 禱癡瓣疇簸�: " .. f[2] .. ".",
        "/aad [�簷獺簾簸] �簸疇獺簾璽�穩癡藩: 璽簾癟簸�簽簷 13+, 簽璽藩癟羹 ��, 癟穩�穩癡疇 " .. RULES_BY_KIND[f[4]] .. ".",
        "/aad [�簷獺簾簸] �瓣癡簷疇 簾簷礙簸羶簷癡藩 簷疇禱疇簿簾簸簷�.",
    }, SEND_GAP, function()
        if cfg.automp then armAutoMp() else sampSetChatInputText("/mp ") sampSetChatInputEnabled(true) end
    end)
end

local function tryoutO(f)
    sendSeq({
        "/o [�簷獺簾簸] �瓣繡簷 簾簷獺簾簸 穩� 簿簾簽簷 禱癡瓣疇簸�: " .. f[2] .. ".",
        "/o [�簷獺簾簸] �籀疆穩簾: 13+, 簽璽藩癟羹 ��, 癟穩�穩癡疇 " .. RULES_BY_KIND[f[4]] .. ".",
        "/o [�簷獺簾簸] �疇禱�臘羅癡疇 - 簿癡繪癡簷疇 /gomp.",
    }, 2500, function()
        if cfg.automp then armAutoMp() else sampSetChatInputText("/mp ") sampSetChatInputEnabled(true) end
    end)
end

local function tempLeader(f) safeSend("/templeader " .. f[3]) end

local function uiFractions()
    local t = {}
    for i, f in ipairs(FRACTIONS) do t[i] = string.format("{FFFFFF}%s {A9A9A9}(%s)", f[2], f[1]) end
    uiShow(D_FR, "FH | �簸�礙繹癡癡", table.concat(t, "\n"), "�羶獺簸�簷羹", "��礙簸羶簷羹", 2)
end

uiHandlers[D_FR] = function(button, list)
    if button == 0 then return end
    local f = FRACTIONS[list + 1]
    if not f then return uiFractions() end
    ui.fr = list + 1
    uiShow(D_FRACT, f[2],
        "��獺簾簸 (璽 簾獺羅癡矇 繩�簷 /o)\n�簷獺簾簸 穩� 禱癡瓣疇簸� (/aad)\n�簷獺簾簸 穩� 禱癡瓣疇簸� (簾獺羅癡矇 繩�簷 /o)\n�癟藩簷羹 璽簸疇穫疇穩穩籀臘 禱癡瓣疇簸礙籀 簽疇獺疇\n��癟�瓣",
        "�羶獺簸�簷羹", "��礙簸羶簷羹", 2)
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
    if not ok then fmsg("�疇 籀瓣�禱簾簽羹 簽簾繭簸�穩癡簷羹 癟�穫疇簷礙癡 璽 繫�矇禱!") end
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
    if title == "" or #title > 40 then return false, "��癟璽�穩癡疇: 瓣簾 40 簽癡穫璽簾禱簾璽." end
    local n = findNote(title)
    if not n then
        if #notes >= NOTE_MAX then return false, "�癡穫癡簷 癟�穫疇簷簾礙: " .. NOTE_MAX end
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
        return false, "�籀簽簷簾矇 簷疇礙簽簷, 穩癡繩疇瓊簾 穩疇 瓣簾獺�璽禱疇穩簾."
    end
    saveNotes()
    return true, string.format("��穫疇簷礙� 竄%s罈: 瓣簾獺�璽禱疇穩簾 簽簷簸簾礙 %d (璽簽疇瓊簾 %d).", n.title, added, #n.lines)
end

local function uiNotes()
    local t = { "{33CC33}[+] �簾璽�藩 癟�穫疇簷礙�" }
    for _, n in ipairs(notes) do t[#t + 1] = string.format("{FFFFFF}%s {A9A9A9}- 簽簷簸簾礙: %d", n.title, #n.lines) end
    uiShow(D_NOTES, "FH | �簿�簸瓊�禱礙癡", table.concat(t, "\n"), "�簷礙簸羶簷羹", "��礙簸羶簷羹", 2)
end

uiHandlers[D_NOTES] = function(button, list)
    if button == 0 then return end
    if list == 0 then
        uiShow(D_NOTEADD, "�簾璽�藩 癟�穫疇簷礙�",
            "�簾簸穫�簷: 穩�癟璽�穩癡疇 | 簷疇礙簽簷\n�疇簽礙簾禱羹礙簾 簽簷簸簾礙 簸�癟瓣疇禱藩矇簷疇 {FFFF00};;\n{A9A9A9}�簸癡穫疇簸: �簾簸穫羶 | �籀瓣穩癡 - 1 繩�簽 ;; �羶繭簾瓣穩羶疇 - 1.5 繩�簽�",
            "�簾繭簸�穩癡簷羹", "��癟�瓣", 1)
    else
        local n = notes[list]
        if not n then return uiNotes() end
        ui.note = list
        uiShow(D_NOTE, n.title, table.concat(n.lines, "\n"), "��癟�瓣", "�瓣�禱癡簷羹", 0)
    end
end

uiHandlers[D_NOTEADD] = function(button, _, input)
    if button == 0 then return uiNotes() end
    local title, text = input:match("^(.-)%s*|%s*(.+)$")
    if not title then fmsg("�簾簸穫�簷: 穩�癟璽�穩癡疇 | 簷疇礙簽簷") return uiNotes() end
    local _, msg = noteAdd(title, text)
    fmsg(msg)
    uiNotes()
end

uiHandlers[D_NOTE] = function(button)
    if button == 0 and ui.note and notes[ui.note] then
        fmsg("��穫疇簷礙� 竄" .. notes[ui.note].title .. "罈 籀瓣�禱疇穩�.")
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
            if not id then fmsg("�礙�疆癡簷疇 ID: /" .. short .. " ID") return end
            if mode == "idin" then
                sampSetChatInputText(string.format("/%s %s ", full, id)) sampSetChatInputEnabled(true)
            else safeSend(string.format("/%s %s", full, id)) end
            return
        end
        if p == "" then fmsg("�礙�疆癡簷疇 簿�簸�穫疇簷簸羶: /" .. short .. " ...") return end
        safeSend("/" .. full .. " " .. p)
    end)
end

local function cmdAr(id)
    if not id then fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /ar ID") return end
    local text
    local name = "ID " .. id
    for _, r in ipairs(reports) do
        if r.id == id then text = r.text name = r.name .. "[" .. id .. "]" break end
    end
    sendSeq({
        string.format("/pm %s �瓣簸�璽簽簷璽籀矇簷疇, 璽�繪� 疆�禱簾獺� 簿簸癡穩藩簷�, 簿疇簸疇瓣�臘 疇繡 �瓣穫癡穩癡簽簷簸�繹癡癡.", id),
        "/a �簾禱禱疇瓊癡, 簾簷璽疇繩�疇穫 穩� 簸疇簿簾簸簷!",
        string.format("/a %s | ��禱簾獺�: %s", name, text or "簷疇礙簽簷 穩疇 穩�矇瓣疇穩, 簽穫簾簷簸癡簷疇 /report"),
    }, SEND_GAP)
end

local D_RULES = 4150

local D_CHK, D_CHKRES = 4151, 4152
local ROLES = {
    { "io", "��", "�.�. �簽穩簾璽�簷疇禱藩" }, { "zo", "��", "��穫疇簽簷癡簷疇禱羹 �簽穩簾璽�簷疇禱藩" }, { "po", "��", "�簾穫簾羅穩癡礙 �簽穩簾璽�簷疇禱藩" },
    { "ks", "��", "�籀簸�簷簾簸 簽疇簸璽疇簸�" }, { "zks", "���", "��穫疇簽簷癡簷疇禱羹 �籀簸�簷簾簸� 簽疇簸璽疇簸�" },
    { "ga", "��", "�禱�璽穩羶矇 �瓣穫癡穩癡簽簷簸�簷簾簸" }, { "zga", "���", "��穫疇簽簷癡簷疇禱羹 �禱�璽穩簾瓊簾 �瓣穫癡穩癡簽簷簸�簷簾簸�" },
    { "gsg", "�� 瓊簾簽簽", "�禱�璽穩羶矇 簽禱疇瓣藩羅癡矇 癟� 瓊簾簽簽. 簽簷簸籀礙簷籀簸�穫癡" }, { "gsgh", "�� 瓊疇簷簷簾", "�禱�璽穩羶矇 簽禱疇瓣藩羅癡矇 癟� 瓊疇簷簷簾" },
    { "gsm", "�� 穫�繫癡癡", "�禱�璽穩羶矇 簽禱疇瓣藩羅癡矇 癟� 穫�繫癡藩穫癡" },
    { "zgsg", "��� 瓊簾簽簽", "��穫疇簽簷癡簷疇禱羹 �禱�璽穩簾瓊簾 簽禱疇瓣藩羅疇瓊簾 癟� 瓊簾簽簽. 簽簷簸籀礙簷籀簸�穫癡" },
    { "zgsgh", "��� 瓊疇簷簷簾", "��穫疇簽簷癡簷疇禱羹 �禱�璽穩簾瓊簾 簽禱疇瓣藩羅疇瓊簾 癟� 瓊疇簷簷簾" },
    { "zgsm", "��� 穫�繫癡癡", "��穫疇簽簷癡簷疇禱羹 �禱�璽穩簾瓊簾 簽禱疇瓣藩羅疇瓊簾 癟� 穫�繫癡藩穫癡" },
    { "pgsg", "��� 瓊簾簽簽", "�簾穫簾羅穩癡礙 �禱�璽穩簾瓊簾 簽禱疇瓣藩羅疇瓊簾 癟� 瓊簾簽簽. 簽簷簸籀礙簷籀簸�穫癡" },
    { "pgsgh", "��� 瓊疇簷簷簾", "�簾穫簾羅穩癡礙 �禱�璽穩簾瓊簾 簽禱疇瓣藩羅疇瓊簾 癟� 瓊疇簷簷簾" },
    { "pgsm", "��� 穫�繫癡癡", "�簾穫簾羅穩癡礙 �禱�璽穩簾瓊簾 簽禱疇瓣藩羅疇瓊簾 癟� 穫�繫癡藩穫癡" },
}

local CHK_PRESETS = {
    { "�籀礙簾璽簾瓣簽簷璽簾", { "io", "zo", "po", "ks", "zks" } },
    { "�禱疇瓣藩羅癡疇", { "gsg", "gsgh", "gsm", "zgsg", "zgsgh", "zgsm", "pgsg", "pgsgh", "pgsm" } },
    { "�� 癡 ���", { "ga", "zga" } },
    { "�禱�璽穩羶疇 簽禱疇瓣藩羅癡疇", { "gsg", "gsgh", "gsm" } },
    { "���", { "zgsg", "zgsgh", "zgsm" } },
    { "���", { "pgsg", "pgsgh", "pgsm" } },
    { "�簽疇", { "io", "zo", "po", "ks", "zks", "ga", "zga", "gsg", "gsgh", "gsm", "zgsg", "zgsgh", "zgsm", "pgsg", "pgsgh", "pgsm" } },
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
    local answer = (word == "1") and "繹癡繫簸籀 1" or ("簽禱簾璽簾 竄" .. word .. "罈")
    local tail = secs > 0 and (" �簸疇穫藩: " .. math.floor(secs) .. " 簽疇礙.") or ""
    local lines = { "/a �簸簾璽疇簸礙� �礙簷癡璽穩簾簽簷癡 �瓣穫癡穩癡簽簷簸�繹癡癡!" }
    if sel and #sel > 0 then

        local function clen(x)
            if #"藩" == 2 then return #x - select(2, x:gsub("[\128-\191]", "")) end
            return #x
        end
        local cur, first = {}, true
        local function flush(last)
            if #cur == 0 then return end
            lines[#lines + 1] = "/a " .. (first and "�簷癟羶璽�臘簷簽藩: " or "") .. table.concat(cur, ", ") .. (last and "." or ",")
            first, cur = false, {}
        end
        local used = 0
        for _, name in ipairs(sel) do
            if #cur > 0 and used + 2 + clen(name) > 95 then flush(false) used = 0 end
            used = used + (#cur > 0 and 2 or 0) + clen(name)
            cur[#cur + 1] = name
        end
        flush(true)
        lines[#lines + 1] = "/a �簾簽簷�璽羹簷疇 簽璽簾矇 簷疇瓊 癡 穩�簿癡繪癡簷疇 璽 /a " .. answer .. "." .. tail
    else
        lines[#lines + 1] = "/a �禱�璽穩羶疇 癡 癟�穫疇簽簷癡簷疇禱癡 瓊禱�璽穩羶繭 簽禱疇瓣藩羅癡繭 - 簿簾簽簷�璽羹簷疇 簽璽簾矇 簷疇瓊."
        lines[#lines + 1] = "/a �簾瓣簷璽疇簸瓣癡簷疇 簿簸癡簽籀簷簽簷璽癡疇: 穩�簿癡繪癡簷疇 璽 /a " .. answer .. "." .. tail
    end
    return lines, word, secs
end

local function chkResultText()
    local t = { string.format("{FFFFFF}�簷穫疇簷癡禱癡簽羹: {33CC33}%d", #CHK.list) }
    t[#t + 1] = "{A9A9A9}�簷璽疇簷: " .. CHK.word .. (CHK.active and "   (簿簸簾璽疇簸礙� 癡瓣繡簷)" or "   (簿簸簾璽疇簸礙� 癟�礙簾穩繩疇穩�)")
    t[#t + 1] = ""
    if #CHK.list == 0 then t[#t + 1] = "{A9A9A9}�簾礙� 穩癡礙簷簾 穩疇 簾簷璽疇簷癡禱." end
    for i, e in ipairs(CHK.list) do
        t[#t + 1] = string.format("{FFFFFF}%d. %s{A9A9A9}%s  - 繩疇簸疇癟 %d 簽疇礙.", i, e.name, e.id and ("[" .. e.id .. "]") or "", e.sec)
    end
    return table.concat(t, "\n")
end

local function chkShow()
    uiShow(D_CHKRES, "FH | �簷簾瓊 簿簸簾璽疇簸礙癡 �礙簷癡璽穩簾簽簷癡", chkResultText(), "��礙簸羶簷羹", "", 0)
end
uiHandlers[D_CHKRES] = function() end

local function chkEnd(announce)
    if not CHK.active then fmsg("�簸簾璽疇簸礙� 穩疇 癟�簿籀羅疇穩�.") return end
    CHK.active = false
    CHK.token = CHK.token + 1
    if CHK.thread then pcall(function() CHK.thread:terminate() end) CHK.thread = nil end
    fmsg(string.format("�簸簾璽疇簸礙� 癟�礙簾穩繩疇穩�. �簷穫疇簷癡禱癡簽羹: %d (簽簿癡簽簾礙: /chkres).", #CHK.list))
    if announce then safeSend(string.format("/a �簸簾璽疇簸礙� �礙簷癡璽穩簾簽簷癡 癟�璽疇簸繪疇穩�. �簷穫疇簷癡禱癡簽羹: %d.", #CHK.list)) end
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
        fmsg("�疇 癟穩�臘: " .. table.concat(bad, ", ") .. ". �禱臘繩癡: " .. table.concat(keys, " ") .. " | t=60 w=簽禱簾璽簾")
        return
    end
    sayA1(sel, opts)
end

local function uiChk()
    local t = { "{33CC33}�獺羅�藩 簿簸簾璽疇簸礙� (獺疇癟 瓣簾禱疆穩簾簽簷疇矇)" }
    for _, p in ipairs(CHK_PRESETS) do t[#t + 1] = "{66CCFF}��獺簾簸: {FFFFFF}" .. p[1] end
    for _, r in ipairs(ROLES) do t[#t + 1] = "{FFFFFF}" .. r[2] end
    uiShow(D_CHK, "FH | �簸簾璽疇簸礙� �礙簷癡璽穩簾簽簷癡", table.concat(t, "\n"), "�簸簾璽疇簸癡簷羹", "��礙簸羶簷羹", 2)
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
        "�簾簸穫� 簾穩禱�矇穩� 禱癡瓣疇簸�: 璽 獺籀瓣穩癡 1 繩�簽, 璽 璽羶繭簾瓣穩羶疇 1 繩�簽 30 穫癡穩籀簷.",
        "�疇 簾簷羶瓊簸�禱癡 穩簾簸穫籀 - 簿簾禱籀繩�疇簷疇 璽羶瓊簾璽簾簸.",
        "3/3 璽羶瓊簾璽簾簸簾璽 - 簽穩藩簷癡疇 簽 簿簾簽簷� 禱癡瓣疇簸� 癡 ���.",
        "��簽 簿癡礙 璽 獺籀瓣穩癡: 簽 17:00 瓣簾 20:00.",
        "��簽 簿癡礙 璽 璽羶繭簾瓣穩羶疇: 簽 16:00 瓣簾 19:00.",
        "�簷簽籀簷簽簷璽癡疇 璽 繩�簽 簿癡礙 簷簾疆疇 礙�簸�疇簷簽藩 璽羶瓊簾璽簾簸簾穫.",
        "�簾簿簸簾簽羶 - 礙 簽禱疇瓣藩羅癡穫 璽�繪疇矇 簽簷簸籀礙簷籀簸羶.",
    }, 3500)
end

local function sayInfo()
    sendSeq({
        "/aad [INFO] �璽�疆�疇穫羶疇 癡瓊簸簾礙癡, �瓣穫癡穩癡簽簷簸�繹癡藩 璽簽疇瓊瓣� 穩� 簽璽藩癟癡!",
        "/aad [INFO] ��繪禱癡 獺�瓊 癡禱癡 穩�簸籀繪疇穩癡疇 - 簿癡繪癡簷疇 璽 /rep.",
        "/aad [INFO] �簾簸穫籀禱癡簸籀矇簷疇 璽簾簿簸簾簽 癡禱癡 疆�禱簾獺籀 礙簾簸簾簷礙簾 癡 簿簾穩藩簷穩簾.",
        "/aad [INFO] �� 繫禱籀瓣, 簾繫繫簷簾簿 癡 簾簽礙簾簸獺禱疇穩癡藩 璽 簸疇簿簾簸簷疇 璽羶瓣�繡簷簽藩 穩�礙�癟�穩癡疇.",
        "/aad [INFO] �簸癡藩簷穩簾矇 癡瓊簸羶!",
    }, SEND_GAP)
end

local function sayTimeInfo()
    sendSeq({
        "/aad [INFO] �瓊簸簾礙癡, 穩�簿簾穫癡穩�疇穫 簾獺 �礙繹癡癡 癟� 簾穩禱�矇穩!",
        "/aad [INFO] �簷羶瓊簸�矇簷疇 繩�簽 穩� 簽疇簸璽疇簸疇 癡 簿簾禱籀繩癡簷疇 簿簸癡癟.",
        "/aad [INFO] ��瓊簸�瓣籀 穫簾疆穩簾 簿簾禱籀繩�簷羹 瓣簾 5 簸�癟 璽 瓣疇穩羹.",
        "/aad [INFO] �簸簾璽疇簸癡簷羹 璽簸疇穫藩 癡 癟�獺簸�簷羹 簿簸癡癟: /rep time",
        "/aad [INFO] � 籀璽�疆疇穩癡疇穫, �瓣穫癡穩癡簽簷簸�繹癡藩 簿簸簾疇礙簷�.",
    }, SEND_GAP)
end

local function sayGwIntro(prize)
    prize = trim(prize or "")
    local lines = {
        "/aad [��癟瓣�繩�] �穩癡穫�穩癡疇, 癡瓊簸簾礙癡! �疇矇繩�簽 簿簸簾矇瓣繡簷 獺羶簽簷簸�藩 簸�癟瓣�繩� 簿簸癡癟簾璽.",
        "/aad [��癟瓣�繩�] �簸癡瓊簾簷簾璽羹簷疇簽羹 簿癡簽�簷羹 礙簾瓣簾璽簾疇 簽禱簾璽簾 璽 繩�簷!",
    }
    if prize ~= "" then lines[#lines + 1] = "/aad [��癟瓣�繩�] �簸癡癟: " .. prize .. "." end
    sendSeq(lines, SEND_GAP)
end

local RULES_TEXT = {
    capt = {
        "FH | �簸�璽癡禱� 礙�簿簷簾璽",
        "{66CCFF}��癟簸疇繪疇穩簾\n" ..
        "{FFFFFF}- 簽禱�矇瓣羶, 簿簾禱籀簽禱�矇瓣羶, +C, 簽獺癡璽 簿疇簸疇礙�簷�\n" ..
        "- 礙簸羶繪癡, 穩� 礙簾簷簾簸羶疇 簿簾簿�瓣�臘簷 璽 2 簿簸羶疆礙� 癡禱癡 簿簾 禱疇簽簷穩癡繹疇\n" ..
        "- 簽禱癡璽 璽穩疇 礙璽�瓣簸�簷� 簿簾簽禱疇 5 穫癡穩籀簷 礙�簿簷�\n" ..
        "- 礙�簿簷 礙籀簽礙簾穫 癡禱癡 簾獺簸疇癟簾穫, 穫�繪癡穩羶 瓣禱藩 獺�簸簸癡礙�瓣\n\n" ..
        "{FF6666}�疇禱羹癟藩 (1/3, 簽簿�璽穩, 瓣疆疇矇禱 癡禱癡 璽�簸穩)\n" ..
        "{FFFFFF}- 籀獺癡矇簽簷璽簾 癡禱癡 癟�簿簸疇簷 璽繭簾瓣� 璽 礙璽�瓣簸�簷 瓣簾 5 穫癡穩籀簷\n" ..
        "- 礙簸羶繪癡 璽羶繪疇 2 簿簸羶疆礙簾璽\n" ..
        "- 癟�繭簾瓣癡簷羹 璽 癡穩簷疇簸羹疇簸 璽 獺簾臘, �� 璽 癡穩簷疇簸羹疇簸疇 獺�穩瓣羶\n" ..
        "- 簾獺簽簷簸疇禱 簸疇簽簿�璽穩� 簽簾簿疇簸穩癡礙�\n" ..
        "- 穫�簽礙�, 獺簸簾穩藩, �簿簷疇繩礙癡, 穩�簸礙簾簷癡礙癡 璽 獺簾臘\n" ..
        "- 繩籀疆簾矇 簽礙癡穩, 疇簽禱癡 礙禱癡簽簷 獺�穩瓣羶 穩疇 簽簾璽簿�瓣�疇簷 簽簾 簽礙癡穩簾穫 繫簸�礙繹癡癡\n\n" ..
        "{FF6666}�藩疆繡禱羶疇 穩�簸籀繪疇穩癡藩\n" ..
        "{FFFFFF}- ���, 瓣疆疇簷簿�礙, 瓣簾穫 穩� 礙簾禱繡簽�繭 璽 礙璽�瓣簸�簷疇: 1/3\n" ..
        "- �穩簷癡繫簸�瓊 (簽籀癡繹癡瓣, 簸疇禱簾瓊, 簿簾瓣簽簷�璽 簿簾瓣 瓊簾簽穩癡礙簾璽): 1/3\n" ..
        "- 簾簷礙�癟 瓣�簷羹 簾簿簸籀 簽禱疇瓣藩羅癡穫 癡禱癡 簽礙簸羶簷癡疇 繩癡簷簾璽: 璽�簸穩 癡 穫癡穩籀簽 礙璽�瓣簸�簷\n" ..
        "- 獺�瓊簾臘癟 Double Kill, 簽簷簸疇禱羹獺� 簿簾 礙簾禱繡簽�穫: 2/3\n" ..
        "- 簿簸簾璽簾礙�繹癡藩 穩� 簽禱癡璽 癡禱癡 �� 籀 簸疇簽簿�璽穩�: 瓣疆疇矇禱 10 穫癡穩籀簷\n\n" ..
        "{FFCC00}�癡瓣疇簸�穫 獺�穩瓣\n" ..
        "{FFFFFF}- 璽 礙�簿簷疇 1-3 簸�穩瓊癡 繫簸�礙繹癡癡 癡禱癡 簿簾穫疇繭� 簷簸疇簷羹疇矇 獺�穩瓣羶: 1/3 禱癡瓣疇簸籀\n" ..
        "- 礙�簿簷 簸疇簽簿羶 禱臘獺簾矇 獺�穩瓣羶: 璽羶瓊簾璽簾簸, 簾簷穫疇穩� 礙�簿簷�, 穫癡穩籀簽 3 礙璽�瓣簸�簷�\n" ..
        "- 癡瓊穩簾簸 礙�簿簷� 癡禱癡 穩疇簿簸癡疇癟瓣 簽簾簽簷�璽� 穩� 癟�獺癡璽: 1/3 禱癡瓣疇簸籀",
    },
    biz = {
        "FH | �簸�璽癡禱� 獺癡癟璽�簸簾璽",
        "{66CCFF}�獺羅疇疇\n" ..
        "{FFFFFF}- 癟�獺癡璽�簷羹 簽簷簸疇禱籀 穫簾瓊籀簷 簷簾禱羹礙簾 禱癡瓣疇簸 癡禱癡 癟�穫疇簽簷癡簷疇禱羹, 癟� 30+ 穫癡穩籀簷 繩疇簸疇癟 ��\n" ..
        "- 璽簸疇穫藩 簽簷簸疇禱: 簽 12:00 瓣簾 22:00 簿簾 �簾簽礙璽疇, 穫癡穩癡穫籀穫 2 穩� 2\n" ..
        "- 瓣禱癡簷疇禱羹穩簾簽簷羹 10 穫癡穩籀簷, 穩籀疆穩� 簾簿簸� 簾簷 禱癡瓣疇簸� 癡 癟�穫�, 疇簽禱癡 穩疇簷 簽禱疇瓣藩羅癡繭\n" ..
        "- 3/3 籀 穫�繫癡癡: 繫簸�礙繹癡藩 簷疇簸藩疇簷 1 獺癡癟穩疇簽\n\n" ..
        "{FF6666}�疇禱羹癟藩 (1/3)\n" ..
        "{FFFFFF}- 礙簸羶繪癡 癡 瓊簾簸羶, 簽簷簸疇禱羹獺� 簿簾 穫�繪癡穩疇 簿簸癡 璽繳疇癟瓣疇 璽簸�瓊�\n" ..
        "- 簷藩穩籀簷羹 璽簸疇穫藩 璽穩疇 礙璽�瓣簸�簷�, 礙�簷�簷羹簽藩 璽 礙璽�瓣簸�簷疇 穩� 穫�繪癡穩疇 瓣簾禱羹繪疇 10 簽疇礙籀穩瓣 (1/3 癡 簽簿�璽穩)\n" ..
        "- 繩籀疆簾矇 簽礙癡穩, 簿簾穫簾羅羹 簿簾簽簷簾簸簾穩穩癡繭 (穫�繫癡癡 簽簸�癟籀 3/3)\n" ..
        "- ��� 獺簾禱羹繪疇 30 簽疇礙籀穩瓣, 璽疇簸簷簾禱繡簷 癡禱癡 禱癡繩穩羶矇 簷簸�穩簽簿簾簸簷, 穩疇 璽簿籀簽礙�簷羹 璽簸�瓊� 璽 礙璽�瓣簸�簷\n" ..
        "- 璽羶繭簾瓣 癡癟 礙璽�瓣簸�簷�, 穫�簽礙�, 獺簸簾穩藩, 簾簸籀疆癡疇 礙簸簾穫疇 Desert Eagle, M4, Shotgun, Rifle\n" ..
        "- SK, DB, TK, 簽禱癡璽 癡禱癡 簽簷簸疇禱羹獺� 璽穩疇 礙璽�瓣簸�簷�, 癡瓊穩簾簸 簽簷簸疇禱羶 癡 簽禱疇瓣藩羅癡繭\n" ..
        "- �穩簷癡繫簸�瓊: 簿簸羶疆簾礙 簽 穫簾簽簷� 癡禱癡 瓊簾簸羶, 簽籀癡繹癡瓣\n\n" ..
        "{FF6666}�藩疆繡禱羶疇 穩�簸籀繪疇穩癡藩\n" ..
        "{FFFFFF}- 獺�瓊癡, 簽獺癡璽 �穩癡穫�繹癡矇 璽 獺簾臘: 2/3\n" ..
        "- 簽簷簸疇禱羹獺� 簽 簿�簽簽�疆癡簸簽礙簾瓊簾 簽癡瓣疇穩羹藩: 1/3 癡 瓣疆疇矇禱 10 穫癡穩籀簷\n" ..
        "- 簽簷簸疇禱� 璽穩疇 12:00-22:00: 簾簽簷�穩簾璽礙� 簽簷簸疇禱羶 癡 璽羶瓊簾璽簾簸 禱癡瓣疇簸籀",
    },
}

local function showRules(kind)
    local r = RULES_TEXT[kind]
    if r then uiShow(D_RULES, r[1], r[2], "��礙簸羶簷羹", "", 0) end
end
uiHandlers[D_RULES] = function() end

local VOPROS = {
    { "�簷簾 簷�礙簾疇 ��?", "�� - 繩�簽 簿癡礙, 簾獺藩癟�簷疇禱羹穩簾疇 璽簸疇穫藩 簾穩禱�矇穩� 禱癡瓣疇簸簾璽." },
    { "��礙�藩 穩簾簸穫� 簾穩禱�矇穩� 籀 禱癡瓣疇簸� 璽 獺籀瓣穩癡?", "� 獺籀瓣穩癡 穩簾簸穫� - 1 繩�簽." },
    { "��礙�藩 穩簾簸穫� 簾穩禱�矇穩� 籀 禱癡瓣疇簸� 璽 璽羶繭簾瓣穩羶疇?", "� 璽羶繭簾瓣穩羶疇 穩簾簸穫� - 1 繩�簽 30 穫癡穩籀簷." },
    { "�簷簾 簾獺藩癟�穩 瓣疇禱�簷羹 禱癡瓣疇簸 繫簸�礙繹癡癡?", "�禱疇瓣癡簷羹 癟� 繫簸�礙繹癡疇矇, 繫簾簸籀穫簾穫 癡 簽簾簽簷�璽簾穫." },
    { "�簷簾 簷�礙簾疇 獺禱�簷?", "�禱�簷 - 璽羶瓣�繩� 璽羶簽簾礙簾矇 瓣簾禱疆穩簾簽簷癡 獺疇癟 簾簷繩繡簷簾璽 癡 簾獺癟璽簾穩�." },
    { "�簾 簽礙簾禱羹礙癡 瓣簾 簽礙簾禱羹礙癡 �� 璽 獺籀瓣穩癡?", "� 獺籀瓣穩癡 �� 簽 17:00 瓣簾 20:00." },
    { "�簾 簽礙簾禱羹礙癡 瓣簾 簽礙簾禱羹礙癡 �� 璽 璽羶繭簾瓣穩羶疇?", "� 璽羶繭簾瓣穩羶疇 �� 簽 16:00 瓣簾 19:00." },
}

local function askVopros(p)
    local n = tonumber((p or ""):match("^%d+"))
    local v = n and VOPROS[n]
    if not v then fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /vopros 1-" .. #VOPROS .. " (璽簾簿簸簾簽 禱癡瓣疇簸籀 璽 繩�簷, 簾簷璽疇簷 簿簾礙�疆籀 璽�穫).") return end
    safeSend(v[1])
    fmsg("�簷璽疇簷: " .. v[2])
end

local INFO = {
    a1 = sayA1, a1args = sayA1Args, chk = uiChk, chkres = chkShow, chkend = function() chkEnd(true) end, chkfin = function() chkEnd(false) end, rules = sayRules, inf = sayInfo, time = sayTimeInfo, intro = sayGwIntro,
    capt = function() showRules("capt") end, biz = function() showRules("biz") end, q = askVopros,
}
local vrThread

local function dvTimer(spawn)
    if vrThread then fmsg("��矇穫疇簸 籀疆疇 癡瓣繡簷 (簾簽簷�穩簾璽癡簷羹: /vrstop).") return end
    vrThread = lua_thread.create(function()
        pcall(function()
            safeSend("/a �疇簸疇癟 15 簽疇礙籀穩瓣 �瓣穫癡穩-簷簸�穩簽簿簾簸簷 獺籀瓣疇簷 籀瓣�禱繡穩" .. (spawn and " 癡 璽疇簽羹 簷簸�穩簽簿簾簸簷 簽疇簸璽疇簸� 璽簾癟璽簸�羅繡穩 穩� 穫疇簽簷�!" or "!"))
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
        if e then announceEvent(e, arg) elseif key then fmsg("�疇簷 簷�礙簾瓊簾 ��: " .. key .. ". �簿癡簽簾礙: /ev") else uiEvents() end
    end)
    local function byKey(cmd, fn)
        reg(cmd, function(p)
            local f = fractionByKey(trim(p))
            if f then fn(f) else fmsg("�礙�疆癡簷疇 繫簸�礙繹癡臘: /" .. cmd .. " 礙禱臘繩 (簽簿癡簽簾礙 礙禱臘繩疇矇: /fr)") end
        end)
    end
    byKey("nab", recruit) byKey("otb", tryoutAad) byKey("otbo", tryoutO) byKey("tlead", tempLeader)
    reg("fr", uiFractions)

    reg("note", function(p)
        local sub, rest = p:match("^(%S+)%s*(.*)$")
        if sub == "add" then
            local title, text = rest:match("^(.-)%s*|%s*(.+)$")
            if not title then fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /note add 穩�癟璽�穩癡疇 | 簷疇礙簽簷") return end
            local _, msg = noteAdd(title, text) fmsg(msg)
        elseif sub == "del" then
            local n, i = findNote(rest)
            if not n then fmsg("��穫疇簷礙� 穩疇 穩�矇瓣疇穩�.") return end
            table.remove(notes, i) saveNotes() fmsg("��穫疇簷礙� 籀瓣�禱疇穩�.")
        elseif sub == "show" then
            local n = findNote(rest)
            if not n then fmsg("��穫疇簷礙� 穩疇 穩�矇瓣疇穩�.") return end
            uiShow(D_NOTE, n.title, table.concat(n.lines, "\n"), "��癟�瓣", "��礙簸羶簷羹", 0)
        else uiNotes() end
    end)
    reg("notes", uiNotes)

    for _, a in ipairs(ALIASES) do regAlias(reg, a) end

    reg("poll", function(p)
        local who = trim(p)
        if who == "" then fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /poll 瓣簾禱疆穩簾簽簷羹 癡 穩癡礙 (穩�簿簸癡穫疇簸: /poll �� Ivan_Ivanov)") return end
        sendSeq({
            "/aad [�簿簸簾簽] �瓊簸簾礙癡, 籀瓣疇禱癡簷疇 穫癡穩籀簷籀!",
            "/aad [�簿簸簾簽] �繹疇穩癡簷疇 簸�獺簾簷籀: " .. who .. ". �簷簿簸�璽羹簷疇 璽 /rep 繹癡繫簸籀 簾簷 1 瓣簾 5.",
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
            fmsg("��矇穫疇簸 簸疇簽簿�璽穩� 簾簽簷�穩簾璽禱疇穩.")
        else fmsg("��矇穫疇簸 穩疇 癟�簿籀羅疇穩.") end
    end)

    reg("tpl", function(p)
        local sub, rest = p:match("^(%S+)%s*(.*)$")
        if sub == "add" then
            local _, msg = tplAdd(rest) fmsg(msg)
        elseif sub == "del" then
            local n = tonumber(rest)
            if n and templates[n] then table.remove(templates, n) saveTemplates() fmsg("��獺禱簾穩 籀瓣�禱繡穩.")
            else fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /tpl del N") end
        else
            fmsg("��獺禱簾穩羶 簾簷璽疇簷簾璽 (簾簷簿簸�璽癡簷羹: /rt [ID] N; 瓣簾獺�璽癡簷羹: /tpl add 簷疇礙簽簷; 籀瓣�禱癡簷羹: /tpl del N):")
            for i, t in ipairs(templates) do sampAddChatMessage(string.format("{FFFF00}%d. {FFFFFF}%s", i, t), -1) end
        end
    end)
    reg("rt", function(p)
        local id, n = p:match("^(%d+)%s+(%d+)$")
        if not id then n = p:match("^(%d+)$") id = watchedId end
        n = tonumber(n)
        if not id or not n or not templates[n] then fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /rt [ID] 穩簾穫疇簸_繪�獺禱簾穩� (簽簿癡簽簾礙: /tpl)") return end
        replyTo(id, templates[n])
    end)
    reg("mpa", function() armAutoMp(true) end)
    reg("fhset", function(p)
        local k, v = p:match("^(%S+)%s+(%S+)$")
        if k == "automp" and (v == "on" or v == "off") then
            cfg.automp = (v == "on") saveCfg()
            fmsg("�璽簷簾-/mp 簿簾簽禱疇 �穩簾穩簽� ��: " .. (cfg.automp and "璽礙禱臘繩疇穩簾" or "璽羶礙禱臘繩疇穩簾"))
        else fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /fhset automp on|off (簽疇矇繩�簽: " .. (cfg.automp and "on" or "off") .. ")") end
    end)
    loadNotes()
end

local D_CMDS, D_CMDPAGE = 4130, 4131
local CMD_PAGES = {
    { "��癟瓣�繩癡",
      "{66CCFF}/gw 簽禱簾璽簾 | 簿簸癡癟 {FFFFFF}- 癟�簿籀簽簷癡簷羹 簸�癟瓣�繩籀\n" ..
      "{66CCFF}/gwlast 簽禱簾璽簾 | 簿簸癡癟 {FFFFFF}- 繫癡穩�禱羹穩羶矇 簸�籀穩瓣, 簽�穫 癟�礙簸簾疇簷 簸�癟瓣�繩籀\n" ..
      "{66CCFF}/gwstop {FFFFFF}- 簾簷穫疇穩癡簷羹 簸�癟瓣�繩籀\n\n" ..
      "{A9A9A9}�簸癡癟: 簷癡簿 癡 繩癡簽禱簾. �簸癡穫疇簸羶: {FFFF00}獺�穩礙 500000{A9A9A9}, {FFFF00}禱璽禱 3{A9A9A9}, {FFFF00}#9 15{A9A9A9} (穩簾穫疇簸 簽簷�簷羶).\n" ..
      "�癡簿羶: 獺�穩礙, 禱璽禱, 穫�簷, 簾簿羶簷, 癟�礙簾穩, 簽癡穫, 獺簾礙簽, 礙籀穩瓊, 礙癡礙." },
    { "�疇簿簾簸簷羶",
      "{66CCFF}/reports {FFFFFF}- 簿簾簽禱疇瓣穩癡疇 15 簸疇簿簾簸簷簾璽, 璽羶獺簸�禱癡 - 簾簷璽疇簷癡禱癡\n" ..
      "{66CCFF}/rr [ID] 簷疇礙簽簷 {FFFFFF}- 簾簷璽疇簷 癡瓊簸簾礙籀 繩疇簸疇癟 /pm\n\n" ..
      "{A9A9A9}�簽禱癡 ID 穩疇 籀礙�癟�穩, 獺疇簸繡簷簽藩 癡瓊簸簾礙 癡癟 簿簾簽禱疇瓣穩疇矇 礙簾穫�穩瓣羶 /re." },
    { "�癡穩瓣疇簸",
      "{66CCFF}/fbind {FFFFFF}- 簾礙穩簾 獺癡穩瓣疇簸�\n" ..
      "{66CCFF}/bnd add 癡穫藩 簷疇礙簽簷 {FFFFFF}- 簽簾癟瓣�簷羹 獺癡穩瓣 / 瓣簾獺�璽癡簷羹 簽簷簸簾礙籀 (穩疇簽礙簾禱羹礙簾 繩疇簸疇癟 ;;)\n" ..
      "{66CCFF}/bnd rm 癡穫藩 N {FFFFFF}- 籀瓣�禱癡簷羹 簽簷簸簾礙籀\n" ..
      "{66CCFF}/bnd del 癡穫藩 {FFFFFF}- 籀瓣�禱癡簷羹 獺癡穩瓣\n" ..
      "{66CCFF}/bnd delay 癡穫藩 穫簽 {FFFFFF}- 簿�籀癟� 穫疇疆瓣籀 簽簷簸簾礙�穫癡\n" ..
      "{66CCFF}/bnd show 癡穫藩, /bnd list {FFFFFF}- 簿簸簾簽穫簾簷簸\n\n" ..
      "{A9A9A9}� 簷疇礙簽簷疇: {FFFF00}{id}{A9A9A9} - ID 癡瓊簸簾礙�, {FFFF00}{arg}{A9A9A9} - 簷疇礙簽簷 簿簾簽禱疇 礙簾穫�穩瓣羶.\n" ..
      "�簷簸簾礙� 簽 / 籀繭簾瓣癡簷 礙�礙 礙簾穫�穩瓣�, 簾簽簷�禱羹穩簾疇 - 璽 簾獺羶繩穩羶矇 繩�簷." },
    { "�疇簸簾簿簸癡藩簷癡藩",
      "{66CCFF}/ev {FFFFFF}- 簽簿癡簽簾礙 ��, 璽羶獺簸�禱癡 - 簾獺繳藩璽禱疇穩癡疇 籀繪禱簾 璽 /aad\n" ..
      "{66CCFF}/ev 礙禱臘繩 {FFFFFF}- 簽簸�癟籀 簾獺繳藩璽癡簷羹 (穩�簿簸癡穫疇簸 /ev svet). �禱藩 竄infern罈: /ev infern ID. �簸癡癟: /ev svet 5礙礙 癡禱癡 /ev infern ID 5礙礙\n\n" ..
      "{A9A9A9}�禱臘繩癡: svet poliv derbi pryat parkur rulet kovsh myaso dogon car parash digl sultan paint krug infern" },
    { "�簸�礙繹癡癡",
      "{66CCFF}/fr {FFFFFF}- 簾礙穩簾 繫簸�礙繹癡矇: 穩�獺簾簸, 簾簷獺簾簸, 璽簸疇穫疇穩穩�藩 禱癡瓣疇簸礙�\n" ..
      "{66CCFF}/nab 礙禱臘繩 {FFFFFF}- 穩�獺簾簸 璽 /o\n" ..
      "{66CCFF}/otb 礙禱臘繩 {FFFFFF}- 簾簷獺簾簸 穩� 禱癡瓣疇簸� 璽 /aad (簿簾簷簾穫 簾簷礙簸簾疇簷簽藩 璽璽簾瓣 /mp)\n" ..
      "{66CCFF}/otbo 礙禱臘繩 {FFFFFF}- 簾簷獺簾簸 穩� 禱癡瓣疇簸� 璽 /o\n" ..
      "{66CCFF}/tlead 礙禱臘繩 {FFFFFF}- 璽癟藩簷羹 璽簸疇穫疇穩穩籀臘 禱癡瓣疇簸礙籀 (/templeader)\n\n" ..
      "{A9A9A9}�禱臘繩癡: rus jap ita fun out rif bal azt gro vag arm hos mer rad swt gov lsp fbi rcp sud" },
    { "��礙�癟�穩癡藩",
      "{FFFFFF}�簽簷�璽禱藩臘簷 礙簾穫�穩瓣籀 簽 ID 璽 簽簷簸簾礙籀 璽璽簾瓣�: {66CCFF}/jj /mut /ww {A9A9A9}(jail, mute, warn)\n" ..
      "{FFFFFF}� 簿�簸�穫疇簷簸�穫癡: {66CCFF}/bb /uw /uj /unm /ub /ib /ip /bip /ofl /mkl /gzc /bp\n" ..
      "{FFFFFF}�簾 ID 癡禱癡 癡癟 /re: {66CCFF}/gs /inv {A9A9A9}(getstats, checkinv)\n" ..
      "{FFFFFF}�疇癟 簿�簸�穫疇簷簸簾璽: {66CCFF}/fuel /gh /wh\n\n" ..
      "{A9A9A9}��簽繪癡繫簸簾璽礙�: bb-ban, uw-unwarn, uj-unjail, unm-unmute, ub-unban, ib-iban, ip-pgetip,\nbip-banip, ofl-offleader, mkl-makeleader, gzc-gzcolor, bp-setbizprod, wh-warehouse." },
    { "�簸簾繩疇疇",
      "{66CCFF}/ar ID {FFFFFF}- 簾簷璽疇簷 穩� 簸疇簿簾簸簷: /pm 癡瓊簸簾礙籀 + 簷疇礙簽簷 疆�禱簾獺羶 璽 /a\n" ..
      "{66CCFF}/poll 瓣簾禱疆穩簾簽簷羹 穩癡礙 {FFFFFF}- 簾簿簸簾簽 癡瓊簸簾礙簾璽 簾獺 簾繹疇穩礙疇 簸�獺簾簷羶 �瓣穫癡穩�\n" ..
      "{66CCFF}/vr {FFFFFF}- 繩疇簸疇癟 15 簽疇礙 籀瓣�禱癡簷羹 癡 璽疇簸穩籀簷羹 璽疇簽羹 簷簸�穩簽簿簾簸簷, {66CCFF}/vrstop {FFFFFF}- 簾簷穫疇穩�\n" ..
      "{66CCFF}/notes {FFFFFF}- 繪簿�簸瓊�禱礙癡; {66CCFF}/note add 穩�癟璽�穩癡疇 | 簷疇礙簽簷{FFFFFF}, {66CCFF}/note del 穩�癟璽�穩癡疇" },
    { "�獺羅疇疇",
      "{66CCFF}/fh {FFFFFF}- 瓊禱�璽穩簾疇 穫疇穩臘\n" ..
      "{66CCFF}/fcmd {FFFFFF}- 羸簷簾 簾礙穩簾 簽簾 簽簿癡簽礙簾穫 礙簾穫�穩瓣\n" ..
      "{66CCFF}/binder {FFFFFF}- 簽簿簸�璽礙� 簿簾 獺癡穩瓣疇簸籀\n\n" ..
      "{A9A9A9}�璽簾癡 簽簾礙簸�羅疇穩癡藩 簽簾癟瓣�璽�矇簷疇 璽 獺癡穩瓣疇簸疇, 穩�簿簸癡穫疇簸:\n{FFFF00}/bnd add jl /jail {id} {arg}" },
}

local function uiCommands()
    local t = {}
    for i, p in ipairs(CMD_PAGES) do t[i] = "{FFFFFF}" .. p[1] end
    uiShow(D_CMDS, "FH | �簾穫�穩瓣羶", table.concat(t, "\n"), "�簷礙簸羶簷羹", "��礙簸羶簷羹", 2)
end

uiHandlers[D_CMDS] = function(button, list)
    if button == 0 then return end
    local p = CMD_PAGES[list + 1]
    if not p then return uiCommands() end
    uiShow(D_CMDPAGE, "FH | " .. p[1], p[2], "��癟�瓣", "��礙簸羶簷羹", 0)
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
    { "#", "��癟瓣�繩癡" },
    { "/gw 簽禱簾璽簾 | 簿簸癡癟", "癟�簿籀簽簷癡簷羹 簸�癟瓣�繩籀 (獺�穩礙 500000, 禱璽禱 3, #9 15)" },
    { "/gwlast 簽禱簾璽簾 | 簿簸癡癟", "繫癡穩�禱羹穩羶矇 簸�籀穩瓣, 簽�穫 癟�礙簸簾疇簷 簸�癟瓣�繩籀" },
    { "/gwstop", "簾簷穫疇穩癡簷羹 簸�癟瓣�繩籀" },
    { "#", "�疇簿簾簸簷羶" },
    { "/reports", "簿簾簽禱疇瓣穩癡疇 15 簸疇簿簾簸簷簾璽, 獺羶簽簷簸羶矇 簾簷璽疇簷" },
    { "/rr [ID] 簷疇礙簽簷", "簾簷璽疇簷癡簷羹 癡瓊簸簾礙籀 繩疇簸疇癟 /pm" },
    { "/ai [ID]  /aiset  /aidiag", "��-簿簾瓣簽礙�癟礙� 簾簷璽疇簷� 穩� 簸疇簿簾簸簷; 穩�簽簷簸簾矇礙� API (/aiset url|key|model|prompt); /aidiag - 繩簷簾 瓣簾簽簷籀簿穩簾 瓣禱藩 癟�簿簸簾簽簾璽" },
    { "/ar ID", "簾簷璽疇簷 + 簷疇礙簽簷 疆�禱簾獺羶 璽 /a" },
    { "/tpl  /rt [ID] N", "繪�獺禱簾穩羶 簾簷璽疇簷簾璽: 簽簿癡簽簾礙, 簾簷簿簸�璽礙�" },
    { "#", "�疇簸簾簿簸癡藩簷癡藩 癡 簾簿簸簾簽羶" },
    { "/ev [礙禱臘繩] [ID] [簿簸癡癟]", "�穩簾穩簽 �� 璽 /aad 簽 簿簸癡癟簾穫 (簽簿癡簽簾礙: /ev)" },
    { "/poll 瓣簾禱疆穩簾簽簷羹 穩癡礙", "簾簿簸簾簽 簾獺 簾繹疇穩礙疇 簸�獺簾簷羶 �瓣穫癡穩�" },
    { "#", "�簸�礙繹癡癡" },
    { "/fr", "簾礙穩簾: 穩�獺簾簸, 簾簷獺簾簸, 禱癡瓣疇簸礙�" },
    { "/nab /otb /otbo /tlead 礙禱臘繩", "穩�獺簾簸 /o, 簾簷獺簾簸 /aad, 簾簷獺簾簸 /o, 禱癡瓣疇簸礙�" },
    { "#", "\207\208\206\194\197\208\202\192 \192\202\210\200\194\205\206\209\210\200" },
    { "/a1  /chk [癡簾 癟簾 gsg t=60 w=簽禱簾璽簾]", "簿簸簾璽疇簸礙� �礙簷癡璽穩簾簽簷癡 簿簾 瓣簾禱疆穩簾簽簷藩穫, 簷�矇穫疇簸 癡 簽禱簾璽簾 簾簷璽疇簷�" },
    { "/chkres  /chkend", "礙簷簾 簾簷穫疇簷癡禱簽藩; 癟�礙簾穩繩癡簷羹 癡 簾獺繳藩璽癡簷羹 癡簷簾瓊 璽 /a" },
    { "#", "\206\193\218\223\194\203\197\205\200\223 \200 \209\207\208\192\194\202\192" },
    { "/pravila", "穩簾簸穫羶 簾穩禱�矇穩� 癡 繩�簽 簿癡礙 禱癡瓣疇簸�穫 璽 繩�簷" },
    { "/inf  /timeinfo", "癡穩繫簾 瓣禱藩 癡瓊簸簾礙簾璽 癡 �礙繹癡藩 癟� 簾穩禱�矇穩 璽 /aad" },
    { "/razdintro [簿簸癡癟]", "璽簽簷籀簿禱疇穩癡疇 簿疇簸疇瓣 簸�癟瓣�繩疇矇 璽 /aad" },
    { "/captlist  /bizwarlist", "簿�穫藩簷礙癡 簿簾 簿簸�璽癡禱�穫 礙�簿簷簾璽 癡 獺癡癟璽�簸簾璽" },
    { "/vopros 1-7", "璽簾簿簸簾簽 禱癡瓣疇簸籀 璽 繩�簷, 簾簷璽疇簷 簿簾礙�疆疇簷 璽�穫" },
    { "#", "��礙�癟�穩癡藩" },
    { "/jj /mut /ww [ID]", "jail, mute, warn - 璽簽簷�璽藩簷 礙簾穫�穩瓣籀 璽 璽璽簾瓣" },
    { "/bb /uw /uj /unm /ub", "ban, unwarn, unjail, unmute, unban" },
    { "/ib /ip /bip /ofl /mkl", "iban, pgetip, banip, offleader, makeleader" },
    { "/admnorm /admcheck [穩癡礙]", "穩簾簸穫� �瓣穫癡穩簾璽: 簾礙穩簾 (穩禱癡簽簷 癡癟 ��), 簿簸簾璽疇簸礙� 繩疇簸疇癟 /getoffstats" },
    { "/lds /ldrefresh /ldnorm [ghetto|mafia|gov|all]", "禱癡瓣疇簸羶: 簾礙穩簾, 簾獺穩簾璽癡簷羹 癡癟 /aleaders 癡 /leaders, 穩簾簸穫� 璽 繫�矇禱 (list - 簿簸簾簽簷簾矇 簽簿癡簽簾礙, 癡穩�繩疇 BBCode)" },
    { "/gs /inv [ID]", "getstats, checkinv (ID 癡禱癡 癡癟 /re)" },
    { "/fuel /fc /gh /wh /gzc /bp", "fuelcars, ghetto, warehouse, gzcolor, setbizprod" },
    { "/spc /dva /dvs", "spawncars; 籀瓣�禱疇穩癡疇 �瓣穫癡穩-礙�簸簾璽 (簷�矇穫疇簸 15 簽 璽 /a); 簷簾 疆疇 + spawncars" },
    { "/vr  /vrstop", "簷簾 疆疇, 繩簷簾 /dvs; 簾簷穫疇穩� 簷�矇穫疇簸�" },
    { "#", "�簸簾繩疇疇" },
    { "/z [礙禱臘繩]", "癟�穩藩簷羹 癟�瓣�繩籀: 3 簸�癟� 竄z ...罈 璽 /a (簽簿癡簽簾礙: /z)" },
    { "/vr  /vrstop", "簸疇簽簿�璽穩 簷簸�穩簽簿簾簸簷� 繩疇簸疇癟 15 簽疇礙 / 簾簷穫疇穩�" },
    { "/mpa  /fhset automp on|off", "璽璽疇簽簷癡 /mp 癡 穩�疆�簷羹 1-臘 簽簷簸簾礙籀 / �璽簷簾-簸疇疆癡穫" },
    { "/fbind  /bnd", "簽璽簾矇 獺癡穩瓣疇簸: 簾礙穩簾 癡 礙簾穫�穩瓣羶 (簽簿簸�璽礙� /binder)" },
    { "/notes", "繪簿�簸瓊�禱礙癡 (簽璽簾癡 癟�穫疇簷礙癡)" },
}

local function uiMenu()
    local t = { "{A9A9A9}�簾穫�穩瓣�\t{A9A9A9}�簷簾 瓣疇禱�疇簷" }
    for _, r in ipairs(MENU_ROWS) do
        if r[1] == "#" then t[#t + 1] = "{66CCFF}" .. r[2] .. "\t"
        else t[#t + 1] = "{FFFF00}" .. r[1] .. "\t{FFFFFF}" .. r[2] end
    end
    uiShow(D_MENU, "FH " .. VERSION .. " | �簾穫�穩瓣羶", table.concat(t, "\n"), "��礙簸羶簷羹", "", 5)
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
    if fr:find("�繫癡藩", 1, true) or low:find("yakuza", 1, true) then return "mafia" end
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
        local fr, nick, rest = line:match("^�癡瓣疇簸%s+(.-):%s*([%w_%.%[%]]+)(.*)$")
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
        if not (ttl:find("癡瓣疇簸", 1, true) or body:find("癡瓣疇簸", 1, true)) then return false end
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
            f:write(((LD.raw[k] or LD.rawMiss[k] or "(瓣癡�禱簾瓊 穩疇 簿簸癡繪繡禱)"):gsub("\r?\n", "\r\n")), "\r\n")
        end
        f:close()
    end)
end

function LD.refresh()
    if LD.busy then return end
    LD.busy = true
    LD.status = "��簿簸�繪癡璽�臘 /aleaders..."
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
            LD.status = "��簿簸�繪癡璽�臘 /leaders..."
            wait(2000)
            ask("/leaders", "online")
            LD.merge()
            LD.saveRaw()
        end)
        LD.busy, LD.expect = false, nil
        if not ok then
            print("[FH] leaders error: " .. tostring(err))
            LD.status = "�繪癡獺礙�, 簽穫簾簷簸癡簷疇 moonloader.log"
            return
        end
        if #LD.rows == 0 then
            LD.status = "�癡瓣疇簸羶 穩疇 穩�矇瓣疇穩羶 (繫簾簸穫�簷 瓣癡�禱簾瓊� 穩疇 簸�簽簿簾癟穩�穩)."
            fmsg("{FF6666}�疇 籀瓣�禱簾簽羹 簸�癟簾獺簸�簷羹 瓣癡�禱簾瓊癡. �羶簸簾矇 簷疇礙簽簷 簽簾繭簸�穩繡穩: {FFFFFF}moonloader/config/FilippHelper_leaders_raw.txt")
        else
            LD.status = string.format("�癡瓣疇簸簾璽: %d (璽 簽疇簷癡: %d)", #LD.rows, #LD.online)
            fmsg("{66FF66}" .. LD.status .. ". {A9A9A9}�礙穩簾: {FFFF00}/lds")
        end
    end)
end

function LD.report(scope)
    local out = { "[CENTER][SIZE=4][B][COLOR=#FFD700]������ �������� �� " .. os.date("%d.%m") .. "[/COLOR][/B][/SIZE][/CENTER]", "" }
    local function block(name, color, items, cat)
        out[#out + 1] = string.format("[COLOR=#%s][B]%s:[/B][/COLOR]", color, name)
        if #items == 0 then
            out[#out + 1] = "[COLOR=#C9D1D9]�癡瓣疇簸: 簾簷簽籀簷簽簷璽籀疇簷[/COLOR]"
        else
            for _, r in ipairs(items) do
                out[#out + 1] = string.format("[COLOR=#C9D1D9]�癡瓣疇簸: %s | �穩禱�矇穩: %s | %s[/COLOR]", r.nick, ldHM(r.min),
                    r.min >= LD.norm[cat] and "�羶簿簾禱穩疇穩簾" or "�疇 璽羶簿簾禱穩疇穩簾")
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
            out[#out + 1] = name .. ": 簾簷簽籀簷簽簷璽籀疇簷"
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
    if #LD.rows == 0 and not (fmt == "struct" and #AD.list > 0) then fmsg("�簿癡簽簾礙 禱癡瓣疇簸簾璽 簿籀簽簷. �穩�繩�禱� /ldrefresh.") return end
    local text = LD.build(scope, fmt)
    if scope == "lead" then text = nrOut(text) end
    local path = LD.saveReport(text)
    if path then fmsg("{66FF66}�簾簸穫� 簽簾繭簸�穩疇穩� 璽 繫�矇禱: {FFFFFF}" .. path)
    else fmsg("{FF6666}�疇 籀瓣�禱簾簽羹 簽簾繭簸�穩癡簷羹 繫�矇禱 穩簾簸穫羶.") end
end

local IS_UTF8 = ("藩"):byte(1) == 209
local function lowAny(s)
    s = tostring(s or ""):lower()
    if IS_UTF8 then return lower1251(s) end
    return (s:gsub("[\192-\223]", function(c) return string.char(c:byte() + 32) end))
end

AD = { list = {}, res = {}, expect = nil, cap = nil, busy = false, status = "", norm = 120, key = "簾穩禱�矇穩", pageIdx = 14 }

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
    if not (body:lower():find(nl, 1, true) or ttl:lower():find(nl, 1, true) or lowAny(ttl):find("簽簷�簷", 1, true)) then return false end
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
            local h, m = tail:match("(%d+)%s*繩%D-(%d+)%s*穫")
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
                if #r.lines == 0 then f:write("(簾簷璽疇簷� 穩疇 獺羶禱簾)\r\n") end
                for _, ln in ipairs(r.lines) do f:write(ln, "\r\n") end
            end
        end
        f:close()
    end)
end

function AD.run(nicks)
    if AD.busy then return end
    if #nicks == 0 then AD.status = "�簿癡簽簾礙 �瓣穫癡穩簾璽 簿籀簽簷." return end
    local queue = {}
    for i, a in ipairs(nicks) do queue[i] = a end
    AD.busy = true
    lua_thread.create(function()
        local ok, err = pcall(function()
            for i, a in ipairs(queue) do
                AD.status = string.format("�簸簾璽疇簸礙� %d/%d: %s", i, #queue, a.nick)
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
            AD.status = "�繪癡獺礙�, 簽穫簾簷簸癡簷疇 moonloader.log"
        else
            local got = 0
            for _, a in ipairs(queue) do
                local r = AD.res[a.nick:lower()]
                if r and r.value then got = got + 1 end
            end
            AD.status = string.format("�簸簾璽疇簸疇穩簾: %d, 穩簾簸穫� 穩�矇瓣疇穩� 籀 %d", #queue, got)
            pcall(AD.saveRaw)
            fmsg("{66FF66}" .. AD.status .. ". {A9A9A9}�礙穩簾: {FFFF00}/admnorm")
        end
    end)
end

function AD.report()
    local lines = { "�簾簸穫� �瓣穫癡穩簾璽 (" .. AD.key .. " >= " .. AD.norm .. ")" }
    for _, a in ipairs(AD.list) do
        local r = AD.res[a.nick:lower()]
        local st
        if r and r.value then st = r.value .. " | " .. (r.value >= AD.norm and "�羶簿簾禱穩疇穩簾" or "�疇 璽羶簿簾禱穩疇穩簾")
        else st = "穩疇簷 瓣�穩穩羶繭" end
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
    return string.format("%d繩 %d穫癡穩", math.floor(min / 60), min % 60)
end

function AD.cat(role)
    local low = lowAny(role)
    if low:find("礙籀簸�簷簾簸", 1, true) then return nil end
    if low:find("goss", 1, true) or low:find("gov", 1, true) or low:find("瓊簾簽簽", 1, true) then return "gov" end
    if low:find("mafia", 1, true) or low:find("穫�繫癡", 1, true) then return "mafia" end
    if low:find("ghetto", 1, true) or low:find("瓊疇簷簷簾", 1, true) then return "ghetto" end
    return nil
end

function LD.struct(scope)
    local out = {}
    for _, cat in ipairs { "ghetto", "mafia", "gov" } do
        if scope == "all" or scope == cat then
            out[#out + 1] = NR_TAG[cat]
            out[#out + 1] = ""
            out[#out + 1] = "�禱疇瓣藩羅癡疇 :"
            local n = 0
            for _, a in ipairs(AD.list) do
                if AD.cat(a.role) == cat then
                    n = n + 1
                    local r = AD.res[a.nick:lower()]
                    out[#out + 1] = string.format("%d. %s | %s | %s", n, a.nick, a.role, (r and r.value) and nrHM(r.value) or "穩疇簷 瓣�穩穩羶繭")
                end
            end
            if n == 0 then out[#out + 1] = "簾簷簽籀簷簽簷璽籀臘簷" end
            out[#out + 1] = ""
            out[#out + 1] = "�癡瓣疇簸羶 :"
            local m = 0
            for _, r in ipairs(LD.rows) do
                if r.cat == cat then
                    m = m + 1
                    out[#out + 1] = string.format("%s | %s | %s", r.nick, r.fr, nrHM(r.min or 0))
                end
            end
            if m == 0 then out[#out + 1] = "簾簷簽籀簷簽簷璽籀臘簷" end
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
    if low:find("礙籀簸�簷簾簸", 1, true) and (low:find("簽疇簸璽疇簸", 1, true) or low:find(" 礙簽 ", 1, true)) or (low:find(" 礙簽 ", 1, true) and low:find("癟�穫", 1, true)) then
        if low:find("癟�穫", 1, true) then return "R", 2, "��穫疇簽簷癡簷疇禱羹 �籀簸�簷簾簸� �疇簸璽疇簸�" end
        return "R", 1, "�籀簸�簷簾簸 �疇簸璽疇簸"
    end
    if low:find(" 癟瓊� ", 1, true) or (low:find("瓊禱�璽穩", 1, true) and low:find("�瓣穫癡穩癡簽簷簸�簷簾簸", 1, true) and low:find("癟�穫", 1, true)) then
        return "L", 2, "��穫疇簽簷癡簷疇禱羹 �禱�璽穩簾瓊簾 �瓣穫癡穩癡簽簷簸�簷簾簸�"
    end
    if low:find(" 瓊� ", 1, true) or (low:find("瓊禱�璽穩", 1, true) and low:find("�瓣穫癡穩癡簽簷簸�簷簾簸", 1, true)) then
        return "L", 1, "�禱�璽穩羶矇 �瓣穫癡穩癡簽簷簸�簷簾簸"
    end
    if low:find(" gs ", 1, true) or low:find(" 瓊簽 ", 1, true) then
        local c = AD.cat(role)
        if c == "ghetto" then return "G", 1, "�禱�璽穩羶矇 �禱疇瓣藩羅癡矇 癟� �疇禱疇瓊�禱羹穩羶穫癡 �簸籀簿簿癡簸簾璽礙�穫癡" end
        if c == "gov" then return "G", 2, "�禱�璽穩羶矇 �禱疇瓣藩羅癡矇 癟� �簾簽籀瓣�簸簽簷璽疇穩穩羶穫癡 �簷簸籀礙簷籀簸�穫癡" end
        if c == "mafia" then return "G", 3, "�禱�璽穩羶矇 �禱疇瓣藩羅癡矇 癟� �簸疇簽簷籀簿穩羶穫癡 �簸籀簿簿癡簸簾璽礙�穫癡" end
    end
    return nil
end

function LD.lead()
    local date = os.date("%d.%m")
    local out = { "穩簾簸穫� " .. date, "" }
    for _, g in ipairs { { "R", "������� �������������" }, { "L", "������� �������������" }, { "G", "������� ��������" } } do
        local items = {}
        for i, a in ipairs(AD.list) do
            local k, ord, ttl = AD.rank(a.role)
            if k == g[1] then
                local r = AD.res[a.nick:lower()]
                local t = (r and r.value) and string.format("%d繩 %d穫", math.floor(r.value / 60), r.value % 60) or "穩疇簷 瓣�穩穩羶繭"
                items[#items + 1] = { ord = ord, i = i, line = string.format("<<%s>> %s � %s � %s", k, ttl, a.nick, t) }
            end
        end
        table.sort(items, function(x, y) if x.ord ~= y.ord then return x.ord < y.ord end return x.i < y.i end)
        out[#out + 1] = "<<P>> " .. g[2] .. ":"
        out[#out + 1] = ""
        if #items == 0 then out[#out + 1] = "簾簷簽籀簷簽簷璽籀臘簷" out[#out + 1] = "" end
        for _, it in ipairs(items) do out[#out + 1] = it.line out[#out + 1] = "" end
        out[#out + 1] = "#穩簾簸穫� " .. date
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

    pages[1] = { "�簾穫�穩瓣羶", function()
        title("�簽疇 礙簾穫�穩瓣羶")
        imgui.Text(U("�簾癡簽礙")) imgui.SameLine()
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

    pages[2] = { "��癟瓣�繩癡", function()
        title("��癟瓣�繩� 簿簸癡癟簾璽")
        imgui.Text(U("�簾瓣簾璽簾疇 簽禱簾璽簾")) imgui.PushItemWidth(-1) imgui.InputText("##gwword", B.gwWord, 64) imgui.PopItemWidth()
        imgui.Text(U("�簸癡癟")) imgui.PushItemWidth(-1) imgui.InputText("##gwprize", B.gwPrize, 96) imgui.PopItemWidth()
        hint("�簾簸穫�簷 簿簸癡癟�: 簷癡簿 癡 繩癡簽禱簾. ��簿簸癡穫疇簸: 獺�穩礙 500000, 禱璽禱 3, #9 15 (穩簾穫疇簸 簽簷�簷羶).")
        imgui.Spacing()
        local function start(isLast)
            local w, p = getBuf(B.gwWord), getBuf(B.gwPrize)
            post(function() gwStart(w .. " | " .. p, isLast) end)
        end
        if imgui.Button(U("�簷�簸簷"), V2(fs * 7, fs * 2)) then start(false) end
        imgui.SameLine()
        if imgui.Button(U("�癡穩�禱羹穩羶矇 簸�籀穩瓣"), V2(fs * 10, fs * 2)) then start(true) end
        imgui.SameLine()
        if imgui.Button(U("�簷簾簿"), V2(fs * 6, fs * 2)) then post(function() gw.active = false gw.last = false fmsg("��癟瓣�繩� 簾簷穫疇穩疇穩�.") end) end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        if gw.active then
            imgui.TextColored(GREEN, U("�瓣繡簷 簸�癟瓣�繩�"))
            imgui.Text(U("�禱簾璽簾: " .. gw.word))
            imgui.Text(U("�簸癡癟: " .. gw.prize))
            if not gw.stat then imgui.TextColored(RED, U("�癡簿 簿簸癡癟� 穩疇 簸�簽簿簾癟穩�穩 - 璽羶瓣�璽�簷羹 璽簸籀繩穩籀臘.")) end
        else
            imgui.TextColored(GRAY, U("��癟瓣�繩� 穩疇 癟�簿籀羅疇穩�."))
        end
    end }

    pages[3] = { "�疇簿簾簸簷羶", function()
        title("�簾簽禱疇瓣穩癡疇 簸疇簿簾簸簷羶")
        if #reports == 0 then
            hint("�疇簿簾簸簷簾璽 簿簾礙� 穩疇簷.")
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
                imgui.PushItemWidth(-1) imgui.InputTextWithHint("##reply", U("�簷璽疇簷 癡瓊簸簾礙籀 (籀矇瓣繡簷 繩疇簸疇癟 /pm)"), B.reply, 512) imgui.PopItemWidth()
                if imgui.Button(U("�簷璽疇簷癡簷羹"), V2(fs * 8, fs * 2)) then
                    local text, id = getBuf(B.reply), r.id
                    post(function() if replyTo(id, text) then clearBuf(B.reply) end end)
                end
                imgui.SameLine()
                if imgui.Button(U("�簸癡穩藩簷羹 璽 /a"), V2(fs * 9, fs * 2)) then
                    local id = r.id
                    post(function() cmdAr(id) end)
                end
                imgui.SameLine()
                if primary("�� 簾簷璽疇簷##aibtn", V2(fs * 8, fs * 2)) then
                    local rr = r
                    post(function() AI.suggest(rr, function() end) end)
                end
                if AI.status ~= "" then imgui.TextColored(GRAY, toUi(AI.status)) end
            else hint("�羶獺疇簸癡簷疇 簸疇簿簾簸簷 癡癟 簽簿癡簽礙�.") end
        end
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, U("��獺禱簾穩羶 簾簷璽疇簷簾璽 (穩�疆穫癡簷疇 - 簷疇礙簽簷 簿簾簿�瓣繡簷 璽 簿簾禱疇 簾簷璽疇簷�)"))
        for i, t in ipairs(templates) do
            if imgui.SmallButton(U("x") .. "##td" .. i) then
                local idx = i
                post(function() table.remove(templates, idx) saveTemplates() end)
            end
            imgui.SameLine()
            if imgui.Selectable(toUi(t) .. "##tp" .. i, false) then ffi.copy(B.reply, toUi(t):sub(1, 500)) end
        end
        imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##tplnew", U("穩簾璽羶矇 繪�獺禱簾穩"), B.tpl, 160) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("�簾獺�璽癡簷羹 繪�獺禱簾穩"), V2(fs * 8, 0)) then
            local text = getBuf(B.tpl)
            post(function()
                local ok, msg = tplAdd(text)
                fmsg(msg)
                if ok then clearBuf(B.tpl) end
            end)
        end
    end }

    pages[4] = { "�疇簸簾簿簸癡藩簷癡藩", function()
        title("�穩簾穩簽羶 �� 璽 /aad")
        imgui.Text(U("ID 璽疇瓣籀羅疇瓊簾 (瓣禱藩 竄�簾瓊簾穩癡 �穩繫疇簸穩籀簽罈)")) imgui.SameLine()
        imgui.PushItemWidth(fs * 5) imgui.InputText("##evid", B.evId, 12) imgui.PopItemWidth()
        imgui.Text(U("�簸癡癟 (穩疇簾獺藩癟�簷疇禱羹穩簾)")) imgui.SameLine()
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

    pages[10] = { "�簸�穩簽簿簾簸簷", function()
        title("�簸�穩簽簿簾簸簷 簽疇簸璽疇簸�")
        local bw = V2(fs * 14, fs * 2)
        if imgui.Button(U("��簽簿�璽穩癡簷羹 礙�簸羶 簽疇簸璽疇簸�") .. "##cs", bw) then post(function() carsDo("spawn") end) end
        imgui.SameLine()
        if imgui.Button(U("�瓣�禱癡簷羹 �瓣穫癡穩-礙�簸羶") .. "##cd", bw) then post(function() carsDo("dv") end) end
        if imgui.Button(U("�瓣�禱癡簷羹 + 癟�簽簿�璽穩癡簷羹") .. "##cds", bw) then post(function() carsDo("dvs") end) end
        imgui.SameLine()
        if imgui.Button(U("��簿簸�璽癡簷羹 礙�簸羶") .. "##cf", bw) then post(function() carsDo("fuel") end) end
        imgui.Spacing()
        imgui.Spacing()
        hint("�瓣�禱疇穩癡疇 �瓣穫癡穩-礙�簸簾璽: 簽穩�繩�禱� 簿簸疇瓣籀簿簸疇疆瓣疇穩癡疇 璽 /a, 繩疇簸疇癟 15 簽疇礙籀穩瓣 /dvall.")
        if imgui.Button(U("�簷穫疇穩癡簷羹 籀瓣�禱疇穩癡疇") .. "##cvs", bw) then post(function() pcall(sampProcessChatInput, "/vrstop") end) end
    end }

    local function selNames()
        local names = {}
        for i, r in ipairs(ROLES) do if sel.roles[i] then names[#names + 1] = r[3] end end
        return names
    end

    pages[12] = { "\195\235\224\226\237\224\255", function()
        title("\208\224\225\238\247\232\233 \241\242\238\235", "\209\226\238\228\234\224 \241\238\241\242\238\255\237\232\255 \232 \225\251\241\242\240\251\233 \228\238\241\242\243\239 \234 \244\243\237\234\246\232\255\236")
        local active = CHK and CHK.active
        local cardW = math.max(fs * 8, math.min(fs * 18, (sw - fs * 8) / 2))
        local function metric(id, label, value, color)
            imgui.BeginChild("##metric" .. id, V2(cardW, fs * 4.8), true)
            hint(label)
            bigText(value, color or ACC)
            imgui.EndChild()
        end
        metric(1, "\208\197\207\206\208\210\219 \194 \209\207\200\209\202\197", tostring(#reports), ACC) imgui.SameLine()
        metric(2, "\192\194\210\206 /mp", cfg.automp and "\194\202\203\222\215\197\205\206" or "\194\219\202\203\222\215\197\205\206", cfg.automp and GREEN or GRAY)
        metric(3, "\207\208\206\194\197\208\202\192 \192\202\210\200\194\205\206\209\210\200", active and ("\200\196\168\210: " .. #CHK.list) or "\205\197 \192\202\210\200\194\205\192", active and GREEN or GRAY) imgui.SameLine()
        metric(4, "\207\206\209\203\197\196\205\200\201 ID \200\199 /re", tostring(watchedId or "-"), YEL)

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, U("\193\219\209\210\208\219\201 \196\206\209\210\211\207"))
        local actionW = cardW
        local function jump(id, label, page, primaryAction)
            local clicked
            if primaryAction then clicked = primary(label .. "##home" .. id, V2(actionW, fs * 2.4))
            else clicked = imgui.Button(U(label) .. "##home" .. id, V2(actionW, fs * 2.4)) end
            if clicked then G.page = page end
        end
        jump(1, "\207\240\238\226\229\240\234\224 \224\234\242\232\226\237\238\241\242\232", 13, true) imgui.SameLine()
        jump(2, "\206\242\234\240\251\242\252 \240\229\239\238\240\242\251", 3, false)
        jump(3, "\206\242\234\240\251\242\252 \240\224\231\228\224\247\232", 2, false) imgui.SameLine()
        jump(4, "\204\229\240\238\239\240\232\255\242\232\255", 4, false)
        jump(5, "\210\240\224\237\241\239\238\240\242", 10, false) imgui.SameLine()
        if imgui.Button(U("\205\224\241\242\240\238\233\234\232") .. "##homeSettings", V2(actionW, fs * 2.4)) then G.page = 8 end

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, U("\196\197\201\209\210\194\200\223"))
        local function action(id, label, fn)
            if imgui.Button(U(label) .. "##homeAction" .. id, V2(actionW, fs * 2.4)) then post(fn) end
        end
        action(1, "\205\224\230\224\242\252 /mp", function() armAutoMp(true) end) imgui.SameLine()
        action(2, "\207\240\224\226\232\235\224 \235\232\228\229\240\224\236", function() INFO.rules() end)
        action(3, "\200\237\244\238\240\236\224\246\232\255 \232\227\240\238\234\224\236", function() INFO.inf() end)
        imgui.Spacing()
        hint("\194\241\229 \234\238\236\224\237\228\251 \232 \239\238\232\241\234 \239\238 \237\232\236 \237\224\245\238\228\255\242\241\255 \226 \240\224\231\228\229\235\229 \171\202\238\236\224\237\228\251\187.")
    end }

    pages[13] = { "�簸簾璽疇簸礙�", function()
        title("�簸簾璽疇簸礙� �礙簷癡璽穩簾簽簷癡")
        hint("�羶獺疇簸癡簷疇 瓣簾禱疆穩簾簽簷癡 癡禱癡 穩�獺簾簸. �簽禱癡 穩癡礙簾瓊簾 穩疇 璽羶獺簸�簷羹 - 簾獺羅�藩 簿簸簾璽疇簸礙�.")
        for i, p in ipairs(CHK_PRESETS) do
            if imgui.Button(U(p[1]) .. "##pre" .. i, V2(fs * 9, fs * 1.8)) then
                sel.roles = {}
                for _, k in ipairs(p[2]) do
                    for ri, r in ipairs(ROLES) do if r[1] == k then sel.roles[ri] = true end end
                end
            end
            imgui.SameLine()
        end
        if imgui.Button(U("�獺簸簾簽癡簷羹") .. "##prer", V2(fs * 7, fs * 1.8)) then sel.roles = {} end
        imgui.Spacing()
        local function roleBtn(i)
            if imgui.Selectable(U(ROLES[i][2]) .. "##crole" .. i, sel.roles[i] == true, 0, V2(fs * 6, fs * 1.4)) then sel.roles[i] = not sel.roles[i] end
        end
        imgui.TextColored(ACC, U("�籀礙簾璽簾瓣藩羅癡疇"))
        for i = 1, 7 do
            roleBtn(i)
            if i ~= 4 and i < 7 then imgui.SameLine() end
        end
        imgui.Spacing() imgui.TextColored(ACC, U("�禱疇瓣藩羅癡疇 (��, ���, ��� 簿簾 簽簷簸籀礙簷籀簸�穫)"))
        for i = 8, #ROLES do
            roleBtn(i)
            if (i - 7) % 3 ~= 0 and i < #ROLES then imgui.SameLine() end
        end
        imgui.Spacing()
        imgui.Text(U("�簷璽疇簷")) imgui.SameLine()
        imgui.PushItemWidth(fs * 6) imgui.InputText("##chkword", B.chkWord, 20) imgui.PopItemWidth()
        imgui.SameLine() imgui.Text(U("�疇礙籀穩瓣")) imgui.SameLine()
        imgui.PushItemWidth(fs * 4) imgui.InputText("##chksecs", B.chkSecs, 6) imgui.PopItemWidth()
        imgui.SameLine() hint("(0 - 獺疇癟 簷�矇穫疇簸�)")
        local word = trim(getBuf(B.chkWord))
        local secs = tonumber(getBuf(B.chkSecs)) or 0
        imgui.Spacing()
        imgui.TextColored(YEL, U("�簷簾 籀矇瓣繡簷 璽 /a:"))
        local lines = chkLines(selNames(), word, secs)
        for _, l in ipairs(lines) do imgui.TextWrapped(U(l)) end
        imgui.Spacing()
        local bw = V2(fs * 11, fs * 2.2)
        if primary("��繩�簷羹 簿簸簾璽疇簸礙籀##chkgo", bw) then
            local names = selNames()
            post(function() sayA1(names, { word = word, seconds = secs }) end)
        end
        imgui.SameLine()
        if imgui.Button(U("��璽疇簸繪癡簷羹 癡 簾獺繳藩璽癡簷羹") .. "##chkfin", bw) then post(function() chkEnd(true) end) end
        imgui.SameLine()
        if imgui.Button(U("�簷簾瓊 簾礙穩簾穫") .. "##chkres", bw) then post(chkShow) end
        imgui.Spacing()
        if CHK.active then imgui.TextColored(GREEN, U("�瓣繡簷 簿簸簾璽疇簸礙�. �簷穫疇簷癡禱癡簽羹: " .. #CHK.list))
        else imgui.TextColored(GRAY, U("�簸簾璽疇簸礙� 穩疇 癡瓣繡簷. �簾簽禱疇瓣穩癡矇 簸疇癟籀禱羹簷�簷: " .. #CHK.list)) end
        imgui.BeginChild("##chkans", V2(0, fs * 7), true)
        if #CHK.list == 0 then hint("�簾礙� 穩癡礙簷簾 穩疇 簾簷璽疇簷癡禱.") end
        for i, e in ipairs(CHK.list) do
            imgui.Text(U(i .. ". " .. e.name .. (e.id and ("[" .. e.id .. "]") or "")))
            imgui.SameLine(fs * 16) imgui.TextColored(GRAY, U("繩疇簸疇癟 " .. e.sec .. " 簽疇礙."))
        end
        imgui.EndChild()
    end }

    pages[11] = { "\200\237\244\238\240\236\224\246\232\255", function()
        title("\200\237\244\238\240\236\224\246\232\255", "\206\225\250\255\226\235\229\237\232\255, \239\240\224\226\232\235\224 \232 \238\242\226\229\242\251 \235\232\228\229\240\224\236")
        local bw = V2(fs * 14, fs * 2.2)
        local function action(id, label, fn)
            if imgui.Button(U(label) .. "##info" .. id, bw) then post(fn) end
        end

        imgui.TextColored(ACC, U("\206\193\218\223\194\203\197\205\200\223"))
        action(1, "\207\240\224\226\232\235\224 \235\232\228\229\240\224\236", function() infoDo("rules") end)
        action(2, "\200\237\244\238\240\236\224\246\232\255 \232\227\240\238\234\224\236", function() infoDo("inf") end)
        action(3, "\192\234\246\232\255 \231\224 \238\237\235\224\233\237", function() infoDo("time") end)
        if imgui.Button(U("\194\241\242\243\239\235\229\237\232\229 \234 \240\224\231\228\224\247\229") .. "##info4", bw) then
            post(function() infoDo("intro", getBuf(B.gwPrize)) end)
        end
        hint("\207\240\232\231 \228\235\255 \226\241\242\243\239\235\229\237\232\255 \225\229\240\184\242\241\255 \232\231 \239\238\235\255 \240\224\231\228\224\247\232 \237\224 \241\242\240\224\237\232\246\229 \171\208\224\231\228\224\247\232\187.")

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, U("\207\192\204\223\210\202\200 \200 \207\208\192\194\200\203\192"))
        action(5, "\207\240\224\226\232\235\224 \234\224\239\242\238\226", function() infoDo("capt") end)
        action(6, "\207\240\224\226\232\235\224 \225\232\231\226\224\240\238\226", function() infoDo("biz") end)

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(ACC, U("\194\206\207\208\206\209\219 \203\200\196\197\208\192\204"))
        hint("\194\251\225\229\240\232\242\229 \237\238\236\229\240 \226\238\239\240\238\241\224. \206\242\226\229\242 \239\238\255\226\232\242\241\255 \242\238\235\252\234\238 \243 \226\224\241 \226 \247\224\242\229.")
        for i = 1, #VOPROS do
            if imgui.Button(tostring(i) .. "##infoq" .. i, V2(fs * 3, fs * 2)) then
                local n = i
                post(function() infoDo("q", tostring(n)) end)
            end
            if i % 5 ~= 0 and i < #VOPROS then imgui.SameLine() end
        end
    end }

    pages[5] = { "�簸�礙繹癡癡", function()
        title("��獺簾簸羶, 簾簷獺簾簸羶, 禱癡瓣疇簸礙癡")
        imgui.BeginChild("##frlist", V2(0, fs * 11), true)
        for i, f in ipairs(FRACTIONS) do
            if imgui.Selectable(U(f[2]) .. "##f" .. i, sel.fraction == i) then sel.fraction = i end
        end
        imgui.EndChild()
        local f = FRACTIONS[sel.fraction]
        imgui.Spacing()
        if not f then hint("�羶獺疇簸癡簷疇 繫簸�礙繹癡臘.") return end
        imgui.TextColored(YEL, U(f[2]))
        if imgui.Button(U("��獺簾簸 (/o)"), V2(fs * 9, fs * 2)) then post(function() recruit(f) end) end
        imgui.SameLine()
        if imgui.Button(U("�簷獺簾簸 (/aad)"), V2(fs * 9, fs * 2)) then post(function() tryoutAad(f) end) end
        imgui.SameLine()
        if imgui.Button(U("�簷獺簾簸 (/o)"), V2(fs * 9, fs * 2)) then post(function() tryoutO(f) end) end
        if imgui.Button(U("�癟藩簷羹 禱癡瓣疇簸礙籀"), V2(fs * 9, fs * 2)) then post(function() tempLeader(f) end) end
    end }

    pages[6] = { "�癡穩瓣疇簸", function()
        title("�璽簾癡 獺癡穩瓣羶")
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
            imgui.TextColored(YEL, U("/" .. sel.bind .. "  (簿�籀癟� " .. b.delay .. " 穫簽)"))
            for i, l in ipairs(b.lines) do imgui.TextWrapped(toUi(i .. ". " .. l)) end
        else hint("�羶獺疇簸癡簷疇 獺癡穩瓣 簽禱疇璽� 癡禱癡 簽簾癟瓣�矇簷疇 穩簾璽羶矇 穩癡疆疇.") end
        imgui.EndChild()
        if b then
            local name = sel.bind
            if imgui.Button(U("��簿籀簽簷癡簷羹"), V2(fs * 8, fs * 2)) then post(function() runBind(name, "") end) end
            imgui.SameLine()
            if imgui.Button(U("�瓣�禱癡簷羹 獺癡穩瓣"), V2(fs * 9, fs * 2)) then post(function() bindDelete(name) sel.bind = "" end) end
        end
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, U("�簾璽羶矇 獺癡穩瓣 / 瓣簾獺�璽癡簷羹 簽簷簸簾礙籀"))
        imgui.PushItemWidth(fs * 10) imgui.InputTextWithHint("##bname", U("癡穫藩"), B.bindName, 24) imgui.PopItemWidth()
        imgui.SameLine() imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##btext", U("簷疇礙簽簷; 穩疇簽礙簾禱羹礙簾 簽簷簸簾礙 繩疇簸疇癟 ;;"), B.bindText, 256) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("�簾獺�璽癡簷羹"), V2(fs * 6, 0)) then
            local name, text = trim(getBuf(B.bindName)):lower(), getBuf(B.bindText)
            post(function()
                local ok, msg, n2 = bindAdd(name, text)
                bmsg(msg)
                if ok then sel.bind = n2 clearBuf(B.bindText) end
            end)
        end
    end }

    pages[7] = { "�簿�簸瓊�禱礙癡", function()
        title("�璽簾癡 癟�穫疇簷礙癡")
        imgui.BeginChild("##notelist", V2(fs * 12, fs * 10), true)
        for i, n in ipairs(notes) do
            if imgui.Selectable(toUi(n.title) .. "##n" .. i, sel.note == i) then sel.note = i end
        end
        imgui.EndChild()
        imgui.SameLine()
        imgui.BeginChild("##noteinfo", V2(0, fs * 10), true)
        local n = notes[sel.note]
        if n then for _, l in ipairs(n.lines) do imgui.TextWrapped(toUi(l)) end
        else hint("�羶獺疇簸癡簷疇 癟�穫疇簷礙籀 簽禱疇璽� 癡禱癡 簽簾癟瓣�矇簷疇 穩簾璽籀臘 穩癡疆疇.") end
        imgui.EndChild()
        if n and imgui.Button(U("�瓣�禱癡簷羹 癟�穫疇簷礙籀"), V2(fs * 10, fs * 2)) then
            local idx = sel.note
            post(function() table.remove(notes, idx) saveNotes() sel.note = 0 end)
        end
        imgui.Spacing() imgui.Separator() imgui.TextColored(ACC, U("�簾璽�藩 癟�穫疇簷礙� / 瓣簾獺�璽癡簷羹 簽簷簸簾礙籀"))
        imgui.PushItemWidth(fs * 10) imgui.InputTextWithHint("##ntitle", U("穩�癟璽�穩癡疇"), B.noteTitle, 48) imgui.PopItemWidth()
        imgui.SameLine() imgui.PushItemWidth(-fs * 7) imgui.InputTextWithHint("##ntext", U("簷疇礙簽簷; 穩疇簽礙簾禱羹礙簾 簽簷簸簾礙 繩疇簸疇癟 ;;"), B.noteText, 256) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("�簾繭簸�穩癡簷羹"), V2(fs * 6, 0)) then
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
        { "�癡穩藩藩", 0.26, 0.62, 0.96 }, { "�簸�簽穩�藩", 0.92, 0.30, 0.30 }, { "�疇禱繡穩�藩", 0.30, 0.78, 0.45 },
        { "�癡簾禱疇簷簾璽�藩", 0.62, 0.40, 0.95 }, { "�簸�穩疆疇璽�藩", 0.98, 0.58, 0.20 },
    }

    pages[8] = { "��簽簷簸簾矇礙癡", function()
        title("�繫簾簸穫禱疇穩癡疇 簾礙穩�")
        imgui.Text(U("�璽疇簷 �礙繹疇穩簷�")) imgui.PushItemWidth(fs * 16)
        if imgui.ColorEdit3("##acc", accBuf) then applyColors() end
        imgui.PopItemWidth()
        imgui.Text(U("�璽疇簷 繫簾穩�")) imgui.PushItemWidth(fs * 16)
        if imgui.ColorEdit3("##bg", bgBuf) then applyColors() end
        imgui.PopItemWidth()
        imgui.Text(U("�簸簾癟簸�繩穩簾簽簷羹 繫簾穩�")) imgui.PushItemWidth(fs * 16)
        if imgui.SliderFloat("##alpha", alphaBuf, 0.5, 1.0) then applyColors() end
        imgui.PopItemWidth()
        imgui.Spacing() imgui.Text(U("�簾簷簾璽羶疇 繹璽疇簷� �礙繹疇穩簷�:"))
        for i, p in ipairs(PRESETS) do
            if imgui.Button(U(p[1]) .. "##pr" .. i, V2(fs * 8, fs * 1.8)) then
                accBuf[0], accBuf[1], accBuf[2] = p[2], p[3], p[4]
                applyColors()
            end
            if i < #PRESETS then imgui.SameLine() end
        end
        if imgui.Button(U("�獺簸簾簽癡簷羹 繹璽疇簷�"), V2(fs * 10, fs * 1.8)) then
            accBuf[0], accBuf[1], accBuf[2] = 0.26, 0.62, 0.96
            bgBuf[0], bgBuf[1], bgBuf[2] = 0.07, 0.08, 0.10
            alphaBuf[0] = 0.97
            applyColors()
        end
        imgui.Spacing()
        if imgui.Checkbox(U("�繡瓊礙癡矇 簸疇疆癡穫 (疇簽禱癡 簾礙穩簾 禱�瓊�疇簷)"), liteBuf) then
            cfg.lite = liteBuf[0] and true or false
            applyStyle()
            post(saveCfg)
        end
        hint("�獺癡簸�疇簷 獺禱癡礙癡 癡 簿簸簾癟簸�繩穩簾簽簷羹 簾礙穩� - 癟�穫疇簷穩簾 穫疇穩羹繪疇 穩�瓊簸籀癟礙� 穩� 簷疇禱疇繫簾穩疇.")
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("�疇簸簾簿簸癡藩簷癡藩")
        if imgui.Checkbox(U("�簾簽禱疇 �穩簾穩簽� �� 璽璽簾瓣癡簷羹 /mp 癡 穩�疆癡穫�簷羹 1-臘 簽簷簸簾礙籀"), autoBuf) then
            cfg.automp = autoBuf[0] and true or false
            post(saveCfg)
        end
        hint("�簾 疆疇 璽簸籀繩穩籀臘: /mpa. �疇簸疇礙禱臘繩�簷疇禱羹 礙簾穫�穩瓣簾矇: /fhset automp on|off.")
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("��-簾簷璽疇簷羶 穩� 簸疇簿簾簸簷羶")
        hint("�臘獺簾矇 簽疇簸璽癡簽 簽 OpenAI-簽簾璽穫疇簽簷癡穫羶穫 API (chat/completions). �籀疆穩羶 獺癡獺禱癡簾簷疇礙癡 effil 癡 requests.")
        hint("�禱臘繩 繭簸�穩癡簷簽藩 璽 moonloader/config/FilippHelper_settings.txt - 穩疇 璽羶礙禱�瓣羶璽�矇簷疇 羸簷簾簷 繫�矇禱.")
        local pw = (imgui.InputTextFlags and imgui.InputTextFlags.Password) or 0
        imgui.Text(U("�瓣簸疇簽 API")) imgui.PushItemWidth(-1) imgui.InputText("##aiurl", B.aiUrl, 200) imgui.PopItemWidth()
        imgui.Text(U("�禱臘繩 API")) imgui.PushItemWidth(-1) imgui.InputText("##aikey", B.aiKey, 200, pw) imgui.PopItemWidth()
        imgui.Text(U("�簾瓣疇禱羹")) imgui.PushItemWidth(-1) imgui.InputText("##aimodel", B.aiModel, 60) imgui.PopItemWidth()
        imgui.Text(U("�穩簽簷簸籀礙繹癡藩 瓣禱藩 �� (簿簸�璽癡禱� 璽�繪疇瓊簾 簽疇簸璽疇簸�, 簽簷癡禱羹 簾簷璽疇簷�)"))
        imgui.PushItemWidth(-1) imgui.InputText("##aiprompt", B.aiPrompt, 690) imgui.PopItemWidth()
        if imgui.Button(U("�簾繭簸�穩癡簷羹") .. "##aisave", V2(fs * 9, fs * 2)) then post(function() saveAi() fmsg("��簽簷簸簾矇礙癡 �� 簽簾繭簸�穩疇穩羶.") end) end
        imgui.SameLine()
        if imgui.Button(U("�簾繭簸�穩癡簷羹 癡 簿簸簾璽疇簸癡簷羹") .. "##aitest", V2(fs * 12, fs * 2)) then post(function() saveAi() AI.test() end) end
        if AI.status ~= "" then imgui.TextWrapped(toUi(AI.status)) end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        title("� 簽礙簸癡簿簷疇")
        imgui.Text(U("FilippHelper - 礙簸籀簷簾矇 簿簾穫簾羅穩癡礙 �瓣穫癡穩癡簽簷簸�簷簾簸�: 簸疇簿簾簸簷羶, 簸�癟瓣�繩癡, 簿簸簾璽疇簸礙癡,"))
        imgui.Text(U("獺癡穩瓣疇簸, 穩簾簸穫� 禱癡瓣疇簸簾璽 癡 簽禱疇瓣藩羅癡繭. �疇簸簽癡藩 " .. VERSION .. "."))
        imgui.Spacing()
        imgui.Text("Author: ByFilipp")
    end }

    pages[9] = { "��穩藩簷羹", function()
        title("��穩藩簷羹 癟�瓣�繩籀")
        hint("��疆穫癡簷疇 礙穩簾簿礙籀 - 璽 /a 簷簸癡 簸�癟� 簿簾瓣簸藩瓣 籀矇瓣繡簷 竄z ...罈.")
        imgui.Spacing()
        for i, c in ipairs(CLAIMS) do
            if imgui.Button(toUi("z " .. c[2]) .. "##z" .. i, V2(fs * 11, fs * 2)) then
                local txt = c[2]
                post(function() claim(txt) end)
            end
            if i % 3 ~= 0 then imgui.SameLine() end
        end
        imgui.Spacing() imgui.Separator() imgui.Spacing()
        imgui.Text(U("�璽簾矇 簷疇礙簽簷 (簿簾簽禱疇 竄z 罈)"))
        imgui.PushItemWidth(-fs * 7) imgui.InputText("##claimtext", B.claim, 64) imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button(U("��穩藩簷羹") .. "##claimgo", V2(fs * 6, 0)) then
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
    local LD_SCOPES = { { "all", "�簽疇" }, { "ghetto", "�疇簷簷簾" }, { "mafia", "��繫癡癡" }, { "gov", "�簾簽簽 (��)" }, { "lead", "�疇瓣籀羅癡疇" } }
    local adNorm = imgui.new.int(AD.norm)
    local adKey = buf(40)
    ffi.copy(adKey, cutUtf8(toUi(AD.key), 39))
    local adPaste = buf(8192)

    local function nrSettings()
        hint("�簾簸穫� 禱癡瓣疇簸簾璽, 穫癡穩籀簷 簾穩禱�矇穩:")
        for i, k in ipairs { "ghetto", "mafia", "gov" } do
            if i > 1 then imgui.SameLine() end
            imgui.Text(U(k == "ghetto" and "�疇簷簷簾" or (k == "mafia" and "��繫癡癡" or "�簾簽簽")))
            imgui.SameLine() imgui.PushItemWidth(fs * 5)
            if imgui.InputInt("##ldn" .. k, ldBuf[k], 0) then
                LD.norm[k] = math.max(0, math.min(1440, ldBuf[k][0]))
                post(LD.saveNorm)
            end
            imgui.PopItemWidth()
        end
        imgui.Spacing()
        hint("�簾簸穫� 簽禱疇瓣藩羅癡繭: 簽禱簾璽簾 癡癟 簾簷璽疇簷� /getoffstats 癡 穫癡穩癡穫籀穫:")
        imgui.PushItemWidth(fs * 10)
        if imgui.InputText("##adkey", adKey, 40) then
            AD.key = getBuf(adKey)
            post(function() AD.recalc() AD.saveCfg() end)
        end
        imgui.PopItemWidth()
        imgui.SameLine() imgui.Text(U("穫癡穩癡穫籀穫"))
        imgui.SameLine() imgui.PushItemWidth(fs * 5)
        if imgui.InputInt("##adnorm", adNorm, 0) then
            AD.norm = math.max(0, math.min(100000, adNorm[0]))
            post(AD.saveCfg)
        end
        imgui.PopItemWidth()
        imgui.Spacing()
        hint("�簽簷�璽羹簷疇 穩禱癡簽簷 癡癟 �� (獺疇簸籀簷簽藩 簷簾禱羹礙簾 穩癡礙 癡 瓣簾禱疆穩簾簽簷羹):")
        imgui.InputTextMultiline("##adpaste", adPaste, 8192, V2(-1, fs * 6))
        if imgui.Button(U("�簾獺�璽癡簷羹 癡癟 簿簾禱藩") .. "##adaddf", V2(fs * 10, fs * 1.9)) then
            local text = getBuf(adPaste)
            post(function()
                local a, u = AD.add(text)
                AD.status = string.format("�簾獺�璽禱疇穩簾: %d, 簾獺穩簾璽禱疇穩簾: %d, 璽簽疇瓊簾: %d", a, u, #AD.list)
                ffi.fill(adPaste, ffi.sizeof(adPaste), 0)
            end)
        end
        imgui.SameLine()
        if imgui.Button(U("�簾獺�璽癡簷羹 癡癟 獺籀繫疇簸�") .. "##adaddc", V2(fs * 11, fs * 1.9)) then
            local okc, clip = pcall(function() return ffi.string(imgui.GetClipboardText()) end)
            if okc and clip then
                clip = fromUi(clip)
                post(function()
                    local a, u = AD.add(clip)
                    AD.status = string.format("�簾獺�璽禱疇穩簾: %d, 簾獺穩簾璽禱疇穩簾: %d, 璽簽疇瓊簾: %d", a, u, #AD.list)
                end)
            else
                AD.status = "�籀繫疇簸 簾獺穫疇穩� 簿籀簽簷."
            end
        end
        imgui.SameLine()
        local armedClr = AD.armClear and os.clock() - AD.armClear < 5
        if armedClr then imgui.PushStyleColor(imgui.Col.Button, RED) end
        if imgui.Button(U(armedClr and "�簾繩穩簾?" or "�繩癡簽簷癡簷羹 簽簿癡簽簾礙") .. "##adclr", V2(fs * 9, fs * 1.9)) then
            if armedClr then
                AD.armClear = nil
                post(function() AD.list, AD.res = {}, {} AD.save() AD.status = "�簿癡簽簾礙 簽禱疇瓣藩羅癡繭 簾繩癡羅疇穩." end)
            else
                AD.armClear = os.clock()
            end
        end
        if armedClr then imgui.PopStyleColor() end
    end

    pages[14] = { "�簾簸穫�", function()
        title("�簾簸穫�", "�癡瓣疇簸羶 (/aleaders, /leaders) 癡 簽禱疇瓣藩羅癡疇 (穩禱癡簽簷, /getoffstats) 簿簾 簽簷簸籀礙簷籀簸�穫")
        if primary("�獺穩簾璽癡簷羹 璽簽繡##nrall", V2(fs * 9, fs * 2)) then post(LD.updateAll) end
        imgui.SameLine()
        local st = (AD.busy and AD.status) or (LD.busy and LD.status) or (AD.status ~= "" and AD.status) or LD.status
        imgui.TextColored((AD.busy or LD.busy) and YEL or GRAY, EU(st ~= "" and st or "��疆穫癡簷疇 竄�獺穩簾璽癡簷羹 璽簽繡罈."))
        imgui.Spacing()
        for i, sc in ipairs(LD_SCOPES) do
            if i > 1 then imgui.SameLine() end
            local act = ldScope == sc[1]
            if act then imgui.PushStyleColor(imgui.Col.Button, ACC) end
            if imgui.Button(U(sc[2]) .. "##ldsc" .. i, V2(fs * 7, fs * 1.8)) then ldScope = sc[1] end
            if act then imgui.PopStyleColor() end
        end
        imgui.Spacing()
        for i, f in ipairs { { "struct", "�簷簸籀礙簷籀簸羶" }, { "forum", "�禱藩 繫簾簸籀穫�" }, { "list", "�簸簾簽簷簾矇 簽簿癡簽簾礙" } } do
            if i > 1 then imgui.SameLine() end
            local act = ldFmt == f[1]
            if act then imgui.PushStyleColor(imgui.Col.Button, ACC) end
            if imgui.Button(U(f[2]) .. "##ldfmt" .. i, V2(fs * 9, fs * 1.8)) then ldFmt = f[1] end
            if act then imgui.PopStyleColor() end
        end
        imgui.Spacing()
        if imgui.CollapsingHeader(U("��簽簷簸簾矇礙癡 穩簾簸穫羶 癡 簽簿癡簽簾礙 簽禱疇瓣藩羅癡繭") .. "##nrset") then nrSettings() end
        imgui.Spacing() imgui.Separator() imgui.Spacing()

        if ldScope ~= "lead" then
            imgui.TextColored(ACC, U("�癡瓣疇簸羶"))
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
                    imgui.SameLine(w * 0.70) imgui.TextColored(done and GREEN or RED, U(done and "�羶簿簾禱穩疇穩簾" or "�疇 璽羶簿簾禱穩疇穩簾"))
                    imgui.Indent(fs * 1.5)
                    local armed = LD.arm and LD.arm.nick == r.nick and os.clock() - LD.arm.t < 5
                    if armed then imgui.PushStyleColor(imgui.Col.Button, RED) end
                    local clicked = imgui.Button(U(armed and "�簾繩穩簾?" or "�穩藩簷羹") .. "##ldoff" .. i, V2(fs * 5, 0))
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
            if shown == 0 then hint("�癡瓣疇簸簾璽 穩疇簷. ��疆穫癡簷疇 竄�獺穩簾璽癡簷羹 璽簽繡罈.") end
            imgui.Spacing() imgui.Separator() imgui.Spacing()
        end

        if ldFmt ~= "forum" or ldScope == "lead" then
            imgui.TextColored(ACC, U("�禱疇瓣藩羅癡疇"))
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
                        imgui.TextColored(done and GREEN or RED, U(nrHM(r.value) .. "  " .. (done and "�羶簿簾禱穩疇穩簾" or "�疇 璽羶簿簾禱穩疇穩簾")))
                    else
                        imgui.TextColored(GRAY, U(r and "穩疇簷 瓣�穩穩羶繭" or "穩疇 簿簸簾璽疇簸疇穩"))
                    end
                    imgui.Indent(fs * 1.5)
                    if imgui.Button(U("�簸簾璽疇簸癡簷羹") .. "##adck" .. i, V2(fs * 6, 0)) then
                        local one = { a }
                        post(function() AD.run(one) end)
                    end
                    imgui.SameLine()
                    if imgui.Button(U("�獺簸�簷羹") .. "##addel" .. i, V2(fs * 5, 0)) then
                        local nk = a.nick
                        post(function() AD.remove(nk) end)
                    end
                    imgui.Unindent(fs * 1.5)
                    imgui.Spacing()
                end
            end
            if shownA == 0 then hint("�禱疇瓣藩羅癡繭 穩疇簷. �簾獺�璽羹簷疇 穩禱癡簽簷 璽 穩�簽簷簸簾矇礙�繭 璽羶繪疇.") end
            imgui.Spacing() imgui.Separator() imgui.Spacing()
        end

        if primary("�礙簾簿癡簸簾璽�簷羹 穩簾簸穫籀##ldcopy", V2(fs * 11, fs * 2)) then
            imgui.SetClipboardText(nrOut(LD.build(ldScope, ldFmt)))
            LD.status = "�簾簸穫� 簽礙簾簿癡簸簾璽�穩� 璽 獺籀繫疇簸."
        end
        imgui.SameLine()
        if imgui.Button(U("�簾繭簸�穩癡簷羹 璽 繫�矇禱") .. "##ldsave", V2(fs * 11, fs * 2)) then
            post(function() LD.cmdNorm(ldScope .. " " .. ldFmt) end)
        end
        hint("竄�穩藩簷羹罈 (/offleader): 穩�疆穫癡簷疇, 癟�簷疇穫 竄�簾繩穩簾?罈 璽 簷疇繩疇穩癡疇 5 簽疇礙籀穩瓣. �簷璽疇簷 /getoffstats 簽簾繭簸�穩藩疇簷簽藩 璽 config/FilippHelper_getoffstats_raw.txt.")
    end }

    local function drawBody()
        local compact = sw < 900 or sw < sh * 0.9
        local groups = {
            { "\208\192\193\206\215\200\201 \209\210\206\203", { 12, 3, 13, 14 } },
            { "\192\196\204\200\205\200\209\210\208\200\208\206\194\192\205\200\197", { 5, 9, 10 } },
            { "\209\206\193\219\210\200\223", { 2, 4 } },
            { "\209\207\208\192\194\206\215\205\200\202", { 11, 1 } },
            { "\200\205\209\210\208\211\204\197\205\210\219", { 6, 7 } }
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
            hint("BYFILIPP  �  INFERNO HELPER")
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
                imgui.TextColored(GREEN, U("\207\208\206\194\197\208\202\192 \192\202\210\200\194\205\192"))
            else
                imgui.TextColored(GRAY, U("\195\206\210\206\194 \202 \208\192\193\206\210\197"))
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
            if imgui.Button(U("\208\192\199\196\197\203\219") .. "##navToggle", V2(fs * 8.5, fs * 2.25)) then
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
    if not text:find("�疇簿簾簸簷", 1, true) then return end

    local clean = text:gsub("{%x%x%x%x%x%x}", ""):gsub("%c", "")
    local name, id, body = clean:match("�疇簿簾簸簷 簾簷 ([A-Za-z0-9_]+)%[(%d+)%]%s*:%s*(.+)")
    if not name then return end
    body = body:gsub("%s*|%s*�疆疇%s*%d+%s*簸疇簿簾簸簷[^|]*$", "")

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
        if guiState and guiState.ready() then guiState.page = AD.pageIdx guiState.show[0] = true else fmsg("�礙穩簾 穩疇瓣簾簽簷籀簿穩簾.") end
    end)
    reg("admcheck", function(p)
        p = trim(p or "")
        if p == "" then AD.run(AD.list) return end
        for _, a in ipairs(AD.list) do
            if a.nick:lower() == p:lower() then AD.run({ a }) return end
        end
        AD.run({ { nick = p, role = "" } })
    end)
    reg("fstop", function() bindStop = true bmsg("�癡穩瓣 簾簽簷�穩簾璽禱疇穩.") end)
    reg("fh", function()
        if guiState and guiState.ready() then guiState.toggle() else uiMenu() end
    end)
    reg("reports", uiReports)
    reg("fcmd", uiMenu)
    reg("gw", function(p) gwStart(p, false) end)
    reg("gwlast", function(p) gwStart(p, true) end)
    reg("gwstop", function()
        if gw.active then gw.active = false gw.last = false fmsg("��癟瓣�繩� 簾簷穫疇穩疇穩�.")
        else fmsg("�疇矇繩�簽 穩疇簷 �礙簷癡璽穩簾矇 簸�癟瓣�繩癡.") end
    end)
    reg("rr", function(p)
        local id, text = p:match("^(%d+)%s+(.+)$")
        if not id then id, text = watchedId, p end
        if not id or not replyTo(id, text) then fmsg("�簽簿簾禱羹癟簾璽�穩癡疇: /rr [ID] 簷疇礙簽簷") end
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
                fmsg("{FF3333}�繪癡獺礙� 璽 礙簾穫�穩瓣疇 /" .. name .. ", 簿簾瓣簸簾獺穩簾簽簷癡 璽 moonloader.log")
            end
        end)
    end

    local builtin = {}
    local function trackedReg(n, f) builtin[n] = true return guardedReg(n, f) end
    local okReg, errReg = pcall(registerCommands, trackedReg)
    if not okReg then print("[FH] register error: " .. tostring(errReg)) end
    local okB, errB = pcall(setupBinder, builtin, guardedReg)
    if not okB then print("[FH] binder setup error: " .. tostring(errB)) end

    fmsg("{FFD700}FilippHelper v" .. VERSION .. " {FFFFFF}- 癟�瓊簸籀疆疇穩")
    fmsg("{A9A9A9}�疇穩臘: {FFFF00}/fh {A9A9A9}| 礙簾穫�穩瓣羶: {FFFF00}/fcmd {A9A9A9}| 簿簾瓣瓣疇簸疆礙�: {FFFF00}@ByFilipp123")

    while true do
        wait(100)
        runPosted()
        local okT, errT = pcall(uiTick)
        if not okT then print("[FH] tick error: " .. tostring(errT)) end
    end
end

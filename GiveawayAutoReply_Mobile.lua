script_name('ByFilipp Giveaway AutoReply Mobile')
script_author('ByFilipp')
script_version('1.0-mobile')

require 'lib.moonloader'

local imgui = require 'mimgui'
local inicfg = require 'inicfg'
local encoding = require 'encoding'
local sampev = require 'samp.events'

encoding.default = 'CP1251'
local u8 = encoding.UTF8

-- MonetLoader mobile DPI and touch-friendly ImGui styling.
local dpiScale = tonumber(rawget(_G, 'MONET_DPI_SCALE')) or 1.0
if dpiScale <= 0 then dpiScale = 1.0 end

imgui.OnInitialize(function()
    imgui.SwitchContext()
    local style = imgui.GetStyle()
    style.WindowPadding = imgui.ImVec2(12 * dpiScale, 12 * dpiScale)
    style.FramePadding = imgui.ImVec2(14 * dpiScale, 13 * dpiScale)
    style.ItemSpacing = imgui.ImVec2(10 * dpiScale, 12 * dpiScale)
    style.ItemInnerSpacing = imgui.ImVec2(8 * dpiScale, 8 * dpiScale)
    style.TouchExtraPadding = imgui.ImVec2(5 * dpiScale, 5 * dpiScale)
    style.ScrollbarSize = 20 * dpiScale
    style.GrabMinSize = 22 * dpiScale
    style.WindowRounding = 8
    style.FrameRounding = 7
    style.GrabRounding = 7
    style.ButtonTextAlign = imgui.ImVec2(0.5, 0.5)
end)

local function getMobileWindowSize()
    local screenW, screenH = getScreenResolution()
    if not screenW or screenW <= 0 then screenW = 720 end
    if not screenH or screenH <= 0 then screenH = 1280 end

    local width = math.min(620 * dpiScale, screenW * 0.94)
    local height = math.min(900 * dpiScale, screenH * 0.84)
    return imgui.ImVec2(width, height)
end

local CONFIG_NAME = 'ByFilipp_GiveawayAutoReply_Mobile'
local MAX_DELAY_MS = 600000

local defaults = {
    delay = {
        mode = 0,       -- 0 = exact, 1 = random range
        exact_ms = 1000,
        min_ms = 500,
        max_ms = 1500
    }
}

local config = inicfg.load(defaults, CONFIG_NAME)
if type(config) ~= 'table' then config = defaults end
if type(config.delay) ~= 'table' then config.delay = {} end

local function clampDelay(value, fallback)
    local number = tonumber(value)
    if not number then number = fallback end
    number = math.floor(number)
    if number < 0 then number = 0 end
    if number > MAX_DELAY_MS then number = MAX_DELAY_MS end
    return number
end

local function normalizeConfig()
    config.delay.mode = tonumber(config.delay.mode) == 1 and 1 or 0
    config.delay.exact_ms = clampDelay(config.delay.exact_ms, defaults.delay.exact_ms)
    config.delay.min_ms = clampDelay(config.delay.min_ms, defaults.delay.min_ms)
    config.delay.max_ms = clampDelay(config.delay.max_ms, defaults.delay.max_ms)

    if config.delay.min_ms > config.delay.max_ms then
        config.delay.min_ms, config.delay.max_ms =
            config.delay.max_ms, config.delay.min_ms
    end
end

normalizeConfig()
inicfg.save(config, CONFIG_NAME)

local window = imgui.new.bool(false)
-- Intentionally not loaded from the config: auto-capture is OFF after every restart.
local enabled = imgui.new.bool(false)

local mode = imgui.new.int(config.delay.mode)
local randomMode = imgui.new.bool(config.delay.mode == 1)
local exactMs = imgui.new.int(config.delay.exact_ms)
local minMs = imgui.new.int(config.delay.min_ms)
local maxMs = imgui.new.int(config.delay.max_ms)

local lastCode = ''
local lastCaughtCode = ''
local status = 'Ловля выключена. Включи её кнопкой выше.'
local requestSerial = 0
local lastSeenCode = ''
local lastSeenAt = 0
local recentCodes = {}
local recentCodeSet = {}
local MAX_RECENT_CODES = 20
local detectedCount = 0

-- Session statistics. They reset when the script is restarted.
local caughtCount = 0
local sentCount = 0
local cancelledCount = 0
local pendingReply = false
local pendingCode = ''
local awaitingDialog = nil

math.randomseed(os.time())
math.random()
math.random()

local function saveSettings()
    config.delay.mode = mode[0] == 1 and 1 or 0
    config.delay.exact_ms = clampDelay(exactMs[0], defaults.delay.exact_ms)
    config.delay.min_ms = clampDelay(minMs[0], defaults.delay.min_ms)
    config.delay.max_ms = clampDelay(maxMs[0], defaults.delay.max_ms)

    if config.delay.min_ms > config.delay.max_ms then
        config.delay.min_ms, config.delay.max_ms =
            config.delay.max_ms, config.delay.min_ms
    end

    exactMs[0] = config.delay.exact_ms
    minMs[0] = config.delay.min_ms
    maxMs[0] = config.delay.max_ms

    inicfg.save(config, CONFIG_NAME)
end

local function getDelay()
    if mode[0] == 1 then
        local low = clampDelay(minMs[0], defaults.delay.min_ms)
        local high = clampDelay(maxMs[0], defaults.delay.max_ms)

        if low > high then low, high = high, low end
        return math.random(low, high)
    end

    return clampDelay(exactMs[0], defaults.delay.exact_ms)
end

local function toUtf8(value)
    if type(value) ~= 'string' or value == '' then return value or '' end
    -- SAMP.Lua usually gives CP1251 text; don't convert it twice if it is already UTF-8.
    if value:find('[\208\209][\128-\191]') then return value end
    return u8:encode(value)
end

local function lowerUtf8(value)
    -- Lua 5.1 string.lower() handles ASCII only, not Cyrillic UTF-8.
    local pairs = {
        { 'А', 'а' }, { 'Б', 'б' }, { 'В', 'в' }, { 'Г', 'г' },
        { 'Д', 'д' }, { 'Е', 'е' }, { 'Ё', 'ё' }, { 'Ж', 'ж' },
        { 'З', 'з' }, { 'И', 'и' }, { 'Й', 'й' }, { 'К', 'к' },
        { 'Л', 'л' }, { 'М', 'м' }, { 'Н', 'н' }, { 'О', 'о' },
        { 'П', 'п' }, { 'Р', 'р' }, { 'С', 'с' }, { 'Т', 'т' },
        { 'У', 'у' }, { 'Ф', 'ф' }, { 'Х', 'х' }, { 'Ц', 'ц' },
        { 'Ч', 'ч' }, { 'Ш', 'ш' }, { 'Щ', 'щ' }, { 'Ъ', 'ъ' },
        { 'Ы', 'ы' }, { 'Ь', 'ь' }, { 'Э', 'э' }, { 'Ю', 'ю' },
        { 'Я', 'я' }
    }

    for i = 1, #pairs do
        value = value:gsub(pairs[i][1], pairs[i][2])
    end
    return value:lower()
end

local markerCp1251 = '\208\224\231\228\224\247\224'
local markerUtf8 = '\208\160\208\176\208\183\208\180\208\176\209\135\208\176'

local function isGiveawayMessage(text)
    if type(text) ~= 'string' then return false end

    local normalized = lowerUtf8(toUtf8(text))
        :gsub('{%x%x%x%x%x%x}', ' ')
        :gsub('\r', ' ')

    -- Support Russian and common Latin transliterations, with any case.
    return normalized:find('раздача', 1, true) ~= nil
        or normalized:find('razdacha', 1, true) ~= nil
        or normalized:find(markerCp1251, 1, true) ~= nil
        or normalized:find(markerUtf8, 1, true) ~= nil
end

local function extractPayload(raw)
    if type(raw) ~= 'string' then return nil end

    local tail = raw:gsub('^%s+', ''):gsub('^[:=,%-]+%s*', '')
    if tail == '' then return nil end

    -- Preserve the complete value inside quotes, including spaces and symbols.
    local quotePairs = {
        { '"', '"' },
        { "'", "'" },
        { '«', '»' },
        { '“', '”' },
        { '„', '“' },
        { '[', ']' },
        { '(', ')' }
    }

    for i = 1, #quotePairs do
        local openQuote, closeQuote = quotePairs[i][1], quotePairs[i][2]
        local openAt = tail:find(openQuote, 1, true)
        if openAt then
            local valueStart = openAt + #openQuote
            local closeAt = tail:find(closeQuote, valueStart, true)
            if closeAt and closeAt > valueStart then
                local value = tail:sub(valueStart, closeAt - 1)
                if value ~= '' and #value <= 256 and not value:find('%c') then
                    return value
                end
            end
        end
    end

    -- For unquoted values, stop at the phrase that introduces the prize/result.
    local lowered = lowerUtf8(tail)
    local stopWords = {
        'получит', 'получает', 'получат', 'выиграет', 'выиграют',
        'достанется', 'заберет', 'заберёт', 'будет награжден',
        'получить приз', 'получит приз'
    }
    local stopAt
    for i = 1, #stopWords do
        local at = lowered:find(stopWords[i], 1, true)
        if at and (not stopAt or at < stopAt) then
            stopAt = at
        end
    end
    if stopAt then tail = tail:sub(1, stopAt - 1) end

    -- Keep punctuation and non-alphanumeric symbols: codes are not necessarily words.
    tail = tail:gsub('%s+$', '')
    if tail == '' or #tail > 256 or tail:find('%c') then return nil end
    return tail
end

local function extractAnswer(text)
    if type(text) ~= 'string' then return nil end

    local normalized = toUtf8(text)
    local lower = lowerUtf8(normalized)

    -- Explicit command form: "/rep CODE" or "/rep "full value"".
    local commandStart = lower:find('/rep', 1, true)
    if commandStart then
        local afterCommand = normalized:sub(commandStart + 4, commandStart + 4)
        if afterCommand == '' or afterCommand:match('%s') then
            local answer = extractPayload(normalized:sub(commandStart + 4))
            if answer then return answer end
        end
    end

    -- Natural announcement form: "... в репорт слово VALUE получит ...".
    local wordStart, wordEnd = lower:find('слово', 1, true)
    if wordStart then
        return extractPayload(normalized:sub(wordEnd + 1))
    end

    -- Also accept "в репорт: VALUE" when the announcement omits the word "слово".
    local reportStart, reportEnd = lower:find('в репорт', 1, true)
    if reportStart then
        return extractPayload(normalized:sub(reportEnd + 1))
    end

    return nil
end
local function wasRecentlySeen(answer)
    return recentCodeSet[answer] == true
end

local function rememberCode(answer)
    if recentCodeSet[answer] then return end
    recentCodes[#recentCodes + 1] = answer
    recentCodeSet[answer] = true
    if #recentCodes > MAX_RECENT_CODES then
        local expired = table.remove(recentCodes, 1)
        recentCodeSet[expired] = nil
    end
end

local function getRecentCodesText()
    if #recentCodes == 0 then return 'Пока нет обнаруженных кодов' end
    local items = {}
    for i = #recentCodes, 1, -1 do
        items[#items + 1] = recentCodes[i]
    end
    return table.concat(items, ', ')
end

local function toGameText(value)
    if type(value) ~= 'string' or value == '' then return value or '' end
    -- Convert UTF-8 announcement codes back to the game's CP1251 chat encoding.
    if value:find('[\208\209][\128-\191]') then
        return u8:decode(value)
    end
    return value
end

local function notifyCaught(answer)
    local prefix = u8:decode('{B47CFF}[ByFilipp] {FFFFFF}Поймал раздачу! Код: ')
    pcall(sampAddChatMessage, prefix .. toGameText(answer), -1)
end


local function stopCapture()
    enabled[0] = false
    requestSerial = requestSerial + 1
    awaitingDialog = nil

    if pendingReply then
        cancelledCount = cancelledCount + 1
    end
    pendingReply = false
    pendingCode = ''
    status = 'Ловля выключена. Ожидающие отправки отменены.'
end


local function finishPendingReply(message)
    pendingReply = false
    pendingCode = ''
    awaitingDialog = nil
    status = message
end

local function isComplaintDialog(style, title, text)
    -- SA-MP DIALOG_STYLE_INPUT is 1. Match the actual administration form,
    -- not arbitrary input dialogs.
    if tonumber(style) ~= 1 then return false end

    local titleText = lowerUtf8(toUtf8(tostring(title or '')))
        :gsub('{%x%x%x%x%x%x}', ' ')
    local bodyText = lowerUtf8(toUtf8(tostring(text or '')))
        :gsub('{%x%x%x%x%x%x}', ' ')
        :gsub('\r', ' ')

    local hasAdminContext =
        titleText:find('связь с администрацией', 1, true) ~= nil
        or titleText:find('администрац', 1, true) ~= nil
    local hasComplaint = bodyText:find('жалоб', 1, true) ~= nil
    local hasPrompt = bodyText:find('вопрос', 1, true) ~= nil
        or bodyText:find('графу ниже', 1, true) ~= nil

    return hasAdminContext and hasComplaint and hasPrompt
end

local function scheduleReply(answer, isTest)
    if pendingReply then
        cancelledCount = cancelledCount + 1
    end

    requestSerial = requestSerial + 1
    local thisRequest = requestSerial
    local delay = getDelay()

    lastCode = answer
    pendingReply = true
    pendingCode = answer
    awaitingDialog = nil
    status = isTest and 'Тест /rep: отправка через ' .. tostring(delay) .. ' мс.' or
        string.format('Код найден. Отправка через %d мс.', delay)

    lua_thread.create(function()
        wait(delay)

        -- A newer announcement or the OFF button cancels this queued reply.
        if thisRequest ~= requestSerial or (not isTest and not enabled[0]) then return end

        if not isSampLoaded() then
            finishPendingReply('SA-MP недоступен. Ответ не отправлен.')
            return
        end

        if sampIsLocalPlayerSpawned and not sampIsLocalPlayerSpawned() then
            finishPendingReply('Игрок ещё не появился. Ответ не отправлен.')
            return
        end

        if type(sampSendChat) ~= 'function' then
            finishPendingReply('Функция отправки чата недоступна.')
            return
        end

        -- /rep opens the server input dialog. The code is sent through that
        -- dialog response, not appended to the command.
        local dialogRequest = {
            code = answer,
            request = thisRequest,
            startedAt = os.clock(),
            isTest = isTest == true
        }
        awaitingDialog = dialogRequest

        local ok, err = pcall(sampSendChat, '/rep')
        if not ok then
            if awaitingDialog == dialogRequest then
                finishPendingReply('Не удалось открыть форму /rep: ' .. tostring(err))
            end
            return
        end

        status = 'Команда /rep отправлена. Ожидаю форму администрации...'

        -- Do not leave a request hanging if the server never opens the form.
        lua_thread.create(function()
            wait(10000)
            if awaitingDialog == dialogRequest and thisRequest == requestSerial then
                finishPendingReply('Форма /rep не открылась. Код не отправлен.')
            end
        end)
    end)
end

local function onServerMessageImpl(color, text)
    if not enabled[0] then return end
    if type(text) ~= 'string' then return end
    if not isGiveawayMessage(text) then return end
    local answer = extractAnswer(text)
    if not answer then return end

    -- Rolling history blocks repeated server echoes from queuing the same code.
    if wasRecentlySeen(answer) then return end

    local now = os.time()
    lastSeenCode = answer
    lastSeenAt = now
    rememberCode(answer)
    detectedCount = detectedCount + 1
    scheduleReply(answer)
end

function sampev.onServerMessage(color, text)
    local ok, err = pcall(onServerMessageImpl, color, text)
    if not ok then
        print('[ByFilipp Giveaway AutoReply] onServerMessage error: ' .. tostring(err))
    end
end


function sampev.onShowDialog(dialogId, style, title, button1, button2, text)
    local request = awaitingDialog
    if not request then return end
    if (not request.isTest and not enabled[0]) or request.request ~= requestSerial then return end

    if os.clock() - request.startedAt > 10 then
        finishPendingReply('Время ожидания формы /rep истекло.')
        return
    end

    -- /rep was sent by this script immediately before this callback.
    -- Wait for the next input dialog; do not depend on localized title text.
    if tonumber(style) ~= 1 then
        print('[ByFilipp Giveaway AutoReply] Ignored non-input dialog while waiting for /rep. style=' ..
            tostring(style) .. ', title=' .. tostring(title))
        return
    end

    print('[ByFilipp Giveaway AutoReply] Captured /rep input dialog. id=' ..
        tostring(dialogId) .. ', title=' .. tostring(title))
    awaitingDialog = nil
    status = request.isTest and 'Тест: форма ввода найдена, отправляю test...' or
        'Форма ввода найдена, отправляю код...'

    local function sendResponse()
        wait(150)
        if (not request.isTest and not enabled[0]) or request.request ~= requestSerial then return end

        local callOk, result = pcall(
            sampSendDialogResponse,
            dialogId,
            1,
            0,
            toGameText(request.code)
        )

        pendingReply = false
        pendingCode = ''

        if callOk and result ~= false then
            sentCount = sentCount + 1
            if request.isTest then
                status = 'Тест /rep: текст test отправлен.'
            else
                caughtCount = caughtCount + 1
                lastCaughtCode = request.code
                status = 'Ответ отправлен: ' .. toUtf8(request.code)
                notifyCaught(request.code)
            end
        else
            status = 'Не удалось отправить ответ в форме /rep.'
            print('[ByFilipp Giveaway AutoReply] dialog response error: ' .. tostring(result))
        end
    end

    local threadOk, thread = pcall(lua_thread.create, sendResponse)
    if threadOk and thread then
        return false
    end

    -- If the runtime cannot create a coroutine, answer directly instead
    -- of hiding the dialog and leaving the player stuck.
    print('[ByFilipp Giveaway AutoReply] Could not create response thread; using direct response.')
    local callOk, result = pcall(
        sampSendDialogResponse,
        dialogId,
        1,
        0,
        toGameText(request.code)
    )
    pendingReply = false
    pendingCode = ''
    if callOk and result ~= false then
        sentCount = sentCount + 1
        if request.isTest then
            status = 'Тест /rep: текст test отправлен.'
        else
            caughtCount = caughtCount + 1
            lastCaughtCode = request.code
            status = 'Ответ отправлен: ' .. toUtf8(request.code)
            notifyCaught(request.code)
        end
    else
        status = 'Не удалось отправить ответ в форме /rep.'
        print('[ByFilipp Giveaway AutoReply] dialog response error: ' .. tostring(result))
    end
    return false
end



imgui.OnFrame(
    function()
        return window[0]
    end,
    function()
        imgui.SetNextWindowSize(getMobileWindowSize(), imgui.Cond.FirstUseEver)
        imgui.Begin('ByFilipp | Giveaway AutoReply Mobile', window)

        imgui.Text(enabled[0] and 'Ловля: ВКЛЮЧЕНА' or 'Ловля: ВЫКЛЮЧЕНА')

        if imgui.Button(enabled[0] and 'ВЫКЛЮЧИТЬ ЛОВЛЮ' or 'ВКЛЮЧИТЬ ЛОВЛЮ',
            imgui.ImVec2(-1, 54 * dpiScale)) then
            if enabled[0] then
                stopCapture()
            else
                saveSettings()
                enabled[0] = true
                status = 'Ловля включена. Ожидание объявления о раздаче.'
            end
        end

        if imgui.Button('ТЕСТ /rep', imgui.ImVec2(-1, 50 * dpiScale)) then
            if pendingReply then
                status = 'Дождись завершения текущей отправки.'
            else
                scheduleReply('test', true)
            end
        end

        imgui.Separator()
        imgui.Text('Статистика за текущую сессию')
        imgui.Text('Обнаружено раздач: ' .. tostring(detectedCount))
        imgui.Text('Поймано и отправлено кодов: ' .. tostring(caughtCount))
        imgui.Text('Успешно отправлено /rep: ' .. tostring(sentCount))
        imgui.Text('Отменено ожидающих отправок: ' .. tostring(cancelledCount))
        imgui.Text('Ожидает отправки: ' .. (pendingReply and 'Да' or 'Нет'))
        imgui.TextWrapped('Последний пойманный код: ' ..
            toUtf8(lastCaughtCode ~= '' and lastCaughtCode or 'Пока нет'))
        imgui.TextWrapped('История кодов (до 20): ' .. toUtf8(getRecentCodesText()))

        imgui.Separator()
        imgui.Text('Режим задержки')

        imgui.Checkbox('Случайный диапазон', randomMode)
        mode[0] = randomMode[0] and 1 or 0

        if mode[0] == 0 then
            imgui.PushItemWidth(-1)
            imgui.InputInt('Задержка, мс', exactMs)
            imgui.PopItemWidth()
        else
            imgui.PushItemWidth(-1)
            imgui.InputInt('Минимум, мс', minMs)
            imgui.InputInt('Максимум, мс', maxMs)
            imgui.PopItemWidth()
            imgui.Text('Задержка выбирается случайно внутри диапазона.')
        end

        if imgui.Button('СОХРАНИТЬ НАСТРОЙКИ', imgui.ImVec2(-1, 50 * dpiScale)) then
            saveSettings()
            status = 'Настройки сохранены.'
        end

        imgui.Separator()
        imgui.Text('Последний отправленный код:')
        imgui.TextWrapped(toUtf8(lastCaughtCode ~= '' and lastCaughtCode or 'Пока ничего не отправлено'))
        imgui.Text('Текущий код в очереди:')
        imgui.TextWrapped(toUtf8(pendingCode ~= '' and pendingCode or 'Очередь пуста'))
        imgui.Separator()
        imgui.TextWrapped('Статус: ' .. status)
        imgui.TextDisabled('Команда открытия окна: /bfg')

        imgui.End()
    end
)

function main()
    repeat wait(100) until isSampLoaded()

    sampRegisterChatCommand('bfg', function()
        window[0] = not window[0]
    end)

    -- The script file is UTF-8, while the SA-MP chat expects the game's CP1251 encoding.
    local startupText = u8:decode(
        '{B47CFF}[ByFilipp Mobile] {FFFFFF}Giveaway AutoReply загружен. Команда: /bfg. Ловля выключена.'
    )
    sampAddChatMessage(startupText, -1)

    print('[ByFilipp Giveaway AutoReply Mobile] Loaded. Capture is OFF by default.')
    wait(-1)
end

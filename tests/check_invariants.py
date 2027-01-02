from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ("FilippHelper.lua", "FilippHelper_Mobile.lua")
EXPECTED_PAGES = set(range(1, 19))

def fail(message: str) -> None:
    print(f"[FAIL] {message}")
    raise SystemExit(1)

def check_ui_encoding(path: Path, source: str) -> None:
    if path.name != "FilippHelper.lua":
        return

    start = source.find("local function isUtf8(s)")
    end = source.find("\nlocal function fromUi(s)", start)
    if start < 0 or end < 0:
        fail(f"{path.name}: UTF-8/CP1251 detection helper is missing")
    if source.index("local function hint(s)") > source.index("local function title(s, sub)"):
        fail(f"{path.name}: title() captures hint as a global instead of a local function")

    helpers = source[start:end]
    harness = r"""
local enc8 = { encode = function(_, value) return "CP1251:" .. value end }
HELPERS
local utf8Text = "Прозрачность фона"
assert(isUtf8(utf8Text), "valid UTF-8 text was rejected")
assert(toUi(utf8Text) == utf8Text, "UTF-8 GUI text was encoded twice")
local cp1251Text = string.char(207, 240, 238, 231, 240, 224, 247, 237, 238, 241, 242, 252)
assert(not isUtf8(cp1251Text), "legacy CP1251 text was mistaken for UTF-8")
assert(toUi(cp1251Text) == "CP1251:" .. cp1251Text, "legacy CP1251 text was not converted")
assert(not isUtf8(string.char(0xC0, 0xAF)), "overlong UTF-8 sequence was accepted")
"""
    harness = harness.replace("HELPERS", helpers)
    result = subprocess.run(
        ["lua5.1", "-"],
        input=harness,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        fail(f"{path.name}: GUI text encoding tests failed: {result.stderr or result.stdout}")
    print(f"[OK] {path.name}: GUI text encoding and local hint scope")

def check_script(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    check_ui_encoding(path, source)
    page_ids = [int(value) for value in re.findall(r"pages\[(\d+)\]\s*=", source)]
    if set(page_ids) != EXPECTED_PAGES:
        fail(f"{path.name}: expected pages 1..18, got {sorted(set(page_ids))}")
    if len(page_ids) != len(set(page_ids)):
        fail(f"{path.name}: duplicate page declaration")

    page1_start = source.index("pages[1] =")
    page2_start = source.index("pages[2] =", page1_start)
    help_page = source[page1_start:page2_start]
    if "MENU_ROWS" in help_page or "Все команды" in help_page:
        fail(f"{path.name}: command directory is still exposed in the GUI")
    if "/veh [id авто] [цвет 1] [цвет 2] [Turbo 1/0] [временный 0/1]" not in help_page or "создание автомобиля" not in help_page:
        fail(f"{path.name}: /veh vehicle creation help is missing")

    catalog_match = re.search(r"local VEHICLE_ENTRIES = \[\[([\s\S]*?)\]\]", source)
    if not catalog_match:
        fail(f"{path.name}: vehicle catalogue is missing")
    catalog_entries = [entry for entry in catalog_match.group(1).split(";") if entry]
    catalog_rows = [entry.split("|") for entry in catalog_entries]
    if len(catalog_rows) != 212:
        fail(f"{path.name}: expected all 212 GTA:SA vehicle model IDs from 400 through 611, got {len(catalog_rows)}")
    if any(len(row) != 3 or not row[0].isdigit() or not row[1] or not row[2] for row in catalog_rows):
        fail(f"{path.name}: malformed vehicle catalogue entry")
    vehicle_ids = [int(row[0]) for row in catalog_rows]
    if len(set(vehicle_ids)) != len(vehicle_ids) or set(vehicle_ids) != set(range(400, 612)):
        fail(f"{path.name}: all GTA:SA vehicle IDs 400..611 must be present exactly once")
    if not any(row[2] == "helicopter" for row in catalog_rows):
        fail(f"{path.name}: helicopter category is missing")
    if not any(row[2] == "plane" for row in catalog_rows):
        fail(f"{path.name}: airplane category is missing")
    if not any(row[2] == "boat" for row in catalog_rows):
        fail(f"{path.name}: boat category is missing")
    if not any(row[2] == "train" for row in catalog_rows):
        fail(f"{path.name}: train category is missing")
    if not any(row[2] == "trailer" for row in catalog_rows):
        fail(f"{path.name}: trailer category is missing")
    if not any(row[2] == "rc" for row in catalog_rows):
        fail(f"{path.name}: RC category is missing")
    if not any(row[2] == "military" for row in catalog_rows):
        fail(f"{path.name}: military vehicle category is missing")

    type_labels_block = re.search(r"local VEHICLE_TYPE_LABELS = \{([\s\S]*?)\n    \}", source)
    if not type_labels_block:
        fail(f"{path.name}: vehicle type labels are missing")
    type_labels = set(re.findall(r"^\s*([a-z_]+)\s*=", type_labels_block.group(1), re.MULTILINE))
    vehicle_types = {row[2] for row in catalog_rows}
    if not vehicle_types.issubset(type_labels):
        fail(f"{path.name}: vehicle catalog contains types with no display label: {sorted(vehicle_types - type_labels)}")

    transport_start = source.index("pages[10] =")
    transport_end = source.index("local function selNames()", transport_start)
    transport_page = source[transport_start:transport_end]
    vehicle_ui_required = (
        "vehicleMatchesSearch(vehicle, query)",
        "local query = normalizeVehicleSearch(trim(getBuf(B.vehSearch)))",
        'imgui.InputTextWithHint(\n                "##vehCatalogSearch"',
        '/veh %d %d %d %d %d',
        "vehicleUi.color1",
        "vehicleUi.color2",
        "VEHICLE_COLOR_SWATCHES[colorId + 1]",
        "vehicleUi.turbo",
        "vehicleUi.temporary",
        "if safeSend(commandToSend) then",
        "запрещает создавать автомобили в зелёной зоне",
        'carsDo("spawn")',
        'carsDo("dv")',
        'carsDo("fuel")',
    )
    for marker in vehicle_ui_required:
        if marker not in transport_page:
            fail(f"{path.name}: vehicle creator invariant missing: {marker}")
    search_required = (
        "local function normalizeVehicleSearch(value)",
        'local haystack = normalizeVehicleSearch(vehicle.name .. " " .. vehicle.alias .. " " .. tostring(vehicle.id) .. " " .. vehicle.kind .. " " .. vehicle.typeKey)',
        'local idText, vehicleName, typeKey = entry:match("^(%d+)|([^|]+)|([^|]+)$")',
        "VEHICLE_TYPE_LABELS[typeKey]",
    )
    for marker in search_required:
        if marker not in source:
            fail(f"{path.name}: vehicle search/catalog invariant missing: {marker}")
    if "local VEHICLE_BY_ID = {}" not in source or "VEHICLE_BY_ID[vehicleId] = vehicleModel" not in source or "VEHICLE_BY_ID[vehicleUi.selected]" not in source:
        fail(f"{path.name}: selected vehicle must be resolved by its real model ID")
    alias_match = re.search(r"local VEHICLE_ALIAS_ENTRIES = \[\[([\s\S]*?)\]\]", source)
    if not alias_match:
        fail(f"{path.name}: searchable Russian/English vehicle aliases are missing")
    alias_rows = [entry.split("|") for entry in alias_match.group(1).split(";") if entry]
    if any(len(row) != 2 or not row[0].isdigit() or not row[1].strip() for row in alias_rows):
        fail(f"{path.name}: malformed vehicle alias entry")
    alias_ids = [int(row[0]) for row in alias_rows]
    if len(alias_ids) != len(set(alias_ids)) or set(alias_ids) != set(vehicle_ids):
        fail(f"{path.name}: every vehicle ID must have exactly one searchable alias entry")
    if "VEHICLE_ALIASES[aliasId] = fromUi(aliasName)" not in source or "alias = VEHICLE_ALIASES[vehicleId] or \"\"" not in source:
        fail(f"{path.name}: aliases are not converted and attached to vehicle models")
    if source.index("local VEHICLE_ALIASES = {}") > source.index("local VEHICLE_CATALOG = {}"):
        fail(f"{path.name}: vehicle aliases must be initialized before the catalog models")
    palette_match = re.search(r"local VEHICLE_COLOR_HEX = \[\[([\s\S]*?)\]\]", source)
    palette_entries = palette_match.group(1).split() if palette_match else []
    if len(palette_entries) != 256 or any(not re.fullmatch(r"[0-9A-Fa-f]{6}", item) for item in palette_entries):
        fail(f"{path.name}: SA-MP color palette must contain exactly 256 valid six-digit colors")
    if "local index = #VEHICLE_COLOR_SWATCHES" not in source or "id = index" not in source:
        fail(f"{path.name}: color swatches are not mapped to real zero-based color IDs")
    if "vehicleUi.screen = \"catalog\"" not in source or "vehicleUi.screen = \"palette\"" not in source:
        fail(f"{path.name}: vehicle creation screen navigation is incomplete")
    admin_screen_pos = transport_page.index('if vehicleUi.screen == "admin" then')
    admin_buttons_pos = transport_page.index("local adminButtons = {")
    catalog_screen_pos = transport_page.index('elseif vehicleUi.screen == "catalog" then')
    if not (admin_screen_pos < admin_buttons_pos < catalog_screen_pos):
        fail(f"{path.name}: admin controls must only render on the admin screen")
    if 'primary(fromUi("ОТКРЫТЬ КАТАЛОГ ТРАНСПОРТА  →")' not in transport_page:
        fail(f"{path.name}: create vehicle navigation button is missing")
    if not all(token in source for token in ("425|Hunter|helicopter", "430|Predator|boat", "432|Rhino|military", "447|Seasparrow|helicopter", "476|Rustler|plane", "520|Hydra|plane")):
        fail(f"{path.name}: all six previously missing vehicle models must be available")
    if not all(token in source for token in ("425|Хантер / Hunter", "430|Предатор / Predator", "432|Рино / Rhino / Танк", "447|Морской воробей / Seasparrow", "476|Растлер / Rustler", "520|Гидра / Hydra")):
        fail(f"{path.name}: missing vehicles need searchable Russian/English aliases")
    if "vehicleMatchesFilter(vehicle, vehicleUi.filter)" not in transport_page or "local VEHICLE_FILTER_GROUPS = {" not in source:
        fail(f"{path.name}: vehicle category filters are missing")
    if 'if not filter or filter == "all" then return true end' not in source:
        fail(f"{path.name}: the All filter must include every vehicle type")
    filter_block = re.search(r"local VEHICLE_FILTER_GROUPS = \{([\s\S]*?)\n    \}", source)
    filter_types = set(re.findall(r"([a-z_]+)\s*=\s*true", filter_block.group(1))) if filter_block else set()
    if not vehicle_types.issubset(filter_types):
        fail(f"{path.name}: some vehicle types cannot be reached through any category filter")
    if "Эсперанто / Esperanto" not in source or "Глендейл / Glendale" not in source or "Оушеаник / Oceanic" not in source:
        fail(f"{path.name}: common Russian aliases for every vehicle are incomplete")
    if "недоступная модель" in transport_page or "исключена из каталога создания транспорта" in transport_page:
        fail(f"{path.name}: stale Rhino exclusion message remains after full catalog coverage")

    ldcat_start = source.index("local function ldCat(fr)")
    ldghetto_start = source.index("local function ldGhettoMatches(fr, group)", ldcat_start)
    ldcat_block = source[ldcat_start:ldghetto_start]
    ldghetto_end = source.index("local function ldHM(min)", ldghetto_start)
    ldghetto_block = source[ldghetto_start:ldghetto_end]
    if "for _, faction in ipairs(FRACTIONS) do" not in ldcat_block or 'if faction[4] == "gang" then return "ghetto" end' not in ldcat_block:
        fail(f"{path.name}: leader faction classification must use the authoritative FRACTIONS table")
    if 'return "other"' not in ldcat_block or 'return "gov"' in ldcat_block:
        fail(f"{path.name}: unknown factions must not be silently classified as government")
    if 'low:find("mafia", 1, true)' not in ldcat_block:
        fail(f"{path.name}: English-language mafia faction names must be recognized")
    if "fractionKey" not in source or "ldGhettoMatches(r.fr, g)" not in source or "faction[1] == group.fractionKey" not in ldghetto_block:
        fail(f"{path.name}: all five gang leader groups must match their canonical faction names")
    if 'other = 4' not in source or 'other = "#other"' not in source or '"other",' not in source:
        fail(f"{path.name}: unclassified factions must be visible in the Other category")
    if "local threshold = LD.norm[cat]" not in source or "local threshold = LD.norm[r.cat]" not in source:
        fail(f"{path.name}: unknown leader groups must not index missing norm settings")
    if "local scopeColumns = scopeAvailable >= fs * 42 and 6 or (scopeAvailable >= fs * 28 and 4 or 2)" not in source:
        fail(f"{path.name}: leader category filters must wrap on narrow screens")
    admin_cat_start = source.index("function AD.cat(role)")
    admin_cat_end = source.index("function LD.struct(scope)", admin_cat_start)
    if 'return "other"' not in source[admin_cat_start:admin_cat_end]:
        fail(f"{path.name}: unclassified admin roles must be visible in Other")
    if "Категория не распознана" not in source:
        fail(f"{path.name}: leader reports must explain missing norm for unclassified factions")

    fractions_start = source.index("local FRACTIONS = {")
    rules_by_kind_start = source.index("local RULES_BY_KIND =", fractions_start)
    fractions_block = source[fractions_start:rules_by_kind_start]
    fraction_entries = re.findall(r'\{\s*"([a-z0-9]+)"\s*,.*?,\s*\d+\s*,\s*"(mafia|gang|gov)"\s*\}', fractions_block)
    fraction_keys = [key for key, _ in fraction_entries]
    expected_fraction_keys = {"rus", "jap", "ita", "fun", "out", "rif", "bal", "azt", "gro", "vag", "arm", "hos", "mer", "rad", "swt", "gov", "lsp", "fbi", "rcp", "sud"}
    if len(fraction_keys) != 20 or set(fraction_keys) != expected_fraction_keys or len(fraction_keys) != len(set(fraction_keys)):
        fail(f"{path.name}: fraction reference table is incomplete or contains duplicate keys")
    rules_block = source[rules_by_kind_start:source.index("\nlocal function fractionByKey", rules_by_kind_start)]
    rule_kinds = set(re.findall(r"\b(mafia|gang|gov)\s*=", rules_block))
    if not {kind for _, kind in fraction_entries}.issubset(rule_kinds):
        fail(f"{path.name}: a faction type has no matching rules text")

    roles_start = source.index("local ROLES = {")
    presets_start = source.index("local CHK_PRESETS = {", roles_start)
    chk_start = source.index("local CHK =", presets_start)
    roles_block = source[roles_start:presets_start]
    presets_block = source[presets_start:chk_start]
    role_keys = re.findall(r'\{\s*"([a-z0-9]+)"\s*,', roles_block)
    if len(role_keys) != len(set(role_keys)):
        fail(f"{path.name}: duplicate activity-check role keys")
    preset_refs = set(re.findall(r'"([a-z][a-z0-9]*)"', presets_block))
    missing_preset_refs = preset_refs - set(role_keys)
    if missing_preset_refs:
        fail(f"{path.name}: activity-check presets reference missing roles: {sorted(missing_preset_refs)}")

    ld_raw_start = source.index("function LD.saveRaw()")
    ld_raw_end = source.index("\nfunction LD.refresh()", ld_raw_start)
    ld_raw_block = source[ld_raw_start:ld_raw_end]
    if "FH_CTRL.writeAtomic(path, data, true)" not in ld_raw_block or 'table.concat(rows, "\\r\\n")' not in ld_raw_block:
        fail(f"{path.name}: leader raw log must use verified atomic CRLF writes")

    raw_save_start = source.index("function AD.saveRaw()")
    raw_save_end = source.index("\nfunction AD.run(nicks)", raw_save_start)
    raw_save_block = source[raw_save_start:raw_save_end]
    if "FH_CTRL.writeAtomic(path, data, true)" not in raw_save_block or 'table.concat(rows, "\\r\\n")' not in raw_save_block:
        fail(f"{path.name}: admin raw log must use verified atomic CRLF writes")

    profile_write_start = source.index("local function profileWrite(path, data")
    profile_write_end = source.index("local function refreshDiagnostics", profile_write_start)
    profile_write_block = source[profile_write_start:profile_write_end]
    if "FH_CTRL.writeAtomic(path, data, keepBackup ~= false)" not in profile_write_block:
        fail(f"{path.name}: profile files must use verified atomic writes")

    for report_name in ("function LD.saveReport(text)", "function AD.saveReport()"):
        report_start = source.index(report_name)
        report_end = source.index("\nend", report_start) + len("\nend")
        report_block = source[report_start:report_end]
        if "FH_CTRL.writeAtomic(path, data" not in report_block or "true)" not in report_block:
            fail(f"{path.name}: {report_name} must use verified atomic writes")
    if "##vehSearchClear" not in transport_page or "##vehFilter" not in transport_page:
        fail(f"{path.name}: catalog search reset or category buttons are missing")
    if 'primary(fromUi("ОТКРЫТЬ КАТАЛОГ ТРАНСПОРТА  →")' not in transport_page:
        fail(f"{path.name}: prominent vehicle catalog entry button is missing")
    if "vehicleUi.colorSlot = slot" not in transport_page or "vehicleUi.color1 = colorId" not in transport_page or "vehicleUi.color2 = colorId" not in transport_page:
        fail(f"{path.name}: palette choice is not applied to selected color slot")

    page4_start = source.index("pages[4] =")
    page10_start = source.index("pages[10] =", page4_start)
    events_page = source[page4_start:page10_start]
    if "B.evWinner" not in events_page or "B.evWinnerPrize" not in events_page or "announceMpWinner" not in events_page:
        fail(f"{path.name}: manual MP winner announcement is missing from the GUI")
    if "B.evCustom" not in events_page or "announceCustomMp" not in events_page:
        fail(f"{path.name}: custom MP announcement input is missing from the GUI")
    custom_mp_required = (
        "function FH_CTRL.announceCustomMp(text)",
        'local command = "/aad [МП] " .. part',
        'if #toGame(command) > MAX_CHAT_LEN then',
        'for part in (text .. ";;"):gmatch("(.-);;") do',
        "if #lines > 5 then",
        'sendSeq(lines, SEND_GAP, function(success, sent, total)',
    )
    for marker in custom_mp_required:
        if marker not in source:
            fail(f"{path.name}: custom MP sender validation is missing: {marker}")
    if "function FH_CTRL.announceMpWinner(name, prize)" not in source or '"/aad' not in source:
        fail(f"{path.name}: MP winner /aad sender is missing")

    binder_start = source.index("pages[6] =")
    binder_end = source.index("pages[7] =", binder_start)
    binder_page = source[binder_start:binder_end]
    if "FH_CTRL.stopBind()" not in binder_page or "FH_CTRL.isBinderRunning()" not in binder_page:
        fail(f"{path.name}: Binder stop button is not wired")

    main_body = source[source.index("function main()"):]
    if "registerCommands, trackedReg" in main_body or "setupBinder, builtin, guardedReg" in main_body:
        fail(f"{path.name}: legacy helper chat commands are still registered")
    if 'pcall(guardedReg, "fh"' not in main_body or "local builtin = { fh = true }" not in main_body:
        fail(f"{path.name}: /fh should be the only registered helper command")
    if "bindReg = function() end" not in main_body:
        fail(f"{path.name}: user binds are still registered as chat commands")

    gui_body_pos = source.index("    local function drawBody()")
    gui_color_pos = source.rfind("    local br, bg_, bb = cfg.bg[1], cfg.bg[2], cfg.bg[3]", 0, gui_body_pos)
    if gui_color_pos < 0:
        fail(f"{path.name}: GUI background colors must be in scope before drawBody")

    binder_page_start = source.index("pages[6] =")
    bind_search_decl = source.find("local bindSearch = buf(64)")
    bind_search_use = source.find('imgui.InputText("##bindsearch", bindSearch, 64)')
    if bind_search_decl < 0 or bind_search_decl > binder_page_start or bind_search_use < binder_page_start:
        fail(f"{path.name}: binder search buffer is not declared before the binder page closes over it")

    required = (
        "function FH_CTRL.saveUnread()",
        "function FH_CTRL.loadUnread(fallback)",
        "function FH_CTRL.cleanText(value)",
        "function FH_CTRL.loadHistory()",
        "FH_CTRL.loadUnread(#notices)",
        "local function profileRead(path)",
        "local function profileWrite(path, data, keepBackup)",
        'name .. ".control"',
        'name .. ".favorites"',
        "local function refreshDiagnostics()",
        "local checks = diagnosticChecks or refreshDiagnostics()",
        "if not safeSend(string.format(\"/pm %s %s\", id, text)) then return false end",
    )
    for marker in required:
        if marker not in source:
            fail(f"{path.name}: missing invariant: {marker}")

    start = source.index("function FH_CTRL.loadHistory()")
    end = source.index("\nFH_CTRL.loadHistory()", start)
    loader = source[start:end]
    if "if not f then return end" in loader:
        fail(f"{path.name}: notification loading still depends on activity log")
    if "local function readRows(fileName)" not in loader or "size - 524288" not in loader:
        fail(f"{path.name}: history loader is not using bounded tail reads")

    if 'line:match("^([^\\t]+)\\t([^\\t]+)\\t(.*)$")' not in source:
        fail(f"{path.name}: history parser uses an invalid escaped tab pattern")

    safe_start = source.index("local function safeSend(text)")
    safe_end = source.index("\nSENDQ.pump = function()", safe_start)
    safe_send = source[safe_start:safe_end]
    send_call = safe_send.find("pcall(sampSendChat, text)")
    record_call = safe_send.find("FH_CTRL.record")
    if send_call < 0 or record_call < 0 or record_call < send_call:
        fail(f"{path.name}: command is logged before dispatch success")

    queue_required = (
        "local SENDQ = { items = {}, head = 1, tail = 0, busy = false, dispatching = false, limit = 12 }",
        "SENDQ.busy = true",
        "SENDQ.busy = false",
        "SENDQ.dispatching = true",
        "if SENDQ.busy and not SENDQ.dispatching and type(sendSeq) == \"function\" then",
        "pcall(job.onDone, okRun",
        "if (i < #job.lines or job.onDone) and job.gap > 0 then wait(job.gap) end",
    )
    for marker in queue_required:
        if marker not in source:
            fail(f"{path.name}: serialized send queue invariant missing: {marker}")
    if "local function sendSeq(" in source:
        fail(f"{path.name}: legacy concurrent sendSeq implementation remains")

    reliability_required = (
        "size - 524288",
        "function FH_CTRL.toggleFavorite(index)",
        "function FH_CTRL.isFavorite(index)",
        "PAGE_SEARCH_TERMS",
        '##currentFavorite',
        'local temp = path .. ".tmp"',
        'local interruptedPath = path .. ".replace-old"',
        'local backup = io.open(path .. ".bak", "rb")',
        "verified == data",
    )
    for marker in reliability_required:
        if marker not in source:
            fail(f"{path.name}: reliability feature missing: {marker}")

    page17_start = source.index("pages[17] =")
    page17_end = source.index("pages[18] =", page17_start)
    page17 = source[page17_start:page17_end]
    if "imgui.new.bool" in page17:
        fail(f"{path.name}: diagnostics allocates ImGui buffers every frame")

    if "text = text:sub(1, 800)" in source or 'tostring(line or ""):sub(1, 2048)' in source:
        fail(f"{path.name}: log text is truncated by bytes and may corrupt Android UTF-8")

    nav = source[source.index("local function drawBody()"):]
    if path.name == "FilippHelper.lua":
        # Desktop must mirror the uploaded reference: fixed left button menu,
        # settings last, and one framed content pane on the right.
        if 'imgui.BeginChild("##side", V2(fs * 10, 0), true)' not in nav:
            fail(f"{path.name}: reference left navigation panel is missing")
        if 'imgui.BeginChild("##content", V2(0, 0), true)' not in nav:
            fail(f"{path.name}: reference right content panel is missing")
        if 'local groups = {' not in nav or '{ "ГЛАВНОЕ", { 12, 13, 3, 2, 4 } }' not in nav:
            fail(f"{path.name}: reference grouped page navigation is missing")
        if '{ "АДМИНИСТРИРОВАНИЕ", { 5, 10, 9 } }' not in nav or '{ "НОРМА", { 14 } }' not in nav:
            fail(f"{path.name}: reference administration and norm groups are incomplete")
        if 'for _, index in ipairs(group[2]) do drawBtn(index) end' not in nav or 'drawBtn(8)' not in nav:
            fail(f"{path.name}: Settings must be pinned below the grouped pages")
        if 'imgui.Button(U(page[1]) .. "##p" .. index, V2(-1, fs * 2.1))' not in nav:
            fail(f"{path.name}: reference full-width page buttons are missing")
        if 'local page = pages[G.page] or pages[12]' not in nav:
            fail(f"{path.name}: selected page fallback is missing")
        if 'imgui.SetNextWindowSize(V2(fs * 46, fs * 28), imgui.Cond.FirstUseEver)' not in source:
            fail(f"{path.name}: reference 46x28 window size is missing")
        if 'imgui.Begin("FilippHelper##fh"' not in source:
            fail(f"{path.name}: reference window title is missing")
        if "local noScrollbar = (imgui.WindowFlags and imgui.WindowFlags.NoScrollbar) or 0" not in source:
            fail(f"{path.name}: page-level hidden-scrollbar flag is missing")
    else:
        if '{ fromUi("ГЛАВНОЕ"), { 12, 13, 3, 2, 4 } }' not in nav or '{ fromUi("СИСТЕМА"), { 15, 16, 17, 18 } }' not in nav:
            fail(f"{path.name}: reference grouped navigation and system pages are incomplete")
        if 'local function drawNavButton(index, width, idScope)' not in nav:
            fail(f"{path.name}: navigation button does not accept a unique ID scope")
        if 'tostring(idScope or "regular") .. index' not in nav:
            fail(f"{path.name}: navigation buttons still share ImGui IDs")
        if 'drawNavButton(index, width, "favorite")' not in nav:
            fail(f"{path.name}: favorite buttons do not use a separate ImGui ID scope")

    auto_hp_required = (
        "local AUTO_HP_HEALTH_LIMIT = 350",
        "type(getCarHealth) ~= \"function\"",
        "local okDriver, driver = pcall(getDriverOfCar, vehicle)",
        "if not okDriver or driver ~= PLAYER_PED then return end",
        'if safeSend("/hp") then',
        "autoHpState.sentForVehicle = true",
        "autoHpState.retryAt = now + 10",
        "autoHpBuf = imgui.new.bool(FH_CTRL.prefs.autoHp ~= false)",
        "FH_CTRL.prefs.autoHp = autoHpBuf[0] and true or false",
        "local toastPositionOptions = { { \"Справа\", 1 }, { \"По центру\", 2 }, { \"Слева\", 3 } }",
        "elseif position == 3 then",
        "local function drawGlobalSearchResults()",
        'imgui.InputTextWithHint("##fhGlobalSearch"',
    )
    for marker in auto_hp_required:
        if marker not in source:
            fail(f"{path.name}: requested auto /hp, toast placement or integrated search behavior missing: {marker}")
    if 'page = 12' not in source[source.index("local G = {"):source.index("local G = {") + 500]:
        fail(f"{path.name}: helper must open on the dashboard")
    if 'index ~= 1' not in source[source.index("local function drawGlobalSearchResults()"):source.index("local function drawBody()")]:
        fail(f"{path.name}: Help page is still searchable")
    if path.name == "FilippHelper.lua":
        if 'if not used[index] and index ~= 1 and index ~= 8 then drawBtn(index) end' not in source:
            fail(f"{path.name}: Help page remains in desktop navigation")
        if 'imgui.Button(U(fromUi("Глобальный поиск"))' in source:
            fail(f"{path.name}: old sidebar search button remains")
    else:
        if '{ 6, 7, 11 }' not in source or "index ~= 1 and index ~= 8" not in source:
            fail(f"{path.name}: Help page remains in Android navigation")
    if "military = { military = true, ids = { [433] = true, [470] = true } }" not in source:
        fail(f"{path.name}: military support-vehicle category is incomplete")

    dashboard_start = source.index("pages[12] =")
    dashboard_end = source.index("pages[13] =", dashboard_start)
    dashboard = source[dashboard_start:dashboard_end]
    check_end = source.index("pages[14] =", dashboard_end)
    check_page = source[dashboard_end:check_end]
    if path.name != "FilippHelper.lua":
        if "local noScrollbar = (imgui.WindowFlags and imgui.WindowFlags.NoScrollbar) or 0" not in nav:
            fail(f"{path.name}: hidden-scrollbar flag is missing")
        if 'imgui.BeginChild("##workspacePage", V2(0, 0), false, page == pages[12] and noScrollbar or 0)' not in nav:
            fail(f"{path.name}: dashboard scrollbar is not hidden")
        if 'imgui.BeginChild("##sidebar", V2(sideW, 0), false, noScrollbar)' not in nav:
            fail(f"{path.name}: sidebar must be borderless with hidden scrollbar")
        if any(", true" in row for row in source.splitlines() if "imgui.BeginChild(" in row):
            fail(f"{path.name}: framed child panels cause unwanted nested outlines")
        if "imgui.SameLine(0, math.max(16, fs * 1.25))" not in source:
            fail(f"{path.name}: sidebar and workspace need a clear gutter")
    if "V2(0, fs * 4.2)" not in dashboard or "math.min(3, #FH_CTRL.data.activity)" not in dashboard:
        fail(f"{path.name}: reference dashboard activity preview is missing")
    for child in ("##dashMetric", "##dashActivity"):
        line = next((row for row in dashboard.splitlines() if f'imgui.BeginChild("{child}' in row), "")
        if line and ", true" in line:
            fail(f"{path.name}: dashboard child {child} still draws an unnecessary frame")
    if "local actionGroups = {" not in dashboard:
        fail(f"{path.name}: reference grouped quick-action layout is missing")
    else:
        action_start = dashboard.index("local actionGroups = {")
        action_end = dashboard.index("\n        }", action_start)
        action_block = dashboard[action_start:action_end]
        if action_block.index('"Проверка активности"') > action_block.index('"Список репортов"'):
            fail(f"{path.name}: dashboard quick actions are not ordered by frequent use")
    if path.name != "FilippHelper.lua":
        if '{ fromUi("ГЛАВНОЕ"), { 12, 13, 3, 2, 4 } }' not in nav:
            fail(f"{path.name}: frequent navigation items are not prioritized")
    else:
        if 'local groups = {' not in nav or 'for index, page in ipairs(pages) do' not in nav:
            fail(f"{path.name}: desktop pages no longer follow the uploaded reference menu order")
    if "roleColumns" not in check_page or "drawRoleRange(1, 7)" not in check_page or "drawRoleRange(8, #ROLES)" not in check_page:
        fail(f"{path.name}: responsive role grid is incomplete")
    if "imgui.TextWrapped(EU(i .. \". \" .. e.name" not in check_page or "imgui.SameLine(fs * 16)" in check_page:
        fail(f"{path.name}: check response IDs can be clipped by the fixed column")

    page17_start = source.index("pages[17] =")
    page17_end = source.index("pages[18] =", page17_start)
    page17 = source[page17_start:page17_end]
    if "refreshDiagnostics()" not in page17:
        fail(f"{path.name}: diagnostics refresh action missing")

    page15_start = source.index("pages[15] =")
    page16_start = source.index("pages[16] =", page15_start)
    page15 = source[page15_start:page16_start]
    if "getBuf(logSearch)" not in page15 or "B.search" in page15:
        fail(f"{path.name}: activity search is not isolated from command search")

    page17_start = source.index("pages[17] =")
    page17_end = source.index("pages[18] =", page17_start)
    page17 = source[page17_start:page17_end]
    if "pcall(require" in page17:
        fail(f"{path.name}: diagnostics performs dependency checks while rendering")

    profile_page = source[source.index("pages[18] ="):]
    if 'name .. ".control"' not in profile_page or 'name .. ".favorites"' not in profile_page:
        fail(f"{path.name}: profiles must preserve module preferences and favorites")
    if "local oldSettings = profileRead(settingsPath)" not in profile_page or "local rollbackOk = true" not in profile_page or "restoreFile(settingsPath, oldSettings)" not in profile_page:
        fail(f"{path.name}: profile restore must roll back partial writes")
    if "FH_CTRL.writeAtomic(path, data, keepBackup ~= false)" not in profile_write_block:
        fail(f"{path.name}: profile writes must create backups unless explicitly rolling back")

    stability_required = (
        'if type(isSampAvailable) ~= "function" then',
        'while not isSampAvailable() do wait(100) end',
        'if not safeSend(line) then',
        'error("chat dispatch rejected at automation step " .. tostring(i))',
        'if not okRun then pcall(FH_CTRL.captureError, "Send queue", runErr) end',
        'pcall(FH_CTRL.captureError, "Send thread", createErr)',
        'pcall(FH_CTRL.captureError, "Automation", err)',
        'if not FH_CTRL.prefs.toast then FH_CTRL.data.toasts = {} end',
        'return FH_CTRL.prefs.toast and FH_CTRL.data.toasts and #FH_CTRL.data.toasts > 0',
        'toastBuf[0] = FH_CTRL.prefs.toast and true or false',
        'toastDurationBuf[0] = FH_CTRL.prefs.toastDuration or 4',
        'saveCfg()',
        "function FH_CTRL.toast(title, message, kind)",
        "function FH_CTRL.captureError(source, err)",
        "function FH_CTRL.writeDiagnosticReport(checks, version)",
        "while #queue > 4 do table.remove(queue) end",
        "while #FH_CTRL.data.errors > 30 do table.remove(FH_CTRL.data.errors) end",
        'local toastWindows = { imgui.new.bool(true)',
        'imgui.Begin("##ByFilippToast" .. i',
        "local bindDelayBuf = imgui.new.int(SEND_GAP)",
        "##automationDelay",
        "cfg.compactUi or sw < 900",
        'FH_CTRL.prefs.toastDuration = math.max(2, math.min(8, tonumber(toastDurationBuf[0]) or 4))',
        "ByFilippHelper_diagnostic_",
        "FilippHelper_errors.log",
        'pcall(FH_CTRL.captureError, "GUI action", err)',
        'pcall(FH_CTRL.captureError, "Server message callback", err)',
        'pcall(FH_CTRL.captureError, "Main tick", errT)',
    )
    for marker in stability_required:
        if path.name == "FilippHelper.lua" and marker == "cfg.compactUi or sw < 900":
            continue  # PC now follows the uploaded fixed two-pane layout.
        if marker not in source:
            fail(f"{path.name}: missing stability-suite invariant: {marker}")
    ui_upgrade_required = (
        "uiScale",
        "fontScale",
        "FontGlobalScale",
        "searchHotkey",
        "local function processUiHotkeys()",
        "local function drawGlobalSearchResults()",
        'imgui.InputTextWithHint("##fhNotificationSearch"',
        'local notificationFilter = "all"',
        "dashReports",
        "dashAutomp",
        "dashChecks",
        "dashNotifications",
        "dashQuickActions",
        "dashActivity",
        "if FH_CTRL.prefs.animations == false then return 1 end",
    )
    for marker in ui_upgrade_required:
        if marker not in source:
            fail(f"{path.name}: missing UI upgrade invariant: {marker}")
    if path.name == "FilippHelper.lua":
        if "local visibleFavorites = {}" not in source or 'drawBtn(index, "favorite")' not in source or 'scope ~= "favorite"' not in source:
            fail(f"{path.name}: favorites must remain independently accessible from regular navigation")
        if "imgui.BeginChild(\"##content\", V2(0, 0), true)" not in source:
            fail(f"{path.name}: desktop reference content pane was replaced")
    else:
        if "drawFavorites(-1)" not in source or 'imgui.InputTextWithHint("##fhGlobalSearch"' not in source:
            fail(f"{path.name}: mobile favorites or integrated global search field is missing")
        for slider_call in ("imgui.SliderFloat(", "imgui.SliderInt(", "imgui.VSliderFloat(", "imgui.VSliderInt(", "imgui.DragFloat(", "imgui.DragInt("):
            if slider_call in source:
                fail(f"{path.name}: mobile scale controls must use compact steppers, not sliders")

    expected_platform = "PC / MoonLoader" if path.name == "FilippHelper.lua" else "Android / MonetLoader"
    if f'"Platform: " .. "{expected_platform}"' not in source:
        fail(f"{path.name}: diagnostic report platform label is incorrect")
    if 'then FH_CTRL.captureError("Send queue"' in source or 'then FH_CTRL.captureError("Automation"' in source:
        fail(f"{path.name}: error reporter can throw outside a protected call")

    thread_safety_required = (
        "local function createThread(label, fn)",
        "pcall(lua_thread.create, fn)",
        'local bindThread = createThread("Binder automation"',
        'local requestThread = createThread("AI request"',
        'local timerThread = createThread("Activity check timer"',
        'local refreshThread = createThread("Leaders refresh"',
        'local adminThread = createThread("Admin stats check"',
        'local updateThread = createThread("Leaders and admin refresh"',
    )
    for marker in thread_safety_required:
        if marker not in source:
            fail(f"{path.name}: thread startup protection missing: {marker}")
    if len(re.findall(r"\blua_thread\.create\s*\(", source)) != 1:
        fail(f"{path.name}: unguarded Lua thread creation remains outside the send queue")

    ai_safety_required = (
        "local function validApiUrl(value)",
        "function AI.ready()",
        "validApiUrl(cfg.aiUrl)",
        "if not validApiUrl(url)",
        'local okE, effil = pcall(require, "effil")',
        'local okR, requests = pcall(require, "requests")',
        "local okFactory, runner = pcall(function()",
        "local okStatus, state = pcall(function() return handle:status() end)",
        "trailing data after JSON value",
        "JSON object key must be a string",
        "local JSON_NULL = {}",
        "if v == JSON_NULL then return \"null\"",
        "local MAX_JSON_DEPTH = 64",
        'if depth > MAX_JSON_DEPTH then error("maximum JSON nesting depth exceeded") end',
        "object[key] = parseValue(depth)",
        "array[#array + 1] = parseValue(depth)",
        'if #responseText > 524288 then return 0, "AI response exceeds the 512 KB limit." end',
    )
    for marker in ai_safety_required:
        if marker not in source:
            fail(f"{path.name}: secure AI transport / JSON parser marker missing: {marker}")
    ai_http_start = source.index("function AI.http(")
    ai_http_end = source.index("\nfunction AI.ask(", ai_http_start)
    ai_http_source = source[ai_http_start:ai_http_end]

    for forbidden in ("io.popen", "os.execute", "curl -", "ssl.https"):
        if forbidden in ai_http_source:
            fail(f"{path.name}: AI HTTP worker must not use a shell or synchronous HTTP fallback: {forbidden}")

    admin_safety_required = (
        "local function validAdminNick(nick)",
        "validAdminNick(n)",
        "validAdminNick(a.nick)",
        'if not safeSend("/getoffstats " .. a.nick) then',
        'math.max(0, math.min(100000, tonumber(v)))',
        "local added, upd, skipped = 0, 0, 0",
        "elseif #AD.list < 500 then",
        "return added, upd, skipped",
    )
    for marker in admin_safety_required:
        if marker not in source:
            fail(f"{path.name}: admin-list validation marker missing: {marker}")
    if source.count("if skipped > 0 then AD.status = AD.status .. \" (limit 500, skipped \" .. skipped .. \")\" end") != 2:
        fail(f"{path.name}: admin import does not report entries skipped by the 500-row cap")
    settings_loader_start = source.index("local function loadCfg()")
    settings_loader_end = source.index("local templates =", settings_loader_start)
    settings_loader = source[settings_loader_start:settings_loader_end]
    if 'line:match("^(%w+)=(.*)$")' not in settings_loader:
        fail(f"{path.name}: settings loader does not preserve intentional empty values")
    if 'line:match("^(%w+)=(.+)$")' in settings_loader:
        fail(f"{path.name}: settings loader still ignores empty values")
    leaders_safety_required = (
        'if not safeSend(cmd) then LD.expect = nil return false end',
        'if not ask("/aleaders", "all") then error("No /aleaders response received") end',
        'if not ask("/leaders", "online") then error("No /leaders response received") end',
        "if not LD.refresh() then return end",
        "LD.requestOk = false",
        "LD.requestOk = true",
        "if not LD.requestOk then fmsg(\"Leaders refresh failed; admin checks were not started.\") return end",
        "Leaders refresh timed out; admin checks were not started.",
    )
    for marker in leaders_safety_required:
        if marker not in source:
            fail(f"{path.name}: leaders refresh does not fail closed: {marker}")
    if "created and #n.lines == 0" not in source:
        fail(f"{path.name}: note rollback can delete an unrelated last note")
    if 'string.format("<<%s>> %s | %s | %s", k, ttl, a.nick, t)' not in source:
        fail(f"{path.name}: leader report separators are corrupted")
    if "local queued = sendSeq(" not in source or "Giveaway announcement failed" not in source:
        fail(f"{path.name}: giveaway must stop on failed announcement dispatch")

    if 'if not safeSend("/mp") then' not in source:
        fail(f"{path.name}: automatic MP can leave a stale dialog-response arm after a failed send")

    vehicle_page_start = source.index("pages[10] =")
    vehicle_page_end = source.index("pages[11] =", vehicle_page_start)
    vehicle_page = source[vehicle_page_start:vehicle_page_end]
    if "post(function() stopVehicleTimer() end)" not in vehicle_page:
        fail(f"{path.name}: vehicle timer stop button is not wired to the timer")
    if 'sampProcessChatInput, "/vrstop"' in source:
        fail(f"{path.name}: vehicle timer cancellation still relies on an unregistered chat command")
    command_feedback_required = (
        'if not safeSend(v[1]) then',
        'Не удалось отправить ответ в чат.',
        'if not safeSend("/spawncars") then fmsg(fromUi(',
        'if not safeSend("/fuelcars") then fmsg(fromUi(',
        'if safeSend(cmd) then',
        'if not safeSend(cmd) then fmsg(fromUi("Не удалось отправить команду назначения лидера.")) end',
    )
    for marker in command_feedback_required:
        if marker not in source:
            fail(f"{path.name}: command-send failure is not reported: {marker}")
    if 'post(function() safeSend(cmd) fmsg(' in source:
        fail(f"{path.name}: leader action reports success before confirming command dispatch")

    vehicle_timer_required = (
        "local vrToken = 0",
        "local function stopVehicleTimer()",
        'if vrToken ~= timerToken then return end',
        'if not safeSend("/dvall") then error("vehicle delete dispatch failed") end',
        'if not safeSend("/spawncars") then error("vehicle spawn dispatch failed") end',
    )
    for marker in vehicle_timer_required:
        if marker not in source:
            fail(f"{path.name}: vehicle timer reliability marker missing: {marker}")

    profile_page_for_restore = source[source.index("pages[18] ="):]
    profile_restore_required = (
        'loadCfg()',
        'FH_CTRL.secret = cfg.aiKey or ""',
        "accBuf[0], accBuf[1], accBuf[2] = cfg.accent[1], cfg.accent[2], cfg.accent[3]",
        "loadAiBufs()",
        "ACC = imgui.ImVec4(cfg.accent[1], cfg.accent[2], cfg.accent[3], 1)",
    )
    for marker in profile_restore_required:
        if marker not in profile_page_for_restore:
            fail(f"{path.name}: profile restore does not apply live setting: {marker}")

    animation_required = (
        "local function easeOutCubic(started, duration)",
        "local function updatePressAnimation()",
        "local wasVisible = false",
        "local openDuration = 0.28",
        "local scale = 0.92 + 0.08 * openProgress",
        "imgui.SetNextWindowSize(V2(targetW * scale, targetH * scale), imgui.Cond.Always)",
        "local pageOffset = (1 - pageProgress) * math.max(7, fs * 0.70)",
        "imgui.SetCursorPosY(imgui.GetCursorPosY() + pageOffset)",
        "if mouseDown and not G.mouseWasDown then G.clickPulseAt = now end",
        "local clickPulse = 0",
        "colors[Col.ButtonActive]",
        "colors[Col.HeaderActive]",
    )
    if path.name != "FilippHelper.lua":
        for marker in animation_required:
            if marker not in source:
                fail(f"{path.name}: missing visible UI animation invariant: {marker}")
    elif "local function updatePressAnimation()" in source or "local clickPulse = 0" in source:
        fail(f"{path.name}: PC reference layout should not add animations absent from the uploaded design")

    if "Репорт отправлен" in source or "reportSentPrefix" in source:
        fail(f"{path.name}: outgoing report confirmation must not create a toast")
    incoming_toast_marker = (
        r'FH_CTRL.toast("\205\238\226\251\233\032\240\229\239\238\240\242", name .. "[" .. id .. "]: " .. body, "info")'
        if path.name == "FilippHelper.lua"
        else 'FH_CTRL.toast("Новый репорт", name .. "[" .. id .. "]: " .. body, "info")'
    )
    if incoming_toast_marker not in source:
        fail(f"{path.name}: incoming report does not explicitly enqueue a toast")
    handler_start = source.index("local function onServerMessageImpl")
    handler_end = source.index("function ev.onServerMessage", handler_start)
    report_handler = source[handler_start:handler_end]
    if 'gsub("{%x%x%x%x%x%x%x%x}", "")' not in report_handler:
        fail(f"{path.name}: report parser does not strip 8-digit color tags")
    notification_start = source.index("pages[16] =")
    notification_end = source.index("pages[17] =", notification_start)
    notification_page = source[notification_start:notification_end]
    for marker in ('##fhNotificationCard', 'Отметить всё прочитанным', 'Единая лента сообщений и событий'):
        if marker not in notification_page:
            fail(f"{path.name}: reference-style notification center card layout is missing {marker}")

    if path.name == "FilippHelper.lua":
        if "if cfg.glass then" not in source or "st.WindowRounding, st.ChildRounding = 22, 16" not in source:
            fail(f"{path.name}: exact Liquid Glass style from the uploaded reference is missing")
        if "set(\"WindowBg\", br, bg_, bb, cfg.alpha * 0.6)" not in source:
            fail(f"{path.name}: translucent reference window background is missing")
        if "local function drawGlass()" not in source or "dl:AddCircleFilled(" not in source or "dl:AddRectFilledMultiColor(" not in source:
            fail(f"{path.name}: reference glass highlights are missing")
        if 'imgui.Checkbox(U("Стиль Liquid Glass (стекло)"), glassBuf)' not in source:
            fail(f"{path.name}: reference Liquid Glass setting is missing")
        if 'imgui.SliderFloat("##alpha", alphaBuf, 0.5, 1.0)' not in source:
            fail(f"{path.name}: reference glass transparency control is missing")
    else:
        if "st.ScrollbarSize = 0" not in source or "st.WindowBorderSize, st.ChildBorderSize, st.FrameBorderSize = 0, 0, 0" not in source:
            fail(f"{path.name}: flat UI must hide scrollbars and all window/child/frame borders")
        for marker in ("imgui.PushStyleColor(imgui.Col.ChildBg, sideBg)", "imgui.PushStyleColor(imgui.Col.ChildBg, workBg)", "math.max(16, fs * 1.25)"):
            if marker not in source:
                fail(f"{path.name}: sidebar and workspace are not separate rounded panels")
    for child_id in ("##dashHero", "##dashMetric", "##dashModule", "##dashActivity"):
        line = next((line for line in source.splitlines() if child_id in line and "BeginChild" in line), "")
        if ", true" in line:
            fail(f"{path.name}: dashboard section {child_id} still draws a framed child")
    for marker in ('BYFILIPP HELPER', 'imgui.Col.WindowBg', 'imgui.Col.Border', 'imgui.TextWrapped(EU(item.message or ""))',
                   'type(imgui.PushStyleVar) == "function"', 'stylePushed = styleOk',
                   'stylePushed and type(imgui.PopStyleVar) == "function"'):
        if marker not in source:
            fail(f"{path.name}: Windows-style toast card / optional style guard is missing {marker}")
    spectate_keys_required = (
        "FH_CTRL.spectateKeyState = { updated = 0, mode = nil, playerId = nil }",
        "function FH_CTRL.resetSpectateKeyState()",
        "function FH_CTRL.updateSpectateKeyState(playerId, data, mode, vehicleId)",
        "function ev.onPlayerSync(playerId, data)",
        "function ev.onVehicleSync(playerId, vehicleId, data)",
        "data.keysData",
        "FH_CTRL.spectateDirectionPressed(data.upDownKeys, true)",
        "FH_CTRL.spectateDirectionPressed(data.leftRightKeys, false)",
        'imgui.OnFrame(function()' + "\n" + "        return FH_CTRL.watchedId ~= nil",
        "##ByFilippSpectateConsole",
        "КЛАВИШИ",
        "ПРОВЕРКИ",
        "КОМАНДЫ",
        "##specCommandList",
        "##specSendCommand",
        "age <= 0.45",
        "nextState.rmb = FH_CTRL.spectateKeyFlag(keys, 16)",
        "FH_CTRL.specLastIp = ip",
        "FH_CTRL.specAwaitIpUntil = os.clock() + 10",
    )
    for marker in spectate_keys_required:
        if marker not in source:
            fail(f"{path.name}: spectate admin console is missing {marker}")
    fh_init_pos = source.index("FH_CTRL = { secret =")
    spectate_state_init_pos = source.index("FH_CTRL.watchedId = nil")
    if spectate_state_init_pos < fh_init_pos:
        fail(f"{path.name}: spectator state is initialized before FH_CTRL exists")
    if source.count("function ev.onPlayerSync(") != 1 or source.count("function ev.onVehicleSync(") != 1:
        fail(f"{path.name}: spectate sync callbacks must be registered exactly once")
    report_record_marker = "FH_CTRL.record(" if path.name == "FilippHelper.lua" else 'FH_CTRL.record("Новый репорт"'
    if report_record_marker not in source or "local name, id, body" not in source:
        fail(f"{path.name}: new incoming reports must be recorded and notified")
    toast_position_required = (
        "local slide = 1 - (1 - math.min(1, age / 0.35)) ^ 3",
        "local position = math.max(1, math.min(3, tonumber(FH_CTRL.prefs.toastPosition) or 1))",
        "x = (sw - w) * 0.5",
        "elseif position == 3 then",
        "x = fs - (w + fs) * (1 - slide)",
        "x = sw - (w + fs) * slide",
        "imgui.SetNextWindowPos(V2(x, fs * 3 + (i - 1) * fs * 5.0), imgui.Cond.Always)",
        "dl:AddRectFilled(V2(p.x + 1, p.y + 8), V2(p.x + 5, p.y + size.y - 8), tintU32, 2)",
    )
    for marker in toast_position_required:
        if marker not in source:
            fail(f"{path.name}: toast notifications do not follow the reference's animated top-right card layout")
    if path.name == "FilippHelper.lua":
        # The reference explicitly includes a single alpha slider in Settings.
        if source.count('imgui.SliderFloat("##alpha", alphaBuf, 0.5, 1.0)') != 1:
            fail(f"{path.name}: expected only the reference background transparency slider")
        for slider_call in ("imgui.SliderInt(", "imgui.VSliderFloat(", "imgui.VSliderInt(", "imgui.DragFloat(", "imgui.DragInt("):
            if slider_call in source:
                fail(f"{path.name}: unexpected numeric control {slider_call}")
    else:
        for slider_call in ("imgui.SliderFloat(", "imgui.SliderInt(", "imgui.VSliderFloat(", "imgui.VSliderInt(", "imgui.DragFloat(", "imgui.DragInt("):
            if slider_call in source:
                fail(f"{path.name}: unnecessary numeric sliders must not be present in the GUI")
    if "then imgui.PushStyleVar(" in source or "then imgui.PopStyleVar(" in source:
        fail(f"{path.name}: optional mimgui style API is called without a capability check")
    expected_style_guards = 1 if path.name == "FilippHelper.lua" else 3
    if source.count("pcall(imgui.PushStyleVar") != expected_style_guards or source.count("pcall(imgui.PopStyleVar") != expected_style_guards:
        fail(f"{path.name}: every optional style push/pop must be protected")

    gui_failure_required = (
        'FH_CTRL.guiSetupError = "mimgui is unavailable: " .. tostring(imgui)',
        'FH_CTRL.guiSetupError = "ffi is unavailable: " .. tostring(ffi)',
        'FH_CTRL.guiSetupError = "No supported GUI font was found"',
        "local function openHelper()",
        'tostring(FH_CTRL.guiSetupError or "причина неизвестна")',
    )
    for marker in gui_failure_required:
        if marker not in source:
            fail(f"{path.name}: GUI dependency failure is not reported: {marker}")

    notes_loader_start = source.index("local function loadNotes()")
    notes_loader_end = source.index("local function findNote", notes_loader_start)
    if "FH_CTRL.openWithBackup(notesPath())" not in source[notes_loader_start:notes_loader_end]:
        fail(f"{path.name}: saved notes must load through the recovery-aware reader")
    if "pcall(loadNotes)" not in source[notes_loader_start:notes_loader_end]:
        fail(f"{path.name}: saved notes are never loaded during startup")

    history_start = source.index("function FH_CTRL.loadHistory()")
    history_end = source.index("FH_CTRL.loadHistory()", history_start + len("function FH_CTRL.loadHistory()"))
    history_block = source[history_start:history_end]
    if 'ipairs({ fileName .. ".old", fileName })' not in history_block:
        fail(f"{path.name}: rotated history logs must be included on startup")
    unread_start = source.index("function FH_CTRL.loadUnread(fallback)")
    unread_end = source.index("function FH_CTRL.append(", unread_start)
    unread_block = source[unread_start:unread_end]
    if "FH_CTRL.openWithBackup(" not in unread_block:
        fail(f"{path.name}: unread state must use interrupted-write recovery")

    ai_http_start = source.index("function AI.http(url, key, body, method)")
    ai_http_end = source.index("\nfunction AI.ask", ai_http_start)
    ai_http_block = source[ai_http_start:ai_http_end]
    if "local started = os.time()" not in ai_http_block or "os.difftime(os.time(), started) >= 40" not in ai_http_block:
        fail(f"{path.name}: AI HTTPS timeout must use wall-clock time")

    if "local function renderPageSafely(index, page)" not in source or "G.failedPages[index]" not in source:
        fail(f"{path.name}: GUI page failures are not isolated")
    if "local ok, err = pcall(page[2])" not in source or "##retryPage" not in source:
        fail(f"{path.name}: broken GUI pages must have a retry path")
    if source.count("renderPageSafely(G.page, page)") != 1:
        fail(f"{path.name}: active page must render through its isolated error boundary")

    bind_start = source.index("local function runBind(name, arg)")
    bind_end = source.index("local function registerBind(name)", bind_start)
    bind_block = source[bind_start:bind_end]
    if "local function waitInterruptible(milliseconds)" not in bind_block or "while remaining > 0 and not bindStop do" not in bind_block:
        fail(f"{path.name}: Binder waits must be interruptible")
    if bind_block.count("waitInterruptible(") < 3:
        fail(f"{path.name}: Binder must use interruptible waits for both explicit pauses and step delays")
    if "/fstop" in bind_block:
        fail(f"{path.name}: Binder must not advertise an unregistered /fstop command")

    bind_help_start = source.index("local function bindHelp()")
    bind_help_end = source.index("local function bindAdd", bind_help_start)
    bind_help = source[bind_help_start:bind_help_end]
    if "/bnd" in bind_help or "/fstop" in bind_help or "Создаёт свои команды" in bind_help:
        fail(f"{path.name}: Binder help advertises commands that are not registered")
    if "Остановить выполнение" not in bind_help or "в разделе" not in bind_help:
        fail(f"{path.name}: Binder help must explain the actual GUI workflow")

    atomic_required = (
        "function FH_CTRL.writeAtomic(path, data, keepBackup)",
        'local temp = path .. ".tmp"',
        "if written ~= data then",
        "local renameOk, renamed = pcall(os.rename, temp, path)",
        "function FH_CTRL.savePrefs()",
        "FH_CTRL.writeAtomic(path, table.concat(rows",
    )
    for marker in atomic_required:
        if marker not in source:
            fail(f"{path.name}: atomic settings persistence is incomplete: {marker}")
    if "local function saveCfg()" not in source or source.count("FH_CTRL.writeAtomic(path, table.concat(rows") < 2:
        fail(f"{path.name}: both control and main settings must use atomic replacement")
    if "function FH_CTRL.openWithBackup(path)" not in source or 'local interruptedPath = path .. ".replace-old"' not in source:
        fail(f"{path.name}: interrupted atomic writes must be recoverable")
    if 'local backup = io.open(path .. ".bak", "rb")' not in source:
        fail(f"{path.name}: backup fallback is missing")
    for loader in (
        "function FH_CTRL.loadPrefs()",
        "function FH_CTRL.loadFavorites()",
        "local function loadCfg()",
        "local function loadTemplates()",
        "local function loadNotes()",
        "local function loadBindsUnsafe()",
        "function LD.loadNorm()",
        "function AD.load()",
    ):
        start = source.index(loader)
        next_function = re.search(r"\n(?:local )?function ", source[start + len(loader):])
        end = start + len(loader) + next_function.start() if next_function else len(source)
        if "FH_CTRL.openWithBackup(" not in source[start:end]:
            fail(f"{path.name}: {loader} must try a recoverable backup")

    if 'local function EU(s) return (toUi(tostring(s)):gsub("%%", "%%%%")) end' not in source:
        fail(f"{path.name}: safe ImGui format-string escaping helper is missing")
    for line_number, line in enumerate(source.splitlines(), 1):
        if re.search(r"imgui\.Text(?:Colored|Wrapped|Disabled|Unformatted)?\(", line) and re.search(r"\b(?:U|toUi)\(", line):
            fail(f"{path.name}:{line_number}: ImGui text still receives unescaped formatted content")

    if "isSampfuncsLoaded" in source:
        fail(f"{path.name}: script must not require the unrelated SAMPFUNCS plugin")
    print(f"[OK] {path.name}: GUI-only mode, Binder, MP winner, history, profiles, send flow and diagnostics")

def check_json_codec(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    start = source.index("local function u8char(cp)")
    end = source.index("\nfunction AI.http(", start)
    codec = source[start:end]
    json_escape_line = next((line for line in source.splitlines() if line.startswith("local JSON_ESC = ")), "")
    if r'["\n"] = "\\n"' not in json_escape_line:
        fail(f"{path.name}: JSON encoder must escape newline as a backslash-n sequence")
    harness = r'''
local AI = {}
CODEC
AI._jsonNull = JSON_NULL
local parsed = AI.jsonDecode([=[{"ok":true,"number":-2.5e+3,"items":[null,false,"x"]}]=])
assert(parsed.ok == true)
assert(parsed.number == -2500)
assert(parsed.items[1] == JSON_NULL)
assert(parsed.items[2] == false)
assert(parsed.items[3] == "x")
assert(AI.jsonDecode([=["\uD83D\uDE80"]=]) == u8char(0x1F680))
assert(AI.jsonEncode(JSON_NULL) == "null")
local multiline = "first line\nsecond line\rthird\tend"
local multilineJson = AI.jsonEncode(multiline)
assert(not multilineJson:find("\n", 1, true), "JSON encoder emitted a raw newline")
assert(not multilineJson:find("\r", 1, true), "JSON encoder emitted a raw carriage return")
assert(AI.jsonDecode(multilineJson) == multiline, "JSON newline/control escape round-trip failed")
local quoted = "quote: " .. string.char(34) .. " slash: " .. string.char(92)
assert(AI.jsonDecode(AI.jsonEncode(quoted)) == quoted, "JSON quote/backslash round-trip failed")
assert(AI.jsonEncode(math.huge) == "null", "JSON encoder must not emit Infinity")
assert(AI.jsonEncode(-math.huge) == "null", "JSON encoder must not emit -Infinity")
assert(AI.jsonEncode(0 / 0) == "null", "JSON encoder must not emit NaN")
local overflowOk = pcall(AI.jsonDecode, "1e9999")
assert(not overflowOk, "JSON decoder must reject non-finite numeric overflow")
local invalid = {
    [=[{"a":1} trailing]=],
    [=[{a:1}]=],
    [=["\q"]=],
    [=[01]=],
    [=["\uD800"]=],
    [=[["ok",]]=],
    [=[{"a":1,}]=],
    [=[true false]=],
}
for _, value in ipairs(invalid) do
    local ok = pcall(AI.jsonDecode, value)
    assert(not ok, "invalid JSON was accepted: " .. value)
end
local deep = string.rep("[", 65) .. "0" .. string.rep("]", 65)
local deepOk = pcall(AI.jsonDecode, deep)
assert(not deepOk, "JSON nesting depth limit was not enforced")
print("JSON codec tests passed")
'''
    harness = harness.replace("CODEC", codec)
    result = subprocess.run(
        ["lua5.1", "-"],
        input=harness,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        fail(f"{path.name}: JSON codec tests failed: {result.stderr or result.stdout}")
    print(f"[OK] {path.name}: strict JSON parser round-trip and malformed-input tests")


def check_atomic_io(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    backup_start = source.index("function FH_CTRL.backupFile(path)")
    atomic_start = source.index("function FH_CTRL.writeAtomic(path, data, keepBackup)", backup_start)
    recovery_start = source.index("function FH_CTRL.openWithBackup(path)", atomic_start)
    load_start = source.index("\nFH_CTRL.loadPrefs()", recovery_start)
    backup_block = source[backup_start:atomic_start]
    atomic_block = source[atomic_start:recovery_start]
    recovery_block = source[recovery_start:load_start]
    harness = r'''
local FH_CTRL = {}
BACKUP
ATOMIC
RECOVERY

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end
local function write(path, data)
    local f = assert(io.open(path, "wb"))
    assert(f:write(data))
    assert(f:close())
end

local path = os.tmpname()
for _, suffix in ipairs({".tmp", ".bak", ".replace-old"}) do os.remove(path .. suffix) end
write(path, "first")
assert(FH_CTRL.writeAtomic(path, "second", true))
assert(read(path) == "second")
assert(read(path .. ".bak") == "first")

local originalRename = os.rename
local rejectFirstReplace = true
os.rename = function(from, to)
    if from == path .. ".tmp" and to == path and rejectFirstReplace then
        rejectFirstReplace = false
        return nil, "simulated destination-in-use error"
    end
    return originalRename(from, to)
end
local fallbackOk = FH_CTRL.writeAtomic(path, "third", true)
os.rename = originalRename
assert(fallbackOk, "Windows-style replacement fallback failed")
assert(read(path) == "third")
assert(read(path .. ".bak") == "second")

local before = read(path)
os.rename = function(from, to)
    if from == path .. ".tmp" and to == path then
        return nil, "simulated replacement failure"
    end
    return originalRename(from, to)
end
local failed, failure = FH_CTRL.writeAtomic(path, "must-not-win", true)
os.rename = originalRename
assert(not failed, "atomic writer must report failed replacement")
assert(read(path) == before, "failed replacement must restore the previous file")
assert(read(path .. ".tmp") == nil, "failed replacement must remove its temporary file")

os.remove(path)
write(path .. ".replace-old", "interrupted-old-file")
local restored, fromBackup = FH_CTRL.openWithBackup(path)
assert(restored and fromBackup, "interrupted replacement was not recovered")
assert(restored:read("*a") == "interrupted-old-file")
restored:close()
assert(read(path) == "interrupted-old-file")

os.remove(path)
write(path .. ".bak", "backup-file")
local backup, usedBackup = FH_CTRL.openWithBackup(path)
assert(backup and usedBackup, "backup fallback was not opened")
assert(backup:read("*a") == "backup-file")
backup:close()

for _, suffix in ipairs({"", ".tmp", ".bak", ".replace-old"}) do os.remove(path .. suffix) end
print("Atomic persistence and recovery tests passed")
'''
    harness = harness.replace("BACKUP", backup_block).replace("ATOMIC", atomic_block).replace("RECOVERY", recovery_block)
    result = subprocess.run(
        ["lua5.1", "-"],
        input=harness,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        fail(f"{path.name}: atomic persistence tests failed: {result.stderr or result.stdout}")
    print(f"[OK] {path.name}: atomic writes, fallback, rollback and backup recovery")


def check_history_rotation(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    start = source.index("function FH_CTRL.loadHistory()")
    end = source.index("\nFH_CTRL.loadHistory()", start + len("function FH_CTRL.loadHistory()"))
    loader = source[start:end]
    harness = r'''
local FH_CTRL = { max = 4, data = { activity = {}, notifications = {} } }
local directory = os.tmpname()
os.remove(directory)
assert(os.execute("mkdir -p " .. string.format("%q", directory)) == 0)
function FH_CTRL.dataDir() return directory end
function FH_CTRL.cleanText(value) local text = tostring(value or ""); text = text:gsub("[%c]", " "); text = text:gsub("%s+", " "); return (text:match("^%s*(.-)%s*$") or "") end
function FH_CTRL.loadUnread(fallback) FH_CTRL.data.unread = fallback end
LOADER

local function write(name, rows)
    local f = assert(io.open(directory .. "/" .. name, "wb"))
    assert(f:write(table.concat(rows, "\r\n") .. "\r\n"))
    assert(f:close())
end

write("FilippHelper_activity.log.old", {
    "10:00\tSystem\told-1",
    "10:01\tSystem\told-2",
    "10:02\tSystem\told-3",
})
write("FilippHelper_activity.log", {
    "10:03\tSystem\tnew-1",
    "10:04\tSystem\tnew-2",
    "10:05\tSystem\tnew-3",
})
write("FilippHelper_notifications.log.old", {
    "10:00\tNotice\tnotice-old",
})
write("FilippHelper_notifications.log", {
    "10:01\tNotice\tnotice-new",
})

FH_CTRL.loadHistory()
assert(#FH_CTRL.data.activity == 4, "activity history cap must be respected")
assert(FH_CTRL.data.activity[1].text == "new-3", "newest activity must appear first")
assert(FH_CTRL.data.activity[2].text == "new-2")
assert(FH_CTRL.data.activity[3].text == "new-1")
assert(FH_CTRL.data.activity[4].text == "old-3", "rotated activity must be retained")
assert(#FH_CTRL.data.notifications == 2, "rotated notification history must be merged")
assert(FH_CTRL.data.notifications[1].text == "notice-new")
assert(FH_CTRL.data.notifications[2].text == "notice-old")
assert(FH_CTRL.data.unread == 2, "unread fallback must count merged notifications")

os.remove(directory .. "/FilippHelper_activity.log.old")
os.remove(directory .. "/FilippHelper_activity.log")
os.remove(directory .. "/FilippHelper_notifications.log.old")
os.remove(directory .. "/FilippHelper_notifications.log")
os.execute("rmdir " .. string.format("%q", directory))
print("Rotated history tests passed")
'''
    harness = harness.replace("LOADER", loader)
    result = subprocess.run(
        ["lua5.1", "-"],
        input=harness,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        fail(f"{path.name}: rotated history tests failed: {result.stderr or result.stdout}")
    print(f"[OK] {path.name}: rotated logs merge with current history in chronological order")


def check_log_rotation(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    start = source.index("function FH_CTRL.append(fileName, line)")
    end = source.index("\nfunction FH_CTRL.cleanText", start)
    append_block = source[start:end]
    if 'local trunc = io.open(path, "wb")' in append_block:
        fail(f"{path.name}: log rotation must never truncate the active log on rename failure")

    harness = r'''
local FH_CTRL = {}
local directory = os.tmpname()
os.remove(directory)
assert(os.execute("mkdir -p " .. string.format("%q", directory)) == 0)
function FH_CTRL.dataDir() return directory end
APPEND

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end
local path = directory .. "/activity.log"
local original = string.rep("x", 524289) .. "\r\n"
local f = assert(io.open(path, "wb"))
assert(f:write(original))
assert(f:close())

local originalRename = os.rename
os.rename = function(from, to)
    if from == path and to == path .. ".old" then
        return nil, "simulated locked log file"
    end
    return originalRename(from, to)
end
FH_CTRL.append("activity.log", "kept")
os.rename = originalRename

local preserved = read(path)
assert(preserved and preserved:sub(1, #original) == original, "failed rotation destroyed existing history")
assert(preserved:find("kept\r\n", 1, true), "new log entry was not appended after rotation failure")
assert(read(path .. ".old") == nil, "failed rotation must not create a partial archive")

FH_CTRL.append("activity.log", "rotated")
assert(read(path .. ".old") == preserved, "successful retry must archive the full previous log")
assert(read(path) == "rotated\r\n", "a fresh active log must receive the new entry")

os.remove(path)
os.remove(path .. ".old")
os.execute("rmdir " .. string.format("%q", directory))
print("Safe log rotation tests passed")
'''
    harness = harness.replace("APPEND", append_block)
    result = subprocess.run(
        ["lua5.1", "-"],
        input=harness,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        fail(f"{path.name}: safe log rotation tests failed: {result.stderr or result.stdout}")
    print(f"[OK] {path.name}: failed log rotation preserves the previous history")


def check_readme() -> None:
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    for target in re.findall(r"\]\(([^)]+)\)", readme):
        if target.startswith(("http://", "https://", "mailto:", "#")):
            continue
        relative = target.split("#", 1)[0]
        if relative and not (ROOT / relative).exists():
            fail(f"README.md: broken local link: {target}")
    if "[✨ Что такое ByFilippHelper](#-что-такое-byfilipphelper)" not in readme:
        fail("README.md: table-of-contents anchor for ByFilippHelper is incorrect")

for name in SCRIPTS:
    check_script(ROOT / name)
    check_json_codec(ROOT / name)
    check_atomic_io(ROOT / name)
    check_history_rotation(ROOT / name)
    check_log_rotation(ROOT / name)
check_readme()

print("[OK] All repository invariants passed.")

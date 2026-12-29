from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ("FilippHelper.lua", "FilippHelper_Mobile.lua")
EXPECTED_PAGES = set(range(1, 19))

def fail(message: str) -> None:
    print(f"[FAIL] {message}")
    raise SystemExit(1)

def check_script(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    page_ids = [int(value) for value in re.findall(r"pages\[(\d+)\]\s*=", source)]
    if set(page_ids) != EXPECTED_PAGES:
        fail(f"{path.name}: expected pages 1..18, got {sorted(set(page_ids))}")
    if len(page_ids) != len(set(page_ids)):
        fail(f"{path.name}: duplicate page declaration")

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
        "local function profileWrite(path, data)",
        'name .. ".control"',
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
    if "local function readRows(fileName)" not in loader:
        fail(f"{path.name}: history loader is not using bounded row loading")

    safe_start = source.index("local function safeSend(text)")
    safe_end = source.index("\n\nlocal function sendSeq", safe_start)
    safe_send = source[safe_start:safe_end]
    send_call = safe_send.find("pcall(sampSendChat, text)")
    record_call = safe_send.find("FH_CTRL.record(")
    if send_call < 0 or record_call < 0 or record_call < send_call:
        fail(f"{path.name}: command is logged before dispatch success")

    nav = source[source.index("local function drawBody()"):]
    if "{ 15, 16, 17, 18 }" not in nav:
        fail(f"{path.name}: Control navigation group is incomplete")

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
    if 'name .. ".control"' not in profile_page or "FH_CTRL.backupFile(settingsPath)" not in profile_page:
        fail(f"{path.name}: profiles do not preserve and back up module preferences")

    print(f"[OK] {path.name}: pages, history, notifications, profiles, send flow and diagnostics")

for name in SCRIPTS:
    check_script(ROOT / name)

print("[OK] All repository invariants passed.")

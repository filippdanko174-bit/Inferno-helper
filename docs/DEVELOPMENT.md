# Development notes

## Repository files

- `FilippHelper.lua` — current MoonLoader build for PC.
- `FilippHelper_Mobile.lua` — current MonetLoader build for Android.
- `README.md` — installation, commands, dependencies, and feature overview.
- `version.txt` — short release note for the current release pair.

Keep the PC and Android entry points separate: their encoding and loader assumptions differ.

## Automated check

GitHub Actions runs two static checks for the supported builds:

1. `python3 tests/check_invariants.py` checks repository links, page declarations, GUI wiring, thread-start protection, profile restore, vehicle timer cancellation, report notifications, formatted ImGui text, and other source-level invariants.
2. Lua 5.1 parses both scripts:

```sh
luac5.1 -p FilippHelper.lua
luac5.1 -p FilippHelper_Mobile.lua
```

These checks do not emulate MoonLoader/MonetLoader, SAMP.Lua callbacks, ImGui rendering on the target device, network requests, or server-specific command behavior. A passing CI run is not proof of stability in the actual game.

## Encoding rules

- Keep the PC script in its existing Windows-1251-compatible representation. Do not bulk-convert it to UTF-8.
- Keep the Android script in UTF-8.
- When editing a source file, verify the resulting encoding and inspect the diff for unexpected changes to Russian text.

## Runtime regression checklist

Before calling a build stable, test it in the target loader and record the loader/game versions:

1. Start the game with the script enabled and confirm there is no startup error in the loader log.
2. Open and close `/fh` repeatedly; check each page and input field.
3. Receive several reports and verify the report list and notifications.
4. Exercise a giveaway start, winner detection, manual stop, and automatic prize path only on a test environment where commands cannot affect real players.
5. Run a short binder sequence and verify that messages do not overlap.
6. Test the same scenarios separately on PC and Android.
7. Save the relevant log excerpt for any freeze or crash; do not treat a successful syntax check as proof of runtime stability.


## ByFilippHelper stability suite

- Runtime exceptions at GUI, server-message, command, send-queue and main-loop boundaries are captured in a bounded in-memory list and config/FilippHelper_errors.log.
- The in-game toast queue is capped at four items and expires using os.clock(). It runs independently of the main panel visibility.
- Diagnostic reports are written to config/ByFilippHelper_diagnostic_YYYYMMDD_HHMMSS.txt; API keys are not included.
- The automation page edits existing button-triggered sequences, step text and inter-step delay. Sequences remain manually started and can be stopped; per-step {wait(ms)} markers are retained.
- Compact navigation, toast enablement, toast duration and position are persisted.
- Static CI checks do not replace PC MoonLoader and Android MonetLoader runtime tests.

# Development notes

## Repository files

- `FilippHelper.lua` — current MoonLoader build for PC.
- `FilippHelper_Mobile.lua` — current MonetLoader build for Android.
- `FilippHelper_Rework.lua` — separate alternative implementation with its own version value. It is not a drop-in replacement for the current PC/Android pair.
- `README.md` — installation, commands, dependencies, and feature overview.
- `version.txt` — short release note for the current release pair.

Do not delete or merge script variants just because their code overlaps. Their encoding and loader assumptions differ.

## Automated check

GitHub Actions runs Lua 5.1 syntax parsing for all three scripts:

```sh
luac5.1 -p FilippHelper.lua
luac5.1 -p FilippHelper_Mobile.lua
luac5.1 -p FilippHelper_Rework.lua
```

This catches syntax errors only. It does not emulate MoonLoader/MonetLoader, SAMP.Lua callbacks, ImGui rendering, network requests, or server-specific command behavior.

## Encoding rules

- Keep the PC script in its existing Windows-1251-compatible representation. Do not bulk-convert it to UTF-8.
- Keep the Android script in UTF-8.
- The alternative Rework file uses escaped byte sequences for many Russian strings; preserve its current representation unless performing a deliberate encoding migration.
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

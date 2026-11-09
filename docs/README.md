# Hermes Desktop Offline Installer — Project

**Location (Windows host):** `D:\dev\hermes-desktop-offline`
**Source repo (Windows host):** `D:\dev\hermes-agent` @ commit `bf0203a794a07aac3ff764972ab9087baa4e4f4e` (v0.22.5)
**Target:** air-gapped Windows 10/11 x64 machines, local/LAN LLM only.

## Layout
```
docs/                 01_investigation, 02_architecture, 03_plan,
                      04_offline_strategy, 05_risks, 06_test_report,
                      OFFLINE-QUICKSTART, HANDOFF-VI
scripts/              build-offline.ps1, package-slim.ps1, setup.ps1,
                      verify-offline.ps1, update-offline.ps1,
                      recover-gateway.ps1, skill_scan.py
installer/            setup.ps1, HermesPortable.cmd   (staged into launcher/ by build-offline.ps1)
launcher/             HermesPortable.exe/.cmd/.dll, setup.ps1, verify-offline.ps1,
                      update-offline.ps1, recover-gateway.ps1
launcher-src/         HermesPortable.cs (.NET 9), verify-offline.ps1
tools/offline-fix-kit/ apply-fix.ps1 + hardened launcher files for an install that
                      already exists on an air-gapped machine
tests/                4 test suites
third-party-skills/   vendored anthropics/skills (not part of the bundle)
artifacts/            stage/ + final Hermes-Offline-<ver>-offline-win-x64(.patched).zip
```

## Build pipeline (host, internet-connected)
1. `python scripts\bundles\desktop.py --commit <sha> --variant bundled -- --dir --publish=never`
   → produces `apps\desktop\release\win-unpacked` (agent payload embedded in `resources\agent-payload`).
2. `scripts\package-slim.ps1 -Slim hip,vulkan` prunes GPU-specific llamacpp variants not needed on the target box, stages app+skills+config+launcher, computes checksums + manifest, zips.
3. Result: `artifacts\Hermes-Offline-0.22.5-offline-win-x64.zip` + sidecar `manifest.json`.

`build-offline.ps1` stages the launcher from `installer/`, `scripts/` and `launcher-src/`, so those three
directories are the source of truth for what ships in `launcher/`.

## Install pipeline (air-gapped machine)
1. Extract ZIP → run `launcher\setup.ps1` (choose data/work roots, local model URL).
2. `launcher\verify-offline.ps1` → integrity + interpreter + config + gateway checks.
3. Launch `launcher\HermesPortable.exe` (or `.cmd`).
4. Updates: hand over a new ZIP, run `launcher\update-offline.ps1 -Zip <file>` (validates, backs up, applies, re-verifies).

## Gateway troubleshooting
`launcher\recover-gateway.ps1` is the recovery path for "Hermes couldn't start" /
"hermes gateway ensure produced no result". It finds every Hermes gateway process on the
machine, tells apart the ones running in a different Windows logon session (which the desktop
app cannot talk to), clears stale `gateway.pid` / `gateway.lock` / `gateway_state.json`
bookkeeping, and re-runs `gateway ensure`. See `docs/OFFLINE-QUICKSTART.md` §6 and
`docs/HANDOFF-VI.md`.

## Status
- Phase 1 (investigation): done — docs/01.
- Phase 2 (architecture): done — docs/02.
- Phase 3 (implementation + tests): done — scripts, launcher, installer, tests PASS — docs/06.
- Phase 4 (end-to-end verification): done — bundle extracted, setup + verify (10 PASS / 0 FAIL) + smoke launch.
- Phase 5 (gateway hardening): done — hardened launcher (session pinning, stale-state clearing, PATH scrub), `recover-gateway.ps1`, `update-offline.ps1` fixes, patched bundle ZIP with regenerated manifest (58,180 entries, 0 mismatches).

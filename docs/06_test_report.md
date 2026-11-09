# 06 - Test Report (Phase 3, executed on WindyPC)

All suites ran locally on the Windows host (100.125.155.37), no network access required.
Results are from real executions, captured verbatim.

## 6.1 `tests/manifest_schema_test.ps1` — 13 PASS / 0 FAIL
Validates the bundle manifest contract:
- accepts valid manifest and the shape emitted by `build-offline.ps1`
- rejects: wrong schemaVersion, non-semver version, wrong target (`win32-arm64`), missing required component (`launcher`), component marked optional when required, component path/key mismatch, bad component sha256, bad commit sha, unknown top-level key, missing manifest, malformed JSON.

Note: the allowed-key list was extended with `prunedTools` / `componentHashes` to match the actual builder output.

## 6.2 `tests/checksum_test.ps1` — 6 PASS / 0 FAIL
- clean synthetic tree verifies (5 files)
- detects a single-byte corruption (hash mismatch reported with expected vs actual)
- detects a missing file
- detects an unlisted file (`rogue.dll`)
- rejects malformed hash line
- rejects absent checksum list

## 6.3 `tests/launcher_env_test.ps1` — 22 PASS / 0 FAIL
- ini parses into sections/keys; all required keys present
- `data_root` / `work_root` exist and are writable
- `payload_placement` ∈ {copy, junction}; `mode` ∈ {strict, lan, permissive}; `gateway_port` valid (advisory only — the gateway binds an OS-chosen ephemeral port on `127.0.0.1`, so this value is never bound)
- strict mode rejects non-loopback base_url and `allow_lan=true`
- lan mode permits LAN endpoint
- rejects missing data root, work root that is a file, malformed ini, unknown mode, out-of-range port
- shipped ini: SKIP (not generated yet — created by `setup.ps1` on first run)

## 6.4 `tests/update_roundtrip_test.ps1` — 29 PASS / 0 FAIL
Full simulated air-gap update lifecycle:
- applies a clean bundle, manifest updated, app/runtime/launcher components applied, config template refreshed, user config preserved
- backup created per update and contains previous app; history log accumulates
- payload re-sealed (junction)
- downgrade refused without `-Force`, install untouched; `-Force` permits downgrade
- corrupted zip: integrity abort, nothing written, no backup, no history
- preflight rejects bad schema, wrong target, filename/manifest version mismatch, missing zip
- component-scoped update applies only the requested component

## 6.5 Total
**70 PASS / 0 FAIL** across 4 suites.

## 6.6 Outstanding verification (Phase 4)
- Launch the unpacked app (`app\hermes-bf0203a.exe`) with a local model and confirm the desktop UI + agent gateway start offline.
- Run `verify-offline.ps1` against the real staged bundle once packaging completes.
- Confirm the bundled `llamacpp-cpu` can serve a GGUF without network.

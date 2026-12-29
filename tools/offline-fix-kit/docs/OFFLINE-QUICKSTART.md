# Hermes Desktop Offline - Quick Start (air-gapped Windows)

## 1. What you get
A portable ZIP bundle:
```
Hermes-Offline-1.0.6-offline-win-x64.zip
  app/              Electron desktop app (win-unpacked, agent payload embedded)
  runtime/          pointer/README (payload lives in app\resources\agent-payload)
  skills-bundle/    skills, optional-skills, plugins, third-party skills
  config/           config.yaml.template, providers.local.yaml
  launcher/         HermesPortable.exe/.cmd, setup.ps1, verify-offline.ps1,
                    recover-gateway.ps1, diagnose-backend.ps1, update-offline.ps1
  docs/             this quickstart + architecture docs
  manifest.json     bundle metadata (version, commit, components)
  checksums.sha256  integrity list
```

## 2. Install (first run)
1. Extract the ZIP to a local NTFS folder, e.g. `D:\hermes-desktop`.
2. Run the wizard:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File launcher\setup.ps1
   ```
   - Choose `data_root` (HERMES_HOME: sessions, memories, skills state)
   - Choose `work_root` (agent working directory)
   - Set local model base URL (default `http://127.0.0.1:11434/v1` = Ollama)
   - Set `gateway_port` if 8942 conflicts with existing services:
     `setup.ps1 -GatewayPort 9100` (pick any free port; avoid 8642/8643/9119/9120/5678/8080/8090/10001-10006 on WindyPC)
3. Verify:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File launcher\verify-offline.ps1
   ```

## 3. Launch
- Double-click `launcher\HermesPortable.exe`, or
- `launcher\HermesPortable.cmd` (no compile needed), or
- run the `app\hermes-*.exe` directly (the name carries the short commit, e.g. `app\hermes-aeae002.exe`).

## 4. Local model
Edit `data\config.yaml`:
```yaml
model:
  provider: openai-compatible
  base_url: http://127.0.0.1:11434/v1   # Ollama
  model: qwen3:14b
```
LAN presets available in `config\providers.local.yaml` (LM Studio :1234, llama.cpp :8080, LAN vLLM 100.106.91.39:8001).
If no model server exists, the bundled `llamacpp-cpu` tool can serve a GGUF locally.

## 5. Updating on an air-gapped machine
Copy a new bundle ZIP to the machine (USB/internal share), then:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File launcher\update-offline.ps1 -Zip D:\updates\Hermes-Offline-0.23.0-win-x64.zip
```
The updater: validates manifest + checksums, refuses downgrades, backs up the old install, applies components, re-seals the payload, and runs verification.

## 6. If the backend check never finishes ("Checking…")

Symptom: the window opens but the status pill / Capabilities panel stays on
"Checking execution backends…" or "Checking gateway" forever, and no chat works.

Run the diagnostic first (read-only, changes nothing):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File launcher\diagnose-backend.ps1
```

It reports which launcher build you have, every `HERMES_HOME` on the machine, how many
gateway processes are running and in which Windows logon session, and how long
`hermes gateway ensure --json` takes. The desktop gives the gateway **60 s + 15 s grace**;
a cold start normally takes 10–20 s, so anything over that shows up as a hang.

The four causes seen on fresh Windows 11 machines:

1. **Unpatched bundle.** The old `Hermes-Offline-0.22.5-offline-win-x64.zip` shipped a 619-byte
   `HermesPortable.cmd` that did not clear gateway state and pointed
   `HERMES_RUNTIME_DIR` at `runtime\` (a README pointer, not the payload). The
   `1.0.6-offline` bundle in this project ships the corrected launcher, so this cause only
   applies to installs carried over from the older ZIP (the 0.22.5 ZIPs have been removed
   from `artifacts\`); if you still have one on a target machine, run
   `apply-fix.ps1 -Root <install>` from `offline-fix-kit`.
2. **More than one gateway.** Hermes supports exactly one gateway process per machine.
   Every extra install folder (`C:\hermes-test`, `%USERPROFILE%\.hermes`,
   `%LOCALAPPDATA%\hermes`, old `test-install*`) spawns its own detached gateway, and the
   desktop refuses ones from another logon session with `gateway_other_session` — it then
   retries every 60 s indefinitely.
3. **Stale bookkeeping** in `data\gateway.pid` / `gateway.lock` / `gateway_state.json`
   pointing at a dead PID.
4. **Antivirus first-scan cost.** The payload has ~62,000 files including a full CPython
   3.14 venv. Defender real-time scanning of that tree on first launch can push the cold
   gateway boot past the deadline. Add an exclusion for the install folder.

Repair:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File launcher\recover-gateway.ps1 -AllHomes -StopForeign -TelegramOff
powershell -NoProfile -ExecutionPolicy Bypass -File launcher\verify-offline.ps1
launcher\HermesPortable.cmd
```

Optional pre-warm (makes the desktop attach instantly on the next launch):

```powershell
$env:HERMES_HOME = "<install>\data"
<install>\app\resources\agent-payload\bin\hermes.exe gateway ensure --json --timeout 180
```

## 7. Offline rules
- 29 skills are offline-capable and enabled; 156 network-dependent skills are shipped but disabled by default (re-scanned for commit `aeae002b2fc` with `scripts\skill_scan.py`).
- Web toolsets are off (`toolsets.web: false`).
- No cloud provider keys are required or used.

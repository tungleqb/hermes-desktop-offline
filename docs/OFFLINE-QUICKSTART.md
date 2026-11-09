# Hermes Desktop Offline — Quick Start (air-gapped Windows)

## 1. What you get
A portable ZIP bundle:
```
Hermes-Offline-0.22.5-offline-win-x64.zip
├── app/              Electron desktop app (win-unpacked, agent payload embedded)
├── runtime/          pointer/README (payload lives in app\resources\agent-payload)
├── skills-bundle/    skills, optional-skills, plugins, third-party skills
├── config/           config.yaml.template, providers.local.yaml
├── launcher/         HermesPortable.exe, HermesPortable.cmd, setup.ps1,
│                     verify-offline.ps1, recover-gateway.ps1, update-offline.ps1
├── docs/             this quickstart + architecture docs
├── manifest.json     bundle metadata (version, commit, components)
└── checksums.sha256  integrity list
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
3. Verify:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File launcher\verify-offline.ps1
   ```

## 3. Launch
- Double-click `launcher\HermesPortable.exe`, or
- `launcher\HermesPortable.cmd` (no compile needed), or
- run `app\hermes-bf0203a.exe` directly.

Always prefer the launcher. It pins `HERMES_HOME` to the bundle's `data\` folder,
clears stale gateway bookkeeping (`gateway.pid`, `gateway.lock`, `gateway_state.json`,
`gateway-starts.log`, `active_profile`) and strips leftover `hermes` entries from `PATH`
before starting the app. Launching `app\hermes-bf0203a.exe` directly inherits whatever
`HERMES_HOME` / `PATH` the machine has, which is the usual cause of "Hermes couldn't start".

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

## 6. If Hermes won't start ("Hermes couldn't start")

Symptom:

```
Error invoking remote method 'hermes:connection':
Error: hermes gateway ensure produced no result (exit 1).
Update Hermes or check the profile, then retry.
```

or, in `data\logs\gateway.log`, lines such as
`control pipe server PID <n> refused as gateway_other_session`.

This is almost always one of two things on a Windows machine:

1. **Stale gateway bookkeeping** — `data\gateway.pid` / `gateway.lock` /
   `gateway_state.json` still point at a gateway process that no longer exists, so
   discovery probes a dead control pipe and gives up.
2. **More than one gateway running** — every copy of the bundle on the machine spawns
   its own detached gateway. Hermes supports exactly **one** gateway process per machine
   (all profiles share it), so extra copies from old `test-install*` folders or a second
   `HERMES_HOME` collide.

Run the recovery sweep (it never deletes chats, memories or settings):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File launcher\recover-gateway.ps1 -StopForeign -TelegramOff
```

Useful flags:

| Flag | Meaning |
|---|---|
| `-DryRun` | Report what would be cleaned, change nothing |
| `-AllHomes` | Sweep every Hermes home found on the machine, not just `data\` |
| `-StopForeign` | Terminate gateway processes that are not the recorded owner |
| `-TelegramOff` | Set `telegram.enabled: false` so a revoked bot token cannot abort startup |
| `-NoEnsure` | Clean state but do not start a gateway (faster) |
| `-Quiet` | Only print the final verdict |

Then verify:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File launcher\verify-offline.ps1
```

The last check runs `hermes gateway ensure --json` and PASSes only when the gateway
reports `"state": "ready"` and prints its loopback endpoint.

### Notes that matter offline

- The gateway HTTP port is **ephemeral** (the OS picks it). `gateway_port` in
  `config\hermes-portable.ini` and any `gateway.port` in `config.yaml` are advisory and
  are not used by the desktop app — do not try to reserve a port.
- A messaging platform with a bad credential (for example a revoked Telegram bot token)
  makes the gateway exit with a non-retryable startup conflict, which surfaces as the
  same "couldn't start" banner. Keep platform tokens out of `config.yaml` unless the
  platform is actually used.
- `HERMES_HOME` set in the Windows user environment overrides the bundle. The launcher
  overrides it for the app process; if you want it fixed permanently, run `launcher\setup.ps1`
  and use the `data_root` it writes.
- To restore an older session history, use the official backup archive:
  ```powershell
  launcher\..\app\resources\agent-payload\bin\hermes.exe import session-backup.zip --force
  ```
  with `HERMES_HOME` pointed at your `data\` folder. Import deliberately skips
  `gateway.pid`, `gateway.lock` and `gateway_state.json`, so it cannot re-introduce
  stale gateway state.

## 7. Offline rules
- 31 skills are offline-capable and enabled; 180 network-dependent skills are shipped but disabled by default.
- Web toolsets are off (`toolsets.web: false`).
- No cloud provider keys are required or used.

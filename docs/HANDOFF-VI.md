# Fix offline: hướng dẫn copy sang máy offline (Tiếng Việt)

Ngày sửa: 2026-11-08. Bundle chuẩn: `D:\dev\hermes-desktop-offline\final-check`
ZIP đã vá: `D:\dev\hermes-desktop-offline\artifacts\Hermes-Offline-0.22.5-offline-win-x64.patched.zip`

## 1. Nguyên nhân lỗi "Hermes couldn't start"

Có **2 nguyên nhân**, cả hai đều xảy ra trên máy offline:

**(a) Có nhiều gateway Hermes chạy cùng lúc, trong đó một gateway nằm ở session Windows khác (session 0).**
Desktop chỉ cho phép kết nối với gateway trong **đúng session đăng nhập hiện tại**. Gateway ở session 0 (task chạy lúc boot) bị chặn với mã
`gateway_other_session`. Desktop không tự khởi gateway được → `hermes gateway ensure` không trả kết quả → banner "Hermes couldn't start".
`gateway.log` trên máy này ghi lại đúng pattern đó:
`control pipe server PID ... refused as gateway_other_session: pipe owner S-1-5-32-544, server session 0, own session 1`.

**(b) Tên profile bị "pin" trong cấu hình desktop mà profile đó không tồn tại.**
Khi desktop gọi `hermes gateway ensure --profile <tên>` và tên profile không có trong `<HERMES_HOME>\profiles\`, CLI in ra:
`Profile '<tên>' does not exist...` và **exit 1** — đúng câu "hermes gateway ensure produced no result (exit 1). Update Hermes or check the profile".
Nguyên nhân: file `active_profile` / `active-profile.json` còn giữ tên profile cũ.

Ngoài ra: `HERMES_HOME` trong Registry user trỏ tới nhiều thư mục khác nhau (`C:\hermes-test`, `C:\Users\WindyPC\.hermes`, ...). Mỗi thư mục có gateway riêng → 16 gateway chạy song song. Hermes chỉ hỗ trợ **một gateway cho toàn máy**.

## 2. Files cần copy sang máy offline (ghi đè vào cùng vị trí)

Lấy từ `final-check\`:

| File | Vai trò |
|---|---|
| `launcher\HermesPortable.exe` | Launcher đã hardening: pin `HERMES_HOME`, xoá state cũ, phát hiện gateway ở session khác |
| `launcher\HermesPortable.dll`, `.runtimeconfig.json`, `.deps.json` | **Phải copy kèm** — thiếu 3 file này .exe không chạy |
| `launcher\HermesPortable.cmd` | Fallback không cần compile |
| `launcher\recover-gateway.ps1` | Script sửa lỗi (quan trọng nhất) |
| `launcher\verify-offline.ps1` | Kiểm tra bundle + health-check gateway |
| `launcher\setup.ps1` | Setup lần đầu |
| `launcher-src\HermesPortable.cs` | Source launcher |
| `docs\OFFLINE-QUICKSTART.md` | Hướng dẫn + section 6 "If Hermes won't start" |
| `docs\02_architecture.md` | Giải thích port gateway |
| `data\config.yaml` | Config đã chuẩn hoá (`_config_version: 51`, chỉ `127.0.0.1`) |
| `data\state.db` (+ `state.db-wal`, `state.db-shm`) | 72 phiên / 1121 message đã merge từ `.hermes` cũ |
| `data\sessions\` | Transcript 136 file |
| `checksums.sha256` | Manifest 91,299 entry, đã verify 0 mismatch |
| `app\resources\agent-payload\tools\llamacpp-vulkan-11671-win32-x64\` | Runtime Vulkan llama.cpp (thiếu trong bản ZIP gốc) |

Hoặc: dùng **ZIP đã vá** `Hermes-Offline-0.22.5-offline-win-x64.patched.zip` (1.88 GB) — nó đã chứa toàn bộ launcher mới, `recover-gateway.ps1`, docs mới và `checksums.sha256` tự cập nhật. ZIP gốc không có `data/` (data được tạo bởi `setup.ps1` trên máy đích), nên history 72 phiên phải copy riêng.

## 2b. Cập nhật bản install cũ mà KHÔNG mất session / skills

Install cũ: `D:\hermes_running\Hermes-Offline-0.22.5-offline-win-x64` (launch bằng `launcher\HermesPortable.cmd`).
Kit cập nhật: `artifacts\offline-fix-kit\` (hoặc `artifacts\offline-fix-kit.zip`, 106 KB).

Kit chỉ ghi đè **launcher + docs + checksums.sha256**. Nó **không** đụng tới `data\` (sessions, state.db, memories, skills, plugins, logs, backups), `work\`, `cache\`, `app\`, `runtime\`, `skills-bundle\`. Vì session và skill nằm trong `data\`, chúng được giữ nguyên 100%.

```powershell
# 1) Đóng Hermes hoàn toàn (taskbar / Task Manager)
# 2) Snapshot data (optional nhưng nên làm)
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\kit\apply-fix.ps1" `
  -Root "D:\hermes_running\Hermes-Offline-0.22.5-offline-win-x64" -DryRun

# 3) Apply
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\kit\apply-fix.ps1" `
  -Root "D:\hermes_running\Hermes-Offline-0.22.5-offline-win-x64" `
  -DataBackup -TelegramOff
```

Script tự: backup launcher cũ → copy 10 file launcher → refresh các dòng tương ứng trong `checksums.sha256` → kiểm tra đường dẫn trong `config\hermes-portable.ini` → thêm `_config_version: 51` vào `data\config.yaml` nếu thiếu → chạy `recover-gateway.ps1 -StopForeign` → chạy `verify-offline.ps1`.

**Lưu ý:** `.exe` mới cần `.dll`, `.runtimeconfig.json`, `.deps.json` đi kèm (install cũ chỉ có `.exe`). Nếu không muốn dùng `.exe`, `HermesPortable.cmd` đã hardening và chạy không cần compile.

Path chính thống khác (nếu muốn thay cả `app\`/`runtime\`/`skills-bundle\`):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\install\launcher\update-offline.ps1" `
  -Zip "D:\kit\Hermes-Offline-0.22.5-offline-win-x64.patched-final.zip" `
  -Component launcher -DataBackup
```

`update-offline.ps1` không bao giờ touch `data\`; `-Component launcher` chỉ thay launcher, giữ nguyên `app\`, `runtime\`, `skills-bundle\`. Skills do người dùng tạo nằm trong `data\skills\`, skills đi kèm bundle nằm trong `skills-bundle\skills\` — thay `skills-bundle` không xoá `data\skills`.

## 3. Chạy trên máy offline (thứ tự)

```powershell
# 1) Stop mọi gateway cũ và dọn state
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\path\to\final-check\launcher\recover-gateway.ps1" -StopForeign -TelegramOff

# 2) Kiểm tra bundle
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\path\to\final-check\launcher\verify-offline.ps1" -Root "D:\path\to\final-check"
# phải ra: 10 PASS / 0 FAIL và "gateway-ensure ready at http://127.0.0.1:<port>"

# 3) Khởi Hermes qua launcher (KHÔNG chạy app\hermes-bf0203a.exe trực tiếp)
D:\path\to\final-check\launcher\HermesPortable.exe
```

**Vì sao phải dùng launcher:** launcher đặt `HERMES_HOME` = `<bundle>\data`, xoá `gateway.pid`, `gateway.lock`, `gateway_state.json`, `gateway-starts.log`, `active_profile`, và scrub PATH. Nếu chạy `app\hermes-bf0203a.exe` trực tiếp, desktop sẽ dùng `HERMES_HOME` trong Registry → trỏ tới home cũ → lỗi.

## 4. Flags của recover-gateway.ps1

| Flag | Tác dụng |
|---|---|
| `-Root <dir>` | Root bundle (default: thư mục chứa script) |
| `-DataHome <dir>` | Home chính (default: `<Root>\data`) |
| `-AllHomes` | Dọn cả mọi HERMES_HOME tìm thấy (`.hermes`, `AppData\Local\hermes`, `C:\hermes-test`, `test-install*`) |
| `-StopForeign` | Kill gateway ở session Windows khác và gateway trùng (chỉ giữ 1) |
| `-TelegramOff` | Set `telegram.enabled: false` (token đã revoked → gateway exit 6 "draining") |
| `-DryRun` | Chỉ báo, không thay đổi |
| `-Quiet` | Ít output |
| `-NoEnsure` | Không chạy `gateway ensure` |

## 5. Nếu vẫn lỗi

1. `recover-gateway.ps1 -AllHomes -StopForeign -TelegramOff` rồi launch lại qua launcher.
2. Mở `data\logs\desktop.log` và `data\logs\gateway.log`, tìm `gateway_other_session` hoặc `does not exist`.
3. Nếu banner nói "check the profile": xoá `<data>\active_profile` và `%APPDATA%\HermesBundledCommitbf0203a\active-profile.json` (desktop sẽ tự tạo lại).
4. Restore history: `hermes.exe backup` rồi `hermes.exe import session-backup.zip --force` (import tự bỏ qua `gateway.pid`, `gateway.lock`, `gateway_state.json`).

## 6. Note quan trọng

* Port gateway **không cố định** — OS cấp port ephemeral trên `127.0.0.1`. `gateway_port` trong `config\hermes-portable.ini` chỉ là advisory, desktop không đọc nó.
* `multiplex_profiles` không thể tắt: Hermes chỉ cho **1 gateway cho toàn máy**. Vì thế không được install nhiều bản Hermes song song.
* `gateway stop` không kill gateway detached — phải dùng `-StopForeign`.
* `HERMES_OFFLINE` và `HERMES_BUNDLED_SKILLS` không được Electron/payload đọc (inert).

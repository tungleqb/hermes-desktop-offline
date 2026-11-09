@echo off
rem Fallback launcher (no compile needed). Sets env and starts the app exe in app\.
rem
rem It pins HERMES_HOME to this bundle's data directory, clears gateway bookkeeping
rem left behind by a crashed or foreign-session gateway, and strips stray "hermes"
rem entries from PATH so the desktop cannot resolve a different install. All three are
rem what makes "hermes gateway ensure produced no result" happen on an offline box.
set ROOT=%~dp0..
set HERMES_HOME=%ROOT%\data
set HERMES_RUNTIME_DIR=%ROOT%\app\resources\agent-payload
set HERMES_BUNDLED_SKILLS=%ROOT%\skills-bundle\skills
set HERMES_OPTIONAL_SKILLS=%ROOT%\skills-bundle\optional-skills
set HERMES_BUNDLED_PLUGINS=%ROOT%\skills-bundle\plugins
set HERMES_OFFLINE=1
set PYTHONUTF8=1
set HERMES_PORTABLE_ROOT=%ROOT%

if not exist "%HERMES_HOME%" mkdir "%HERMES_HOME%"

rem Clear gateway state that survived a crash. gateway.lock is held open by a live
rem gateway, so a failed delete here is expected and harmless.
for %%f in (gateway.pid gateway.lock gateway_state.json gateway-starts.log active_profile) do (
  if exist "%HERMES_HOME%\%%f" del /q "%HERMES_HOME%\%%f" 2>nul
)

rem Drop PATH segments that point at another Hermes install.
for /f "delims=" %%s in ('powershell -NoProfile -Command "($env:PATH -split ';' ^| Where-Object { $_ -notmatch 'hermes' -and $_.Trim() }) -join ';'"') do set PATH=%%s

set APP_EXE=
for %%f in ("%ROOT%\app\*.exe") do (set APP_EXE=%%f)
if "%APP_EXE%"=="" (
  echo ERROR: no *.exe found in app\. Run launcher\setup.ps1 first.
  exit /b 1
)

echo HERMES_HOME = %HERMES_HOME%
start "" "%APP_EXE%"

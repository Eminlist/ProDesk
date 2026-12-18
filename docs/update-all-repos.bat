@echo off
rem Updates ALL GitHub repositories of the account into E:\Claude (clones the missing ones).
rem Run it once by double click: it also sets up an automatic update (every hour and at sign-in).
rem Needs: Git and the GitHub CLI (gh).
set "ROOT=E:\Claude"
set "OWNER=Eminlist"
set "SELF=%~f0"
rem Programs installed a moment ago are not in this window's PATH yet: add their usual folders.
set "PATH=%PATH%;C:\Program Files\Git\cmd;C:\Program Files\GitHub CLI"
set "FAILED="
set "AUTO="
if /i "%~1"=="auto" set "AUTO=1"
if not exist "%ROOT%" mkdir "%ROOT%"

if defined AUTO goto :autorun
call :main
pause
exit /b 0

:autorun
call :main > "%ROOT%\update-log.txt" 2>&1
exit /b 0

:main
where git >nul 2>nul
if errorlevel 1 goto :nogit
where gh >nul 2>nul
if errorlevel 1 goto :nogh
gh auth status >nul 2>nul
if errorlevel 1 goto :noauth

:ready
gh auth setup-git
for /f "usebackq delims=" %%R in (`gh repo list %OWNER% --limit 500 --json name --jq ".[].name"`) do call :sync "%%R"
echo.
echo ----------------------------------------
if defined FAILED echo Problem olan repolar:%FAILED%
if defined FAILED echo Yerli deyisiklik ola biler. Yalniz yeni olanlar yenilenir.
if not defined FAILED echo Hamisi yenilendi.
if not defined AUTO call :schedule
exit /b 0

:nogit
echo Git tapilmadi.
if defined AUTO exit /b 1
echo Git qurulur...
winget install --id Git.Git -e --accept-source-agreements --accept-package-agreements
echo.
echo Qurasdirma bitdi. Bu pencereni baglayin ve faylin ozunu yeniden acin.
exit /b 1

:nogh
echo GitHub CLI qurulur...
if defined AUTO exit /b 1
winget install --id GitHub.cli -e --accept-source-agreements --accept-package-agreements
echo.
echo Qurasdirma bitdi. Bu pencereni baglayin ve faylin ozunu yeniden acin.
exit /b 1

:noauth
echo GitHub-a giris yoxdur.
if defined AUTO exit /b 1
gh auth login
gh auth status >nul 2>nul
if errorlevel 1 exit /b 1
goto :ready

:sync
set "NAME=%~1"
set "DIR=%ROOT%\%NAME%"
if exist "%DIR%\.git" goto :update
echo.
echo [yeni] %NAME%
gh repo clone %OWNER%/%NAME% "%DIR%"
if errorlevel 1 set "FAILED=%FAILED% %NAME%"
goto :eof

:update
echo.
echo [yenile] %NAME%
git -C "%DIR%" fetch --all --prune
git -C "%DIR%" pull --ff-only
if errorlevel 1 set "FAILED=%FAILED% %NAME%"
goto :eof

:schedule
rem Hidden launcher + two scheduled tasks (every hour, and when you sign in).
> "%ROOT%\run-hidden.vbs" echo CreateObject("WScript.Shell").Run "cmd /c ""%SELF%"" auto", 0, False
schtasks /create /tn "ProDesk Repo Sync (hourly)" /tr "wscript.exe %ROOT%\run-hidden.vbs" /sc hourly /f >nul
if errorlevel 1 echo Avtomatik yenileme qosulmadi ^(saatliq^).
schtasks /create /tn "ProDesk Repo Sync (logon)" /tr "wscript.exe %ROOT%\run-hidden.vbs" /sc onlogon /f >nul
if errorlevel 1 echo Giriste yenileme qosulmadi ^(Administrator kimi ac^).
echo Avtomatik yenileme: her saat. Log: %ROOT%\update-log.txt
exit /b 0

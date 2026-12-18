@echo off
chcp 65001 >nul
set "AUTO="
if /i "%~1"=="auto" set "AUTO=1"
rem Scheduled (automatic) runs skip the banner and the administrator prompt.
if defined AUTO goto :start
color 0B
mode con:cols=65 lines=20
title BY EMiN™
setlocal enabledelayedexpansion

for /f "tokens=2 delims==" %%i in ('wmic os get localdatetime /value') do set "dt=%%i"
set "year=%dt:~0,4%"

:: Administrator hüquqları yoxlanılır
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo Set UAC = CreateObject^("Shell.Application"^) > "%temp%\getadmin.vbs"
    echo UAC.ShellExecute "%~s0", "", "", "runas", 1 >> "%temp%\getadmin.vbs"
    cscript //nologo "%temp%\getadmin.vbs"
    del "%temp%\getadmin.vbs"
    exit /B
)

:banner
cls
echo =================================================================
echo.
echo     P   	  ███████╗ ███╗   ███╗ ██╗ ███╗   ██╗
echo     A    	  ██╔════╝ ████╗ ████║   ║ ████╗  ██║
echo     N    	  █████╗   ██╔████╔██║ ██║ ██╔██╗ ██║
echo     T    	  ██╔══╝   ██║╚██╔╝██║ ██║ ██║╚██╗██║
echo     E    	  ███████╗ ██║ ╚═╝ ██║ ██║ ██║ ╚████║
echo     R   	  ╚══════╝ ╚═╝     ╚═╝ ╚═╝ ╚═╝  ╚═══╝   704
echo     A          
echo =================================================================
echo                 Hazırladı      •Emin™                            
echo                  (C) 2008 - %year%
echo =================================================================
echo == Username       :   %USERNAME% /\ %USERDOMAIN%
FOR /F "skip=2 tokens=2,*" %%A IN ('reg.exe query "HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\0" /v "ProcessorNameString" 2^>nul') DO set "CPUModel=%%B"
echo == CPU modeli     :   !CPUModel!
echo == Nüvə sayı      :   %NUMBER_OF_PROCESSORS% 

:: Get CPU speed without trailing characters
for /f "tokens=2 delims==" %%i in ('wmic cpu get CurrentClockSpeed /value ^| findstr /r /v "^$"') do (
    set "cpu_speed=%%i"
    set "cpu_speed=!cpu_speed:~0,-1!"
)
echo == CPU Sürəti     :   !cpu_speed! (MHz)

FOR /F "skip=2 tokens=2,*" %%A IN ('reg.exe query "HKLM\SYSTEM\HardwareConfig\Current" /v "BaseBoardProduct" 2^>nul') DO set "Mainboard=%%B"
FOR /F "skip=2 tokens=2,*" %%A IN ('reg.exe query "HKLM\SYSTEM\HardwareConfig\Current" /v "SystemManufacturer" 2^>nul') DO set "Manufacturer=%%B"
FOR /F "skip=2 tokens=2,*" %%A IN ('reg.exe query "HKLM\SYSTEM\HardwareConfig\Current" /v "BIOSVersion" 2^>nul') DO set "BIOS=%%B"

echo == Ana kart       :   !Mainboard!
echo == BIOS versiyası :   !BIOS!

echo =================================================================
timeout /t 0 /nobreak >nul
endlocal

cls
mode con cols=75 lines=30

:start
rem Updates ALL GitHub repositories of the account into E:\Claude (clones the missing ones).
rem Run it once by double click: it also sets up an automatic update (every hour and at sign-in).
rem Needs: Git and the GitHub CLI (gh).
set "ROOT=E:\Claude"
set "OWNER=Eminlist"
set "SELF=%~f0"
rem Programs installed a moment ago are not in this window's PATH yet: add their usual folders.
set "PATH=%PATH%;C:\Program Files\Git\cmd;C:\Program Files\GitHub CLI"
set "FAILED="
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

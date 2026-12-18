@echo off
rem Updates ALL GitHub repositories of the account into E:\Claude (clones the missing ones).
rem Needs: Git and the GitHub CLI (gh). Run by double click.
set "ROOT=E:\Claude"
set "OWNER=Eminlist"
set "FAILED="

where git >nul 2>nul
if errorlevel 1 (
  echo Git tapilmadi. Evvelce Git qurasdir: https://git-scm.com/download/win
  pause
  exit /b 1
)

where gh >nul 2>nul
if errorlevel 1 (
  echo GitHub CLI qurulur...
  winget install --id GitHub.cli -e --accept-source-agreements --accept-package-agreements
  echo.
  echo Qurasdirma bitdi. Bu pencereni baglayin ve faylini yeniden acin.
  pause
  exit /b 0
)

gh auth status >nul 2>nul
if errorlevel 1 gh auth login
gh auth setup-git

if not exist "%ROOT%" mkdir "%ROOT%"

for /f "usebackq delims=" %%R in (`gh repo list %OWNER% --limit 500 --json name --jq ".[].name"`) do call :sync "%%R"

echo.
echo ----------------------------------------
if defined FAILED (
  echo Problem olan repolar:%FAILED%
  echo ^(Yerli deyisiklik ola biler. Yalniz yeni olanlar yenilenir.^)
) else (
  echo Hamisi yenilendi.
)
pause
exit /b 0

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

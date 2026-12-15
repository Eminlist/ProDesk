# A-Desk — status (no secrets here)

A-Desk is the A-SERVICE remote-desktop program ("A-SERVICE Remote"), built from the official
RustDesk 1.5.5 source (AGPL-3.0, see LICENCE). The portable output is `A-Service_Remote_x64.exe`.

## What differs from upstream
- Server: `desk.protechtor.app` (A record -> 132.145.249.53, DNS only). Server public key
  `wJZRD2f8zKJwFcUwF420Tbg63TVbPyWfc9ETpwlXGdg=` is set in `libs/hbb_common/src/config.rs`.
- Name: `APP_NAME = "A-Service_Remote"` (config.rs). RustDesk's own `translate()` swaps the brand in all UI text.
- Updates: `do_check_software_update()` in `src/common.rs` returns immediately. The program never updates
  itself; the A-SERVICE main app replaces the exe (SHA-256 checked).
- Look: new icons (`res/`, `flutter/assets/icon.png`, `logo.png`, `flutter/windows/runner/resources/app_icon.ico`),
  Windows version strings (`flutter/windows/runner/Runner.rc`), home left pane uses `flutter/assets/a_desk_bg.jpg`
  on a dark theme. Source images are in `branding/`.
- CI: upstream workflows are parked in `.github/upstream-workflows/` (they do not run).
  `.github/workflows/a-desk-windows.yml` (manual) builds the exe; it signs only if the repository secrets
  `SIGN_PFX_BASE64` and `SIGN_PFX_PASSWORD` exist.

- First launch on Windows installs the program in the background (UAC prompt once) into
  `C:\Program Files\A-Service_Remote` and opens the installed copy
  (`auto_install_or_launch_installed()` in `src/platform/windows.rs`, called from `src/core_main.rs`).
  Later launches of a portable copy hand over to the installed one. If installation fails it runs portable.
- Android: app id `app.protechtor.adesk`, name "A-SERVICE Remote", workflow `a-desk-android.yml` builds the signed
  `A-Service_Remote_arm64.apk`. Signing key: repo secrets `ANDROID_*`; backup on Emin's PC in `.ssh\a-desk_android`.

## Server (Oracle Cloud, Frankfurt)
- VM `a-desk`, Ubuntu 24.04, public IP 132.145.249.53 (ephemeral), user `ubuntu`.
- Docker containers `a-desk-hbbs` and `a-desk-hbbr`, data in `/opt/a-desk`.
- Open ports: TCP 21115-21119, UDP 21116 (Oracle security list + iptables, rules before the REJECT rule).
- Server key pair backup lives only on Emin's PC (`.ssh\a-desk_server_keys`). Never commit it.

## Known limits / todo
- Internal file `librustdesk.dll` keeps its name (renaming touches several build files).
- Code-signing certificate not bought yet.
- Windows build not verified yet until the first workflow run succeeds.
- Upstream updates: nothing happens automatically. To take a newer RustDesk, merge its tag into this repo on request.

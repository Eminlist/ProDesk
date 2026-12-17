// ProDesk: "restart in safe mode (with networking)" for the controlled Windows computer.
// The controller sends a marker chat message, then the normal restart request. Before the restart we
// set the safe boot flag and register two ways to clear it again (a RunOnce entry and a check when our
// service starts), so the next restart is a normal one and the computer never stays in safe mode.

#[cfg(windows)]
use std::time::Duration;
use std::{sync::Mutex, time::Instant};

pub const TRIGGER: &str = "\u{200B}prodesk-safe-restart";

static ARMED: Mutex<Option<Instant>> = Mutex::new(None);

/// Called when the marker chat message arrives.
pub fn arm() {
    if let Ok(mut armed) = ARMED.lock() {
        *armed = Some(Instant::now());
    }
}

#[cfg(windows)]
fn run(program: &str, args: &[&str]) -> bool {
    use std::os::windows::process::CommandExt;
    std::process::Command::new(program)
        .args(args)
        .creation_flags(0x0800_0000) // CREATE_NO_WINDOW
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// Called right before a restart request is carried out.
#[cfg(windows)]
pub fn prepare_if_armed() {
    let armed = ARMED
        .lock()
        .ok()
        .and_then(|mut a| a.take())
        .map(|t| t.elapsed() < Duration::from_secs(15))
        .unwrap_or(false);
    if !armed {
        return;
    }
    let app = crate::get_app_name();
    let service_key = format!(
        r"HKLM\SYSTEM\CurrentControlSet\Control\SafeBoot\Network\{}",
        app
    );
    let once_key = r"HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce";
    let ok = run("reg", &["add", &service_key, "/ve", "/d", "Service", "/f"])
        && run(
            "reg",
            &[
                "add",
                once_key,
                "/v",
                "*ProDeskSafeBootOff",
                "/t",
                "REG_SZ",
                "/d",
                "cmd /c bcdedit /deletevalue {current} safeboot",
                "/f",
            ],
        )
        && run("bcdedit", &["/set", "{current}", "safeboot", "network"]);
    if ok {
        hbb_common::log::info!("Safe mode restart prepared");
    } else {
        hbb_common::log::error!("Safe mode restart could not be prepared; restarting normally");
        let _ = run("bcdedit", &["/deletevalue", "{current}", "safeboot"]);
        let _ = run(
            "reg",
            &["delete", once_key, "/v", "*ProDeskSafeBootOff", "/f"],
        );
    }
}

/// Called once when our server starts: in safe mode, clear the safe boot flag so the next restart is normal.
#[cfg(windows)]
pub fn on_start() {
    // SM_CLEANBOOT = 67: 0 normal boot, 1 safe mode, 2 safe mode with networking
    let clean_boot = unsafe { winapi::um::winuser::GetSystemMetrics(67) };
    if clean_boot != 0 {
        let _ = run("bcdedit", &["/deletevalue", "{current}", "safeboot"]);
    }
}

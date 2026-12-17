// ProDesk: the "Emin" work folder on the controlled computer's desktop.
// It is created when a "Clear connect" connection is accepted and deleted 30 seconds after the last
// connection ends (also after a network loss). A leftover folder is deleted at the next start.
// Only folders carrying our marker file are ever deleted, so a folder the user made is safe.

use std::{
    path::PathBuf,
    sync::atomic::{AtomicU64, Ordering},
    time::Duration,
};

const FOLDER: &str = "Emin";
const MARKER: &str = ".prodesk-temp";
const GRACE: Duration = Duration::from_secs(30);

static GENERATION: AtomicU64 = AtomicU64::new(0);

fn folder_path() -> Option<PathBuf> {
    let desktop = hbb_common::directories_next::UserDirs::new()
        .and_then(|u| u.desktop_dir().map(|d| d.to_path_buf()))
        .filter(|d| !d.to_string_lossy().to_lowercase().contains("systemprofile"))
        .or_else(|| crate::platform::get_active_user_home().map(|h| h.join("Desktop")))?;
    if desktop.exists() {
        Some(desktop.join(FOLDER))
    } else {
        None
    }
}

fn remove(path: &PathBuf) {
    if !path.join(MARKER).exists() {
        return;
    }
    for _ in 0..5 {
        if std::fs::remove_dir_all(path).is_ok() || !path.exists() {
            return;
        }
        std::thread::sleep(Duration::from_secs(2));
    }
}

/// Called when a connection is accepted.
pub fn on_connection_start(clear: bool) {
    if !clear {
        return;
    }
    GENERATION.fetch_add(1, Ordering::SeqCst);
    let Some(path) = folder_path() else {
        return;
    };
    if path.exists() {
        return;
    }
    if std::fs::create_dir_all(&path).is_ok() {
        let _ = std::fs::write(path.join(MARKER), b"");
    }
}

/// Called when a connection ended; `remaining` is the number of connections still open.
pub fn on_connection_end(remaining: usize) {
    if remaining > 0 {
        return;
    }
    let generation = GENERATION.load(Ordering::SeqCst);
    std::thread::spawn(move || {
        std::thread::sleep(GRACE);
        if GENERATION.load(Ordering::SeqCst) == generation {
            if let Some(path) = folder_path() {
                remove(&path);
            }
        }
    });
}

/// Called once when the server starts: removes a folder left over by a shut down computer.
pub fn cleanup_leftover() {
    if let Some(path) = folder_path() {
        remove(&path);
    }
}

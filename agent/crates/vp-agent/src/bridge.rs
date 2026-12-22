//! Link with the Vision-Pro add-on running inside a creative application (Blender).
//!
//! The add-on and the agent run as the same Windows user and talk through two small files in the
//! agent's data folder, one pair per application process: `state_<pid>.json` (written by the add-on:
//! current mode and brushes) and `command_<pid>.json` (written here: what the iPad asked for).
//! Nothing listens on the network.

use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::time::Duration;

/// The add-on rewrites its state at least every second.
const STALE_AFTER: Duration = Duration::from_secs(4);
const MAX_STATE_BYTES: u64 = 16 * 1024;
const MAX_NAME: usize = 64;
const MAX_RECENT: usize = 8;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AppState {
    /// Blender's `context.mode`, e.g. `SCULPT` or `EDIT_MESH`.
    pub mode: String,
    #[serde(default)]
    pub brush: String,
    /// Most recently used brushes of the current mode, newest first.
    #[serde(default)]
    pub recent: Vec<String>,
}

pub fn directory() -> PathBuf {
    crate::paths::data_dir().join("bridge")
}

fn clean(name: &str) -> bool {
    !name.is_empty() && name.chars().count() <= MAX_NAME && !name.chars().any(char::is_control)
}

/// The fresh, well-formed state published by the process `pid`, if any.
pub fn read_state(directory: &Path, pid: u32) -> Option<AppState> {
    let path = directory.join(format!("state_{pid}.json"));
    let meta = std::fs::metadata(&path).ok()?;
    let age = meta.modified().ok()?.elapsed().unwrap_or_default();
    if meta.len() > MAX_STATE_BYTES || age > STALE_AFTER {
        return None;
    }
    let mut state: AppState = serde_json::from_slice(&std::fs::read(path).ok()?).ok()?;
    if !clean(&state.mode) {
        return None;
    }
    if !clean(&state.brush) {
        state.brush.clear();
    }
    state.recent.retain(|name| clean(name));
    state.recent.truncate(MAX_RECENT);
    Some(state)
}

/// Commands the add-on understands; anything else is refused here.
pub fn valid_command(command: &str, value: &str) -> bool {
    match command {
        "brush" => clean(value),
        "mode" => matches!(
            value,
            "OBJECT" | "EDIT" | "SCULPT" | "PAINT_WEIGHT" | "PAINT_VERTEX" | "PAINT_TEXTURE"
        ),
        "select" => matches!(value, "VERT" | "EDGE" | "FACE"),
        "add" => matches!(
            value,
            "CUBE" | "UV_SPHERE" | "ICO_SPHERE" | "CYLINDER" | "PLANE" | "CONE" | "TORUS" | "EMPTY"
        ),
        _ => false,
    }
}

/// Hands one command to the add-on of the process `pid`.
pub fn send_command(directory: &Path, pid: u32, command: &str, value: &str) -> std::io::Result<()> {
    if !valid_command(command, value) {
        return Err(std::io::Error::from(std::io::ErrorKind::InvalidInput));
    }
    std::fs::create_dir_all(directory)?;
    let body =
        serde_json::json!({ "id": crate::util::now_ms(), "command": command, "value": value });
    crate::paths::write_atomic(
        &directory.join(format!("command_{pid}.json")),
        body.to_string().as_bytes(),
    )
}

const ADDON: &str = include_str!("../assets/vision_pro_bridge.py");
const ADDON_FILE: &str = "vision_pro_bridge.py";

fn startup_file(root: &Path, version: &str) -> PathBuf {
    root.join(version).join("scripts/startup").join(ADDON_FILE)
}

fn is_version(name: &str) -> bool {
    let mut parts = name.split('.');
    let number = |part: Option<&str>| {
        part.is_some_and(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit()))
    };
    number(parts.next()) && number(parts.next()) && parts.next().is_none()
}

/// Versions that have a user folder or are installed in Program Files.
fn blender_versions(user: &Path, programs: Option<&Path>) -> Vec<String> {
    let folders = |path: &Path| {
        std::fs::read_dir(path)
            .into_iter()
            .flatten()
            .flatten()
            .filter(|entry| entry.path().is_dir())
            .filter_map(|entry| entry.file_name().into_string().ok())
            .collect::<Vec<_>>()
    };
    let mut versions = folders(user);
    if let Some(programs) = programs {
        versions.extend(
            folders(programs)
                .into_iter()
                .filter_map(|name| name.strip_prefix("Blender ").map(str::to_string)),
        );
    }
    versions.retain(|name| is_version(name));
    versions.sort();
    versions.dedup();
    versions
}

fn programs_root() -> Option<PathBuf> {
    std::env::var_os("ProgramFiles").map(|base| PathBuf::from(base).join("Blender Foundation"))
}

fn apply_addon(user: &Path, programs: Option<&Path>, install: bool) {
    for version in blender_versions(user, programs) {
        let file = startup_file(user, &version);
        if !install {
            let _ = std::fs::remove_file(file);
        } else if !std::fs::read(&file).is_ok_and(|current| current == ADDON.as_bytes()) {
            let written = file
                .parent()
                .map_or(Ok(()), std::fs::create_dir_all)
                .and_then(|()| crate::paths::write_atomic(&file, ADDON.as_bytes()));
            if let Err(error) = written {
                tracing::warn!("Blender {version}: add-on not installed: {error}");
            }
        }
    }
}

/// The add-on follows the "detect the creative application" setting in every Blender of this user.
pub fn sync_addon(enabled: bool) {
    // An isolated data folder (tests) must not touch the user's Blender.
    if std::env::var_os("VISION_PRO_HOME").is_some() {
        return;
    }
    let user = std::env::var_os("APPDATA")
        .map(|base| PathBuf::from(base).join("Blender Foundation/Blender"));
    if let Some(user) = user {
        apply_addon(&user, programs_root().as_deref(), enabled);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn installs_updates_and_removes_the_addon_for_every_blender_version() {
        let root = std::env::temp_dir().join(format!("vp-addon-test-{}", std::process::id()));
        let (user, programs) = (root.join("user"), root.join("programs"));
        std::fs::create_dir_all(user.join("4.5")).unwrap();
        std::fs::create_dir_all(user.join("notes")).unwrap();
        std::fs::create_dir_all(programs.join("Blender 5.3")).unwrap();
        apply_addon(&user, Some(&programs), true);
        std::fs::write(startup_file(&user, "4.5"), "old").unwrap();
        apply_addon(&user, Some(&programs), true);
        for version in ["4.5", "5.3"] {
            assert_eq!(
                std::fs::read_to_string(startup_file(&user, version)).unwrap(),
                ADDON
            );
        }
        assert!(!user.join("notes/scripts").exists());
        apply_addon(&user, Some(&programs), false);
        assert!(!startup_file(&user, "5.3").exists());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn reads_only_well_formed_state_and_accepts_only_known_commands() {
        let dir = std::env::temp_dir().join(format!("vp-bridge-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(
            dir.join("state_7.json"),
            r#"{"mode":"SCULPT","brush":"Clay Strips","recent":["Smooth",""]}"#,
        )
        .unwrap();
        let state = read_state(&dir, 7).expect("state");
        assert_eq!(state.brush, "Clay Strips");
        assert_eq!(state.recent, ["Smooth"]);
        assert!(read_state(&dir, 8).is_none());
        std::fs::write(dir.join("state_9.json"), "not json").unwrap();
        assert!(read_state(&dir, 9).is_none());

        send_command(&dir, 7, "brush", "Grab").unwrap();
        assert!(dir.join("command_7.json").exists());
        assert!(send_command(&dir, 7, "python", "import os").is_err());
        assert!(!valid_command("mode", "anything"));
        let _ = std::fs::remove_dir_all(&dir);
    }
}

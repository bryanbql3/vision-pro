//! Foreground application detection, sleep prevention and DPI awareness.

use windows::core::PWSTR;
use windows::Win32::Foundation::{CloseHandle, HANDLE};
use windows::Win32::System::Power::{
    SetThreadExecutionState, ES_CONTINUOUS, ES_DISPLAY_REQUIRED, ES_SYSTEM_REQUIRED,
};
use windows::Win32::System::Threading::{
    OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows::Win32::UI::HiDpi::{
    SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};
use windows::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};

/// Physical-pixel coordinates are required for capture and input mapping. Safe to call repeatedly.
pub fn enable_dpi_awareness() {
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
}

/// Lower-case executable name of the foreground window's process, e.g. `blender.exe`.
pub fn foreground_executable() -> Option<String> {
    foreground_process().map(|(_, exe)| exe)
}

/// Process id and lower-case executable name of the foreground window.
pub fn foreground_process() -> Option<(u32, String)> {
    unsafe {
        let hwnd = GetForegroundWindow();
        if hwnd.0.is_null() {
            return None;
        }
        let mut pid = 0u32;
        GetWindowThreadProcessId(hwnd, Some(&mut pid));
        if pid == 0 {
            return None;
        }
        let process: HANDLE = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut buffer = [0u16; 1024];
        let mut size = buffer.len() as u32;
        let result = QueryFullProcessImageNameW(
            process,
            PROCESS_NAME_WIN32,
            PWSTR(buffer.as_mut_ptr()),
            &mut size,
        );
        let _ = CloseHandle(process);
        result.ok()?;
        let path = String::from_utf16_lossy(&buffer[..size as usize]);
        path.rsplit(['\\', '/'])
            .next()
            .map(|s| (pid, s.to_lowercase()))
    }
}

/// Built-in profile id for an executable (the iPad can still override with its own mapping).
pub fn profile_for(exe: &str) -> Option<&'static str> {
    match exe {
        "blender.exe" | "blender-launcher.exe" => Some("blender"),
        "maya.exe" | "mayabatch.exe" => Some("maya"),
        "zbrush.exe" | "zbrushcore.exe" => Some("zbrush"),
        "houdini.exe" | "houdinifx.exe" | "houdiniapprentice.exe" => Some("houdini"),
        "photoshop.exe" => Some("photoshop"),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::profile_for;

    #[test]
    fn maps_supported_creative_executables() {
        assert_eq!(profile_for("blender.exe"), Some("blender"));
        assert_eq!(profile_for("maya.exe"), Some("maya"));
        assert_eq!(profile_for("zbrush.exe"), Some("zbrush"));
        assert_eq!(profile_for("houdinifx.exe"), Some("houdini"));
        assert_eq!(profile_for("notepad.exe"), None);
    }
}

/// Keeps the display and system awake while held.
pub struct WakeLock;

impl WakeLock {
    pub fn acquire() -> WakeLock {
        unsafe {
            SetThreadExecutionState(ES_CONTINUOUS | ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED);
        }
        WakeLock
    }
}

impl Drop for WakeLock {
    fn drop(&mut self) {
        unsafe {
            SetThreadExecutionState(ES_CONTINUOUS);
        }
    }
}

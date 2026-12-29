//! Foreground application detection, sleep prevention and DPI awareness.

use windows::core::PWSTR;
use windows::Win32::Foundation::{CloseHandle, HANDLE};
use windows::Win32::System::Power::{
    SetThreadExecutionState, ES_CONTINUOUS, ES_DISPLAY_REQUIRED, ES_SYSTEM_REQUIRED,
};
use windows::Win32::Media::{timeBeginPeriod, timeEndPeriod};
use windows::Win32::System::Threading::{
    GetCurrentProcess, GetCurrentThread, OpenProcess, ProcessPowerThrottling,
    QueryFullProcessImageNameW, SetProcessInformation, SetThreadPriority, PROCESS_NAME_WIN32,
    PROCESS_POWER_THROTTLING_CURRENT_VERSION, PROCESS_POWER_THROTTLING_EXECUTION_SPEED,
    PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION, PROCESS_POWER_THROTTLING_STATE,
    PROCESS_QUERY_LIMITED_INFORMATION, THREAD_PRIORITY_HIGHEST,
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

/// Precise 1 ms timers while held. By default Windows wakes a waiting thread up to 15.6 ms late,
/// and slows down programs whose window is hidden: both would show as lag on the iPad.
pub struct PreciseTimers;

impl PreciseTimers {
    pub fn acquire() -> PreciseTimers {
        let state = PROCESS_POWER_THROTTLING_STATE {
            Version: PROCESS_POWER_THROTTLING_CURRENT_VERSION,
            ControlMask: PROCESS_POWER_THROTTLING_EXECUTION_SPEED
                | PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION,
            // Zero: neither kind of throttling applies to this process.
            StateMask: 0,
        };
        unsafe {
            let _ = SetProcessInformation(
                GetCurrentProcess(),
                ProcessPowerThrottling,
                std::ptr::from_ref(&state).cast(),
                std::mem::size_of_val(&state) as u32,
            );
            timeBeginPeriod(1);
        }
        PreciseTimers
    }
}

impl Drop for PreciseTimers {
    fn drop(&mut self) {
        unsafe {
            timeEndPeriod(1);
        }
    }
}

/// Keeps the calling thread responsive while a 3D application uses every processor core.
pub fn prioritize_thread() {
    unsafe {
        let _ = SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    }
}

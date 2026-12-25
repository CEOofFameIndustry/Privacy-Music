//! Small platform differences in one place (Linux / Windows / macOS).

/// A helper program: on Windows a copy next to privacy-music.exe wins (the zip ships yt-dlp.exe there),
/// otherwise the one on PATH. On Windows it never opens a console window.
pub fn command(program: &str) -> std::process::Command {
    #[allow(unused_mut)] // (Windows changes it)
    let mut c = std::process::Command::new(resolve(program));
    #[cfg(windows)] { use std::os::windows::process::CommandExt; c.creation_flags(CREATE_NO_WINDOW); }
    c
}
pub fn tokio_command(program: &str) -> tokio::process::Command {
    #[allow(unused_mut)]
    let mut c = tokio::process::Command::new(resolve(program));
    #[cfg(windows)] { c.creation_flags(CREATE_NO_WINDOW); }
    c
}
#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

fn resolve(program: &str) -> std::path::PathBuf {
    if let Some(p) = bundled(program) { return p }
    program.into()
}

/// A helper shipped next to the app (Windows zip), if present: "<name>\\<name>.exe" (an unpacked build, which starts
/// faster because it doesn't unpack itself into %TEMP% on every run) or "<name>.exe".
/// On Linux the one-command installer puts yt-dlp and deno next to the app (~/.local/lib/privacy-music); a system
/// package (Arch) uses the ones on PATH instead.
pub fn bundled(program: &str) -> Option<std::path::PathBuf> {
    let dir = std::env::current_exe().ok()?.parent()?.to_path_buf();
    if cfg!(windows) {
        [dir.join(program).join(format!("{program}.exe")), dir.join(format!("{program}.exe"))].into_iter().find(|p| p.exists())
    } else if cfg!(target_os = "macos") {
        // Privacy Music.app/Contents/MacOS/privacy-music: the helpers live in Contents/Resources
        // (yt-dlp as an unpacked build in its own folder, which starts faster than the single-file one).
        let res = dir.parent()?.join("Resources");
        [res.join(program).join(program), res.join(program)].into_iter().find(|p| p.is_file())
    } else {
        // Never pick up stray files from /usr/bin: only a private folder of ours counts.
        if !dir.ends_with("privacy-music") { return None }
        Some(dir.join(program)).filter(|p| p.is_file())
    }
}

/// Opens a link (mailto:, https:) in the system's default app.
pub fn open_url(url: &str) {
    #[cfg(windows)] { let _ = command("rundll32").args(["url.dll,FileProtocolHandler", url]).spawn(); }
    #[cfg(target_os = "macos")] { let _ = std::process::Command::new("open").arg(url).spawn(); }
    #[cfg(all(unix, not(target_os = "macos")))] { let _ = std::process::Command::new("xdg-open").arg(url).spawn(); }
}

// ---------- start at login ----------
/// Starts Privacy Music (hidden in the tray, `--tray`) when the user logs in. Only the user's own autostart entry is
/// written: ~/.config/autostart on Linux, the HKCU "Run" key on Windows, a LaunchAgent on macOS.
pub mod autostart {
    fn exe() -> Option<String> { std::env::current_exe().ok().map(|p| p.to_string_lossy().to_string()) }

    #[cfg(target_os = "linux")]
    fn file() -> Option<std::path::PathBuf> { directories::BaseDirs::new().map(|d| d.config_dir().join("autostart").join("privacy-music.desktop")) }
    #[cfg(target_os = "macos")]
    fn file() -> Option<std::path::PathBuf> { directories::BaseDirs::new().map(|d| d.home_dir().join("Library/LaunchAgents/app.privacymusic.desktop.plist")) }

    /// Is the entry really there (not just the setting)?
    pub fn enabled() -> bool {
        #[cfg(any(target_os = "linux", target_os = "macos"))]
        { return file().map_or(false, |f| f.exists()) }
        #[cfg(windows)]
        { return super::command("reg").args(["query", r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run", "/v", "PrivacyMusic"]).output().map_or(false, |o| o.status.success()) }
        #[allow(unreachable_code)]
        false
    }

    pub fn set(on: bool) -> bool {
        let Some(exe) = exe() else { return false };
        #[cfg(target_os = "linux")]
        {
            let Some(f) = file() else { return false };
            if !on { let _ = std::fs::remove_file(&f); return true }
            let _ = std::fs::create_dir_all(f.parent().unwrap());
            let body = format!("[Desktop Entry]\nType=Application\nName=Privacy Music\nExec=\"{exe}\" --tray\nIcon=privacy-music\nX-GNOME-Autostart-enabled=true\nNoDisplay=false\nComment=Starts in the tray\n");
            return std::fs::write(&f, body).is_ok();
        }
        #[cfg(target_os = "macos")]
        {
            let Some(f) = file() else { return false };
            if !on { let _ = std::fs::remove_file(&f); return true }
            let _ = std::fs::create_dir_all(f.parent().unwrap());
            let esc = exe.replace('&', "&amp;").replace('<', "&lt;");
            let body = format!(r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>app.privacymusic.desktop</string>
<key>ProgramArguments</key><array><string>{esc}</string><string>--tray</string></array>
<key>RunAtLoad</key><true/></dict></plist>
"#);
            return std::fs::write(&f, body).is_ok();
        }
        #[cfg(windows)]
        {
            let key = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
            let ok = if on { super::command("reg").args(["add", key, "/v", "PrivacyMusic", "/t", "REG_SZ", "/d", &format!("\"{exe}\" --tray"), "/f"]).status() }
                else { super::command("reg").args(["delete", key, "/v", "PrivacyMusic", "/f"]).status() };
            return ok.map_or(false, |s| s.success()) || !on;
        }
        #[allow(unreachable_code)]
        { let _ = (on, exe); false }
    }
}

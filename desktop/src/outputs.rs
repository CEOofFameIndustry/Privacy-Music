//! Choosing where the sound goes (speakers, headphones, HDMI, AirPlay speakers on Linux), from the player.
//! Linux: PipeWire / PulseAudio sinks; only this app's stream is moved, other apps keep theirs.
//! Windows / macOS: the system's output devices (opened directly by the audio engine).

#[derive(Clone, Debug, PartialEq)]
pub struct Output { pub id: String, pub name: String, /** the sound card, when `name` is only the part that tells outputs apart */ pub card: String }

/// Outputs to offer ("" = follow the system's choice).
pub fn list() -> Vec<Output> {
    #[cfg(target_os = "linux")]
    { linux::sinks() }
    #[cfg(not(target_os = "linux"))]
    { split_names(crate::audio::output_devices().into_iter().map(|n| (n.clone(), n)).collect()) }
}

/// Outputs of one sound card share a long name ("Alder Lake PCH-P … Controller HDMI 3" / "… Headphones"): show
/// the part that differs first and the card's name under it, so the list doesn't end in identical "…".
fn split_names(list: Vec<(String, String)>) -> Vec<Output> {
    let words: Vec<Vec<&str>> = list.iter().map(|(_, n)| n.split(' ').collect()).collect();
    list.iter().enumerate().map(|(i, (id, name))| {
        let common = words.iter().enumerate().filter(|(j, _)| *j != i)
            .map(|(_, w)| w.iter().zip(&words[i]).take_while(|(a, b)| a == b).count()).max().unwrap_or(0);
        if common >= 2 && common < words[i].len() {
            Output { id: id.clone(), name: words[i][common..].join(" "), card: words[i][..common].join(" ") }
        } else { Output { id: id.clone(), name: name.clone(), card: String::new() } }
    }).collect()
}

/// The output picked here ("" = the system's).
pub fn current() -> String {
    let s = crate::settings::get();
    if cfg!(target_os = "linux") { s.linux_sink } else { s.audio_device }
}

pub fn choose(id: String) {
    #[cfg(target_os = "linux")]
    { crate::settings::update(|s| s.linux_sink = id.clone()); linux::apply(); }
    #[cfg(not(target_os = "linux"))]
    { crate::playback::set_output(id); }
}

/// Re-applies the choice to this app's stream (after it was opened again).
pub fn reapply() {
    #[cfg(target_os = "linux")]
    linux::apply();
}

/// AirPlay speakers (Linux: PipeWire's RAOP discovery adds them as outputs).
pub fn airplay_supported() -> bool {
    #[cfg(target_os = "linux")]
    { return linux::has_pactl() }
    #[allow(unreachable_code)]
    false
}
pub fn airplay_on() -> bool {
    #[cfg(target_os = "linux")]
    { return linux::raop_loaded() }
    #[allow(unreachable_code)]
    false
}
pub fn set_airplay(on: bool) {
    #[cfg(target_os = "linux")]
    linux::set_raop(on);
    let _ = on;
}

#[cfg(target_os = "linux")]
mod linux {
    use super::Output;
    use serde_json::Value;

    fn pactl(args: &[&str]) -> Option<String> {
        let o = std::process::Command::new("pactl").args(args).stdin(std::process::Stdio::null()).stderr(std::process::Stdio::null()).output().ok()?;
        o.status.success().then(|| String::from_utf8_lossy(&o.stdout).to_string())
    }
    pub fn has_pactl() -> bool { pactl(&["info"]).is_some() }

    pub fn sinks() -> Vec<Output> {
        let Some(j) = pactl(&["-f", "json", "list", "sinks"]).and_then(|t| serde_json::from_str::<Value>(&t).ok()) else { return vec![] };
        j.as_array().map(|a| a.iter().filter_map(|s| {
            let id = s["name"].as_str()?.to_string();
            Some((id.clone(), s["description"].as_str().unwrap_or(&id).to_string()))
        }).collect()).map(super::split_names).unwrap_or_default()
    }

    /// Moves this app's playback stream to the chosen sink (or back to the system default).
    pub fn apply() {
        let want = crate::settings::get().linux_sink;
        let target = if want.is_empty() { pactl(&["get-default-sink"]).map(|s| s.trim().to_string()).unwrap_or_default() } else { want };
        if target.is_empty() { return }
        let pid = std::process::id().to_string();
        let Some(j) = pactl(&["-f", "json", "list", "sink-inputs"]).and_then(|t| serde_json::from_str::<Value>(&t).ok()) else { return };
        for si in j.as_array().into_iter().flatten() {
            if si["properties"]["application.process.id"].as_str() == Some(pid.as_str()) {
                if let Some(idx) = si["index"].as_u64() { let _ = pactl(&["move-sink-input", &idx.to_string(), &target]); }
            }
        }
    }

    pub fn raop_loaded() -> bool { pactl(&["list", "short", "modules"]).map_or(false, |t| t.contains("raop-discover")) }
    pub fn set_raop(on: bool) {
        if on { if !raop_loaded() { let _ = pactl(&["load-module", "module-raop-discover"]); } }
        else if let Some(t) = pactl(&["list", "short", "modules"]) {
            for l in t.lines().filter(|l| l.contains("raop-discover")) { if let Some(id) = l.split_whitespace().next() { let _ = pactl(&["unload-module", id]); } }
        }
    }
}

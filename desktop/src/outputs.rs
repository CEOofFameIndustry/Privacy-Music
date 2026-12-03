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

/// Sends the sound to that output. False when it could not be moved there (the UI then says so and shows where it plays).
pub fn choose(id: String) -> bool {
    #[cfg(target_os = "linux")]
    { crate::settings::update(|s| s.linux_sink = id.clone()); return linux::apply() }
    #[cfg(not(target_os = "linux"))]
    { crate::playback::set_output(id); true }
}

/// Where the sound actually goes now (an output id from `list()`), if known.
pub fn playing_on() -> Option<String> {
    #[cfg(target_os = "linux")]
    { return linux::playing_on() }
    #[allow(unreachable_code)]
    { let d = crate::playback::shared().device.lock().clone(); (!d.is_empty()).then_some(d) }
}

/// Re-applies the choice to this app's stream (after it was opened again).
pub fn reapply() {
    #[cfg(target_os = "linux")]
    { linux::apply(); }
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

    /// This app's playback streams (sink-input index, sink index). The ALSA → PipeWire stream itself carries no process
    /// id; its *client* does (application.process.id / pipewire.sec.pid), so streams are matched through their client.
    fn num(v: &Value) -> Option<u64> { v.as_u64().or_else(|| v.as_str()?.parse().ok()) }
    fn my_streams() -> Vec<(u64, u64)> {
        let pid = std::process::id().to_string();
        let mine = |p: &Value| p["application.process.id"].as_str() == Some(pid.as_str()) || p["pipewire.sec.pid"].as_str() == Some(pid.as_str());
        let clients: Vec<u64> = pactl(&["-f", "json", "list", "clients"]).and_then(|t| serde_json::from_str::<Value>(&t).ok())
            .and_then(|j| j.as_array().map(|a| a.iter().filter(|c| mine(&c["properties"])).filter_map(|c| num(&c["index"])).collect())).unwrap_or_default();
        let Some(j) = pactl(&["-f", "json", "list", "sink-inputs"]).and_then(|t| serde_json::from_str::<Value>(&t).ok()) else { return vec![] };
        j.as_array().into_iter().flatten()
            // pactl prints a stream's "client" as a string ("1966") but indexes as numbers.
            .filter(|si| mine(&si["properties"]) || num(&si["client"]).map_or(false, |c| clients.contains(&c)))
            .filter_map(|si| Some((num(&si["index"])?, num(&si["sink"])?))).collect()
    }
    fn sink_index(name: &str) -> Option<u64> {
        let j = pactl(&["-f", "json", "list", "sinks"]).and_then(|t| serde_json::from_str::<Value>(&t).ok())?;
        j.as_array()?.iter().find(|s| s["name"].as_str() == Some(name))?["index"].as_u64()
    }

    /// Moves this app's playback stream to the chosen sink (or back to the system default).
    /// True when the sound really is on that output afterwards.
    pub fn apply() -> bool {
        let want = crate::settings::get().linux_sink;
        let target = if want.is_empty() { pactl(&["get-default-sink"]).map(|s| s.trim().to_string()).unwrap_or_default() } else { want };
        if target.is_empty() { return false }
        let Some(idx) = sink_index(&target) else { return false };
        // The stream may be (re)opening right now: try for a moment.
        for _ in 0..5 {
            let streams = my_streams();
            if !streams.is_empty() && streams.iter().all(|(_, sink)| *sink == idx) { return true }
            for (si, sink) in &streams { if *sink != idx { let _ = pactl(&["move-sink-input", &si.to_string(), &target]); } }
            std::thread::sleep(std::time::Duration::from_millis(200));
        }
        my_streams().iter().all(|(_, sink)| *sink == idx) && !my_streams().is_empty()
    }

    /// The sink this app's sound goes to now (its PipeWire / PulseAudio name).
    pub fn playing_on() -> Option<String> {
        let (_, sink) = *my_streams().first()?;
        let j = pactl(&["-f", "json", "list", "sinks"]).and_then(|t| serde_json::from_str::<Value>(&t).ok())?;
        Some(j.as_array()?.iter().find(|s| s["index"].as_u64() == Some(sink))?["name"].as_str()?.to_string())
    }

    pub fn raop_loaded() -> bool { pactl(&["list", "short", "modules"]).map_or(false, |t| t.contains("raop-discover")) }
    pub fn set_raop(on: bool) {
        if on { if !raop_loaded() { let _ = pactl(&["load-module", "module-raop-discover"]); } }
        else if let Some(t) = pactl(&["list", "short", "modules"]) {
            for l in t.lines().filter(|l| l.contains("raop-discover")) { if let Some(id) = l.split_whitespace().next() { let _ = pactl(&["unload-module", id]); } }
        }
    }
}

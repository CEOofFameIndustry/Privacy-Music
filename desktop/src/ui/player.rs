use super::components::*;
use super::*;
use crate::db;
use crate::align;
use crate::lyrics::{karaoke, Lyrics};
use crate::model::{fmt_ms, Item, Song};

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Tab { Queue, Lyrics, Related, About }

pub fn space_pressed() { playback::toggle() }

/// The audio output in use (PipeWire / PulseAudio sink name), refreshed in the background. Bluetooth headphones add
/// their own delay that apps can't measure, so the lyrics offset is remembered per output.
pub static OUTPUT: once_cell::sync::Lazy<parking_lot::Mutex<String>> = once_cell::sync::Lazy::new(|| parking_lot::Mutex::new(String::new()));
pub fn refresh_output() {
    // PipeWire / PulseAudio know the real sink; elsewhere (Windows) the device the engine opened.
    #[cfg(not(target_os = "linux"))] { let d = playback::shared().device.lock().clone(); *OUTPUT.lock() = if d.is_empty() { "default".into() } else { d }; return }
    #[allow(unreachable_code)]
    let name = std::process::Command::new("pactl").arg("get-default-sink").output().ok()
        .filter(|o| o.status.success()).map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string()).filter(|s| !s.is_empty())
        .unwrap_or_else(|| "default".into());
    *OUTPUT.lock() = name;
}
fn is_bluetooth(out: &str) -> bool { let l = out.to_lowercase(); out.starts_with("bluez") || ["bluetooth", "airpods", "buds", "hands-free", "wh-1000", "wf-1000"].iter().any(|k| l.contains(k)) }
/// ms the lyrics are shifted for the current output (+ = later). Bluetooth starts at +200 ms (typical codec delay).
pub fn lyrics_offset() -> i32 {
    let out = OUTPUT.lock().clone();
    SETTINGS.peek().lyrics_offsets.get(&out).copied().unwrap_or(if is_bluetooth(&out) { 200 } else { 0 })
}

/// The playback clock for the lyrics script: (position ms, running).
fn lyrics_clock() -> (i64, bool) {
    let sh = playback::shared();
    use std::sync::atomic::Ordering::Relaxed;
    let pos = (sh.position_ms() as i64 - lyrics_offset() as i64).max(0);
    (pos, PSTATE.peek().playing && sh.loaded.load(Relaxed) && !sh.paused.load(Relaxed) && !sh.buffering.load(Relaxed))
}
/// Pushes the clock once, re-centring the lines (after the offset changed). The regular pushes go through the
/// lyrics view's own channel (TimedLines), not a new script each time.
fn push_lyrics_clock(snap: bool) {
    let (pos, playing) = lyrics_clock();
    document::eval(&format!("window.pmSync && window.pmSync({pos}, {playing}, {snap})"));
}

pub fn download(songs: Vec<Song>) { super::dl::download(songs) }

fn toggle_panel(t: Tab) { let cur = *PANEL.peek(); *PANEL.write() = if cur == Some(t) { None } else { Some(t) } }

/// Play and pause in one place: one turns into the other.
#[component]
pub fn PlayPause(playing: bool, size: u32) -> Element {
    rsx! { span { class: "pp",
        span { class: if playing { "ms-w off" } else { "ms-w" }, Icon { name: "play_arrow", fill: true, size } }
        span { class: if playing { "ms-w" } else { "ms-w off" }, Icon { name: "pause", fill: true, size } }
    } }
}

/// The names under a title; the ones with a page of their own are links.
#[component]
fn Artists(song: Song) -> Element {
    let n = song.artists.len();
    rsx! {
        for (i, a) in song.artists.into_iter().enumerate() {
            span { key: "{i}", class: if a.id.is_some() { "link" } else { "" }, onclick: move |e| if let Some(i) = a.id.clone() { e.stop_propagation(); go(Route::Artist(i)) }, "{a.name}" }
            if i + 1 < n { ", " }
        }
    }
}

/// The player dock: the song (a click opens the player page) · transport and progress · lyrics, queue, sound and volume.
/// On the player page it keeps its place and loses its glass, so the controls never move away.
#[component]
pub fn PlayerBar() -> Element {
    let st = PSTATE.read();
    let song = st.current().cloned();
    let buffering = *BUFFERING.read() && st.playing;
    let has = song.is_some();
    let sid = song.as_ref().map(|s| s.id.clone()).unwrap_or_default();
    // Re-checked only when the song or the library changes (not on every position tick).
    let liked = use_memo(use_reactive!(|sid| { let _ = LIBV.read(); !sid.is_empty() && db::is_liked(&sid) }));
    let liked = *liked.read();
    // The catalogue's length, else the one the audio file states (songs from search suggestions come without one).
    let dur = song.as_ref().and_then(|s| s.duration).map(|d| d as u64 * 1000)
        .unwrap_or_else(|| playback::shared().duration_ms.load(std::sync::atomic::Ordering::Relaxed)).max(1);
    // Another of the user's devices is playing (or was just controlled from here): show it with remote controls.
    let playing_here = st.playing;
    use_effect(use_reactive!(|playing_here| if playing_here && CONTROL.peek().is_some() { *CONTROL.write() = None }));
    let remote = if st.playing { None } else {
        let ctl = CONTROL.read().clone();
        LINK.read().devices.iter().find(|d| d.online && d.remote.as_ref().map_or(false, |r| r.song.is_some() && (r.playing || ctl.as_deref() == Some(d.id.as_str())))).cloned()
    };
    if let Some(dev) = remote { return rsx! { RemoteBar { dev } } }
    let full = *FULL.read();
    let panel = *PANEL.read();
    let eq_on = { let s = SETTINGS.read(); s.eq_on || song.as_ref().map_or(false, |x| s.eq_songs.contains_key(&x.id)) };
    // On the player page the same buttons switch its own tabs.
    let show = move |t: Tab| { if *FULL.peek() { *STAGE_TAB.write() = t } else { toggle_panel(t) } };
    let lit = move |t: Tab| if full { *STAGE_TAB.read() == t } else { panel == Some(t) };
    rsx! {
        div { class: "playerbar",
            onclick: move |_| if has { let f = *FULL.peek(); *FULL.write() = !f },
            div { class: "pb-song",
                if let Some(song) = song.clone() {
                    div { class: "pb-open", "data-song": "{song.id}", title: if full { tr!("Згорнути плеєр") } else { tr!("Відкрити плеєр") },
                        oncontextmenu: { let it = Item::Song(song.clone()); move |e: MouseEvent| { e.prevent_default(); open_menu(&e, it.clone(), None, None) } },
                        div { class: "pb-cover", Thumb { url: song.thumbnail.clone(), class: "t56".to_string(), round: false } span { class: "pb-up", Icon { name: "expand_less", size: 30 } } }
                        div { class: "row-text",
                            div { class: "row-title ellipsis", "{song.title}" }
                            div { class: "row-sub ellipsis", Artists { song: song.clone() } }
                        }
                    }
                    {
                        let (s2, it) = (song.clone(), Item::Song(song.clone()));
                        rsx! {
                            button { class: if liked { "icon-btn like on" } else { "icon-btn like" }, title: if liked { tr!("Прибрати з «Сподобалися»") } else { tr!("Подобається") }, onclick: move |e| { e.stop_propagation(); db::set_liked(&s2, !liked) }, Icon { name: "favorite", fill: liked, size: 21 } }
                            button { class: "icon-btn pb-more", title: tr!("Більше"), onclick: move |e| { e.stop_propagation(); open_menu(&e, it.clone(), None, None) }, Icon { name: "more_horiz", size: 22 } }
                        }
                    }
                } else { div { class: "pb-idle", {tr!("Нічого не грає")} } }
            }
            div { class: "pb-center",
                div { class: "pb-controls", onclick: move |e| e.stop_propagation(),
                    button { class: if st.shuffle { "icon-btn on" } else { "icon-btn dimmed" }, title: tr!("Перемішати"), disabled: !has, onclick: move |_| playback::toggle_shuffle(), Icon { name: "shuffle", size: 20 } }
                    button { class: "icon-btn skip back", title: tr!("Попередня"), disabled: !has, onclick: move |_| { *SKIP.write() = -1; playback::previous(); spawn(async { sleep_ms(1500).await; *SKIP.write() = 1 }); }, Icon { name: "skip_previous", fill: true, size: 28 } }
                    button { class: if buffering { "icon-btn play buffering" } else { "icon-btn play" }, title: tr!("Відтворити/пауза"), disabled: !has, onclick: move |_| playback::toggle(), PlayPause { playing: st.playing, size: 28 } }
                    button { class: "icon-btn skip", title: tr!("Наступна"), disabled: !has, onclick: move |_| { if *SKIP.peek() != 1 { *SKIP.write() = 1 } playback::next() }, Icon { name: "skip_next", fill: true, size: 28 } }
                    button { class: if st.repeat > 0 { "icon-btn on" } else { "icon-btn dimmed" }, title: tr!("Повтор"), disabled: !has, onclick: move |_| playback::cycle_repeat(), Icon { name: if st.repeat == 2 { "repeat_one" } else { "repeat" }, size: 20 } }
                }
                ProgressBar { dur, has }
            }
            div { class: "pb-right", onclick: move |e| e.stop_propagation(),
                button { class: if lit(Tab::Lyrics) { "icon-btn p-lyrics on" } else { "icon-btn p-lyrics" }, title: tr!("Текст"), disabled: !has, onclick: move |_| show(Tab::Lyrics), Icon { name: "lyrics", size: 20 } }
                button { class: if lit(Tab::Queue) { "icon-btn p-queue on" } else { "icon-btn p-queue" }, title: tr!("Черга"), disabled: !has, onclick: move |_| show(Tab::Queue), Icon { name: "queue_music", size: 21 } }
                button { class: if eq_on { "icon-btn p-eq on" } else { "icon-btn p-eq" }, title: tr!("Еквалайзер"),
                    onclick: move |e| { e.stop_propagation(); let v = *EQ_OPEN.peek(); *EQ_OPEN.write() = !v; *DEVICES.write() = false }, Icon { name: "tune", size: 20 } }
                DevicesButton {}
                VolumeControl {}
            }
            if let Some(f) = FAILED.read().clone() {
                div { class: "pb-error", onclick: move |e| e.stop_propagation(),
                    Icon { name: "error", size: 22 }
                    div { class: "grow",
                        div { class: "pb-error-title ellipsis", {tr!("Не вдалося відтворити «{0}»", f.title)} }
                        div { class: "pb-error-why", title: "{f.detail}", "{f.reason}" }
                    }
                    button { class: "btn small", onclick: move |_| playback::retry_failed(), {tr!("Спробувати ще")} }
                    button { class: "icon-btn", title: tr!("Закрити"), onclick: move |_| { crate::playback::FAILED.lock().take(); *FAILED.write() = None }, Icon { name: "close", size: 18 } }
                }
            }
            DevicesPopover {}
            EqPopover {}
        }
    }
}

/// Which way the last skip went (1 = next, −1 = previous): the covers on the player page pass each other that way.
pub static SKIP: GlobalSignal<i32> = Signal::global(|| 1);

/// Volume: speaker button (mute / back to the previous level) and a slider. In a narrow window the slider doesn't fit
/// in the bar: the button then opens it upright in a small pop-up. The wheel over either changes it in 5 % steps.
#[component]
fn VolumeControl() -> Element {
    let s = SETTINGS.read();
    let vol = s.volume;
    let max = if s.volume_boost { 150.0 } else { 100.0 };
    drop(s);
    let pct = (vol * 100.0).round();
    let icon = if vol <= 0.001 { "volume_off" } else if vol < 0.5 { "volume_down" } else { "volume_up" };
    let mut pop = use_signal(|| false);
    let apply = move |v: f32| { let v = v.clamp(0.0, max / 100.0); playback::set_volume(v); *SETTINGS.write() = crate::settings::get(); };
    let wheel = move |e: WheelEvent| { let dy = e.delta().strip_units().y; if dy != 0.0 { e.prevent_default(); apply(SETTINGS.peek().volume + if dy < 0.0 { 0.05 } else { -0.05 }) } };
    let class = if pct > 100.0 { "volume boosted" } else { "volume" };
    let style = format!("--p:{}%", vol * 10000.0 / max);
    let title = tr!("Гучність {0}%", pct);
    rsx! {
        div { class: "vol", onwheel: wheel,
            button { class: "icon-btn vol-mute", title: if vol > 0.001 { tr!("Вимкнути звук") } else { tr!("Увімкнути звук") },
                onclick: move |_| { playback::toggle_mute(); *SETTINGS.write() = crate::settings::get() }, Icon { name: icon, size: 21 } }
            button { class: if *pop.read() { "icon-btn vol-pop-btn on" } else { "icon-btn vol-pop-btn" }, title: "{title}",
                onclick: move |_| { let v = *pop.peek(); pop.set(!v) }, Icon { name: icon, size: 21 } }
            input { class: "{class}", r#type: "range", min: "0", max: "{max}", value: "{pct}", style: "{style}", title: "{title}",
                oninput: move |e| if let Ok(v) = e.value().parse::<f32>() { apply(v / 100.0) } }
            if *pop.read() {
                div { class: "vol-scrim", onclick: move |_| pop.set(false) }
                div { class: "vol-pop",
                    span { class: "vol-pct", "{pct}%" }
                    div { class: "vol-v",
                        input { class: "{class}", r#type: "range", min: "0", max: "{max}", value: "{pct}", style: "{style}", title: "{title}",
                            oninput: move |e| if let Ok(v) = e.value().parse::<f32>() { apply(v / 100.0) } }
                    }
                    button { class: "icon-btn", title: if vol > 0.001 { tr!("Вимкнути звук") } else { tr!("Увімкнути звук") },
                        onclick: move |_| { playback::toggle_mute(); *SETTINGS.write() = crate::settings::get() }, Icon { name: icon, size: 22 } }
                }
            }
        }
    }
}

/// The paired device whose playback this bar controls, while nothing plays here.
pub static CONTROL: GlobalSignal<Option<String>> = Signal::global(|| None);

/// The player bar while music plays on another device (like Spotify Connect): its song, its controls, its volume.
#[component]
fn RemoteBar(dev: crate::link::DeviceView) -> Element {
    let mut tick = use_signal(|| 0u32);
    use_future(move || async move { loop { sleep_ms(500).await; *tick.write() += 1 } });
    let _ = tick.read();
    let id = dev.id.clone();
    use_effect(use_reactive!(|id| if CONTROL.peek().as_deref() != Some(id.as_str()) { *CONTROL.write() = Some(id.clone()) }));
    let r = dev.remote.clone().unwrap_or_default();
    let dur = r.dur.max(1);
    let pos = r.position().min(dur);
    let (i1, i2, i3, i4, i5, i6) = (dev.id.clone(), dev.id.clone(), dev.id.clone(), dev.id.clone(), dev.id.clone(), dev.id.clone());
    let vol = r.vol;
    rsx! {
        div { class: "playerbar remote",
            div { class: "pb-song",
                if let Some(song) = r.song.clone() {
                    div { class: "pb-open",
                        div { class: "pb-cover", Thumb { url: song.thumbnail.clone(), class: "t56".to_string(), round: false } }
                        div { class: "row-text",
                            div { class: "row-title ellipsis", "{song.title}" }
                            div { class: "remote-on ellipsis", Icon { name: "mobile", size: 14 } span { {tr!("Відтворюється на «{0}»", dev.name)} } }
                        }
                    }
                }
            }
            div { class: "pb-center",
                div { class: "pb-controls",
                    button { class: "icon-btn", title: tr!("Попередня"), onclick: move |_| crate::link::remote(&i1, "prev", None), Icon { name: "skip_previous", fill: true, size: 28 } }
                    button { class: "icon-btn play", title: tr!("Відтворити/пауза"), onclick: move |_| crate::link::remote(&i2, "toggle", None),
                        PlayPause { playing: r.playing, size: 28 } }
                    button { class: "icon-btn", title: tr!("Наступна"), onclick: move |_| crate::link::remote(&i3, "next", None), Icon { name: "skip_next", fill: true, size: 28 } }
                }
                div { class: "pb-prog",
                    span { class: "t", "{fmt_ms(pos)}" }
                    div { class: "line", style: "--p:{pos as f64 * 100.0 / dur as f64}%",
                        input { class: "seek", r#type: "range", min: "0", max: "{dur}", value: "{pos}",
                            onchange: move |e| if let Ok(v) = e.value().parse::<u64>() { crate::link::remote(&i4, "seek", Some(serde_json::json!(v))) } }
                    }
                    span { class: "t", "{fmt_ms(r.dur)}" }
                }
            }
            div { class: "pb-right",
                button { class: "btn small", title: tr!("Продовжити музику на цьому комп'ютері"), onclick: move |_| { *CONTROL.write() = None; crate::link::pull(&i5) }, Icon { name: "devices", size: 18 } {tr!("Слухати тут")} }
                DevicesButton {}
                input { class: "volume", r#type: "range", min: "0", max: "100", value: "{(vol * 100.0) as i32}", style: "--p:{vol * 100.0}%", title: tr!("Гучність на «{0}»", dev.name),
                    onchange: move |e| if let Ok(v) = e.value().parse::<f32>() { crate::link::remote(&i6, "vol", Some(serde_json::json!(v / 100.0))) } }
            }
            DevicesPopover {}
        }
    }
}

#[component]
fn DevicesButton() -> Element {
    let active = LINK.read().devices.iter().any(|d| d.online);
    rsx! {
        button { class: if active { "icon-btn p-dev on" } else { "icon-btn p-dev" }, title: tr!("Пристрої поруч"),
            onclick: move |e| { e.stop_propagation(); let v = *DEVICES.peek(); *DEVICES.write() = !v; *EQ_OPEN.write() = false }, Icon { name: "devices", size: 20 } }
    }
}

/// Moves the sound to `id` ("" = the system's choice). If that didn't work, says so and shows where it really plays.
pub async fn switch_output(id: String, names: Vec<(String, String)>, mut cur: Signal<String>) {
    let want = id.clone();
    let ok = bg(async move { tokio::task::spawn_blocking(move || crate::outputs::choose(want)).await.unwrap_or(false) }).await;
    *SETTINGS.write() = crate::settings::get();
    if ok { return }
    let actual = bg(async { tokio::task::spawn_blocking(crate::outputs::playing_on).await.ok().flatten() }).await;
    let name = |x: &str| names.iter().find(|(i, _)| i == x).map(|(_, n)| n.clone()).unwrap_or_else(|| x.to_string());
    let wanted = if id.is_empty() { tr!("Як у системі") } else { name(&id) };
    match actual {
        Some(a) => toast(tr!("Не вдалося перемкнути звук на «{0}». Зараз він грає на «{1}».", wanted, name(&a))),
        None => toast(tr!("Не вдалося перемкнути звук на «{0}».", wanted)),
    }
    cur.set(crate::outputs::current());
}

/// Where this computer's sound goes: speakers, headphones, HDMI, AirPlay (Linux). Switching keeps playing.
#[component]
fn OutputsList() -> Element {
    let mut ver = use_signal(|| 0u32);
    let list = use_resource(move || { let _ = ver.read(); async move { bg(async { tokio::task::spawn_blocking(crate::outputs::list).await.unwrap_or_default() }).await } });
    let mut cur = use_signal(crate::outputs::current);
    // `pactl` runs in the background: called while drawing, a slow sound server (e.g. while Bluetooth reconnects)
    // froze the whole window.
    let airplay_ok = use_resource(|| async { bg(async { tokio::task::spawn_blocking(crate::outputs::airplay_supported).await.unwrap_or(false) }).await });
    let airplay_ok = airplay_ok.read().unwrap_or(false);
    let mut airplay = use_signal(|| false);
    use_future(move || async move { let on = bg(async { tokio::task::spawn_blocking(crate::outputs::airplay_on).await.unwrap_or(false) }).await; airplay.set(on) });
    let outs = list.read().clone().unwrap_or_default();
    let mut pick = move |id: String| {
        cur.set(id.clone());
        let names: Vec<(String, String)> = list.peek().as_ref().map(|l| l.iter().map(|o| (o.id.clone(), o.name.clone())).collect()).unwrap_or_default();
        spawn(async move { switch_output(id, names, cur).await; });
    };
    rsx! {
        div { class: "dev-head", {tr!("Вихід звуку")} }
        div { class: if cur.read().is_empty() { "dev-row on click" } else { "dev-row click" }, onclick: move |_| pick(String::new()),
            Icon { name: "speaker", size: 22 }
            div { class: "grow", div { {tr!("Як у системі")} } div { class: "dim small", {tr!("Перемикається сам, коли під'єднуєте навушники")} } }
            if cur.read().is_empty() { Icon { name: "check", size: 20 } }
        }
        for o in outs {
            {
                let on = *cur.read() == o.id;
                let id = o.id.clone();
                let icon = { let n = o.name.to_lowercase(); if n.contains("headphone") || n.contains("навушник") || n.contains("headset") || o.id.starts_with("bluez") { "headphones" } else { "speaker" } };
                rsx! {
                    div { key: "{o.id}", class: if on { "dev-row on click" } else { "dev-row click" }, onclick: move |_| pick(id.clone()),
                        Icon { name: icon, size: 22 }
                        div { class: "grow", div { class: "ellipsis", "{o.name}" } if !o.card.is_empty() { div { class: "dim small ellipsis", "{o.card}" } } }
                        if on { Icon { name: "check", size: 20 } }
                    }
                }
            }
        }
        if airplay_ok {
            label { class: "dev-row click",
                Icon { name: "sensors", size: 22 }
                div { class: "grow", div { "AirPlay" } div { class: "dim small", {tr!("Шукати колонки AirPlay у мережі; знайдені з'являться в цьому списку")} } }
                input { r#type: "checkbox", class: "switch", checked: *airplay.read(), onchange: move |e| { let v = e.checked(); airplay.set(v); spawn(async move { bg(async move { tokio::task::spawn_blocking(move || crate::outputs::set_airplay(v)).await.ok() }).await; sleep_ms(2500).await; ver += 1; }); } }
            }
        }
        div { class: "dev-sep" }
    }
}

#[component]
fn DevicesPopover() -> Element {
    if !*DEVICES.read() { return rsx! {} }
    let link = LINK.read().clone();
    let enabled = SETTINGS.read().link;
    let st = PSTATE.read().clone();
    let has_queue = st.current().is_some();
    let ctl = CONTROL.read().clone();
    let here = st.playing || ctl.is_none();
    let open_settings = move |_| { *DEVICES.write() = false; *SETTINGS_SECTION.write() = Some("devices"); go(Route::Settings) };
    rsx! {
        div { class: "dev-scrim", onclick: move |e| { e.stop_propagation(); *DEVICES.write() = false } }
        div { class: "dev-pop", onclick: move |e| e.stop_propagation(),
            OutputsList {}
            div { class: "dev-head", {tr!("Пристрої поруч")} }
            if !enabled {
                p { class: "dim small", {tr!("Перемикайте, де грає музика, керуйте нею з телефона й синхронізуйте медіатеку. Лише у вашій локальній мережі, із наскрізним шифруванням.")} }
                button { class: "btn accent", onclick: move |_| { set(|s| s.link = true); crate::link::apply() }, {tr!("Увімкнути й під'єднати телефон")} }
            } else {
                div { class: if here { "dev-row on" } else { "dev-row" },
                    Icon { name: "devices", size: 22 }
                    div { class: "grow", div { {tr!("Цей комп'ютер")} } div { class: "dim small", if st.playing { {tr!("Грає зараз")} } else { {tr!("Тут")} } } }
                    if here { Icon { name: "graphic_eq", size: 20 } }
                }
                for d in link.devices.clone() {
                    {
                        let (a, b) = (d.id.clone(), d.id.clone());
                        let r = d.remote.clone();
                        let playing = r.as_ref().map_or(false, |r| r.playing);
                        let status = if !d.online { tr!("Не в мережі") } else if let Some(song) = r.as_ref().and_then(|r| r.song.clone()).filter(|_| playing) { tr!("Грає: {0}", song.title) } else { tr!("У мережі") };
                        let active = ctl.as_deref() == Some(d.id.as_str()) && !st.playing;
                        rsx! {
                            div { class: if active { "dev-row on" } else if d.online { "dev-row" } else { "dev-row off" },
                                Icon { name: "mobile", size: 22 }
                                div { class: "grow", div { class: "ellipsis", "{d.name}" } div { class: "dim small ellipsis", "{status}" } }
                                if d.online && has_queue && (st.playing || !playing) {
                                    button { class: "btn small", title: tr!("Музика продовжиться на «{0}» з того ж місця", d.name),
                                        onclick: move |_| { crate::link::hand_off(&a); *CONTROL.write() = Some(a.clone()); *DEVICES.write() = false }, {tr!("Грати там")} }
                                }
                                if d.online && playing {
                                    button { class: "btn small", title: tr!("Продовжити на цьому комп'ютері"), onclick: move |_| { *CONTROL.write() = None; crate::link::pull(&b); *DEVICES.write() = false }, {tr!("Слухати тут")} }
                                }
                            }
                        }
                    }
                }
                // Connecting a phone happens right here (no trip to Settings).
                super::settings_ui::PairingPanel {}
                button { class: "dev-link", onclick: open_settings, {tr!("Налаштування пристроїв")} }
            }
        }
    }
}

/// The outline of the song that plays, for its time line: (song id, CSS mask).
static OUTLINE: GlobalSignal<(String, String)> = Signal::global(Default::default);
/// Looks for the outline as soon as the song's sound is on this computer.
fn use_outline() {
    use_resource(|| async {
        let id = CURRENT.read().clone();
        if id.is_empty() || OUTLINE.peek().0 == id { return }
        for _ in 0..150 {
            let i = id.clone();
            if let Some(w) = bg(async move { playback::wave(&i).await }).await {
                // Rounded bars as one picture; it is only a mask, so progress is a single gradient behind it.
                let bars: String = w.iter().enumerate().map(|(n, v)| { let h = *v as f32 / 255.0 * 38.0; format!("<rect x='{}' y='{:.1}' width='2.6' height='{h:.1}' rx='1.3'/>", n * 4, (40.0 - h) / 2.0) }).collect();
                let svg = format!("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 {} 40' preserveAspectRatio='none'>{bars}</svg>", w.len() * 4 - 1);
                let url = format!("url(\"data:image/svg+xml,{}\")", urlencoding::encode(&svg));
                *OUTLINE.write() = (id, format!("-webkit-mask-image:{url};mask-image:{url};"));
                return;
            }
            sleep_ms(2000).await;
        }
    });
}

/// The song's time line: its own outline once that is known, a plain line until then. While the thumb is dragged it follows the pointer only; the song jumps when it is let go.
#[component]
fn ProgressBar(dur: u64, has: bool) -> Element {
    let mut drag = use_signal(|| None::<u64>);
    let pos = drag.read().unwrap_or(*POS.read()).min(dur);
    use_outline();
    let mask = OUTLINE.read().clone();
    let outline = (has && mask.0 == *CURRENT.read()).then_some(mask.1);
    rsx! {
        div { class: if outline.is_some() { "pb-prog waved" } else { "pb-prog" }, onclick: move |e| e.stop_propagation(),
            span { class: "t", "{fmt_ms(pos)}" }
            div { class: "line", style: "--p:{pos as f64 * 100.0 / dur as f64}%",
                if let Some(m) = &outline { div { key: "{mask.0}", class: "wave", style: "{m}" } }
                input { class: "seek", r#type: "range", min: "0", max: "{dur}", value: "{pos}", disabled: !has, "data-drag": drag.read().is_some().then_some("1"),
                    oninput: move |e| if let Ok(v) = e.value().parse::<u64>() { drag.set(Some(v)) },
                    onchange: move |e| { if let Ok(v) = e.value().parse::<u64>() { *POS.write() = v; playback::seek(v) } drag.set(None) } }
            }
            span { class: "t", if has { "{fmt_ms(dur)}" } else { "0:00" } }
        }
    }
}

/// Right-hand panel: lyrics, up next, related. Closed, it stays for the moment it needs to leave.
#[component]
pub fn SidePanel() -> Element {
    let open = *PANEL.read();
    let last = use_hook(|| std::rc::Rc::new(std::cell::Cell::new(None::<Tab>)));
    let mut gone = use_signal(|| 0u32);
    let _ = gone.read();
    if open.is_some() { last.set(open) }
    let l2 = last.clone();
    use_effect(use_reactive!(|open| {
        let last = l2.clone();
        if open.is_none() && last.get().is_some() { spawn(async move { sleep_ms(paced_ms(270)).await; if PANEL.peek().is_none() { last.set(None); gone += 1 } }); }
    }));
    let Some(tab) = last.get() else { return rsx! {} };
    let song = PSTATE.read().current().cloned();
    rsx! {
        aside { class: if open.is_none() { "sidepanel closing" } else { "sidepanel" },
            div { class: "sp-head",
                Tabs { class: "sp-tabs", tab, onpick: move |t| *PANEL.write() = Some(t) }
                button { class: "icon-btn", title: tr!("Закрити"), onclick: move |_| *PANEL.write() = None, Icon { name: "close", size: 19 } }
            }
            div { key: "{tab:?}", class: "sp-body panel-enter",
                match (tab, song) {
                    (_, None) => rsx! { p { class: "dim center", {tr!("Нічого не грає")} } },
                    (Tab::Queue, _) => rsx! { QueueView {} },
                    (Tab::Lyrics, Some(s)) => if *FULL.read() { rsx! {} } else { rsx! { LyricsView { key: "{s.id}", song: s } } },
                    (Tab::Related, Some(s)) => rsx! { RelatedView { key: "{s.id}", song: s } },
                    (Tab::About, Some(s)) => rsx! { AboutView { key: "{s.id}", song: s } },
                }
            }
        }
    }
}

/// "Up next / Lyrics / Related / About the song": a segmented control whose thumb slides to the open one.
#[component]
fn Tabs(class: &'static str, tab: Tab, onpick: EventHandler<Tab>) -> Element {
    let all = [(Tab::Queue, tr!("Далі")), (Tab::Lyrics, tr!("Текст")), (Tab::Related, tr!("Схожі")), (Tab::About, tr!("Про пісню"))];
    let at = all.iter().position(|x| x.0 == tab).unwrap_or(0);
    rsx! {
        div { class: "seg {class}", style: "--n:4;--i:{at}",
            for (t, label) in all { button { key: "{t:?}", class: if tab == t { "on" } else { "" }, onclick: move |_| onpick.call(t), "{label}" } }
        }
    }
}

/// The open tab of the player page.
pub static STAGE_TAB: GlobalSignal<Tab> = Signal::global(|| Tab::Queue);

/// The player page: the panels step back, the light of the cover fills the window, and in front of it stand the big cover
/// with the song's actions on the left and "Up next / Lyrics / Related / About" on the right. The dock stays in its place.
#[component]
pub fn PlayerOverlay() -> Element {
    let open = *FULL.read();
    // The page stays mounted while closed, so opening it only shows an existing layer.
    use_resource(move || {
        let open = *FULL.read();
        async move {
            // Back to the first tab only after the page has gone, never while it is still seen.
            sleep_ms(paced_ms(480) + 20).await;
            if !open && *STAGE_TAB.peek() != Tab::Queue { *STAGE_TAB.write() = Tab::Queue }
        }
    });
    rsx! { div { class: if open { "player-overlay open" } else { "player-overlay" }, inert: (!open).then_some(""), FullPlayer {} } }
}

#[component]
fn FullPlayer() -> Element {
    let st = PSTATE.read();
    let Some(song) = st.current().cloned() else { return rsx! {} };
    let _ = LIBV.read();
    let open = *FULL.read();
    let liked = db::is_liked(&song.id);
    let downloaded = db::download_path(&song.id).is_some();
    let preview = img(song.thumbnail.as_deref());
    // The sharp 1200-px copy is fetched only once the page is open: most songs play without anyone looking at it.
    let detail = if open { crate::yt::hq(song.thumbnail.as_deref()) } else { None }
        .filter(|url| Some(url) != song.thumbnail.as_ref()).map(|u| img(Some(&u)));
    // Which HQ cover has finished decoding (so a new song never flashes the previous one's sharp copy).
    let mut hq_ready = use_signal(String::new);
    let (s1, s2, s3, s4) = (song.clone(), song.clone(), song.clone(), song.clone());
    let it = Item::Song(song.clone());
    let link = share_link(&it);
    let cur = *STAGE_TAB.read();
    rsx! {
        div { class: "full",
            button { class: "icon-btn close", title: tr!("Згорнути"), onclick: move |_| *FULL.write() = false, Icon { name: "expand_more", size: 28 } }
            div { class: "full-left",
                // assets/motion.js: the cover flies here from the dock, leans to the pointer, and a new song's cover pushes the old one out.
                div { class: if st.playing { "art-box" } else { "art-box paused" }, "data-song": "{song.id}", "data-skip": "{SKIP}",
                    div { class: "art-glow", style: super::light_of(song.thumbnail.as_deref()) }
                    div { class: "thumb full-art",
                        if preview.is_empty() { Icon { name: "music_note", size: 96 } }
                        else { img { src: "{preview}", decoding: "async", draggable: "false" } }
                        if let Some(url) = detail {
                            img { key: "{url}", class: if *hq_ready.read() == url { "full-art-hq ready" } else { "full-art-hq" },
                                src: "{url}", decoding: "async", draggable: "false",
                                onload: { let u = url.clone(); move |_| hq_ready.set(u.clone()) } }
                        }
                    }
                }
                div { class: "full-title ellipsis2", "{song.title}" }
                div { class: "full-artist ellipsis2",
                    Artists { song: song.clone() }
                    if let Some(al) = song.album.clone() {
                        " · " span { class: if al.id.is_some() { "link" } else { "" }, onclick: move |_| if let Some(i) = al.id.clone() { go(Route::Album(i)) }, "{al.name}" }
                    }
                }
                div { class: "full-actions",
                    button { class: if liked { "act like on" } else { "act like" }, title: if liked { tr!("Прибрати з «Сподобалися»") } else { tr!("Подобається") }, onclick: move |_| db::set_liked(&s1, !liked), Icon { name: "favorite", fill: liked } }
                    button { class: "act", title: tr!("Зберегти в плейлист"), onclick: move |_| *ADD_TO.write() = Some(vec![s2.clone()]), Icon { name: "playlist_add" } }
                    if !song.id.starts_with("file:") {
                        button { class: if downloaded { "act on" } else { "act" }, title: if downloaded { tr!("Видалити завантаження") } else { tr!("Завантажити") }, onclick: move |_| if downloaded { db::remove_download(&s3.id) } else { download(vec![s3.clone()]) },
                            Icon { name: if downloaded { "download_done" } else { "download" } } }
                        button { class: "act", title: tr!("Почати радіо"), onclick: move |_| playback::start_radio(s4.clone()), Icon { name: "sensors" } }
                    }
                    if let Some(l) = link { button { class: "act", title: tr!("Поділитися"), onclick: move |_| { copy(&l); toast(tr!("Посилання скопійовано")) }, Icon { name: "share", size: 20 } } }
                    button { class: "act", title: tr!("Більше"), onclick: move |e| open_menu(&e, it.clone(), None, None), Icon { name: "more_horiz" } }
                }
            }
            div { class: "full-right",
                Tabs { class: "full-tabs", tab: cur, onpick: move |t| *STAGE_TAB.write() = t }
                div { key: "{cur:?}", class: "full-body panel-enter",
                    match cur {
                        Tab::Queue => rsx! { QueueView {} },
                        Tab::Lyrics => rsx! { LyricsView { key: "{song.id}", song: song.clone() } },
                        Tab::Related => rsx! { RelatedView { key: "{song.id}", song: song.clone() } },
                        Tab::About => rsx! { AboutView { key: "{song.id}", song: song.clone() } },
                    }
                }
            }
        }
    }
}

#[component]
fn QueueView() -> Element {
    let st = PSTATE.read();
    let autoplay = SETTINGS.read().autoplay;
    let queue = &st.queue;
    let mut state = use_rows(PSTATE.peek().index, false);
    // The playing song is always among the drawn rows, so the list can be scrolled to it.
    let mut rows = state.read().of(queue.len());
    // Opening the queue (or a new song) puts the playing song at the top, with what comes next below it.
    // (Another song, not only another place: songs moved around it by hand must not make the list jump.)
    let cur_index = st.index;
    let playing = CURRENT.read().clone();
    // (And the page opened again: the list may have been left far from it.)
    let opened = *FULL.read();
    let shown = use_hook(|| std::rc::Rc::new(std::cell::RefCell::new((playing.clone(), opened, 1u32))));
    let before = shown.borrow().clone();
    // Counts the jumps: assets/ui.js makes each of them once (jump()).
    let jump = before.2 + (before.0 != playing || opened && !before.1) as u32;
    shown.replace((playing.clone(), opened, jump));
    if jump != before.2 && !(rows.from..rows.to).contains(&cur_index) {
        let r = Rows { from: cur_index.saturating_sub(20), to: cur_index + 40, h: rows.h };
        state.set(r);
        rows = r.of(queue.len());
    }
    use_effect(use_reactive!(|jump| { let _ = jump; document::eval("window.pmJump && window.pmJump()"); }));
    let keys = stable_keys(queue);
    // The header stays above the songs, which scroll on their own.
    rsx! {
        div { class: "queue-head",
            div { class: "grow", div { class: "dim", {tr!("Відтворення з")} }
                // The source opens with a click (the page the queue was started from).
                {
                    let t = st.title.clone().unwrap_or_else(|| tr!("Черга"));
                    match super::queue_source(&t) {
                        Some(r) => rsx! { button { class: "queue-src", title: tr!("Відкрити «{0}»", t), onclick: move |_| { *FULL.write() = false; go(r.clone()) }, b { "{t}" } Icon { name: "chevron_right", size: 18 } } },
                        None => rsx! { b { "{t}" } },
                    }
                }
            }
            button { class: if st.shuffle { "sq on" } else { "sq" }, title: tr!("Перемішати"), onclick: move |_| playback::toggle_shuffle(), Icon { name: "shuffle" } }
            button { class: if st.repeat > 0 { "sq on" } else { "sq" }, title: tr!("Повтор"), onclick: move |_| playback::cycle_repeat(), Icon { name: if st.repeat == 2 { "repeat_one" } else { "repeat" } } }
            button { class: if autoplay { "sq on" } else { "sq" }, title: tr!("Автовідтворення"), onclick: move |_| set(|s| s.autoplay = !s.autoplay), Icon { name: "all_inclusive" } }
        }
        div { class: "q-scroll",
        div { "data-flip": "", "data-reorder": "", "data-jump": "{jump}", "data-current": "{st.index}", "data-rows": "{queue.len()}", "data-from": "{rows.from}", "data-to": "{rows.to}", "data-h": "{rows.h}",
        RowsBefore { rows }
        for (i, s) in queue.iter().enumerate().take(rows.to).skip(rows.from) {
            div { key: "{keys[i]}", "data-key": "{keys[i]}", "data-i": "{i}", class: if i == st.index { "drag-wrap current" } else { "drag-wrap" },
                ItemRow { item: Item::Song(s.clone()), queue_index: Some(i) }
            }
        }
        RowsAfter { rows, len: queue.len(), compact: false, state }
        MoveSink { onmove: move |(f, t)| playback::move_item(f, t) }
        }
        div { class: "pills",
            button { class: "btn", onclick: move |_| playback::clear_upcoming(), {tr!("Очистити наступні")} }
            button { class: "btn", onclick: move |_| *ADD_TO.write() = Some(PSTATE.read().queue.to_vec()), {tr!("Зберегти чергу як плейлист")} }
        }
        }
    }
}

/// Lyrics: every source is asked at once and the best is shown (word by word, then timed lines, then plain text); the
/// others can be picked instead. Timed lines fill as they're sung — or light up whole lines.
#[component]
fn LyricsView(song: Song) -> Element {
    let s = SETTINGS.read().clone();
    let sid = song.clone();
    let lrclib = use_memo(|| { let s = SETTINGS.read(); (s.lrclib, s.word_lyrics) });
    let mut lyrics = use_resource(move || { let song = sid.clone(); let _ = lrclib.read(); async move { bg(async move {
        // One lost request is not yet "no lyrics": asked once more before it says so.
        match crate::lyrics::all(&song).await { Err(_) => { tokio::time::sleep(std::time::Duration::from_millis(1200)).await; crate::lyrics::all(&song).await } r => r }
    }).await } });
    // The source picked for this song (another song starts with the best one again).
    let mut pick = use_signal(|| (String::new(), 0usize));
    let picked = if pick.read().0 == song.id { pick.read().1 } else { 0 };
    let flow = s.lyrics_flow;
    // The lyrics on the screen, and the same with the time of every word once it is heard in the sound.
    let shown = match &*lyrics.read() { Some(Ok(all)) if !all.is_empty() => Some(all[picked.min(all.len() - 1)].clone()), _ => None };
    let (times, retry) = use_word_times(&song.id, shown);
    let consent = rsx! {
        if !s.lrclib && !s.word_lyrics {
            details { class: "card-note lyrics-consent", open: !s.lrclib_hint_hidden,
                summary { {tr!("Текст у такт музиці")} }
                p { class: "dim", {tr!("Щоб рядки підсвічувалися в момент виконання, як у Spotify, потрібен запит до відкритої бази LRCLIB (lrclib.net): ")} {tr!("надсилаються лише назва, виконавець і тривалість — без акаунта й ідентифікаторів.")} }
                div { class: "pills",
                    button { class: "btn accent", onclick: move |_| { crate::lyrics::clear(); set(|s| s.lrclib = true) }, {tr!("Увімкнути синхронізацію")} }
                    if !s.lrclib_hint_hidden { button { class: "btn", onclick: move |_| set(|s| s.lrclib_hint_hidden = true), {tr!("Більше не показувати")} } }
                }
            }
        }
    };
    // The tools row sits above the scrolling words (not over them), so no line ever shows through it.
    rsx! {
        div { class: "lyr-wrap",
            match &*lyrics.read() {
                None => rsx! { div { class: "lyr-scroll", div { class: "loading", span { class: "spinner" } } } },
                Some(Err(_)) => rsx! { div { class: "lyr-scroll", {consent} div { class: "lyr-none", p { {tr!("Не вдалося завантажити текст")} } button { class: "btn", onclick: move |_| { lyrics.clear(); lyrics.restart() }, {tr!("Спробувати ще раз")} } } } },
                Some(Ok(all)) if all.is_empty() => rsx! { div { class: "lyr-scroll", {consent} div { class: "lyr-none", p { {tr!("Для цієї пісні немає тексту.")} } } } },
                Some(Ok(all)) => {
                    let at = picked.min(all.len() - 1);
                    let l = if let Times::Found(l) = &times { l.clone() } else { all[at].clone() };
                    let heard = matches!(times, Times::Found(_)).then(|| if crate::lyrics::by_word(&all[at]) { if l.synced == all[at].synced { "" } else { "moved" } } else { "words" }).unwrap_or_default();
                    let song_id = song.id.clone();
                    rsx! {
                        if l.synced.is_some() {
                            div { class: "lyr-tools",
                                    div { class: "seg", style: "--n:2;--i:{flow as u8}",
                                        button { class: if !flow { "on" } else { "" }, title: tr!("Рядок, який співають, підсвічується цілком"), onclick: move |_| set(|s| s.lyrics_flow = false), {tr!("Рядками")} }
                                        button { class: if flow { "on" } else { "" }, title: tr!("Слова заповнюються кольором у міру співу, як у караоке"), onclick: move |_| set(|s| s.lyrics_flow = true), {tr!("Поступово")} }
                                    }
                                WordTimes { times: times.clone(), retry }
                                LyricsOffset {}
                            }
                        }
                        div { class: "lyr-scroll",
                            if l.synced.is_none() { {consent} }
                            if (s.lrclib || s.word_lyrics) && l.synced.is_none() {
                                div { class: "dim small", {tr!("Текст у такт музиці")} " · " {tr!("Нічого не знайдено")} }
                            }
                            SyncedOrPlain { key: "{l.source}", lyrics: l.clone(), flow, heard }
                            // Under the last line: whose lyrics these are. With several sources that line is the choice.
                            div { class: "lyr-foot dim small",
                                if all.len() > 1 {
                                    span { {tr!("Джерело тексту")} ":" }
                                    select { onchange: move |e| if let Ok(i) = e.value().parse::<usize>() { pick.set((song_id.clone(), i)) },
                                        for (i, x) in all.iter().enumerate() { option { value: "{i}", selected: i == at, "{x.source} · " if i == at && heard == "words" { {tr!("по словах")} } else { {timing(x)} } } }
                                    }
                                } else { span { {tr!("Текст: {0}", l.source)} } }
                                if heard == "words" { span { {tr!("час слів знайдено на цьому комп'ютері (Whisper)")} } }
                                if heard == "moved" { span { {tr!("час зсунуто під цей запис (Whisper)")} } }
                            }
                        }
                    }
                },
            }
        }
    }
}

/// How a source's lyrics are timed, for the source picker.
fn timing(l: &Lyrics) -> String {
    if crate::lyrics::by_word(l) { tr!("по словах") } else if l.synced.is_some() { tr!("по рядках") } else { tr!("без часу") }
}

/// How far the finding of the words' own times is (align.rs), for the lyrics on the screen.
#[derive(Clone, PartialEq)]
enum Times { /** The switch is off. */ Off, /** The song's sound is not here yet. */ Waiting, Working, Found(Lyrics), /** Not heard in the sound. */ No, /** The model could not be fetched. */ NoModel }

/// Finds the times of the words of `shown` when the switch is on: fetches the model once, waits for the song's sound, listens.
/// With "the highest precision" on, what the first model heard is shown at once and made better by the second one meanwhile.
/// Near the end of the song it does the same for the next one, so that one starts with its words in place.
fn use_word_times(id: &str, shown: Option<Lyrics>) -> (Times, EventHandler<()>) {
    let (on, best) = { let s = SETTINGS.read(); (s.word_align, s.word_align_best) };
    let (id, of) = (id.to_string(), shown.clone());
    let mut sofar = use_signal(|| None::<(Lyrics, Lyrics)>);
    let mut again = use_signal(|| 0u32);
    let mut waiting = use_signal(|| false);
    let found = use_resource(use_reactive!(|on, best, id, shown| {
        let _ = again.read();
        async move {
            let l = shown.filter(|l| on && l.synced.is_some())?;
            if bg(align::fetch_model(false)).await.is_err() { return Some((l, Times::NoModel)) }
            let mut second = false;
            loop {
                let (i, a) = (id.clone(), l.clone());
                let w = bg(async move { align::words(&i, &a, false, second).await }).await;
                let here = matches!(w, align::Words::NotYet);
                if *waiting.peek() != here { waiting.set(here) }
                match w {
                    // Shown at once; the second model (fetched now, if it is not here yet) makes it better meanwhile.
                    align::Words::Found(f) if best && !second => {
                        sofar.set(Some((l.clone(), f.clone())));
                        if bg(align::fetch_model(true)).await.is_err() { return Some((l, Times::Found(f))) }
                        second = true
                    }
                    align::Words::Found(f) => return Some((l, Times::Found(f))),
                    align::Words::No if second => return sofar.peek().clone().map(|(l, f)| (l, Times::Found(f))),
                    align::Words::No => return Some((l, Times::No)),
                    align::Words::NotYet => sleep_ms(1200).await,
                }
            }
        }
    }));
    use_future(move || async move {
        let mut ready = String::new();
        loop {
            sleep_ms(4000).await;
            let sh = playback::shared();
            let left = sh.duration_ms.load(std::sync::atomic::Ordering::Relaxed).saturating_sub(sh.position_ms());
            if !SETTINGS.peek().word_align || left == 0 || left > 45_000 || !align::have_model() { continue }
            let Some(next) = playback::up_next().filter(|n| n.id != ready) else { continue };
            let name = next.id.clone();
            let done = bg(async move {
                let Some(l) = crate::lyrics::all(&next).await.ok().and_then(|all| all.into_iter().next()) else { return true };
                let mut w = align::words(&next.id, &l, true, false).await;
                if matches!(w, align::Words::Found(_)) && crate::settings::get().word_align_best && align::SECOND.here() { w = align::words(&next.id, &l, true, true).await }
                !matches!(w, align::Words::NotYet)
            }).await;
            if done { ready = name }
        }
    });
    let now = match &*found.read() {
        _ if !on => Times::Off,
        Some(Some((l, t))) if Some(l) == of.as_ref() => t.clone(),
        _ if sofar.read().as_ref().is_some_and(|(l, _)| Some(l) == of.as_ref()) => sofar.read().clone().map_or(Times::Working, |(_, f)| Times::Found(f)),
        _ if *waiting.read() => Times::Waiting,
        _ => Times::Working,
    };
    (now, use_callback(move |_| again += 1))
}

/// Asks whether to find the words' own times, saying what that takes.
fn offer_word_times() {
    ask(tr!("Точний час кожного слова"), tr!("Невелика модель Whisper послухає пісню на цьому комп'ютері й знайде, коли співають кожне слово. Звук нікуди не надсилається.\n\nМодель (32 МБ) завантажиться один раз з huggingface.co. Вимкнути можна в налаштуваннях відтворення."),
        tr!("Увімкнути"), false, || set(|s| s.word_align = true));
}

/// "Exactly by words": offered while the switch is off, then how it goes.
#[component]
fn WordTimes(times: Times, retry: EventHandler<()>) -> Element {
    let mut got = use_signal(|| 0u64);
    let work = times == Times::Working;
    use_future(move || async move { loop { let v = align::FETCHED.load(std::sync::atomic::Ordering::Relaxed); if *got.peek() != v { got.set(v) } sleep_ms(250).await } });
    let percent = *got.read();
    match times {
        Times::Off => rsx! { button { class: "lyr-exact", title: tr!("Знайти час кожного слова за самим звуком, на цьому комп'ютері"), onclick: move |_| offer_word_times(), Icon { name: "graphic_eq", size: 18 } {tr!("Точно по словах")} } },
        _ if *got.read() > 0 && work => rsx! { span { class: "lyr-exact work", title: tr!("Модель завантажується один раз"), style: "--p:{percent}%", {tr!("Модель: {0}%", percent)} } },
        Times::Working => rsx! { span { class: "lyr-exact work", title: tr!("Комп'ютер слухає пісню й шукає, коли співають кожне слово"), Bars {} {tr!("Слухаю пісню…")} } },
        Times::Waiting => rsx! { span { class: "lyr-exact", title: tr!("Слова буде знайдено, щойно пісня завантажиться"), Icon { name: "graphic_eq", size: 18 } {tr!("Чекаю на звук…")} } },
        Times::Found(_) => rsx! { span { class: "lyr-exact done", title: tr!("Час кожного слова знайдено за звуком цієї пісні"), Icon { name: "graphic_eq", size: 18 } Icon { name: "check", size: 15 } } },
        Times::No => rsx! { span { class: "lyr-exact none", title: tr!("У звуці цієї пісні слова не розпізнано, тому їхній час приблизний"), Icon { name: "graphic_eq", size: 18 } Icon { name: "close", size: 15 } } },
        Times::NoModel => rsx! { button { class: "lyr-exact", title: tr!("Модель не завантажилася. Натисніть, щоб спробувати ще раз"), onclick: move |_| retry.call(()), Icon { name: "refresh", size: 18 } {tr!("Модель не завантажилася")} } },
    }
}

#[component]
fn SyncedOrPlain(lyrics: Lyrics, flow: bool, heard: &'static str) -> Element {
    let Some(lines) = lyrics.synced else {
        return rsx! { div { class: "lyrics-plain", for (i, l) in lyrics.text.lines().enumerate() { p { key: "{i}", "{l}" } } } };
    };
    rsx! {
        // data-v: the same lines with other times. The script takes them over where it is (assets/lyrics.js).
        div { class: if flow { "lyrics flow" } else { "lyrics" }, "data-v": "{heard}",
            TimedLines { lines }
        }
    }
}

#[component]
fn TimedLines(lines: Vec<crate::lyrics::SyncedLine>) -> Element {
    // One script for as long as the lyrics are shown, fed the clock 5× a second through its channel. (A new script
    // per update — compiled each time by the web view — made a steady stream of work and garbage.)
    let clock = use_hook(|| std::rc::Rc::new(document::eval(
        "for (;;) { const m = await dioxus.recv(); if (m === null) break; window.pmSync && window.pmSync(m[0], m[1], false); }")));
    let c2 = clock.clone();
    use_future(move || { let clock = c2.clone(); async move {
        loop {
            let (pos, playing) = lyrics_clock();
            if clock.send(serde_json::json!([pos, playing])).is_err() { break }
            sleep_ms(200).await;
        }
    } });
    use_drop(move || { let _ = clock.send(serde_json::Value::Null); document::eval("window.pmReleaseLyrics()"); });
    let pace = karaoke::pace(&lines);
    rsx! {
        for (i, l) in lines.iter().enumerate() {
            {
                let t = l.time;
                let points = serde_json::to_string(&karaoke::timeline(&lines, i, pace)).unwrap();
                // Words with their character ranges, so a wrapped line still fills word by word.
                let mut words = Vec::new(); let mut at = 0usize;
                for w in l.text.split(' ') { let n = w.chars().count(); words.push((w.to_string(), at, at + n)); at += n + 1; }
                rsx! {
                    div { key: "{i}", class: "lyr-line", "data-time": "{t}", "data-points": "{points}",
                        onclick: move |_| playback::seek(t.max(0) as u64),
                        if l.text.trim().is_empty() { "♪" }
                        for (w, a, b) in words { span { class: "w", "data-a": "{a}", "data-b": "{b}", "{w}" } " " }
                    }
                }
            }
        }
    }
}

#[component]
fn RelatedView(song: Song) -> Element {
    let id = song.id.clone();
    let r = use_resource(move || { let id = id.clone(); async move { bg(async move { crate::yt::related(&id).await }).await } });
    let out = match &*r.read() {
        None => rsx! { SkeletonRows { n: 8 } },
        // Network / YouTube errors are not shown raw: a plain sentence instead.
        Some(Err(_)) => rsx! { div { class: "dim center", {tr!("Не вдалося завантажити схожі пісні. Спробуйте пізніше.")} } },
        Some(Ok(sh)) if sh.is_empty() => rsx! { div { class: "dim center", {tr!("Схожих пісень не знайдено.")} } },
        Some(Ok(sh)) => rsx! { for (i, s) in sh.clone().into_iter().enumerate() { ShelfView { key: "{s.title}", shelf: s, eager: i == 0 } } },
    };
    out
}

/// 1 234 567 → "1,2 млн" (the words follow the interface language).
pub fn count(n: u64) -> String {
    let short = |v: f64| { let t = format!("{:.1}", v); t.trim_end_matches(".0").replace('.', ",") };
    match n {
        n if n >= 1_000_000_000 => tr!("{0} млрд", short(n as f64 / 1e9)),
        n if n >= 1_000_000 => tr!("{0} млн", short(n as f64 / 1e6)),
        n if n >= 10_000 => tr!("{0} тис.", format!("{:.0}", n as f64 / 1e3)),
        n if n >= 1_000 => tr!("{0} тис.", short(n as f64 / 1e3)),
        n => n.to_string(),
    }
}

/// "About the song", like YouTube Music: views, likes, date, the description and the comments.
/// Loaded only when this tab is opened (one guest request, the same as YouTube's own page).
#[component]
fn AboutView(song: Song) -> Element {
    let id = song.id.clone();
    let local = id.starts_with("file:");
    let mut extra = use_signal(Vec::<crate::yt::CommentItem>::new);
    let mut more = use_signal(|| None::<String>);
    let mut loading_more = use_signal(|| false);
    let mut open_desc = use_signal(|| false);
    let info = use_resource(move || { let id = id.clone(); async move {
        if local { return Err(String::new()) }
        let r = bg(async move { crate::yt::song_info(&id).await }).await.map_err(|e| e.to_string());
        if let Ok(i) = &r { more.set(i.more.clone()) }
        r
    } });
    let out = match &*info.read() {
        _ if local => rsx! { div { class: "dim center", {tr!("Це файл з комп'ютера — у нього немає сторінки на YouTube.")} } },
        None => rsx! { div { class: "loading", span { class: "spinner" } } },
        Some(Err(_)) => rsx! { div { class: "dim center", {tr!("Не вдалося завантажити. Спробуйте пізніше.")} } },
        Some(Ok(i)) => {
            let visitor = i.visitor.clone();
            let mut comments = i.comments.clone();
            comments.extend(extra.read().iter().cloned());
            rsx! {
                div { class: "about",
                    div { class: "about-stats",
                        div { class: "about-stat", Icon { name: "visibility", size: 22 } b { {count(i.views)} } span { {tr!("переглядів")} } }
                        if let Some(l) = i.likes { div { class: "about-stat", Icon { name: "thumb_up", size: 22 } b { {count(l as u64)} } span { {tr!("лайків")} } } }
                        if let Some(d) = i.date.clone() { div { class: "about-stat", Icon { name: "calendar_month", size: 22 } b { "{d}" } span { {tr!("опубліковано")} } } }
                    }
                    if !i.description.trim().is_empty() {
                        div { class: if *open_desc.read() { "about-desc open" } else { "about-desc" }, onclick: move |_| { let v = *open_desc.peek(); open_desc.set(!v) },
                            if !i.channel.is_empty() { b { "{i.channel}" } }
                            p { class: "pre", "{i.description.trim()}" }
                            span { class: "about-more", if *open_desc.read() { {tr!("Згорнути")} } else { {tr!("Більше")} } }
                        }
                    }
                    h3 { class: "about-h", {tr!("Коментарі")} if let Some(n) = i.comment_count { span { class: "dim", " · {count(n)}" } } }
                    if comments.is_empty() { p { class: "dim", {tr!("Коментарів немає або їх вимкнено.")} } }
                    for (n, c) in comments.into_iter().enumerate() { CommentThread { key: "{n}", c, visitor: visitor.clone() } }
                    if let Some(tok) = more.read().clone() {
                        button { class: "btn small about-load", disabled: *loading_more.read(), onclick: move |_| {
                                let (tok, v) = (tok.clone(), visitor.clone());
                                loading_more.set(true);
                                spawn(async move {
                                    match bg(async move { crate::yt::more_comments(&tok, v.as_deref()).await }).await {
                                        Ok((items, next)) => { extra.write().extend(items); more.set(next) }
                                        Err(_) => toast(tr!("Не вдалося завантажити. Спробуйте пізніше.")),
                                    }
                                    loading_more.set(false);
                                });
                            }, if *loading_more.read() { span { class: "spinner small" } } else { {tr!("Показати ще коментарі")} } }
                    }
                }
            }
        }
    };
    out
}

/// Page script for the lyrics: smooth clock + per-word fill + gentle auto-scroll.
pub const LYRICS_JS: &str = include_str!("../../assets/lyrics.js");


/// One comment as YouTube Music shows it, with its replies opened in place under it ("N replies").
#[component]
fn CommentThread(c: crate::yt::CommentItem, visitor: Option<String>) -> Element {
    let mut open = use_signal(|| false);
    let mut replies = use_signal(Vec::<crate::yt::CommentItem>::new);
    // Where the next replies come from: the comment's own token first, then the continuation YouTube returns.
    let mut next = use_signal(|| c.reply_token.clone());
    let mut loading = use_signal(|| false);
    // In a signal, so the loader below can be used by both buttons.
    let visitor = use_signal(|| visitor);
    let mut load = move || {
        let Some(tok) = next.read().clone() else { return };
        let v = visitor.read().clone();
        loading.set(true);
        spawn(async move {
            match bg(async move { crate::yt::more_comments(&tok, v.as_deref()).await }).await {
                Ok((items, more)) => { replies.write().extend(items); next.set(more) }
                Err(_) => toast(tr!("Не вдалося завантажити")),
            }
            loading.set(false);
        });
    };
    let has_thread = c.replies > 0 && c.reply_token.is_some();
    rsx! {
        CommentRow { c: c.clone() }
        if has_thread {
            button { class: "cmt-replies", onclick: move |_| { let o = !*open.peek(); open.set(o); if o && replies.peek().is_empty() && !*loading.peek() { load() } },
                Icon { name: if *open.read() { "expand_less" } else { "expand_more" }, size: 18 } {tr!("Відповідей: {0}", c.replies)} }
        }
        if *open.read() {
            div { class: "cmt-thread",
                for (i, r) in replies.read().iter().cloned().enumerate() { CommentRow { key: "{i}", c: r } }
                if *loading.read() { span { class: "spinner small" } }
                else if !replies.read().is_empty() && next.read().is_some() {
                    button { class: "cmt-replies", onclick: move |_| load(), {tr!("Показати ще відповіді")} }
                }
            }
        }
    }
}

#[component]
fn CommentRow(c: crate::yt::CommentItem) -> Element {
    rsx! {
        div { class: "cmt",
            if let Some(a) = c.avatar.clone() { img { class: "cmt-av", src: "{img(Some(&a))}", decoding: "async", draggable: "false" } } else { div { class: "cmt-av ini", {c.author.trim_start_matches('@').chars().next().map(|x| x.to_uppercase().to_string()).unwrap_or_default()} } }
            div { class: "cmt-body",
                if c.pinned { div { class: "cmt-pin dim", Icon { name: "push_pin", size: 14 } {tr!("Закріплено")} } }
                div { class: "cmt-head",
                    b { class: if c.by_owner { "owner" } else { "" }, "{c.author}" }
                    if !c.date.is_empty() { span { class: "dim", "· {c.date}" } }
                }
                p { class: "pre", "{c.text}" }
                div { class: "cmt-foot dim",
                    Icon { name: "thumb_up", size: 15 } span { if c.likes > 0 { {count(c.likes as u64)} } }
                    Icon { name: "thumb_down", size: 15 }
                    if c.hearted { Icon { name: "favorite", size: 15, fill: true } }
                }
            }
        }
    }
}

/// "Text earlier / later" in 50 ms steps, remembered for the current audio output.
#[component]
fn LyricsOffset() -> Element {
    let _ = SETTINGS.read();
    let ms = lyrics_offset();
    let bt = is_bluetooth(&OUTPUT.lock());
    let nudge = move |d: i32| {
        let out = OUTPUT.lock().clone();
        let v = (lyrics_offset() + d).clamp(-2000, 2000);
        set(move |s| { s.lyrics_offsets.insert(out, v); });
        push_lyrics_clock(true);
    };
    rsx! {
        div { class: "lyr-offset", title: if bt { tr!("Bluetooth-навушники затримують звук. Якщо текст випереджає спів — «пізніше», якщо відстає — «раніше». Запам'ятовується для цього пристрою виводу.") } else { tr!("Якщо текст випереджає спів — «пізніше», якщо відстає — «раніше». Запам'ятовується для цього пристрою виводу.") },
            button { class: "sq", title: tr!("Текст раніше"), onclick: move |_| nudge(-50), "−" }
            span { class: "small lyr-offset-label", span { class: "lyr-offset-w", {tr!("Зсув тексту")} " " } {format!("{:+.2}{}", ms as f64 / 1000.0, tr!(" с"))} if bt { " · Bluetooth" } }
            button { class: "sq", title: tr!("Текст пізніше"), onclick: move |_| nudge(50), "+" }
        }
    }
}

const EQ_PRESETS: &[(&str, [f32; 10])] = &[
    ("Рівно", [0.0; 10]),
    ("Більше басів", [6.0, 5.0, 4.0, 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
    ("Менше басів", [-6.0, -5.0, -4.0, -2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
    ("Вокал", [-2.0, -2.0, -1.0, 0.0, 2.0, 3.0, 3.0, 2.0, 0.0, -1.0]),
    ("Високі", [0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 2.0, 4.0, 5.0, 6.0]),
    ("Рок", [4.0, 3.0, 2.0, 0.0, -1.0, -1.0, 1.0, 2.0, 3.0, 4.0]),
    ("Поп", [-1.0, 0.0, 2.0, 3.0, 3.0, 2.0, 0.0, -1.0, -1.0, -1.0]),
    ("Електронна", [5.0, 4.0, 2.0, 0.0, -1.0, 1.0, 0.0, 1.0, 3.0, 4.0]),
    ("Акустика", [3.0, 2.0, 1.0, 1.0, 2.0, 2.0, 3.0, 2.0, 2.0, 1.0]),
    ("Тихо вночі", [4.0, 3.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 3.0, 4.0]),
];

/// Smooth curve through the band gains (Catmull-Rom as cubic Béziers), for the equalizer's graph.
fn eq_curve(g: &[f32; 10], w: f32, h: f32) -> (String, String) {
    let y = |v: f32| h / 2.0 - v / 12.0 * (h / 2.0 - 8.0);
    let mut pts: Vec<(f32, f32)> = vec![(0.0, y(g[0]))];
    pts.extend(g.iter().enumerate().map(|(i, v)| ((i as f32 + 0.5) / 10.0 * w, y(*v))));
    pts.push((w, y(g[9])));
    let mut d = format!("M{:.1},{:.1}", pts[0].0, pts[0].1);
    for i in 0..pts.len() - 1 {
        let p0 = pts[i.saturating_sub(1)]; let (p1, p2) = (pts[i], pts[i + 1]); let p3 = pts[(i + 2).min(pts.len() - 1)];
        let c1 = (p1.0 + (p2.0 - p0.0) / 6.0, p1.1 + (p2.1 - p0.1) / 6.0);
        let c2 = (p2.0 - (p3.0 - p1.0) / 6.0, p2.1 - (p3.1 - p1.1) / 6.0);
        d += &format!(" C{:.1},{:.1} {:.1},{:.1} {:.1},{:.1}", c1.0, c1.1, c2.0, c2.1, p2.0, p2.1);
    }
    let area = format!("{d} L{w},{:.1} L0,{:.1} Z", h / 2.0, h / 2.0);
    (d, area)
}

/// Equalizer: for all songs (the main one) or just for the current song. Changes are heard at once.
/// A graph shows the resulting sound curve; each band is a fader on top of it (wheel = ±1 dB, double click = 0).
#[component]
fn EqPopover() -> Element {
    let mut per_song = use_signal(|| false);
    // Naming a new preset of one's own (None = not saving).
    let mut naming = use_signal(|| None::<String>);
    if !*EQ_OPEN.read() { return rsx! {} }
    let s = SETTINGS.read().clone();
    let song = PSTATE.read().current().cloned();
    let sid = song.as_ref().map(|x| x.id.clone()).unwrap_or_default();
    let song_mode = *per_song.read() && !sid.is_empty();
    let gains = if song_mode { s.eq_songs.get(&sid).copied().unwrap_or(s.eq_gains) } else { s.eq_gains };
    let on = if song_mode { s.eq_songs.contains_key(&sid) } else { s.eq_on };
    let store = move |g: [f32; 10], sid: String, song_mode: bool| {
        if song_mode { set(move |st| { st.eq_songs.insert(sid, g); }) } else { set(move |st| { st.eq_gains = g; st.eq_on = true }) }
        playback::apply_eq();
    };
    let (s1, s2, s3, s4) = (sid.clone(), sid.clone(), sid.clone(), sid.clone());
    let (w, h) = (520.0f32, 170.0f32);
    let (line, area) = eq_curve(&gains, w, h);
    let preset = EQ_PRESETS.iter().find(|(_, g)| *g == gains).map(|p| p.0);
    let mine = s.eq_presets.clone();
    let my_preset = mine.iter().find(|(_, g)| *g == gains).map(|p| p.0.clone());
    let s5 = sid.clone();
    let mut save_preset = move |name: String| {
        let name = name.trim().to_string();
        if name.is_empty() { return }
        set(move |st| { st.eq_presets.retain(|p| p.0 != name); st.eq_presets.push((name, gains)) });
        naming.set(None);
        toast(tr!("Пресет збережено"));
    };
    rsx! {
        div { class: "dev-scrim", onclick: move |e| { e.stop_propagation(); *EQ_OPEN.write() = false } }
        div { class: "dev-pop eq-pop", onclick: move |e| e.stop_propagation(),
            div { class: "eq-head",
                div { class: "eq-title", Icon { name: "equalizer", size: 22 } span { {tr!("Еквалайзер")} } }
                div { class: "seg", style: "--n:2;--i:{song_mode as u8}",
                    button { class: if !song_mode { "on" } else { "" }, onclick: move |_| per_song.set(false), {tr!("Для всіх пісень")} }
                    button { class: if song_mode { "on" } else { "" }, disabled: sid.is_empty(), title: song.as_ref().map(|x| x.title.clone()).unwrap_or_default(), onclick: move |_| per_song.set(true), {tr!("Для цієї пісні")} }
                }
                if !song_mode {
                    input { r#type: "checkbox", class: "switch", checked: on, title: if on { tr!("Вимкнути еквалайзер") } else { tr!("Увімкнути еквалайзер") },
                        onchange: move |e| { let v = e.checked(); set(move |st| st.eq_on = v); playback::apply_eq() } }
                }
            }
            if song_mode {
                p { class: "dim small eq-note", if on { {tr!("Ця пісня звучить зі своїм налаштуванням.")} } else { {tr!("Змініть будь-яку смугу — і ця пісня завжди звучатиме саме так.")} } }
            }
            div { class: "eq-presets",
                for (name, g) in EQ_PRESETS.iter() {
                    {
                        let sid = s1.clone();
                        rsx! { button { class: if preset == Some(*name) && on { "chip on" } else { "chip" }, onclick: move |_| store(*g, sid.clone(), song_mode), {tr!(*name)} } }
                    }
                }
                // The user's own presets: a click applies, × deletes.
                for (name, g) in mine {
                    {
                        let (sid, n1, n2) = (s5.clone(), name.clone(), name.clone());
                        rsx! {
                            span { key: "my{name}", class: if my_preset.as_deref() == Some(name.as_str()) && on { "chip mine on" } else { "chip mine" },
                                button { class: "chip-main", onclick: move |_| store(g, sid.clone(), song_mode), "{n1}" }
                                button { class: "chip-x", title: tr!("Видалити пресет"), onclick: move |_| { let n = n2.clone(); set(move |st| st.eq_presets.retain(|p| p.0 != n)) }, Icon { name: "close", size: 14 } }
                            }
                        }
                    }
                }
            }
            if let Some(n) = naming.read().clone() {
                div { class: "eq-save",
                    input { class: "field", placeholder: tr!("Назва пресета"), value: "{n}", autofocus: true, maxlength: "30",
                        oninput: move |e| naming.set(Some(e.value())),
                        onkeydown: move |e: KeyboardEvent| { if e.key() == Key::Enter { let v = naming.peek().clone().unwrap_or_default(); save_preset(v) } else if e.key() == Key::Escape { naming.set(None) } } }
                    button { class: "btn small", onclick: move |_| naming.set(None), {tr!("Скасувати")} }
                    button { class: "btn small accent", disabled: n.trim().is_empty(), onclick: move |_| { let v = naming.peek().clone().unwrap_or_default(); save_preset(v) }, {tr!("Зберегти")} }
                }
            }
            div { class: if on { "eq-graph" } else { "eq-graph off" },
                svg { class: "eq-svg", view_box: "0 0 {w} {h}", preserve_aspect_ratio: "none",
                    defs { linearGradient { id: "eqfill", x1: "0", y1: "0", x2: "0", y2: "1",
                        stop { offset: "0", stop_color: "var(--accent)", stop_opacity: ".38" }
                        stop { offset: ".5", stop_color: "var(--accent)", stop_opacity: ".06" }
                        stop { offset: "1", stop_color: "var(--accent)", stop_opacity: ".38" } } }
                    for db in [12.0f32, 6.0, 0.0, -6.0, -12.0] {
                        { let y = h / 2.0 - db / 12.0 * (h / 2.0 - 8.0); rsx! { line { class: if db == 0.0 { "eq-zero" } else { "eq-grid" }, x1: "0", x2: "{w}", y1: "{y}", y2: "{y}" } } }
                    }
                    path { class: "eq-area", d: "{area}", fill: "url(#eqfill)" }
                    path { class: "eq-line", d: "{line}" }
                }
                div { class: "eq-scale", span { "+12" } span { "0" } span { "−12" } }
                div { class: "eq-bands",
                    for (i, f) in crate::audio::EQ_FREQS.iter().enumerate() {
                        {
                            let (sid, sid2, sid3) = (s2.clone(), s3.clone(), s4.clone());
                            let label = if *f >= 1000.0 { format!("{}k", f / 1000.0) } else { format!("{f}") };
                            let v = gains[i];
                            rsx! {
                                div { class: "eq-band",
                                    onwheel: move |e| { e.prevent_default(); let d = if e.delta().strip_units().y < 0.0 { 1.0 } else { -1.0 }; let mut g = gains; g[i] = (g[i] + d).clamp(-12.0, 12.0); store(g, sid2.clone(), song_mode) },
                                    ondoubleclick: move |_| { let mut g = gains; g[i] = 0.0; store(g, sid3.clone(), song_mode) },
                                    span { class: if v.abs() > 0.05 { "eq-val on" } else { "eq-val" }, {format!("{:+.0}", v)} }
                                    div { class: "eq-track",
                                        input { r#type: "range", class: "eq-slider", min: "-12", max: "12", step: "1", value: "{v}", title: "{label} Hz",
                                            oninput: move |e| if let Ok(x) = e.value().parse::<f32>() { let mut g = gains; g[i] = x; store(g, sid.clone(), song_mode) } }
                                    }
                                    span { class: "eq-freq", "{label}" }
                                }
                            }
                        }
                    }
                }
            }
            div { class: "eq-foot",
                span { class: "dim small grow", {tr!("Коліщатко миші — крок 1 дБ, подвійний клік — 0.")} }
                if naming.read().is_none() && preset.is_none() && my_preset.is_none() && gains.iter().any(|x| x.abs() > 0.05) {
                    button { class: "btn small", title: tr!("Зберегти поточні смуги як свій пресет"), onclick: move |_| naming.set(Some(String::new())), Icon { name: "add", size: 18 } {tr!("Зберегти як пресет")} }
                }
                if song_mode && on {
                    { let sid = sid.clone(); rsx! { button { class: "btn small", onclick: move |_| { let id = sid.clone(); set(move |st| { st.eq_songs.remove(&id); }); playback::apply_eq() }, {tr!("Прибрати налаштування цієї пісні")} } } }
                } else {
                    { let sid = sid.clone(); rsx! { button { class: "btn small", onclick: move |_| store([0.0; 10], sid.clone(), song_mode), Icon { name: "refresh", size: 18 } {tr!("Скинути")} } } }
                }
            }
        }
    }
}

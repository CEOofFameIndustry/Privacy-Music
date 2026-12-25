//! Statistics: how much, when and what was played, on one page. The time chart answers to what the pointer rests on: over
//! an artist, a song or an album every bar shows how much of it was theirs. Everything is counted on this computer.
//! The same numbers as cards, one after another: wrapped.rs ("Watch as a story").
use super::components::*;
use super::wrapped::{is_stream, persona, pretty, spaced, Wrap};
use super::*;
use crate::model::Song;
use crate::{db, playback};
use chrono::{Datelike, NaiveDate, TimeZone, Timelike};
use std::collections::HashMap;
use std::sync::Arc;

type Play = (Song, i64, i64);

/// A stretch of time in the chart: a bar.
#[derive(Clone, PartialEq, Default)]
pub struct Bar {
    /// "Tue, 3 December", and the few words under the axis (most bars have none).
    pub name: String,
    pub tick: String,
    pub ms: i64,
    /// Whose minutes these are: "a…" an artist, "s…" a song, "l…" an album.
    of: HashMap<String, i64>,
}
#[derive(Clone, PartialEq, Default)]
pub struct Album { pub name: String, pub id: String, pub artist: String, pub thumb: Option<String>, pub ms: i64, pub plays: usize }
#[derive(Clone, PartialEq, Default)]
pub struct Data {
    pub wrap: Wrap,
    pub bars: Vec<Bar>,
    /// Milliseconds by weekday (Monday first) and hour.
    pub heat: [[i64; 24]; 7],
    pub albums: Vec<Album>,
    /// The stretch of the same length before this one (none for all time, or when nothing was played then).
    pub before: Option<i64>,
    /// The last two weeks, today last: was there music?
    pub fortnight: Vec<bool>,
}

/// Ranges: −1 = today, N = the last N days, 0 = all time.
const RANGES: [i64; 6] = [-1, 7, 28, 183, 365, 0];
fn range_name(r: i64) -> String { match r { -1 => tr!("Сьогодні"), 7 => tr!("7 днів"), 28 => tr!("4 тижні"), 183 => tr!("6 місяців"), 365 => tr!("Рік"), _ => tr!("Весь час") } }

fn local(t: i64) -> Option<chrono::DateTime<chrono::Local>> { chrono::Local.timestamp_millis_opt(t).single() }
fn midnight(d: NaiveDate) -> i64 { d.and_hms_opt(0, 0, 0).and_then(|n| chrono::Local.from_local_datetime(&n).earliest()).map_or(0, |t| t.timestamp_millis()) }
fn month(m: u32) -> String {
    [tr!("січ"), tr!("лют"), tr!("бер"), tr!("кві"), tr!("тра"), tr!("чер"), tr!("лип"), tr!("сер"), tr!("вер"), tr!("жов"), tr!("лис"), tr!("гру")][(m.clamp(1, 12) - 1) as usize].clone()
}
fn weekday(i: usize) -> String { [tr!("Пн"), tr!("Вт"), tr!("Ср"), tr!("Чт"), tr!("Пт"), tr!("Сб"), tr!("Нд")][i.min(6)].clone() }
fn day(d: NaiveDate) -> String { let m = month(d.month()); if m.ends_with('月') { format!("{m}{}日", d.day()) } else { format!("{} {m}", d.day()) } }
fn of_year(m: u32, y: i32) -> String { let m = month(m); if m.ends_with('月') { format!("{y}年{m}") } else { format!("{m} {y}") } }

/// The bars of a range: hours of today, days, weeks or months, whichever makes a readable number of them.
/// Each is (from, until, name, tick).
fn stretches(range: i64, first: i64, now: i64) -> Vec<(i64, i64, String, String)> {
    let Some(today) = local(now).map(|t| t.date_naive()) else { return vec![] };
    let span = |d: i64| chrono::Duration::days(d);
    if range == -1 {
        let start = midnight(today);
        return (0..24).map(|h| (start + h * 3_600_000, start + (h + 1) * 3_600_000, format!("{h}:00 – {}:00", h + 1), if h % 6 == 0 { format!("{h}:00") } else { String::new() })).collect();
    }
    let from = if range > 0 { today - span(range - 1) } else { local(first).map_or(today, |t| t.date_naive()) };
    let days = (today - from).num_days() + 1;
    if days <= 45 {
        return (0..days).map(|i| {
            let d = from + span(i);
            let wd = weekday(d.weekday().num_days_from_monday() as usize);
            let tick = if days <= 8 { wd.clone() } else if d.weekday() == chrono::Weekday::Mon { day(d) } else { String::new() };
            (midnight(d), midnight(d + span(1)), format!("{wd}, {}", day(d)), tick)
        }).collect();
    }
    if days <= 300 {
        let mut out = vec![]; let mut a = from - span(from.weekday().num_days_from_monday() as i64); let mut last = 0;
        while a <= today {
            let b = a + span(6);
            let tick = if a.month() != last { last = a.month(); month(a.month()) } else { String::new() };
            out.push((midnight(a).max(midnight(from)), midnight(a + span(7)), format!("{} – {}", day(a.max(from)), day(b.min(today))), tick));
            a += span(7);
        }
        return out;
    }
    let mut out = vec![]; let (mut y, mut m) = (from.year(), from.month());
    let years = today.year() - from.year() > 4;
    while (y, m) <= (today.year(), today.month()) {
        let (ny, nm) = if years { (y + 1, 1) } else if m == 12 { (y + 1, 1) } else { (y, m + 1) };
        let at = |y, m| NaiveDate::from_ymd_opt(y, m, 1).map_or(0, midnight);
        // January says the year; the other names stand three months apart, and the first only where the next is not too close.
        let tick = if years || m == 1 { y.to_string() } else if m % 3 == 1 || (out.is_empty() && m % 3 == 2) { month(m) } else { String::new() };
        out.push((at(y, m), at(ny, nm), if years { y.to_string() } else { of_year(m, y) }, tick));
        (y, m) = (ny, nm);
    }
    out
}

pub fn compute(plays: &[Play], range: i64, now: i64) -> Data {
    let Some(today) = local(now).map(|t| t.date_naive()) else { return Data::default() };
    let from = match range { -1 => midnight(today), 0 => 0, n => midnight(today - chrono::Duration::days(n - 1)) };
    let mut d = Data { wrap: super::wrapped::compute(plays, from), ..Default::default() };
    let first = plays.iter().filter(|p| p.2 > 0).map(|p| p.1).min().unwrap_or(now);
    let cut = stretches(range, first, now);
    d.bars = cut.iter().map(|c| Bar { name: c.2.clone(), tick: c.3.clone(), ..Default::default() }).collect();
    let mut albums: HashMap<String, Album> = HashMap::new();
    for p in plays.iter().filter(|p| p.1 >= from && p.2 > 0) {
        let n = cut.partition_point(|c| c.1 <= p.1);
        if let Some(b) = d.bars.get_mut(n) {
            b.ms += p.2;
            *b.of.entry(format!("s{}", p.0.id)).or_default() += p.2;
            for a in &p.0.artists { *b.of.entry(format!("a{}", a.id.as_deref().unwrap_or(&a.name))).or_default() += p.2 }
            if let Some(a) = &p.0.album { *b.of.entry(format!("l{}", a.id.as_deref().unwrap_or(&a.name))).or_default() += p.2 }
        }
        if let Some(t) = local(p.1) { d.heat[t.weekday().num_days_from_monday() as usize][t.hour() as usize] += p.2 }
        if let Some(a) = &p.0.album {
            let e = albums.entry(a.id.clone().unwrap_or_else(|| a.name.clone())).or_insert_with(|| Album { name: a.name.clone(), id: a.id.clone().unwrap_or_default(), artist: p.0.artists.first().map(|x| x.name.clone()).unwrap_or_default(), thumb: p.0.thumbnail.clone(), ..Default::default() });
            e.ms += p.2; if is_stream(p) { e.plays += 1 }
        }
    }
    d.albums = albums.into_values().filter(|a| a.plays > 0).collect();
    d.albums.sort_by(|a, b| b.ms.cmp(&a.ms).then(a.name.cmp(&b.name)));
    d.albums.truncate(12);
    if from > 0 {
        // Up to the same moment: today until now against yesterday until this hour.
        let sum: i64 = plays.iter().filter(|p| p.1 >= from - (now - from) - if range > 0 { 0 } else { 86_400_000 - (now - from) } && p.1 < if range > 0 { from } else { now - 86_400_000 }).map(|p| p.2).sum();
        d.before = (sum >= 60_000).then_some(sum);
    }
    let heard: std::collections::HashSet<NaiveDate> = plays.iter().filter(|p| p.2 > 0).filter_map(|p| local(p.1)).map(|t| t.date_naive()).collect();
    // Days in a row, whatever the range (a day that has only begun does not break them).
    let mut at = if heard.contains(&today) { today } else { today - chrono::Duration::days(1) };
    d.wrap.streak = 0;
    while heard.contains(&at) { d.wrap.streak += 1; at -= chrono::Duration::days(1) }
    d.fortnight = (0..14).map(|i| heard.contains(&(today - chrono::Duration::days(13 - i)))).collect();
    d
}

/// A round step for the lines behind the bars, so that two or three of them fit (ms).
fn step(max: i64) -> i64 {
    const NICE: [i64; 14] = [5, 10, 15, 30, 60, 120, 180, 300, 600, 1200, 1800, 3000, 6000, 12000];
    NICE.iter().map(|m| m * 60_000).find(|s| max < s * 4).unwrap_or(max / 2)
}
fn axis(ms: i64) -> String { let m = ms / 60_000; if m >= 60 && m % 60 == 0 { tr!("{0} год", m / 60) } else { tr!("{0} хв", m) } }

/// A number that runs up to its value, from the one it showed before. It is there at once, and so is its width: nothing beside it
/// moves while other numbers run over it (assets/motion.js, style.css `.st-count`).
#[component]
fn Count(value: i64) -> Element { rsx! { span { class: "st-count", "data-count": "{value}", "{spaced(value)}" } } }

/// Listening through the period. `focus`: whose part of every bar is lit (none = the whole bars are).
#[component]
fn Chart(bars: Arc<Data>, focus: Option<(String, String)>) -> Element {
    let list = &bars.bars;
    let max = list.iter().map(|b| b.ms).max().unwrap_or(0).max(60_000);
    let s = step(max);
    let top = (max as f64 * 1.12).max(s as f64);
    let best = list.iter().position(|b| b.ms == max);
    let n = list.len().max(1);
    rsx! {
        div { class: if focus.is_some() { "st-chart focus" } else { "st-chart" }, role: "img", aria_label: tr!("Прослуховування за часом"),
            div { class: "st-plot",
                for i in 1..=((top / s as f64) as i64) { div { key: "g{i}", class: "st-line", style: "bottom:{(i * s) as f64 / top * 100.0:.2}%", span { "{axis(i * s)}" } } }
                div { class: "st-bars", style: "--n:{n}",
                    for (i, b) in list.iter().enumerate() {
                        {
                            let part = focus.as_ref().map(|f| b.of.get(&f.0).copied().unwrap_or(0));
                            let tip = match (&focus, part) {
                                (Some(f), Some(p)) if p > 0 => format!("{}\n{} · {}", pretty(p), f.1, b.name),
                                _ => format!("{}\n{}", if b.ms > 0 { pretty(b.ms) } else { tr!("Без музики") }, b.name),
                            };
                            rsx! {
                                div { key: "{i}", class: "st-bar", "data-tip": "{tip}", "data-now": "1", style: "--i:{i}",
                                    i { style: "height:{(b.ms as f64 / top * 100.0):.2}%",
                                        b { style: "height:{part.map_or(0.0, |p| p as f64 / b.ms.max(1) as f64 * 100.0):.1}%" }
                                        if best == Some(i) && n > 1 { em { class: if i * 5 < n { "l" } else if i * 5 >= n * 4 { "r" } else { "" }, "{pretty(b.ms)}" } }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            div { class: "st-ticks", style: "--n:{n}", for (i, b) in list.iter().enumerate() { span { key: "{i}", if !b.tick.is_empty() { b { "{b.tick}" } } } } }
        }
    }
}

/// Every hour of the week, brighter where there was more music.
#[component]
fn Week(data: Arc<Data>) -> Element {
    let max = data.heat.iter().flatten().copied().max().unwrap_or(0).max(1);
    rsx! {
        div { class: "st-week",
            for d in 0..7usize {
                span { key: "d{d}", class: "st-wd", "{weekday(d)}" }
                for h in 0..24usize {
                    {
                        let v = data.heat[d][h];
                        // Not quite in proportion: a quiet hour is still seen next to a loud one.
                        let k = if v > 0 { (10.0 + 90.0 * (v as f64 / max as f64).powf(0.72)).round() } else { 0.0 };
                        let what = if v > 0 { pretty(v) } else { tr!("Без музики") };
                        rsx! { i { key: "{d}-{h}", class: if v == max { "max" } else { "" }, "data-tip": "{what}\n{weekday(d)}, {h}:00 – {h + 1}:00", "data-now": "1", style: "--v:{k}%;--w:{d + h}" } }
                    }
                }
            }
            span {}
            for h in 0..24usize { span { key: "h{h}", class: "st-hour", if h % 6 == 0 { "{h}:00" } } }
        }
    }
}

/// When it was played through the period, as one small shape.
fn spark(bars: &[Bar], key: &str) -> String {
    let v: Vec<i64> = bars.iter().map(|b| b.of.get(key).copied().unwrap_or(0)).collect();
    let (max, w) = (v.iter().copied().max().unwrap_or(0).max(1) as f64, 100.0 / v.len().max(1) as f64);
    v.iter().enumerate().map(|(i, x)| { let h = (*x as f64 / max * 22.0).max(if *x > 0 { 2.5 } else { 1.0 }); format!("M{:.1} 24v-{h:.1}h{:.1}v{h:.1}z", i as f64 * w + w * 0.14, w * 0.72) }).collect()
}

/// A place in a top: number, picture, name, when and how much — and a line as long as its share of the first one.
#[component]
fn Place(n: usize, shape: String, thumb: Option<String>, round: bool, name: String, sub: String, value: String, part: f64, playing: bool, onhover: EventHandler<bool>, onclick: EventHandler<()>, onmenu: EventHandler<MouseEvent>) -> Element {
    rsx! {
        div { class: if playing { "st-row playing" } else { "st-row" }, role: "button", tabindex: "0", style: "--p:{part:.1}%;--i:{n}",
            onmouseenter: move |_| onhover.call(true), onmouseleave: move |_| onhover.call(false),
            onclick: move |_| onclick.call(()), onkeydown: move |e: KeyboardEvent| if e.key() == Key::Enter { e.stop_propagation(); onclick.call(()) },
            oncontextmenu: move |e| { e.prevent_default(); onmenu.call(e) },
            span { class: "st-n", if playing { Bars {} } else { "{n}" } }
            Thumb { url: thumb, class: "t48".to_string(), round, fallback: if round { "person".to_string() } else { "music_note".to_string() } }
            div { class: "st-what", div { class: "row-title ellipsis", "{name}" } div { class: "row-sub ellipsis", "{sub}" } div { class: "st-part", i {} } }
            svg { class: "st-spark", view_box: "0 0 100 24", preserve_aspect_ratio: "none", "aria-hidden": "true", path { d: "{shape}" } }
            span { class: "st-val", "{value}" }
        }
    }
}

/// What was shown last for each range: opened again, the page is there at once and only its numbers move on.
static LAST: GlobalSignal<HashMap<i64, Arc<Data>>> = Signal::global(HashMap::new);
static RANGE: GlobalSignal<i64> = Signal::global(|| 28);

/// Counts the stretches that have not been counted yet, so that the page opens and changes at once. Off the window's thread.
pub async fn ahead() {
    let known: Vec<i64> = LAST.peek().keys().copied().collect();
    if known.len() == RANGES.len() { return }
    let new = bg(async move {
        let (plays, now) = (db::plays(), db::now_ms());
        RANGES.iter().filter(|r| !known.contains(r)).map(|r| (*r, Arc::new(compute(&plays, *r, now)))).collect::<Vec<_>>()
    }).await;
    let mut all = LAST.write();
    for (r, d) in new { all.entry(r).or_insert(d); }
}

#[component]
pub fn Stats() -> Element {
    let chosen = *RANGE.read();
    // Refreshes while open, so the song playing now is counted as it plays. Counted off the window's thread.
    use_resource(move || { let r = *RANGE.read(); async move {
        loop {
            let d = bg(async move { compute(&db::plays(), r, db::now_ms()) }).await;
            if LAST.peek().get(&r).map_or(true, |old| **old != d) { LAST.write().insert(r, Arc::new(d)); }
            sleep_ms(700).await;
            ahead().await;
            sleep_ms(4300).await;
        }
    } });
    // Another stretch of time does not jump in: what depends on it fades (.going), is changed while it is not seen, and comes back.
    // One that has not been counted yet is waited for like that too.
    let mut on_page = use_signal(|| *RANGE.peek());
    use_effect(move || {
        let r = *RANGE.read();
        if r == *on_page.peek() { return }
        spawn(async move {
            sleep_ms(paced_ms(190)).await;
            for _ in 0..300 { if LAST.peek().contains_key(&r) || *RANGE.peek() != r { break } sleep_ms(10).await }
            if *RANGE.peek() == r { on_page.set(r) }
        });
    });
    let range = *on_page.read();
    let going = range != chosen;
    let data = LAST.read().get(&range).cloned();
    let mut focus = use_signal(|| None::<(String, String)>);
    let mut all = use_signal(|| false);
    // The photos of the top artists, once they are fetched.
    let mut photos = use_signal(|| 0u32);
    let _ = photos.read();
    let want: Vec<String> = data.iter().flat_map(|d| d.wrap.artists.iter().take(10)).filter_map(|a| a.id.clone()).filter(|i| i.starts_with("UC")).collect();
    use_effect(use_reactive!(|want| { spawn(async move { if super::wrapped::fetch_photos(want).await { *photos.write() += 1 } }); }));
    let at = RANGES.iter().position(|r| *r == chosen).unwrap_or(2);
    let cur = CURRENT.read().clone();
    let limit = if *all.read() { 30 } else { 8 };
    rsx! {
        div { class: if going { "page stats going" } else { "page stats" },
            div { class: "st-top",
                h1 { class: "page-title", {tr!("Статистика")} }
                div { class: "seg", style: "--n:6;--i:{at}", for r in RANGES { button { key: "{r}", class: if r == chosen { "on" } else { "" }, onclick: move |_| { focus.set(None); *RANGE.write() = r }, "{range_name(r)}" } } }
                // (Always there, or the row beside it would move when the first numbers come.)
                { let some = data.as_ref().is_some_and(|d| !d.wrap.songs.is_empty()); rsx! { button { class: "btn", disabled: !some, onclick: { let d = data.clone(); move |_| if let Some(d) = &d { *super::wrapped::STORY.write() = Some((super::wrapped::with_photos(d.wrap.clone()), range_name(range))) } }, Icon { name: "play_arrow", fill: true } {tr!("Як історія")} } } }
            }
            if !SETTINGS.read().stats { p { class: "dim", {tr!("Збір статистики вимкнено в налаштуваннях.")} } }
            match data {
                None => rsx! { div { class: "st-grid", div { class: "st-tile st-main sk" } div { class: "st-tile st-one sk" } div { class: "st-tile st-one sk" } } div { class: "st-nums", for i in 0..4 { div { key: "{i}", class: "st-tile sk" } } } },
                Some(d) if d.wrap.total_ms == 0 => rsx! { div { class: "st-empty", Icon { name: "bar_chart", size: 40 } p { {tr!("За цей час ще нічого не прослухано.")} } } },
                Some(d) => {
                    let w = super::wrapped::with_photos(d.wrap.clone());
                    let (min, days) = (w.total_ms / 60_000, d.bars.iter().filter(|b| b.ms > 0).count().max(1) as i64);
                    let queue: Vec<Song> = w.songs.iter().take(50).map(|s| s.0.clone()).collect();
                    let artists: Vec<_> = w.artists.iter().filter(|a| a.ms >= 60_000 || a.plays > 0).take(limit).cloned().collect();
                    let songs: Vec<_> = w.songs.iter().take(limit).cloned().collect();
                    let (am, sm) = (artists.first().map_or(1, |a| a.ms).max(1), songs.first().map_or(1, |s| s.1).max(1));
                    let (who, why, sign) = persona(&w);
                    let more = w.artists.len().max(w.songs.len()) > 8;
                    let light = w.songs.first().and_then(|s| s.0.thumbnail.clone());
                    let set = move |k: String, name: String| move |on: bool| if on { focus.set(Some((k.clone(), name.clone()))) } else { focus.set(None) };
                    rsx! {
                        div { class: "st-grid",
                            section { class: "st-tile st-main",
                                div { class: "st-light", style: "{light_of(light.as_deref())}" }
                                div { class: "st-head",
                                    div { class: "st-sum",
                                        span { class: "st-cap", {tr!("Ви слухали")} }
                                        div { class: "st-big", b { Count { value: min } } span { {tr!("хвилин музики")} } }
                                    }
                                    div { class: "st-side",
                                        if let Some(b) = d.before {
                                            {
                                                let p = (w.total_ms - b) * 100 / b;
                                                rsx! { span { class: if p >= 0 { "st-delta up" } else { "st-delta" }, title: tr!("Попередній такий самий проміжок: {0}", pretty(b)), Icon { name: if p >= 0 { "trending_up" } else { "trending_down" }, size: 17 } "{p.abs().min(999)}%" } }
                                            }
                                        } else { span { class: "st-delta none" } }
                                        if range != -1 { span { class: "st-cap", {tr!("у середньому {0} на день", pretty(w.total_ms / { let since = ((db::now_ms() - first_play(&d)) / 86_400_000 + 1).max(days); if range > 0 { since.min(range) } else { since } }))} } }
                                    }
                                }
                                Chart { key: "{range}", bars: d.clone(), focus: focus.read().clone() }
                            }
                            if let Some((s, plays, ms)) = w.songs.first().cloned() {
                                section { class: "st-tile st-one", role: "button", tabindex: "0",
                                    onmouseenter: { let mut f = set(format!("s{}", s.id), s.title.clone()); move |_| f(true) }, onmouseleave: move |_| focus.set(None),
                                    onclick: { let q = queue.clone(); move |_| playback::play_queue(q.clone(), 0, Some(tr!("Ваш топ")), false) },
                                    Thumb { url: s.thumbnail.as_deref().map(|u| crate::yt::resize(u, 544)), class: "st-art".to_string(), round: false }
                                    span { class: "st-tag", {tr!("Пісня №1")} }
                                    div { class: "st-name", h3 { class: "ellipsis2", "{s.title}" } p { class: "ellipsis", "{s.artist_text()}" } p { class: "ellipsis", {tr!("{0} разів", plays)} " · {pretty(ms)}" } }
                                    span { class: "round-play", Icon { name: "play_arrow", fill: true } }
                                }
                            }
                            if let Some(a) = w.artists.first().cloned() {
                                section { class: "st-tile st-one", role: "button", tabindex: "0",
                                    onmouseenter: { let mut f = set(format!("a{}", a.id.as_deref().unwrap_or(&a.name)), a.name.clone()); move |_| f(true) }, onmouseleave: move |_| focus.set(None),
                                    onclick: { let id = a.id.clone(); move |_| if let Some(i) = id.clone() { go(Route::Artist(i)) } },
                                    Thumb { url: a.thumb.as_deref().map(|u| crate::yt::resize(u, 544)), class: "st-art".to_string(), round: false, fallback: "person".to_string() }
                                    span { class: "st-tag", {tr!("Виконавець №1")} }
                                    div { class: "st-name", h3 { class: "ellipsis2", "{a.name}" } p { class: "ellipsis", "{pretty(a.ms)}" } p { class: "ellipsis", {tr!("{0}% усього часу", a.ms * 100 / w.total_ms.max(1))} } }
                                }
                            }
                        }
                        div { class: "st-nums",
                            div { class: "st-tile", b { Count { value: w.streams as i64 } } span { {tr!("прослуховувань")} } }
                            div { class: "st-tile", b { Count { value: w.tracks as i64 } } span { {tr!("різних пісень")} } }
                            div { class: "st-tile", b { Count { value: w.artists_n as i64 } } span { {tr!("виконавців")} if range != 0 && w.new_artists > 0 { ", " {tr!("нових: {0}", w.new_artists)} } } }
                            div { class: "st-tile", b { Count { value: w.streak as i64 } }
                                span { if w.streak == 1 { {tr!("день поспіль")} } else { {tr!("днів поспіль")} } }
                                div { class: "st-days", "data-tip": tr!("Останні 14 днів"), for (i, on) in d.fortnight.iter().enumerate() { i { key: "{i}", class: if *on { "on" } else { "" }, style: "--i:{i}" } } }
                            }
                        }
                        div { class: "st-cols",
                            section { class: "st-tile",
                                h2 { {tr!("Виконавці")} }
                                for (i, a) in artists.into_iter().enumerate() {
                                    Place { key: "{a.name}", n: i + 1, shape: spark(&d.bars, &format!("a{}", a.id.as_deref().unwrap_or(&a.name))), thumb: a.thumb.clone(), round: true, name: a.name.clone(), sub: tr!("{0} прослуховувань", a.plays), value: pretty(a.ms), part: a.ms as f64 / am as f64 * 100.0, playing: false,
                                        onhover: set(format!("a{}", a.id.as_deref().unwrap_or(&a.name)), a.name.clone()),
                                        onclick: { let id = a.id.clone(); move |_| if let Some(i) = id.clone() { go(Route::Artist(i)) } }, onmenu: move |_| {} }
                                }
                            }
                            section { class: "st-tile",
                                h2 { {tr!("Пісні")} button { class: "icon-btn", title: tr!("Слухати ваш топ"), onclick: { let q = queue.clone(); move |_| playback::play_queue(q.clone(), 0, Some(tr!("Ваш топ")), false) }, Icon { name: "play_arrow", fill: true, size: 24 } } }
                                for (i, (s, n, ms)) in songs.into_iter().enumerate() {
                                    Place { key: "{s.id}", n: i + 1, shape: spark(&d.bars, &format!("s{}", s.id)), thumb: s.thumbnail.clone(), round: false, name: s.title.clone(), sub: format!("{} · {}", s.artist_text(), pretty(ms)), value: tr!("{0} разів", n), part: n as f64 / sm as f64 * 100.0, playing: cur == s.id,
                                        onhover: set(format!("s{}", s.id), s.title.clone()),
                                        onclick: { let q = queue.clone(); move |_| if cur_is(&q, i) { playback::toggle() } else { playback::play_queue(q.clone(), i, Some(tr!("Ваш топ")), false) } },
                                        onmenu: { let s = s.clone(); move |e: MouseEvent| open_menu(&e, Item::Song(s.clone()), None, None) } }
                                }
                            }
                        }
                        if more { div { class: "st-more", button { class: "btn", onclick: move |_| { let v = *all.peek(); all.set(!v) }, Icon { name: if *all.read() { "expand_less" } else { "expand_more" } } if *all.read() { {tr!("Згорнути")} } else { {tr!("Показати більше")} } } } }
                        div { class: "st-cols heat",
                            if range != -1 {
                                section { class: "st-tile",
                                    h2 { {tr!("Коли ви слухаєте")} }
                                    div { class: "st-who", Icon { name: sign, size: 26 } div { b { "{who}" } p { "{why}" } } }
                                    Week { data: d.clone() }
                                }
                            }
                            if !d.albums.is_empty() {
                                section { class: "st-tile",
                                    h2 { {tr!("Альбоми")} }
                                    div { class: "st-albums",
                                        for a in d.albums.iter().take(if range == -1 { 12 } else { 6 }).cloned() {
                                            div { key: "{a.id}{a.name}", class: "st-album", role: "button", tabindex: "0",
                                                onmouseenter: { let mut f = set(format!("l{}", if a.id.is_empty() { &a.name } else { &a.id }), a.name.clone()); move |_| f(true) }, onmouseleave: move |_| focus.set(None),
                                                onclick: { let id = a.id.clone(); move |_| if !id.is_empty() { go(Route::Album(id.clone())) } },
                                                Thumb { url: a.thumb.clone(), class: "st-cover".to_string(), round: false, fallback: "album".to_string() }
                                                div { class: "row-title ellipsis", "{a.name}" }
                                                div { class: "row-sub ellipsis", "{a.artist} · {pretty(a.ms)}" }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        p { class: "st-foot", {tr!("Рахується лише на цьому комп'ютері. Прослуховування зараховується після 30 секунд, пісні стоять за кількістю прослуховувань, виконавці й альбоми — за часом.")} }
                    }
                }
            }
        }
    }
}

/// That song of the list is the one in the player.
fn cur_is(q: &[Song], i: usize) -> bool { q.get(i).is_some_and(|s| *CURRENT.peek() == s.id) }
/// When the first counted play of the data began (the length of "all time").
fn first_play(d: &Data) -> i64 { d.wrap.first.unwrap_or_else(db::now_ms) }

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{Ref, Song};
    fn song(id: &str, artist: &str) -> Song { Song { id: id.into(), title: id.into(), artists: vec![Ref { name: artist.into(), id: Some(format!("UC{artist}")) }], album: None, duration: Some(200), thumbnail: None } }
    fn noon(y: i32, m: u32, d: u32) -> i64 { midnight(NaiveDate::from_ymd_opt(y, m, d).unwrap()) + 12 * 3_600_000 }

    #[test]
    fn every_play_is_in_one_bar() {
        let now = noon(2026, 12, 25);
        // A play a day at noon for 400 days, three minutes each.
        let plays: Vec<Play> = (0..400).rev().map(|i| (song(if i % 2 == 0 { "x" } else { "y" }, "A"), now - i * 86_400_000 - 1000, 180_000)).collect();
        for (range, bars) in [(-1, 24), (7, 7), (28, 28)] {
            let d = compute(&plays, range, now);
            assert_eq!(d.bars.len(), bars, "{range}");
        }
        for range in RANGES {
            let d = compute(&plays, range, now);
            assert_eq!(d.bars.iter().map(|b| b.ms).sum::<i64>(), d.wrap.total_ms, "range {range}");
            assert_eq!(d.heat.iter().flatten().sum::<i64>(), d.wrap.total_ms, "range {range}");
            assert!(d.bars.len() <= 60, "range {range}: {}", d.bars.len());
            // An artist's part of every bar adds up to the artist's time.
            assert_eq!(d.bars.iter().map(|b| b.of.get("aUCA").copied().unwrap_or(0)).sum::<i64>(), d.wrap.artists[0].ms);
        }
        assert_eq!(compute(&plays, 7, now).before, Some(6 * 180_000), "the six and a half days before hold six noons");
        assert_eq!(compute(&plays, 0, now).before, None);
        assert_eq!(compute(&plays, 28, now).fortnight, vec![true; 14]);
    }
    #[test]
    fn lines_behind_the_bars_are_round() {
        for (max, want) in [(4, 5), (31, 10), (65, 30), (100, 30), (193, 60), (620, 180)] { assert_eq!(step(max * 60_000), want * 60_000, "{max}") }
    }
}

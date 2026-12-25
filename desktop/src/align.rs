//! When every word of the lyrics is sung, found out on this computer from the sound itself.
//!
//! Most lyrics say only when a line begins, and some that time every word were made for another edition of the record,
//! which begins later or runs a little faster. A small Whisper model (whisper.rs) is played the song and told the words;
//! where it looks while it says a word is where the word is sung. Measured on 13 songs against timings made by people: a
//! word is typically 0.09 s off, against 0.21 s for the guess by syllables (lyrics.rs karaoke).
//!
//! The model (32 MB) is fetched once, when the switch "word_align" is turned on, and checked against its known sum. The
//! sound never leaves the computer. What was found is kept, so a song is listened to once.
use crate::lyrics::{karaoke, Lyrics, SyncedLine};
use crate::whisper::{Mat, Model, LANGS, LOOKS, RATE, WINDOW};
use anyhow::{ensure, Context, Result};
use once_cell::sync::Lazy;
use parking_lot::Mutex;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};

// ---------- the model files ----------
/// A model as whisper.cpp keeps it: this very version for good (its address has the version in it, its sum is checked).
pub struct File { url: &'static str, sum: &'static str, pub size: u64, name: &'static str }
const FROM: &str = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/";
/// The one that is enough, and a second, larger one ("the highest precision"): the two together are wrong a third less often by
/// more than half a second than the first alone.
pub static FIRST: File = File { url: "ggml-tiny-q5_1.bin", sum: "818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7", size: 32_152_673, name: "whisper-tiny-q5_1.bin" };
pub static SECOND: File = File { url: "ggml-base-q5_1.bin", sum: "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898", size: 59_707_625, name: "whisper-base-q5_1.bin" };
impl File {
    fn path(&self) -> PathBuf { crate::settings::data_dir().join("models").join(self.name) }
    pub fn here(&self) -> bool { self.path().metadata().is_ok_and(|m| m.len() == self.size) }
    fn open(&self) -> Result<Model> { Model::load(&self.path()) }
}
/// What the switches ask for and is not on this computer yet.
fn missing() -> Vec<&'static File> {
    let s = crate::settings::get();
    [(s.word_align, &FIRST), (s.word_align && s.word_align_best, &SECOND)].into_iter().filter(|(on, f)| *on && !f.here()).map(|x| x.1).collect()
}
/// May the model files be fetched now? (firewall.rs asks)
pub fn wants_files() -> bool { !missing().is_empty() }
pub fn have_model() -> bool { FIRST.here() }
/// Percent of what is being fetched (0 = nothing is).
pub static FETCHED: AtomicU64 = AtomicU64::new(0);

/// Gets the first model, or the second, if it is missing. The firewall lets this through only while its switch is on.
pub async fn fetch_model(second: bool) -> Result<()> {
    static ONE: Lazy<tokio::sync::Mutex<()>> = Lazy::new(Default::default);
    let _one = ONE.lock().await;
    let f = if second { &SECOND } else { &FIRST };
    if f.here() { return Ok(()) }
    FETCHED.store(1, Relaxed);
    let got = fetch(f).await;
    FETCHED.store(0, Relaxed);
    if let Err(e) = &got { crate::diag::log(&format!("word timing model {}: {e:#}", f.name)) }
    got
}
async fn fetch(f: &File) -> Result<()> {
    use futures::StreamExt;
    use sha2::Digest;
    let r = crate::firewall::HTTP.get(format!("{FROM}{}", f.url)).timeout(std::time::Duration::from_secs(1800)).send().await?.error_for_status()?;
    let (mut body, mut data, mut sum) = (r.bytes_stream(), Vec::with_capacity(f.size as usize), sha2::Sha256::new());
    while let Some(b) = body.next().await {
        let b = b?;
        ensure!(missing().iter().any(|m| m.name == f.name), "switched off");
        ensure!(data.len() + b.len() <= f.size as usize, "longer than it should be");
        sum.update(&b); data.extend_from_slice(&b);
        FETCHED.store((data.len() as u64 * 100 / f.size).clamp(1, 99), Relaxed);
    }
    ensure!(format!("{:x}", sum.finalize()) == f.sum, "not the file it should be");
    let file = f.path();
    tokio::fs::create_dir_all(file.parent().context("folder")?).await?;
    let part = file.with_extension("part");
    tokio::fs::write(&part, &data).await?;
    tokio::fs::rename(&part, &file).await?;
    Ok(())
}
/// Switched off: the models and everything found with them go away. `second`: only the larger one.
pub fn forget(second: bool) {
    let _ = std::fs::remove_file(SECOND.path());
    if second { return }
    let _ = std::fs::remove_file(FIRST.path());
    let _ = std::fs::remove_dir_all(kept_dir());
}

// ---------- what was found, kept ----------
fn kept_dir() -> PathBuf { crate::settings::cache_dir().join("words") }
/// One file for these lyrics of this recording, heard with one or both models. (A new way of listening gets a new number here.)
fn kept_file(id: &str, l: &Lyrics, best: bool) -> PathBuf {
    use sha2::Digest;
    let mut h = sha2::Sha256::new();
    h.update(if best { b"words 3+\0" } else { b"words 3 \0" }); h.update(id.as_bytes()); h.update(b"\0");
    for x in l.synced.iter().flatten() { h.update(x.time.to_le_bytes()); h.update(x.text.as_bytes()); h.update([0, !x.marks.is_empty() as u8]) }
    kept_dir().join(format!("{:x}.json", h.finalize()))
}
type Kept = Vec<(i64, String, Vec<(i64, usize)>)>;
fn kept(file: &Path) -> Option<Vec<SyncedLine>> {
    let k: Kept = serde_json::from_slice(&std::fs::read(file).ok()?).ok()?;
    Some(k.into_iter().map(|(time, text, marks)| SyncedLine { time, text, marks }).collect())
}
fn keep(file: &Path, lines: &[SyncedLine]) {
    let k: Kept = lines.iter().map(|l| (l.time, l.text.clone(), l.marks.clone())).collect();
    let _ = std::fs::create_dir_all(kept_dir());
    if let Ok(j) = serde_json::to_vec(&k) { let _ = std::fs::write(file, j); }
}

pub enum Words {
    /// The same lyrics with the time of every word as it is sung in this very recording. (Word times made by people stay as
    /// they are, only moved to where this recording has them.)
    Found(Lyrics),
    /// The song's sound (or the model) is not on this computer yet.
    NotYet,
    /// Nothing to go by: no line times, or the words are not heard in the sound.
    No,
}
/// What the screen waits for, and what is prepared before it is needed. A song that is neither stops at the next half minute.
static WANTED: Lazy<Mutex<(PathBuf, PathBuf)>> = Lazy::new(Default::default);
static ONE: Lazy<tokio::sync::Mutex<()>> = Lazy::new(Default::default);

/// How the last song looked to the first model, for the second one to add to.
static HEARD: Lazy<Mutex<Option<(PathBuf, Vec<Part>)>>> = Lazy::new(Default::default);

/// The words of the song `id` in its lyrics `l`. `ahead`: for later, nobody looks at them yet. `best`: with both models.
pub async fn words(id: &str, l: &Lyrics, ahead: bool, best: bool) -> Words {
    if !crate::settings::get().word_align { return Words::No }
    let Some(lines) = l.synced.clone() else { return Words::No };
    let (store, plain) = (kept_file(id, l, best), kept_file(id, l, false));
    let done = |lines: Vec<SyncedLine>| if lines.is_empty() { Words::No } else { Words::Found(Lyrics { synced: Some(lines), ..l.clone() }) };
    if let Some(lines) = kept(&store) { return done(lines) }
    if !FIRST.here() || (best && !SECOND.here()) { return Words::NotYet }
    // What the first model could not hear at all is not worth the second.
    if best && kept(&plain).is_some_and(|k| k.is_empty()) { return Words::No }
    let Some(sound) = crate::playback::sound_file(id) else { return Words::NotYet };
    { let mut w = WANTED.lock(); if ahead { w.1 = store.clone() } else { if w.1 != store { w.1 = PathBuf::new() } w.0 = store.clone() } }
    let _one = ONE.lock().await;
    // Found while this waited for its turn.
    if let Some(lines) = kept(&store) { return done(lines) }
    // On a thread of its own, behind everything else that wants the processor.
    let (tx, rx) = tokio::sync::oneshot::channel();
    let (mine, name) = (store.clone(), id.to_string());
    let started = std::thread::Builder::new().name("words".into()).spawn(move || {
        #[cfg(unix)]
        // SAFETY: changes only how this thread (and those it starts) is scheduled.
        unsafe { libc::setpriority(libc::PRIO_PROCESS, 0, 12); }
        let cut = std::cell::Cell::new(false);
        let stop = || { let w = WANTED.lock(); cut.set(cut.get() || (w.0 != mine && w.1 != mine)); cut.get() };
        let r = (|| -> Result<Option<Vec<SyncedLine>>> {
            let known = HEARD.lock().take().filter(|h| h.0 == plain).map(|h| h.1);
            let x = crate::audio::speech(&sound)?;
            // A model (150 or 300 MB unpacked) is in memory only while it listens: reading it takes a moment.
            let parts = match known { Some(p) if best => p, _ => match listen(&FIRST.open()?, &x, &lines, &stop)? { Some(p) => p, None => return Ok(None) } };
            if !best { let r = settle(&parts, &lines); *HEARD.lock() = Some((plain.clone(), parts)); return Ok(Some(r)) }
            if stop() { return Ok(None) }
            Ok(Some(settle(&again(&SECOND.open()?, &x, parts, &stop)?, &lines)))
        })();
        // The C library would keep the freed memory for itself.
        #[cfg(all(target_os = "linux", target_env = "gnu"))]
        // SAFETY: only gives free pages back to the system.
        unsafe { libc::malloc_trim(0); }
        if let (Err(e), false) = (&r, cut.get()) { crate::diag::log(&format!("words of {name}: {e:#}")) }
        let _ = tx.send((r, cut.get()));
    });
    if started.is_err() { return Words::No }
    match rx.await {
        // Asked for something else meanwhile.
        Ok((_, true)) | Err(_) => Words::NotYet,
        // That nothing was found is worth remembering too: the song need not be listened to again.
        Ok((Ok(found), _)) => { let lines = found.unwrap_or_default(); keep(&store, &lines); done(lines) }
        Ok((Err(_), _)) => Words::No,
    }
}

// ---------- finding ----------
/// Whisper's looks come this much after the moment people mark as the beginning of a word (ms).
const LATE: f64 = 100.0;

/// The text in the parts that light up one after another — words; in writing without spaces, signs: (first character, part).
fn units(text: &str) -> Vec<(usize, String)> {
    let mut out: Vec<(usize, String)> = vec![];
    let mut fresh = true;
    for (i, c) in text.chars().enumerate() {
        if c.is_whitespace() { fresh = true; continue }
        let alone = c as u32 >= 0x2E80 && c.is_alphabetic();
        // The small signs that belong to the sound before them (ょ, ッ, ー …) stay with it.
        let tail = matches!(c, 'ぁ' | 'ぃ' | 'ぅ' | 'ぇ' | 'ぉ' | 'ゃ' | 'ゅ' | 'ょ' | 'っ' | 'ァ' | 'ィ' | 'ゥ' | 'ェ' | 'ォ' | 'ャ' | 'ュ' | 'ョ' | 'ッ' | 'ー');
        let prev_alone = out.last().and_then(|u| u.1.chars().last()).is_some_and(|p| p as u32 >= 0x2E80 && p.is_alphabetic());
        if fresh || (alone && !tail) || (prev_alone && !alone && c.is_alphanumeric()) { out.push((i, String::new())) }
        if let Some(u) = out.last_mut() { u.1.push(c) }
        fresh = false;
    }
    out
}

/// Half a minute of sound with the lines sung in it: their pieces, whose each is (line, word), and how the model looked at them.
struct Part { from: f64, lines: std::ops::Range<usize>, pieces: Vec<u32>, of: Vec<(usize, usize)>, language: usize, look: Mat }

/// Whole lines in stretches the model can listen to at once, each beginning a second early: (second it begins at, its lines, the
/// first line that is taken from it). What is said first in a stretch is always looked for at its very beginning, wherever it is
/// sung, so a stretch starts with the last line of the one before it, which is only there to be said first.
fn stretches(lines: &[SyncedLine], seconds: f64) -> Vec<(f64, std::ops::Range<usize>, usize)> {
    let at = |i: usize| lines[i].time as f64 / 1000.0;
    let end = |i: usize| if i + 1 < lines.len() { at(i + 1) } else { (at(i) + 8.0).min(seconds) };
    let (mut out, mut new) = (vec![], 0);
    while new < lines.len() {
        let first = (0..new).rev().find(|k| !lines[*k].text.trim().is_empty()).filter(|k| at(new) - at(*k) < 10.0).unwrap_or(new);
        let from = (at(first) - 1.0).max(0.0);
        let mut j = new + 1;
        while j < lines.len() && end(j) <= from + WINDOW as f64 - 0.5 { j += 1 }
        out.push((from, first..j, new));
        new = j;
    }
    out
}

/// The looks of all heads as one: smoothed, each made to add up, and every moment measured against how the other pieces
/// look at it — so what stands out is whose moment it is.
fn combine(heads: &[Mat]) -> Mat {
    let (n, m) = (heads[0].rows, heads[0].cols);
    let mut all = Mat { rows: n, cols: m, v: vec![0.0; n * m] };
    for h in heads {
        let mut w = vec![0f32; n * m];
        for r in 0..n {
            let row = h.row(r);
            let out = &mut w[r * m..(r + 1) * m];
            for c in 0..m {
                // The middle one of seven neighbours.
                let mut near = [0f32; 7];
                for (k, x) in near.iter_mut().enumerate() { *x = row[(c + k).saturating_sub(3).min(m - 1)] }
                near.sort_unstable_by(f32::total_cmp);
                out[c] = near[3];
            }
            let max = out.iter().copied().fold(f32::NEG_INFINITY, f32::max);
            let mut sum = 0.0;
            for x in out.iter_mut() { *x = (*x - max).exp(); sum += *x }
            for x in out { *x /= sum }
        }
        for c in 0..m {
            let mean = (0..n).map(|r| w[r * m + c]).sum::<f32>() / n as f32;
            let sd = ((0..n).map(|r| (w[r * m + c] - mean).powi(2)).sum::<f32>() / n as f32).sqrt() + 1e-6;
            for r in 0..n { all.v[r * m + c] += (w[r * m + c] - mean) / sd / heads.len() as f32 }
        }
    }
    all
}

/// Gives every row of `look`, in order, a stretch of its columns: the one before the line (it may get none), the pieces of the line,
/// and what comes after. `expect`: how many columns each piece usually takes — a much shorter stretch costs, a longer one
/// hardly (a note may be held). Returns the column each row begins at.
fn path(look: &Mat, expect: &[f32]) -> Vec<usize> {
    let (n, m) = (look.rows, look.cols);
    if m < n || n < 3 { return (0..n).map(|r| r * m.saturating_sub(1) / n.max(2)).collect() }
    const LONGEST: usize = 260; // 5 s
    let sum = |r: usize| { let mut s = Vec::with_capacity(m + 1); let mut t = 0f32; s.push(0.0); for x in look.row(r) { t += x; s.push(t) } s };
    // best[c]: the most the rows so far can get when the last of them ends at column c.
    let mut best = sum(0);
    let mut back = vec![0u32; n * (m + 1)];
    for r in 1..n - 1 {
        let s = sum(r);
        let e = expect[r - 1].max(1.0);
        let cost: Vec<f32> = (0..=LONGEST.min(m)).map(|d| if d == 0 { 1e6 } else { let x = (d as f32 / e).ln(); x * x * if x < 0.0 { 4.0 } else { 0.1 } }).collect();
        let mut now = vec![f32::NEG_INFINITY; m + 1];
        for c in r..=m - (n - 1 - r) {
            let (mut top, mut at) = (f32::NEG_INFINITY, c - 1);
            for a in c.saturating_sub(LONGEST)..c { let x = best[a] - s[a] - cost[c - a]; if x > top { top = x; at = a } }
            now[c] = top + s[c];
            back[r * (m + 1) + c] = at as u32;
        }
        best = now;
    }
    let s = sum(n - 1);
    let mut c = (0..=m).max_by(|a, b| (best[*a] - s[*a]).total_cmp(&(best[*b] - s[*b]))).unwrap_or(m);
    let mut out = vec![0; n];
    out[n - 1] = c;
    for r in (1..n - 1).rev() { c = back[r * (m + 1) + c] as usize; out[r] = c }
    out
}

fn middle(v: &mut [f64]) -> f64 { if v.is_empty() { return 0.0 } v.sort_unstable_by(f64::total_cmp); if v.len() % 2 == 1 { v[v.len() / 2] } else { (v[v.len() / 2 - 1] + v[v.len() / 2]) / 2.0 } }

/// When each part of each line begins, and when what comes after the line does (seconds). `starts`/`ends`: where the lines
/// are thought to be, give or take `slack`; `pace`: how long a syllable usually is.
fn begin(parts: &[Part], sung: &[Vec<(usize, String)>], starts: &[f64], ends: &[f64], slack: f64, pace: f64) -> (Vec<Vec<(usize, f64)>>, Vec<f64>) {
    let n = sung.len();
    let (mut out, mut after) = (vec![vec![]; n], vec![f64::NAN; n]);
    for p in parts {
        let m = p.look.cols;
        for k in p.lines.clone() {
            let Some(a) = p.of.iter().position(|o| o.0 == k) else { continue };
            let b = p.of.iter().rposition(|o| o.0 == k).unwrap_or(a) + 1;
            let col = |t: f64| ((t - p.from) * LOOKS as f64).max(0.0) as usize;
            let c0 = col(starts[k] - slack).min(m.saturating_sub(2));
            let c1 = col(ends[k] + slack).max(c0 + (b - a) * 3 + 4).min(m);
            if c1 < c0 + b - a + 4 { continue }
            // The piece before and the one after take the sound that is not this line's; before the very first there is only quiet.
            let mut q = Mat { rows: b - a + 2, cols: c1 - c0, v: Vec::with_capacity((b - a + 2) * (c1 - c0)) };
            if a > 0 { q.v.extend_from_slice(&p.look.row(a - 1)[c0..c1]) } else { q.v.resize(c1 - c0, -0.2) }
            for r in a..=b { q.v.extend_from_slice(&p.look.row(r)[c0..c1]) }
            let expect: Vec<f32> = p.of[a..b].iter().map(|o| ((weight(&sung[k][o.1].1) / p.of[a..b].iter().filter(|x| x.1 == o.1).count() as f64).max(0.35) * pace) as f32 * LOOKS as f32).collect();
            let s = path(&q, &expect);
            let time = |c: usize| p.from + (c0 + c) as f64 / LOOKS as f64;
            for (i, o) in p.of[a..b].iter().enumerate() { if out[k].last().map_or(true, |l: &(usize, f64)| l.0 != o.1) { out[k].push((o.1, time(s[i + 1]))) } }
            after[k] = time(s[s.len() - 1]);
        }
    }
    (out, after)
}

/// Listens to the song. None: the words are not heard in it. `stop`: nobody waits for the answer any more.
fn listen(m: &Model, sound: &[f32], lines: &[SyncedLine], stop: &dyn Fn() -> bool) -> Result<Option<Vec<Part>>> {
    let seconds = sound.len() as f64 / RATE as f64;
    ensure!((10.0..1500.0).contains(&seconds) && lines.len() >= 2, "too short or too long");
    let sung: Vec<Vec<(usize, String)>> = lines.iter().map(|l| units(&l.text)).collect();
    let text: String = lines.iter().flat_map(|l| l.text.chars()).collect();
    let picture = m.picture(sound);
    let (mut parts, mut sure, mut language) = (vec![], vec![], written_in(&text));
    for (from, range, new) in stretches(lines, seconds) {
        ensure!(!stop(), "not needed any more");
        let (mut pieces, mut of) = (vec![], vec![]);
        for k in range.clone() {
            for (w, (at, word)) in sung[k].iter().enumerate() {
                let spaced = *at == 0 || lines[k].text.chars().nth(at - 1).is_some_and(char::is_whitespace);
                for id in m.pieces(&if spaced { format!(" {word}") } else { word.clone() }) { pieces.push(id); of.push((if k < new { usize::MAX } else { k }, w)) }
            }
        }
        if pieces.is_empty() || pieces.len() > 430 || from + 1.0 >= seconds { continue }
        let heard = m.hear(&picture, (from * 100.0) as usize)?;
        let lang = match language { Some(l) => l, None => { let l = m.language(&heard)?; language = Some(l); l } };
        let look = m.look(&heard, lang, &pieces)?;
        sure.extend(look.sure);
        parts.push(Part { from: (from * 100.0).floor() / 100.0, lines: new..range.end, pieces, of, language: lang, look: combine(&look.heads) });
    }
    // How many of the pieces the model would have said by itself. With another song's words, or no singing, few.
    let share = sure.iter().filter(|p| **p > 0.1).count() as f64 / sure.len().max(1) as f64;
    let enough = if language == Some(0) { 0.4 } else { 0.13 };
    Ok((parts.iter().map(|p| p.pieces.len()).sum::<usize>() >= 20 && share >= enough).then_some(parts))
}
/// The same stretches through another model; both looks count.
fn again(m: &Model, sound: &[f32], mut parts: Vec<Part>, stop: &dyn Fn() -> bool) -> Result<Vec<Part>> {
    let picture = m.picture(sound);
    for p in &mut parts {
        ensure!(!stop(), "not needed any more");
        let look = combine(&m.look(&m.hear(&picture, (p.from * 100.0).round() as usize)?, p.language, &p.pieces)?.heads);
        if (look.rows, look.cols) == (p.look.rows, p.look.cols) { for (a, b) in p.look.v.iter_mut().zip(&look.v) { *a = *a * 0.45 + b * 0.55 } }
    }
    Ok(parts)
}

/// The language where the letters give it away (the model mixes up neighbours).
fn written_in(text: &str) -> Option<usize> {
    let has = |set: &str| text.chars().filter(|c| set.contains(c.to_lowercase().next().unwrap_or(*c))).count();
    let any = |r: std::ops::RangeInclusive<u32>| text.chars().filter(|c| r.contains(&(*c as u32))).count();
    let code = if has("іїєґ") > 2 { "uk" } else if has("ыэъё") > 2 { "ru" } else if any(0x3040..=0x30ff) > 2 { "ja" } else if any(0xac00..=0xd7a3) > 2 { "ko" } else if any(0x4e00..=0x9fff) > 8 { "zh" } else { return None };
    LANGS.iter().position(|l| *l == code)
}

/// A word's length in syllables, about.
fn weight(word: &str) -> f64 { karaoke::weights(word).iter().sum::<f64>().max(0.5) }
/// The pause before a line looks like its first word: that one is given no more than its usual length before the second.
/// Returns how long a syllable usually is in this song (seconds).
fn first_words(found: &mut [Vec<(usize, f64)>], sung: &[Vec<(usize, String)>]) -> f64 {
    let mut each: Vec<f64> = found.iter().zip(sung).flat_map(|(f, s)| f.windows(2).filter(|w| w[0].0 > 0).map(|w| (w[1].1 - w[0].1) / weight(&s[w[0].0].1)).collect::<Vec<_>>()).collect();
    let pace = if each.is_empty() { 0.25 } else { middle(&mut each).clamp(0.08, 0.6) };
    for (f, s) in found.iter_mut().zip(sung) {
        if f.len() > 1 && f[0].0 == 0 { f[0].1 = f[0].1.max(f[1].1 - weight(&s[0].1) * pace - 0.1).min(f[1].1 - 0.06) }
    }
    pace
}

/// From the looks to the times of the words.
fn settle(parts: &[Part], lines: &[SyncedLine]) -> Vec<SyncedLine> {
    let n = lines.len();
    let sung: Vec<Vec<(usize, String)>> = lines.iter().map(|l| units(&l.text)).collect();
    let sung = &sung[..];
    let starts: Vec<f64> = lines.iter().map(|l| l.time as f64 / 1000.0).collect();
    let ends: Vec<f64> = (0..n).map(|i| starts.get(i + 1).copied().unwrap_or(starts[i] + 8.0)).collect();
    // First freely: how far from their given times the lines really are in this recording…
    let mut rough = begin(parts, sung, &starts, &ends, 0.8, 0.22).0;
    let pace = first_words(&mut rough, sung);
    let off: Vec<Option<f64>> = (0..n).map(|k| rough[k].first().filter(|w| w.0 == 0).map(|w| w.1 - starts[k])).collect();
    // …as the lines around agree on (one line alone may be mistaken)…
    let near: Vec<f64> = (0..n).map(|k| middle(&mut off[k.saturating_sub(4)..(k + 5).min(n)].iter().flatten().copied().collect::<Vec<_>>())).collect();
    let s2: Vec<f64> = (0..n).map(|k| starts[k] + near[k]).collect();
    let e2: Vec<f64> = (0..n).map(|k| ends[k] + near[(k + 1).min(n - 1)]).collect();
    // …then every line close to its place.
    let (mut found, after) = begin(parts, sung, &s2, &e2, 0.3, pace);
    first_words(&mut found, sung);
    let ms = |t: f64| (t * 1000.0 - LATE).max(0.0).round() as i64;
    let people = lines.iter().filter(|l| !l.marks.is_empty()).count() * 2 >= n;

    let mut out: Vec<SyncedLine> = vec![];
    for k in 0..n {
        let len = lines[k].text.chars().count();
        let mut l = SyncedLine { time: ms(s2[k] + LATE / 1000.0), text: lines[k].text.clone(), marks: vec![] };
        for (i, &(w, t)) in found[k].iter().enumerate() {
            let next = found[k].get(i + 1).map_or(after[k], |x| x.1);
            let (at, word) = &sung[k][w];
            let long = weight(word) * pace; // to know a word's end from a pause after it
            // Sung until the next word, unless that is far off: then the word ends and the fill waits.
            let end = if next - t > 2.6 * long + 0.35 { t + (1.9 * long).max(0.35) } else { next };
            l.marks.push((ms(t), *at));
            let stop = at + word.chars().count();
            if end < next || i + 1 == found[k].len() { l.marks.push((ms(end).max(ms(t) + 60), if i + 1 == found[k].len() { len } else { stop })) }
        }
        if let Some(m) = l.marks.first() { l.time = m.0 }
        // Lines stay in order whatever was found.
        if let Some(p) = out.last() { if l.time < p.time { let d = p.time - l.time; l.time += d; for m in &mut l.marks { m.0 += d } } }
        for i in 1..l.marks.len() { l.marks[i].0 = l.marks[i].0.max(l.marks[i - 1].0) }
        out.push(l);
    }
    if !people { return out }
    // What people timed word by word stays theirs; the lines they did not (put in from another source) get what was heard.
    moved(lines, sung, &found, &ms).into_iter().zip(out).map(|(p, o)| if p.marks.is_empty() && !o.marks.is_empty() { o } else { p }).collect()
}

/// Word times made by people are finer than what is found here — but some were made for another edition of the record. Those
/// begin elsewhere, or run faster: that is seen at once (on 11 songs, such times were 0.76 s off and more and all by the same,
/// ±0.05 s; the right ones never more than 0.12 s). Then they are moved as one; nothing else is done to them.
fn moved(lines: &[SyncedLine], sung: &[Vec<(usize, String)>], found: &[Vec<(usize, f64)>], ms: &dyn Fn(f64) -> i64) -> Vec<SyncedLine> {
    let mut d: Vec<(f64, f64)> = vec![];
    for (k, l) in lines.iter().enumerate() {
        let mut off: Vec<f64> = found[k].iter().filter_map(|(w, t)| l.marks.iter().find(|m| m.1 == sung[k][*w].0).map(|m| (ms(*t) - m.0) as f64)).collect();
        if off.len() >= 2 { d.push((l.time as f64, middle(&mut off))) }
    }
    if d.len() < 6 { return lines.to_vec() }
    // How far lines are from where they are heard when everything is moved by `shift`, and by `k` more every millisecond.
    let left = |k: f64, shift: f64| middle(&mut d.iter().map(|(t, o)| (o - k * t - shift).abs()).collect::<Vec<_>>());
    let shift = |k: f64| middle(&mut d.iter().map(|(t, o)| o - k * t).collect::<Vec<_>>());
    let slope = middle(&mut d.iter().enumerate().flat_map(|(i, a)| d[i + 1..].iter().filter(move |b| b.0 - a.0 > 20_000.0).map(move |b| (b.1 - a.1) / (b.0 - a.0))).collect::<Vec<_>>());
    let (now, plain, faster) = (left(0.0, 0.0), left(0.0, shift(0.0)), left(slope, shift(slope)));
    let (k, rest) = if faster < 0.6 * plain { (slope, faster) } else { (0.0, plain) };
    if now < 180.0 || rest > 150.0 || rest > 0.5 * now { return lines.to_vec() }
    let s = shift(k);
    let by = |t: i64| (t as f64 + s + k * t as f64).max(0.0).round() as i64;
    lines.iter().map(|l| SyncedLine { time: by(l.time), text: l.text.clone(), marks: l.marks.iter().map(|m| (by(m.0), m.1)).collect() }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::lyrics::parse_lrc;

    #[test]
    fn words_and_signs() {
        let u = |t: &str| units(t).into_iter().map(|(i, s)| format!("{i}{s}")).collect::<Vec<_>>();
        assert_eq!(u("Can't stop, addicted"), ["0Can't", "6stop,", "12addicted"]);
        assert_eq!(u("無敵の笑顔で 荒らす"), ["0無", "1敵", "2の", "3笑", "4顔", "5で", "7荒", "8ら", "9す"]);
        assert_eq!(u("ちょっと Idol です"), ["0ちょっ", "3と", "5Idol", "10で", "11す"]);
        assert!(u("").is_empty() && u("  ").is_empty());
    }
    #[test]
    fn languages_by_their_letters() {
        let l = |t: &str| written_in(t).map(|i| LANGS[i]);
        assert_eq!((l("Коли настане день, закінчиться війна, і ти підеш"), l("Мы ждём перемен, это время, мы были"), l("無敵の笑顔で荒らすメディア"), l("Hello")), (Some("uk"), Some("ru"), Some("ja"), None));
    }
    #[test]
    fn stretches_hold_whole_lines() {
        let l = parse_lrc("[00:02.00]a\n[00:12.00]b\n[00:22.00]c\n[00:31.00]d\n[00:55.00]e\n[01:40.00]f");
        let s = stretches(&l, 110.0);
        assert_eq!(s.iter().map(|x| (x.1.clone(), x.2)).collect::<Vec<_>>(), [(0..2, 0), (2..3, 2), (2..4, 3), (4..5, 4), (5..6, 5)]);
        assert_eq!(s[0].0, 1.0);
    }
    /// A made-up look: every row is lit on its own stretch of columns.
    fn lit(rows: &[(usize, usize)], cols: usize) -> Mat {
        let mut m = Mat { rows: rows.len(), cols, v: vec![0.0; rows.len() * cols] };
        for (r, (a, b)) in rows.iter().enumerate() { for c in *a..*b { m.v[r * cols + c] = 1.0 } }
        m
    }
    #[test]
    fn the_path_follows_the_light() {
        let m = lit(&[(0, 10), (10, 14), (14, 40), (40, 60)], 60);
        assert_eq!(path(&m, &[5.0, 12.0])[1..], [10, 14, 40]);
        // A row nothing lights still gets some of its usual time, in order.
        let m = lit(&[(0, 20), (20, 40), (0, 0), (40, 60)], 60);
        let p = path(&m, &[15.0, 10.0]);
        assert!(p[1] == 20 && p[2] < p[3] && p[3] - p[2] >= 3, "{p:?}");
        // A held note is no mistake.
        let m = lit(&[(0, 5), (5, 105), (105, 115), (115, 130)], 130);
        assert_eq!(path(&m, &[12.0, 12.0])[1..], [5, 105, 115]);
        // Fewer columns than rows: spread out, no panic.
        assert_eq!(path(&lit(&[(0, 1), (0, 1), (1, 2), (1, 2)], 2), &[5.0, 5.0]).len(), 4);
    }
    #[test]
    fn lines_given_late_are_found_where_they_are() {
        // Six lines of two words, given 0.6 s later than they are sung; every word is lit for half a second.
        let lines: Vec<SyncedLine> = (0..6).map(|i| SyncedLine { time: 2600 + i * 4000, text: "one two".into(), marks: vec![] }).collect();
        let sung: Vec<_> = lines.iter().map(|l| units(&l.text)).collect();
        let sec = |s: f64| (s * LOOKS as f64) as usize;
        let mut rows = vec![];
        let mut of = vec![];
        for i in 0..6 { let t = 2.1 + i as f64 * 4.0; rows.push((sec(t), sec(t + 0.5))); rows.push((sec(t + 0.5), sec(t + 1.0))); of.push((i, 0)); of.push((i, 1)) }
        rows.push((sec(23.1), sec(28.0)));
        let p = Part { from: 0.0, lines: 0..6, pieces: vec![0; 12], of, language: 0, look: lit(&rows, sec(28.0)) };
        let out = settle(&[p], &lines);
        for (i, l) in out.iter().enumerate() {
            let want = 2000 + i as i64 * 4000;
            assert!((l.time - want).abs() <= 200, "line {i}: {} instead of {want}", l.time);
            assert_eq!((l.marks[0].1, l.marks[1].1, l.marks.last().unwrap().1), (0, 4, 7), "{:?}", l.marks);
            assert!((l.marks[1].0 - want - 500).abs() <= 60, "{:?}", l.marks);
            // The pause after the line is not sung through.
            assert!(l.marks.last().unwrap().0 < want + 2000, "{:?}", l.marks);
        }
    }
    #[test]
    fn peoples_times_are_moved_not_replaced() {
        let lines: Vec<SyncedLine> = (0..10).map(|i| SyncedLine { time: 10_000 + i * 20_000, text: "one two".into(), marks: vec![(10_000 + i * 20_000, 0), (10_430 + i * 20_000, 4), (10_800 + i * 20_000, 7)] }).collect();
        let sung: Vec<_> = lines.iter().map(|l| units(&l.text)).collect();
        let ms = |t: f64| (t * 1000.0).round() as i64;
        // This recording begins 0.9 s earlier.
        let early: Vec<Vec<(usize, f64)>> = (0..10).map(|i| vec![(0, 9.1 + i as f64 * 20.0), (1, 9.55 + i as f64 * 20.0)]).collect();
        let out = moved(&lines, &sung, &early, &ms);
        assert!((out[3].time - (lines[3].time - 890)).abs() <= 15, "{}", out[3].time);
        assert_eq!(out[3].marks[1].0 - out[3].marks[0].0, 430, "the words keep their own rhythm");
        // This one runs 0.6 % slower.
        let slow: Vec<Vec<(usize, f64)>> = (0..10).map(|i| { let t = 10.0 + i as f64 * 20.0; vec![(0, t * 1.006), (1, (t + 0.43) * 1.006)] }).collect();
        let out = moved(&lines, &sung, &slow, &ms);
        assert!((out[9].time - 191_140).abs() <= 60, "{}", out[9].time);
        // Found a hair away from what people heard, or all over the place: theirs stay.
        let same: Vec<Vec<(usize, f64)>> = (0..10).map(|i| vec![(0, 10.05 + i as f64 * 20.0), (1, 10.5 + i as f64 * 20.0)]).collect();
        assert_eq!(moved(&lines, &sung, &same, &ms), lines);
        let lost: Vec<Vec<(usize, f64)>> = (0..10).map(|i| { let t = 10.0 + i as f64 * 20.0 + [0.9, -0.7, 0.4, -1.2][i % 4]; vec![(0, t), (1, t + 0.4)] }).collect();
        assert_eq!(moved(&lines, &sung, &lost, &ms), lines);
    }
}

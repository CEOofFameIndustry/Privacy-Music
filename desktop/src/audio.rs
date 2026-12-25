//! The audio engine: one thread that downloads (through the firewall), decodes and plays a track.
//! Opus (YouTube's best quality) is decoded by libopus, AAC by Symphonia; output goes through cpal
//! (PipeWire / PulseAudio / ALSA on Linux). Position is counted from the samples actually played.
use crossbeam_channel::{Receiver, Sender};
use parking_lot::{Condvar, Mutex};
use std::collections::VecDeque;
use std::io::{Read, Seek, SeekFrom};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering::*};
use std::sync::Arc;
use std::time::Duration;
use symphonia::core::codecs::{DecoderOptions, CODEC_TYPE_OPUS};
use symphonia::core::formats::{FormatOptions, SeekMode, SeekTo};
use symphonia::core::io::{MediaSource, MediaSourceStream};
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;
use symphonia::core::units::Time;

pub enum Source {
    /// A YouTube stream URL (downloaded progressively; the full file is kept for the disk cache).
    Remote { url: String, size: u64, opus: bool, cache_to: Option<std::path::PathBuf> },
    /// A song fetched by yt-dlp (through the firewall) and piped straight into the decoder.
    YtDlp { video_id: String, economy: bool, cache_to: Option<std::path::PathBuf> },
    File(std::path::PathBuf),
}

/// yt-dlp arguments shared by streaming and downloading: no config files, no cache, no cookies, our proxy only.
pub fn ytdlp_args(video_id: &str, economy: bool) -> Vec<String> {
    let fmt = if economy { "bestaudio[acodec=opus][abr<=80]/worstaudio[acodec=opus]/worstaudio" } else { "bestaudio[acodec=opus]/bestaudio" };
    // The cache only holds YouTube's player script and solved challenges (no cookies, no history): with it a song
    // starts seconds sooner, because the JS challenge isn't solved from scratch for every song.
    let cache = crate::settings::cache_dir().join("yt-dlp").to_string_lossy().to_string();
    let mut args: Vec<String> = vec!["--ignore-config".into(), "--cache-dir".into(), cache, "--no-playlist".into(), "--quiet".into(), "--no-warnings".into(),
        "--no-progress".into(), "--proxy".into(), crate::firewall::proxy_url(), "-f".into(), fmt.into()];
    // Windows zip: deno.exe ships next to the app, not on PATH; tell yt-dlp where its JS runtime is.
    if let Some(deno) = crate::sys::bundled("deno") { args.push("--js-runtimes".into()); args.push(format!("deno:{}", deno.display())) }
    args.push(format!("https://music.youtube.com/watch?v={video_id}"));
    args
}

pub enum Cmd {
    Load(Source, u64), Pause(bool), Seek(u64),
    /// The song asked for is not here yet: the old one falls silent at once. `loading`: it is being looked up (else it will not come).
    Quiet { loading: bool },
    /// The song handed over as the next one (`Preload`) is wanted now: it is open already, or opening.
    Go(String),
    /// The next song, on disk or not: blend into it `fade_ms` before the current one ends at `end_ms`
    /// (0 = gapless switch at the end). `end_ms` 0 = unknown length: switch at the end.
    /// `id`: which song it is — said again when it is heard.
    Preload { id: String, src: Source, end_ms: u64, fade_ms: u64 },
    ClearPreload,
    /// Re-check the output device now (the user picked another one in Settings).
    Device,
}
#[derive(Debug)]
pub enum Event { Ended, Error(String), /** this preloaded song is now what is heard */ Advanced(String),
    /** the song shown has to be loaded (again) at this position: the engine had already moved on to the next one when a seek
        for it came, or has not got the song it was told to `Go` to */ Reload(u64),
    /** a seek took back a blend that had begun: the next song is to be handed over again */ Dropped }

// ---------- equalizer (10 bands, applied in the output: changes are heard at once) ----------
pub const EQ_FREQS: [f32; 10] = [32.0, 64.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0];
#[derive(Clone, Copy, Default)]
struct Biquad { b0: f32, b1: f32, b2: f32, a1: f32, a2: f32, z: [[f32; 2]; 2] }
impl Biquad {
    /// RBJ peaking filter.
    fn set(&mut self, f: f32, gain_db: f32, rate: f32) {
        let a = 10f32.powf(gain_db / 40.0);
        let w0 = 2.0 * std::f32::consts::PI * (f / rate).min(0.49);
        let alpha = w0.sin() / (2.0 * 1.1);
        let (c, a0) = (w0.cos(), 1.0 + alpha / a);
        self.b0 = (1.0 + alpha * a) / a0; self.b1 = -2.0 * c / a0; self.b2 = (1.0 - alpha * a) / a0;
        self.a1 = -2.0 * c / a0; self.a2 = (1.0 - alpha / a) / a0;
    }
    #[inline] fn run(&mut self, x: f32, ch: usize) -> f32 {
        let y = self.b0 * x + self.z[ch][0];
        let z0 = self.b1 * x - self.a1 * y + self.z[ch][1];
        let z1 = self.b2 * x - self.a2 * y;
        // A filter ringing out in silence reaches "denormal" numbers, which x86 computes ~100× slower: the sound card
        // then runs dry and crackles. Anything that small is silence anyway.
        self.z[ch][0] = if z0.abs() < 1e-20 { 0.0 } else { z0 };
        self.z[ch][1] = if z1.abs() < 1e-20 { 0.0 } else { z1 };
        y
    }
}
#[derive(Default)]
pub struct Eq { on: bool, bands: [Biquad; 10], pre: f32 }
impl Eq {
    fn set(&mut self, gains: Option<[f32; 10]>, rate: f32) {
        match gains {
            Some(g) if g.iter().any(|x| x.abs() > 0.05) => {
                for (b, (f, db)) in self.bands.iter_mut().zip(EQ_FREQS.iter().zip(g)) { b.set(*f, db.clamp(-12.0, 12.0), rate) }
                // Headroom so boosts never clip.
                let boost = g.iter().cloned().fold(0.0f32, f32::max).min(12.0);
                self.pre = 10f32.powf(-boost / 20.0);
                self.on = true;
            }
            _ => self.on = false,
        }
    }
    #[inline] fn process(&mut self, l: f32, r: f32) -> (f32, f32) {
        if !self.on { return (l, r) }
        let (mut l, mut r) = (l * self.pre, r * self.pre);
        for b in self.bands.iter_mut() { l = b.run(l, 0); r = b.run(r, 1); }
        (l, r)
    }
}

#[derive(Default)]
pub struct Shared {
    pub paused: AtomicBool,
    pub buffering: AtomicBool,
    pub loaded: AtomicBool,
    base_ms: AtomicU64,
    frames: AtomicU64,
    rate: AtomicU32,
    volume: AtomicU32,
    pub duration_ms: AtomicU64,
    eq: Mutex<Eq>,
    /// How far behind the last written frame the speakers are (device buffer + this callback), in µs.
    out_lag_us: AtomicU64,
    /// Name of the output device in use.
    pub device: Mutex<String>,
    /// The output stream reported an error (device unplugged / gone): reopen it.
    dead: AtomicBool,
    /// Both ears get the same mix (Settings → Playback → Mono audio).
    pub mono: AtomicBool,
}

impl Shared {
    pub fn position_ms(&self) -> u64 {
        let rate = self.rate.load(Relaxed).max(1) as u64;
        // Frames are counted when handed to the sound card; what is heard lags by the output buffer.
        let written = self.base_ms.load(Relaxed) + self.frames.load(Relaxed) * 1000 / rate;
        let lag = if self.frames.load(Relaxed) > 0 { self.out_lag_us.load(Relaxed) / 1000 } else { 0 };
        written.saturating_sub(lag).max(self.base_ms.load(Relaxed))
    }
    /// The place shown while nothing is loaded.
    pub fn stand_at(&self, ms: u64) { if !self.loaded.load(Relaxed) { self.base_ms.store(ms, Relaxed); self.frames.store(0, Relaxed) } }
    /// 0–1, or up to 1.5 with the boost on (a limiter keeps the louder part from clipping).
    pub fn set_volume(&self, v: f32) { self.volume.store(v.clamp(0.0, 1.5).to_bits(), Relaxed) }
    pub fn volume(&self) -> f32 { f32::from_bits(self.volume.load(Relaxed)) }
    /// Equalizer gains in dB for EQ_FREQS, or None = off.
    pub fn set_eq(&self, gains: Option<[f32; 10]>) { let rate = self.rate.load(Relaxed).max(8000) as f32; self.eq.lock().set(gains, rate) }
}

pub struct Engine { pub tx: Sender<Cmd>, pub shared: Arc<Shared>, pub events: Receiver<Event> }

// ---------- progressive HTTP source ----------
struct Buf { data: Vec<u8>, done: bool, failed: Option<String> }
struct RemoteSource { buf: Arc<(Mutex<Buf>, Condvar)>, size: u64, pos: Arc<AtomicU64>, cancel: Arc<AtomicBool>, hurry: Arc<AtomicBool> }

/// What the engine can see of a download while the song's reader is at work.
#[derive(Clone)]
struct Net { buf: Arc<(Mutex<Buf>, Condvar)>, pos: Arc<AtomicU64>, /** waiting for a place nobody wants any more: give it up */ hurry: Arc<AtomicBool> }
impl Net {
    /// Nothing more to come: any place can be gone to at once.
    fn whole(&self) -> bool { let g = self.buf.0.lock(); g.done || g.failed.is_some() }
    /// Enough is here to go on without waiting (the reader takes up to 32 KiB at a time).
    fn fed(&self) -> bool { let g = self.buf.0.lock(); g.done || g.failed.is_some() || g.data.len() as u64 >= self.pos.load(Relaxed) + 96 * 1024 }
}

impl RemoteSource {
    fn open(url: String, size: u64, cache_to: Option<std::path::PathBuf>, cancel: Arc<AtomicBool>) -> Self {
        let buf = Arc::new((Mutex::new(Buf { data: Vec::with_capacity(size as usize), done: false, failed: None }), Condvar::new()));
        let b = buf.clone();
        let c = cancel.clone();
        std::thread::spawn(move || {
            let http = crate::firewall::blocking();
            // googlevideo serves the file in ranged chunks of at most 512 KiB to clients like ours.
            const CHUNK: u64 = 512 * 1024; // larger ranges are refused (403) without a PO token
            let mut off = 0u64;
            let total = if size > 0 { size } else { u64::MAX };
            while off < total && !c.load(Relaxed) {
                let end = (off + CHUNK - 1).min(total.saturating_sub(1));
                let asked = end - off + 1;
                // A freshly issued address is refused (403) for its first few seconds: wait it out instead of failing.
                let t0 = std::time::Instant::now();
                let mut tries = 0;
                let r = loop {
                    tries += 1;
                    let r = http.get(&url).header("Range", format!("bytes={off}-{end}")).send().and_then(|r| r.error_for_status()).and_then(|r| r.bytes());
                    match &r {
                        Err(e) if e.status().map_or(false, |s| s.as_u16() == 403) && off == 0 && t0.elapsed() < Duration::from_secs(8) && !c.load(Relaxed) => std::thread::sleep(Duration::from_millis(300)),
                        // The connection broke in the middle: what is here plays on while it is tried again.
                        Err(e) if off > 0 && e.status().is_none_or(|s| s.is_server_error()) && t0.elapsed() < Duration::from_secs(90) && !c.load(Relaxed) => std::thread::sleep(Duration::from_millis(700)),
                        _ => break r,
                    }
                };
                if off == 0 || t0.elapsed() > Duration::from_secs(3) { timing(&format!("piece at {off}: {} ms, {tries} tries, {}", t0.elapsed().as_millis(), r.as_ref().map_or_else(|e| e.to_string(), |b| b.len().to_string()))) }
                match r {
                    Ok(bytes) if !bytes.is_empty() => {
                        // Tests only: a network of PM_SLOW kilobytes a second.
                        #[cfg(debug_assertions)]
                        if let Some(k) = std::env::var("PM_SLOW").ok().and_then(|k| k.parse::<u64>().ok()) { std::thread::sleep(Duration::from_millis(bytes.len() as u64 / k.max(1))) }
                        off += bytes.len() as u64;
                        let (m, cv) = &*b;
                        m.lock().data.extend_from_slice(&bytes);
                        cv.notify_all();
                        if (bytes.len() as u64) < asked { break } // server had less than asked: end of file
                    }
                    Ok(_) => break,
                    Err(e) => { let (m, cv) = &*b; m.lock().failed = Some(e.to_string()); cv.notify_all(); return }
                }
            }
            let (m, cv) = &*b;
            let mut g = m.lock();
            g.done = true;
            if let (Some(path), false) = (cache_to, c.load(Relaxed)) { let _ = std::fs::write(path, &g.data); }
            cv.notify_all();
        });
        RemoteSource { buf, size, pos: Default::default(), cancel, hurry: Default::default() }
    }
}

impl RemoteSource {
    /// Runs `yt-dlp -o -` and feeds its output into the buffer as it arrives (size unknown until it finishes).
    fn ytdlp(video_id: String, economy: bool, cache_to: Option<std::path::PathBuf>, cancel: Arc<AtomicBool>) -> Self {
        let buf = Arc::new((Mutex::new(Buf { data: Vec::with_capacity(6 << 20), done: false, failed: None }), Condvar::new()));
        let b = buf.clone();
        let c = cancel.clone();
        let known = Arc::new(AtomicU64::new(0));
        let k = known.clone();
        std::thread::spawn(move || {
            // The exact file size is written to a side file before the download starts (the WebM reader needs it).
            let size_file = crate::settings::cache_dir().join(format!("{video_id}.size"));
            let _ = std::fs::remove_file(&size_file);
            let mut args = ytdlp_args(&video_id, economy);
            args.splice(0..0, ["-o".to_string(), "-".to_string(), "--print-to-file".to_string(),
                "before_dl:%(filesize,filesize_approx)s".to_string(), size_file.to_string_lossy().to_string()]);
            let child = crate::sys::command("yt-dlp").args(&args)
                .stdout(std::process::Stdio::piped()).stderr(std::process::Stdio::piped()).stdin(std::process::Stdio::null()).spawn();
            let mut child = match child {
                Ok(ch) => ch,
                Err(e) => { let (m, cv) = &*b; m.lock().failed = Some(format!("yt-dlp: {e}")); cv.notify_all(); return }
            };
            let mut out = child.stdout.take().unwrap();
            let mut chunk = vec![0u8; 64 * 1024];
            loop {
                if c.load(Relaxed) { let _ = child.kill(); let _ = child.wait(); return }
                match out.read(&mut chunk) {
                    Ok(0) => break,
                    Ok(n) => {
                        if k.load(Relaxed) == 0 {
                            let sz = std::fs::read_to_string(&size_file).ok().and_then(|t| t.trim().parse::<f64>().ok()).unwrap_or(0.0) as u64;
                            k.store(sz.max(1), Relaxed);
                            let _ = std::fs::remove_file(&size_file);
                        }
                        let (m, cv) = &*b; m.lock().data.extend_from_slice(&chunk[..n]); cv.notify_all();
                    }
                    Err(e) => { let (m, cv) = &*b; m.lock().failed = Some(e.to_string()); cv.notify_all(); let _ = child.kill(); return }
                }
            }
            let status = child.wait();
            // (Windows' own code page, not UTF-8: read as text, the reason was lost.)
            let mut err = vec![];
            if let Some(mut e) = child.stderr.take() { let _ = e.read_to_end(&mut err); }
            let err = String::from_utf8_lossy(&err);
            let (m, cv) = &*b;
            let mut g = m.lock();
            if g.data.is_empty() || !status.map(|s| s.success()).unwrap_or(false) {
                g.failed = Some(err.lines().last().unwrap_or("yt-dlp failed").to_string());
            } else if let Some(path) = cache_to { let _ = std::fs::write(path, &g.data); }
            g.done = true;
            cv.notify_all();
        });
        // Wait (briefly) for the size so the reader can be opened with it.
        let t0 = std::time::Instant::now();
        while known.load(Relaxed) == 0 && t0.elapsed() < Duration::from_secs(60) && !cancel.load(Relaxed) {
            let g = buf.0.lock(); if g.failed.is_some() || g.done { break } drop(g);
            std::thread::sleep(Duration::from_millis(20));
        }
        let size = match known.load(Relaxed) { 0 | 1 => 0, n => n };
        RemoteSource { buf, size, pos: Default::default(), cancel, hurry: Default::default() }
    }
}

impl RemoteSource { fn net(&self) -> Net { Net { buf: self.buf.clone(), pos: self.pos.clone(), hurry: self.hurry.clone() } } }

impl Read for RemoteSource {
    fn read(&mut self, out: &mut [u8]) -> std::io::Result<usize> {
        let (m, cv) = &*self.buf;
        let mut g = m.lock();
        let pos = self.pos.load(Relaxed);
        loop {
            // First what has come, then why no more does.
            let have = g.data.len() as u64;
            if pos < have {
                let n = ((have - pos) as usize).min(out.len());
                out[..n].copy_from_slice(&g.data[pos as usize..pos as usize + n]);
                self.pos.store(pos + n as u64, Relaxed);
                return Ok(n);
            }
            if let Some(e) = &g.failed { return Err(std::io::Error::other(e.clone())) }
            if g.done || self.cancel.load(Relaxed) { return Ok(0) }
            if self.hurry.load(Relaxed) { return Err(std::io::Error::other("another place is wanted")) }
            cv.wait_for(&mut g, Duration::from_millis(200));
        }
    }
}
impl Seek for RemoteSource {
    fn seek(&mut self, p: SeekFrom) -> std::io::Result<u64> {
        let len = if self.size > 0 { self.size as i64 } else { self.buf.0.lock().data.len() as i64 };
        let np = match p { SeekFrom::Start(o) => o as i64, SeekFrom::End(o) => len + o, SeekFrom::Current(o) => self.pos.load(Relaxed) as i64 + o };
        self.pos.store(np.max(0) as u64, Relaxed);
        Ok(np.max(0) as u64)
    }
}
impl MediaSource for RemoteSource {
    fn is_seekable(&self) -> bool { true }
    fn byte_len(&self) -> Option<u64> {
        if self.size > 0 { return Some(self.size) }
        let g = self.buf.0.lock();
        g.done.then_some(g.data.len() as u64)
    }
}

// ---------- decoding ----------
enum Dec { Opus(opus::Decoder), Sym(Box<dyn symphonia::core::codecs::Decoder>) }

struct Track {
    format: Box<dyn symphonia::core::formats::FormatReader>,
    dec: Dec,
    track_id: u32,
    src_rate: u32,
    tb: Option<symphonia::core::units::TimeBase>,
    cancel: Arc<AtomicBool>,
    /// Band-limited resampler, made when the output's rate differs from the file's.
    rs: Option<Sinc>,
    /// Encoder delay still to drop at the start (frames at the source rate), for gapless joins.
    skip: u64,
    /// The length the file itself states (exact, unlike the catalogue's whole seconds), if it does.
    len_ms: Option<u64>,
    /// Its download, for a song that comes over the network.
    net: Option<Net>,
    /// The place it was last sent to, and the one it stands at since (ms).
    asked: u64, at: u64,
}

fn open(src: Source) -> anyhow::Result<Track> { open_cancellable(src, Arc::new(AtomicBool::new(false))) }
/// Like open(); setting `cancel` stops the download (and yt-dlp) of a song nobody waits for any more.
fn open_cancellable(src: Source, cancel: Arc<AtomicBool>) -> anyhow::Result<Track> {
    let mut hint = Hint::new();
    // When a download fails (e.g. YouTube refuses the song), the format probe only sees a cut-off file and reports
    // "no suitable format reader"; keep the download's own error to report that instead.
    let mut net: Option<Net> = None;
    let ms: Box<dyn MediaSource> = match src {
        Source::Remote { url, size, opus, cache_to } => { hint.with_extension(if opus { "webm" } else { "m4a" }); let r = RemoteSource::open(url, size, cache_to, cancel.clone()); net = Some(r.net()); Box::new(r) }
        Source::YtDlp { video_id, economy, cache_to } => { hint.with_extension("webm"); let r = RemoteSource::ytdlp(video_id, economy, cache_to, cancel.clone()); net = Some(r.net()); Box::new(r) }
        Source::File(p) => {
            if let Some(e) = p.extension().and_then(|e| e.to_str()) { hint.with_extension(e); }
            Box::new(std::fs::File::open(p)?)
        }
    };
    track_of(ms, hint, cancel, net)
}
fn track_of(ms: Box<dyn MediaSource>, hint: Hint, cancel: Arc<AtomicBool>, net: Option<Net>) -> anyhow::Result<Track> {
    let mss = MediaSourceStream::new(ms, Default::default());
    let probed = match symphonia::default::get_probe().format(&hint, mss, &FormatOptions { enable_gapless: true, ..Default::default() }, &MetadataOptions::default()) {
        Ok(p) => p,
        Err(e) => {
            if let Some(n) = &net { if let Some(f) = n.buf.0.lock().failed.clone() { cancel.store(true, Relaxed); anyhow::bail!(f) } }
            cancel.store(true, Relaxed);
            return Err(e.into());
        }
    };
    let format = probed.format;
    let track = format.default_track().ok_or_else(|| anyhow::anyhow!("no audio track"))?;
    let params = track.codec_params.clone();
    let dec = if params.codec == CODEC_TYPE_OPUS { Dec::Opus(opus::Decoder::new(48_000, opus::Channels::Stereo)?) }
        else { Dec::Sym(symphonia::default::get_codecs().make(&params, &DecoderOptions::default())?) };
    let src_rate = if params.codec == CODEC_TYPE_OPUS { 48_000 } else { params.sample_rate.unwrap_or(44_100) };
    let skip = if params.codec == CODEC_TYPE_OPUS { params.delay.unwrap_or(0) as u64 } else { 0 };
    let len_ms = match (params.n_frames, params.time_base) {
        (Some(n), Some(tb)) if n > 0 => { let t = tb.calc_time(n); Some(t.seconds * 1000 + (t.frac * 1000.0) as u64) }
        (Some(n), None) if n > 0 => Some(n * 1000 / src_rate.max(1) as u64),
        _ => None,
    }.filter(|ms| *ms > 1000 && *ms < 6 * 3600 * 1000);
    Ok(Track { track_id: track.id, tb: params.time_base, format, dec, src_rate, cancel, rs: None, skip, len_ms, net, asked: 0, at: 0 })
}

impl Track {
    /// Decodes the next packet into interleaved stereo f32 at the source rate. None = end of stream.
    fn next(&mut self, scratch: &mut Vec<f32>) -> anyhow::Result<Option<Vec<f32>>> {
        loop {
            let packet = match self.format.next_packet() {
                Ok(p) => p,
                Err(symphonia::core::errors::Error::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(None),
                Err(e) => return Err(e.into()),
            };
            if packet.track_id() != self.track_id { continue }
            match &mut self.dec {
                Dec::Opus(d) => {
                    scratch.resize(5760 * 2, 0.0);
                    let n = d.decode_float(&packet.data, scratch, false)?;
                    let drop = (self.skip as usize).min(n);
                    self.skip -= drop as u64;
                    return Ok(Some(scratch[drop * 2..n * 2].to_vec()));
                }
                Dec::Sym(d) => {
                    let buf = match d.decode(&packet) { Ok(b) => b, Err(symphonia::core::errors::Error::DecodeError(_)) => continue, Err(e) => return Err(e.into()) };
                    let spec = *buf.spec();
                    let mut sb = symphonia::core::audio::SampleBuffer::<f32>::new(buf.capacity() as u64, spec);
                    sb.copy_interleaved_ref(buf);
                    let ch = spec.channels.count().max(1);
                    let s = sb.samples();
                    let mut out = Vec::with_capacity(s.len() / ch * 2);
                    for f in s.chunks(ch) { let l = f[0]; let r = if ch > 1 { f[1] } else { l }; out.push(l); out.push(r); }
                    return Ok(Some(out));
                }
            }
        }
    }

    /// All of it is on this computer: going to another place takes no time.
    fn here(&self) -> bool { self.net.as_ref().is_none_or(|n| n.whole()) }
    fn fed(&self) -> bool { self.net.as_ref().is_none_or(|n| n.fed()) }
    fn seek(&mut self, ms: u64) -> u64 {
        self.asked = ms;
        self.at = self.go(ms);
        self.at
    }
    fn go(&mut self, ms: u64) -> u64 {
        let to = SeekTo::Time { time: Time::from(ms as f64 / 1000.0), track_id: Some(self.track_id) };
        match self.format.seek(SeekMode::Accurate, to) {
            Ok(s) => {
                if let Dec::Sym(d) = &mut self.dec { d.reset() }
                if let Dec::Opus(d) = &mut self.dec { let _ = d.reset_state(); }
                if let Some(r) = &mut self.rs { r.reset() }
                self.skip = 0;
                self.tb.map(|tb| { let t = tb.calc_time(s.actual_ts); t.seconds * 1000 + (t.frac * 1000.0) as u64 }).unwrap_or(ms)
            }
            Err(_) => ms,
        }
    }

    /// Linear resampling from the source rate to the device rate (only when they differ, e.g. 44.1k AAC → 48k).
    /// Position -1 refers to the last frame of the previous buffer, so there are no clicks at buffer edges.
    fn resample(&mut self, input: Vec<f32>, out_rate: u32) -> Vec<f32> {
        if self.src_rate == out_rate || input.len() < 2 { return input }
        if self.rs.as_ref().is_none_or(|r| r.out_rate != out_rate) { self.rs = Some(Sinc::new(self.src_rate, out_rate)) }
        self.rs.as_mut().unwrap().run(&input)
    }
}

/// Band-limited resampling (windowed sinc, 32 taps, 512 phases) for files whose rate differs from the output's (a
/// 44.1 kHz file on a 48 kHz card). Straight-line interpolation, used before, folded high tones back down as a
/// quiet hiss on cymbals and "s" sounds; this keeps everything below the lower Nyquist and drops the rest.
struct Sinc { ratio: f64, pos: f64, hist: Vec<f32>, table: Vec<f32>, out_rate: u32 }
const SINC_TAPS: usize = 32;
const SINC_PHASES: usize = 512;
impl Sinc {
    fn new(src: u32, out: u32) -> Self {
        let ratio = src as f64 / out as f64;
        // Cut-off just under the lower of the two Nyquist frequencies, in input samples.
        let fc = (1.0f64 / ratio).min(1.0) * 0.94;
        let half = (SINC_TAPS / 2) as f64;
        let mut table = vec![0f32; (SINC_PHASES + 1) * SINC_TAPS];
        for ph in 0..=SINC_PHASES {
            let frac = ph as f64 / SINC_PHASES as f64;
            let row = &mut table[ph * SINC_TAPS..(ph + 1) * SINC_TAPS];
            let mut sum = 0.0;
            let mut w = [0f64; SINC_TAPS];
            for (k, wk) in w.iter_mut().enumerate() {
                // Tap k is input frame (i − half + 1 + k); `d` is its distance from the output point.
                let d = (k as f64 - (half - 1.0)) - frac;
                let x = std::f64::consts::PI * fc * d;
                let sinc = if x.abs() < 1e-9 { 1.0 } else { x.sin() / x };
                let t = d / half;
                let win = if t.abs() >= 1.0 { 0.0 } else { 0.42 + 0.5 * (std::f64::consts::PI * t).cos() + 0.08 * (2.0 * std::f64::consts::PI * t).cos() };
                *wk = sinc * win; sum += *wk;
            }
            // Each phase sums to 1: steady levels pass unchanged.
            for (r, wk) in row.iter_mut().zip(w) { *r = (wk / sum) as f32 }
        }
        Sinc { ratio, pos: 0.0, hist: vec![0.0; SINC_TAPS * 2], table, out_rate: out }
    }
    fn reset(&mut self) { self.pos = 0.0; self.hist.iter_mut().for_each(|x| *x = 0.0) }
    /// Interleaved stereo in → interleaved stereo out (a few input frames are held back for the next call).
    fn run(&mut self, input: &[f32]) -> Vec<f32> {
        let (h, half) = (SINC_TAPS, SINC_TAPS / 2);
        let mut buf = Vec::with_capacity(self.hist.len() + input.len());
        buf.extend_from_slice(&self.hist);
        buf.extend_from_slice(&input[..input.len() / 2 * 2]);
        let frames = (input.len() / 2) as isize;
        let mut out = Vec::with_capacity(((frames as f64 / self.ratio) as usize + 2) * 2);
        let mut p = self.pos;
        while p.floor() as isize + half as isize <= frames - 1 {
            let i = p.floor() as isize;
            let ph = ((p - i as f64) * SINC_PHASES as f64).round() as usize;
            let row = &self.table[ph * SINC_TAPS..(ph + 1) * SINC_TAPS];
            let start = (i - half as isize + 1 + h as isize) as usize;
            let (mut l, mut r) = (0f32, 0f32);
            for (k, c) in row.iter().enumerate() { let j = (start + k) * 2; l += buf[j] * c; r += buf[j + 1] * c; }
            out.push(l); out.push(r);
            p += self.ratio;
        }
        self.pos = p - frames as f64;
        let total = buf.len() / 2;
        self.hist.copy_from_slice(&buf[(total - h) * 2..]);
        out
    }
}

impl Drop for Track { fn drop(&mut self) { self.cancel.store(true, Relaxed) } }

// ---------- output ----------
pub fn start() -> Engine {
    let (tx, rx) = crossbeam_channel::unbounded::<Cmd>();
    let (etx, erx) = crossbeam_channel::unbounded::<Event>();
    let shared = Arc::new(Shared::default());
    shared.set_volume(crate::settings::get().volume);
    shared.mono.store(crate::settings::get().mono, Relaxed);
    let sh = shared.clone();
    std::thread::Builder::new().name("audio".into()).spawn(move || run(rx, etx, sh)).expect("audio thread");
    Engine { tx, shared, events: erx }
}

/// Output device names the user can pick (empty list = only the system default).
pub fn output_devices() -> Vec<String> {
    use cpal::traits::{DeviceTrait, HostTrait};
    let host = cpal::default_host();
    let mut out: Vec<String> = host.output_devices().map(|it| it.filter_map(|d| d.name().ok()).collect()).unwrap_or_default();
    // ALSA lists every plugin and card variant ("front:CARD=…", "surround51:…"); PipeWire / PulseAudio route by
    // themselves, so only the plain entries are useful there.
    #[cfg(target_os = "linux")]
    out.retain(|n| !n.contains(':') && n != "null" && n != "default");
    out.sort(); out.dedup();
    out
}

/// Decoded samples on their way to the sound card: a lock-free single-producer / single-consumer ring (interleaved
/// stereo). The sound card's callback never waits for the decoder — a wait there is heard as a crackle.
pub struct SampleRing {
    buf: Box<[AtomicU32]>,
    mask: u64,
    /// Samples written (decoder) / played (callback), counted from the start; both only grow.
    head: AtomicU64,
    tail: AtomicU64,
    /// Everything before this was thrown away (a seek / another song): the callback skips to it.
    cut: AtomicU64,
}
impl SampleRing {
    fn new(capacity_pow2: usize) -> Self {
        SampleRing { buf: (0..capacity_pow2).map(|_| AtomicU32::new(0)).collect(), mask: capacity_pow2 as u64 - 1,
            head: AtomicU64::new(0), tail: AtomicU64::new(0), cut: AtomicU64::new(0) }
    }
    /// Samples still to be played (decoder side).
    fn len(&self) -> usize {
        let h = self.head.load(Acquire);
        (h - self.tail.load(Acquire).max(self.cut.load(Acquire)).min(h)) as usize
    }
    fn is_empty(&self) -> bool { self.len() < 2 }
    /// Drops everything not played yet (decoder side; the callback catches up at its next turn).
    fn clear(&self) { self.cut.store(self.head.load(Relaxed), Release) }
    /// Appends samples (decoder side). Waits while full, which the decoder's own limit (`high`) never lets happen.
    fn push(&self, data: &[f32]) {
        let (mut i, t0) = (0, std::time::Instant::now());
        while i < data.len() {
            let h = self.head.load(Relaxed);
            let free = (self.mask + 1 - (h - self.tail.load(Acquire))) as usize;
            let n = free.min(data.len() - i) & !1;
            if n == 0 { if t0.elapsed() > Duration::from_secs(2) { return } std::thread::sleep(Duration::from_millis(2)); continue }
            for k in 0..n { self.buf[((h + k as u64) & self.mask) as usize].store(data[i + k].to_bits(), Relaxed); }
            self.head.store(h + n as u64, Release);
            i += n;
        }
    }
    #[inline] fn get(&self, at: u64) -> f32 { f32::from_bits(self.buf[(at & self.mask) as usize].load(Relaxed)) }
}
/// 2²⁰ samples: 2 s ahead even at 192 kHz, plus a blend's tail.
const RING_SAMPLES: usize = 1 << 20;
type Ring = Arc<SampleRing>;
struct Output { _stream: cpal::Stream, name: String, rate: u32 }

/// Opens the wanted device ("" = the system default; a missing device falls back to the default too).
fn open_output(want: &str, ring: &Ring, sh: &Arc<Shared>) -> Option<Output> {
    use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
    let host = cpal::default_host();
    let device = (!want.is_empty()).then(|| host.output_devices().ok().and_then(|mut it| it.find(|d| d.name().ok().as_deref() == Some(want)))).flatten()
        .or_else(|| host.default_output_device())?;
    let name = device.name().unwrap_or_default();
    let cfg = device.supported_output_configs().ok()
        .and_then(|mut c| c.find(|c| c.channels() == 2 && c.sample_format() == cpal::SampleFormat::F32 && c.min_sample_rate().0 <= 48_000 && c.max_sample_rate().0 >= 48_000))
        .map(|c| c.with_sample_rate(cpal::SampleRate(48_000)))
        .or_else(|| device.default_output_config().ok())?;
    let out_rate = cfg.sample_rate().0;
    let channels = cfg.channels() as usize;
    let rate = out_rate as u64;
    // A small fixed buffer (~43 ms) instead of the device default, which on PipeWire's ALSA plugin can be
    // hundreds of ms that the reported delay doesn't fully show: the clock (and the lyrics) stay honest. (21 ms was
    // too tight: a busy moment — the interface animating, yt-dlp starting — made the sound card run dry and crackle.)
    let mut stream_cfg = cfg.config();
    if let cpal::SupportedBufferSize::Range { min, max } = cfg.buffer_size() { stream_cfg.buffer_size = cpal::BufferSize::Fixed(2048u32.clamp(*min, *max)) }
    // The output callback, built twice at most (fixed small buffer first, then the device default).
    let make = || {
        let (r, s) = (ring.clone(), sh.clone());
        // Sound never starts or stops with a jump (a jump is a click): it rises / falls over 6 ms on play, pause, after a
        // seek or a new song; if the decoder is ever late, the last sample dies away instead of dropping to zero.
        let step = 1.0 / (rate.max(1) as f32 * 0.006);
        let (mut gain, mut held) = (0.0f32, (0.0f32, 0.0f32));
        move |data: &mut [f32], info: &cpal::OutputCallbackInfo| {
        // The first frame written now is heard at `playback`; the last one a callback-length later.
        let ts = info.timestamp();
        let ahead = ts.playback.duration_since(&ts.callback).map(|d| d.as_micros() as u64).unwrap_or(0);
        let chunk = (data.len() / channels.max(1)) as u64 * 1_000_000 / rate.max(1);
        s.out_lag_us.store((ahead + chunk).min(1_000_000), Relaxed);
        let vol = s.volume();
        let paused = s.paused.load(Relaxed);
        let mono = s.mono.load(Relaxed);
        let mut eq = s.eq.lock();
        let mut t = r.tail.load(Relaxed);
        let cut = r.cut.load(Acquire);
        // A seek / another song: skip what was thrown away, count the clock from the new start, fade the new sound in.
        if t < cut { t = cut; s.frames.store(0, Relaxed); gain = 0.0 }
        let h = r.head.load(Acquire);
        let g = vol * vol;
        let mut frames = 0u64;
        for frame in data.chunks_mut(channels) {
            let (mut l, mut rr);
            if paused && gain <= 0.0 {
                (l, rr) = (0.0, 0.0); held = (0.0, 0.0);
            } else if h - t >= 2 {
                let (a, b) = eq.process(r.get(t), r.get(t + 1));
                t += 2; frames += 1;
                gain = if paused { (gain - step).max(0.0) } else { (gain + step).min(1.0) };
                (l, rr) = (a * gain, b * gain); held = (l, rr);
            } else {
                held = if held.0.abs().max(held.1.abs()) < 1e-6 { (0.0, 0.0) } else { (held.0 * 0.96, held.1 * 0.96) };
                (l, rr) = held; gain = 0.0;
            }
            if mono { let m = (l + rr) * 0.5; l = m; rr = m; }
            for (c, x) in frame.iter_mut().enumerate() { *x = soft_clip((if c % 2 == 0 { l } else { rr }) * g); }
        }
        r.tail.store(t, Release);
        s.frames.fetch_add(frames, Relaxed);
    } };
    // Unplugged headphones / a removed USB card end the stream with an error: reopen on whatever is default now.
    let err = { let s = sh.clone(); move |e: cpal::StreamError| { eprintln!("audio output error: {e}"); s.dead.store(true, Relaxed) } };
    let mut st = device.build_output_stream(&stream_cfg, make(), err.clone(), None);
    if st.is_err() { st = device.build_output_stream(&cfg.config(), make(), err, None) }
    let st = st.ok()?;
    st.play().ok()?;
    sh.dead.store(false, Relaxed);
    *sh.device.lock() = name.clone();
    // Linux: a stream opened again starts on the system default; send it back to the output picked in the player.
    #[cfg(target_os = "linux")]
    if !crate::settings::get().linux_sink.is_empty() { std::thread::spawn(|| { std::thread::sleep(Duration::from_millis(400)); crate::outputs::reapply() }); }
    Some(Output { _stream: st, name, rate: out_rate })
}

/// The device that should play now, if it differs from the open one (or the open one is gone).
fn output_changed(cur: &Option<Output>, sh: &Shared) -> bool {
    use cpal::traits::{DeviceTrait, HostTrait};
    if sh.dead.load(Relaxed) || cur.is_none() { return true }
    let want = crate::settings::get().audio_device;
    let name = &cur.as_ref().unwrap().name;
    if want.is_empty() {
        // Following the system: headphones plugged in make them the default on Windows; switch with it.
        cpal::default_host().default_output_device().and_then(|d| d.name().ok()).map_or(false, |d| d != *name)
    } else { want != *name && output_devices().contains(&want) }
}

/// Silent for long enough to let the sound card go (short pauses keep it open, so they end without any delay).
fn long_quiet(quiet: Option<Duration>) -> bool { quiet.is_some_and(|q| q > Duration::from_secs(10)) }

fn run(rx: Receiver<Cmd>, events: Sender<Event>, sh: Arc<Shared>) {
    let ring: Ring = Arc::new(SampleRing::new(RING_SAMPLES));
    let mut output = open_output(&crate::settings::get().audio_device, &ring, &sh);
    let mut out_rate = output.as_ref().map_or(48_000, |o| o.rate);
    let mut checked = std::time::Instant::now();
    sh.rate.store(out_rate, Relaxed);

    let mut track: Option<Track> = None;
    let mut scratch = Vec::new();
    let mut finished = false;
    let mut high = out_rate as usize * 2 * 2; // ~2 s of stereo audio buffered ahead
    let mut fpms = out_rate as u64; // frames per 1000 ms
    // Frames pushed into the ring since the last clear (same origin as sh.frames = frames played).
    let mut pushed: u64 = 0;
    // Where the current track's decoding is (track ms at the start + frames decoded since).
    let (mut cur_base, mut dec_frames) = (0u64, 0u64);
    // The next song: opened on a helper thread as soon as it is known (a stream starts downloading at once), so the
    // blend can start on time even when the song isn't on disk yet. (track or "still opening", end ms, fade ms)
    let mut preload: Option<(Next, u64, u64, String)> = None;
    // The song that is being blended in or waited for: the window learns from the engine which one it hears. (It used to look it
    // up in its own notes, and a seek near the end had just cleared them: the next song played under the last one's name.)
    let mut coming = String::new();
    let mut fade: Option<Fade> = None;
    // Ring frame index where the next song starts being heard (then the UI moves on).
    let mut marker: Option<u64> = None;
    let mut first_sound = false;
    // A song being opened for Cmd::Load, on a helper thread: meanwhile the engine still answers pause, seek and the
    // next click (opening a stream can take seconds — a minute through a slow VPN — and used to freeze all controls).
    let mut opening: Option<(Next, u64)> = None;
    // Where the next song's own clock starts when it becomes the one heard (ms of skipped leading silence).
    let mut next_start_ms: u64 = 0;
    // Paused (or nothing to play) for a while: the sound card is let go, so an idle player costs no processor time and
    // the card can sleep. It opens again before the next sound; what was decoded ahead stays in the ring.
    let mut quiet_since: Option<std::time::Instant> = None;
    let mut asleep = false;
    /// The song goes on from there.
    macro_rules! go_to { ($t:expr, $ms:expr) => {{
        let (mut t, ms) = ($t, $ms);
        ring.clear(); marker = None; pushed = 0; finished = false; dec_frames = 0; sh.frames.store(0, Relaxed);
        if t.here() { cur_base = t.seek(ms); sh.base_ms.store(cur_base, Relaxed); track = Some(t) }
        else { cur_base = ms; sh.base_ms.store(ms, Relaxed); sh.buffering.store(true, Relaxed); opening = Some((Next::moved(t, ms), ms)) }
    }} }
    loop {
        crate::diag::audio_beat();
        let quiet = sh.paused.load(Relaxed) || (track.is_none() && ring.is_empty() && opening.is_none());
        if !quiet { quiet_since = None } else if quiet_since.is_none() { quiet_since = Some(std::time::Instant::now()) }
        // With an output picked in the player it stays open: a reopened stream starts on the system default for a moment.
        if !asleep && output.is_some() && long_quiet(quiet_since.map(|t| t.elapsed())) && crate::settings::get().linux_sink.is_empty() { output = None; asleep = true }
        let woke = asleep && !quiet;
        if woke { asleep = false }
        // Once a second (or at once after an error / a new choice): follow the output device.
        if !asleep && (woke || sh.dead.load(Relaxed) || checked.elapsed() > Duration::from_millis(1500)) {
            checked = std::time::Instant::now();
            if output_changed(&output, &sh) {
                drop(output.take());
                output = open_output(&crate::settings::get().audio_device, &ring, &sh);
                if let Some(o) = &output {
                    if o.rate != out_rate {
                        // A different sample rate: what is buffered no longer fits, so continue from the current position.
                        out_rate = o.rate; sh.rate.store(out_rate, Relaxed);
                        let pos = sh.position_ms();
                        if let Some(t) = track.take() {
                            if fade.take().is_some() { coming.clear(); let _ = events.send(Event::Dropped); }
                            go_to!(t, pos);
                        }
                        high = out_rate as usize * 2 * 2; fpms = out_rate as u64;
                        // The equalizer's filters are computed for the sample rate.
                        crate::playback::apply_eq();
                    }
                } else { sh.dead.store(false, Relaxed) } // no device at all: try again later
            }
        }
        if let Some(m) = marker {
            if sh.frames.load(Relaxed) >= m {
                sh.frames.fetch_sub(m, Relaxed); pushed -= m; marker = None;
                // The new song is heard from where its music begins (leading silence skipped by the blend):
                // its clock (and so the lyrics) starts there too, not at 0.
                sh.base_ms.store(next_start_ms, Relaxed); next_start_ms = 0;
                timing(&format!("next song heard: {coming}"));
                let _ = events.send(Event::Advanced(std::mem::take(&mut coming)));
            }
        }
        // A download slower than the music: waited for here, between commands, not inside the song's reader.
        let hungry = track.as_ref().is_some_and(|t| !t.fed());
        let busy = track.is_some() && !finished && ring.len() < high && !hungry;
        let cmd = if busy { rx.try_recv().ok() } else { rx.recv_timeout(Duration::from_millis(if asleep { 500 } else { 30 })).ok() };
        if let Some(cmd) = cmd {
            // Another song from here on: this one, from there (none yet: it is still being looked up).
            let (mut turn, mut loading) = (None::<Option<(Next, u64)>>, true);
            match cmd {
                Cmd::Load(src, start_ms) => {
                    timing(match &src { Source::File(_) => "load: local file", Source::Remote { .. } => "load: resolved stream", Source::YtDlp { .. } => "load: yt-dlp" });
                    turn = Some(Some((Next::aside(src, start_ms), start_ms)));
                }
                Cmd::Quiet { loading: l } => { turn = Some(None); loading = l }
                Cmd::Go(id) => {
                    let next = match preload.take() {
                        Some((next, _, _, have)) if have == id => Some(next),
                        // It has begun to blend in, or what is left of the old song still plays before it.
                        _ if coming == id => fade.take().map(|f| f.next).or_else(|| marker.and(track.take())).map(|mut t| { t.seek(0); Next::Ready(Ok(t)) }),
                        _ => None,
                    };
                    match next {
                        Some(next) if !matches!(next, Next::Ready(Err(_))) => { timing(&format!("load: opened ahead: {id}")); turn = Some(Some((next, 0))) }
                        _ => { let _ = events.send(Event::Reload(0)); }
                    }
                }
                Cmd::Pause(p) => sh.paused.store(p, Relaxed),
                // Still opening: start there once it is open.
                Cmd::Seek(ms) if opening.is_some() => {
                    if let Some((next, want)) = opening.as_mut() { *want = ms; if let Next::Opening(_, Halt { hurry: Some(h), .. }) = next { h.store(true, Relaxed) } }
                    sh.base_ms.store(ms, Relaxed)
                }
                Cmd::Seek(ms) => {
                    // Which song is the user looking at? The new one is shown from the moment it is heard (`marker`),
                    // while the decoder runs ~2 s ahead of the speakers:
                    if marker.is_some() && fade.is_none() && track.is_some() {
                        // the decoder already finished the blend into the next song, but the old one is still shown:
                        // that one is gone from here, so playback loads it again.
                        ring.clear(); marker = None; pushed = 0; track = None; preload = None; coming.clear(); sh.loaded.store(false, Relaxed);
                        let _ = events.send(Event::Reload(ms));
                    } else {
                        if marker.is_none() {
                            // the next song is already shown while the old one still fades out: the seek is for the new one.
                            if let Some(f) = fade.take() { sh.duration_ms.store(f.next.len_ms.unwrap_or(0), Relaxed); track = Some(f.next); }
                        }
                        if let Some(t) = track.take() {
                            if fade.take().is_some() { coming.clear(); let _ = events.send(Event::Dropped); }
                            timing(&format!("seek to {ms} ms of {:?}{}", t.len_ms, if t.here() { "" } else { ", still coming" }));
                            go_to!(t, ms);
                        } else if sh.buffering.load(Relaxed) { sh.base_ms.store(ms, Relaxed) } // still being looked up: shown there, started there
                    }
                },
                // During a blend too: that one has its song already, this is the one after it. (It used to be refused then, and the song after
                // every blend started from nothing.)
                Cmd::Preload { id, src, end_ms, fade_ms } => { timing(&format!("preload {id}, fade {fade_ms} ms")); preload = Some((Next::open(src), end_ms, fade_ms, id)) }
                Cmd::ClearPreload => preload = None,
                Cmd::Device => checked = std::time::Instant::now() - Duration::from_secs(10),
            }
            if let Some(to) = turn {
                track = None; ring.clear(); finished = false; fade = None; preload = None; marker = None; pushed = 0; coming.clear();
                sh.frames.store(0, Relaxed); sh.base_ms.store(to.as_ref().map_or(0, |t| t.1), Relaxed); sh.loaded.store(false, Relaxed);
                sh.buffering.store(loading, Relaxed);
                first_sound = to.is_some();
                // A song still opening for an earlier click is dropped here, and its download with it.
                opening = to;
            }
            continue;
        }
        // The song asked for is open (or failed to open).
        if opening.as_mut().is_some_and(|o| o.0.ready()) {
            let (next, want) = opening.take().unwrap();
            match next.take() {
                // Another place was asked for meanwhile.
                Ok(t) if t.asked != want => opening = Some((Next::moved(t, want), want)),
                Ok(t) => {
                    sh.base_ms.store(t.at, Relaxed); cur_base = t.at; dec_frames = 0;
                    sh.duration_ms.store(t.len_ms.unwrap_or(0), Relaxed);
                    track = Some(t); sh.loaded.store(true, Relaxed); timing("source open");
                }
                Err(e) => { sh.buffering.store(false, Relaxed); let _ = events.send(Event::Error(e.to_string())); }
            }
        }
        if track.is_none() { continue }
        let mut over = false;
        if finished {
            // The next song was still opening when this one ran out, and is open now, before the silence: it follows without a gap.
            if preload.as_mut().is_some_and(|p| p.0.ready()) { finished = false; over = true }
            else {
                if ring.is_empty() { track = None; sh.loaded.store(false, Relaxed); let _ = events.send(Event::Ended); }
                continue;
            }
        }
        if !over && ring.len() >= high { sh.buffering.store(false, Relaxed); continue }
        if !over && track.as_ref().is_some_and(|t| !t.fed()) { if ring.is_empty() { sh.buffering.store(true, Relaxed) } continue }
        // Time to start blending into the preloaded song?
        let cur_ms = cur_base + dec_frames * 1000 / fpms;
        if fade.is_none() && !over {
            if let Some((next, end_ms, fade_ms, _)) = preload.as_mut() {
                // The file's own length is exact; the catalogue's is rounded to whole seconds (a blend could start late).
                let end_ms = track.as_ref().and_then(|t| t.len_ms).unwrap_or(*end_ms);
                // Only once the next song is open (a stream may still be starting): then the blend begins.
                if *fade_ms > 0 && end_ms > *fade_ms && cur_ms + *fade_ms >= end_ms && next.fed() {
                    let (next, _, fade_ms, id) = preload.take().unwrap();
                    if let Ok(next) = next.take() {
                        timing(&format!("blend into {id}"));
                        coming = id;
                        // Close to the end already (the stream was slow to start): blend over what is left.
                        let left = end_ms.saturating_sub(cur_ms).clamp(500, fade_ms);
                        timing(&format!("blend starts ({left} ms)"));
                        fade = Some(Fade { next, len: left * fpms / 1000, done: 0, buf: VecDeque::new(), next_dec: 0, next_eof: false, quiet: 0, lead_in: true, attack: 0, dropped: 0 }); next_start_ms = 0;
                        marker = Some(pushed);
                    }
                }
            }
        }
        let t = track.as_mut().unwrap();
        let ended = over || match t.next(&mut scratch) {
            Ok(Some(pcm)) => {
                let pcm = t.resample(pcm, out_rate);
                dec_frames += (pcm.len() / 2) as u64;
                let out = match fade.as_mut() {
                    Some(f) => {
                        f.fill(pcm.len(), out_rate, &mut scratch);
                        next_start_ms = f.dropped * 1000 / fpms;
                        let mut out = Vec::with_capacity(pcm.len());
                        for fr in pcm.chunks(2) {
                            // Two streams mixed sample by sample. The old song leaves on an equal-power (cosine) curve over
                            // the whole blend; the new one arrives in the first half (sine), so a drum hit on its first
                            // beat is heard at (almost) full strength instead of being lost under a slow fade-in.
                            let k = (f.done as f32 / f.len.max(1) as f32).min(1.0);
                            // The new song comes in over ~0.2 s (sine): its first beat keeps its punch. The old one
                            // leaves on an equal-power curve, a little lower once the new one is fully in, so the
                            // overlap doesn't swell louder than either song.
                            let a = (f.attack as f32 / (out_rate as f32 * 0.2)).min(1.0);
                            let gb = (a * std::f32::consts::FRAC_PI_2).sin();
                            let ga = (k * std::f32::consts::FRAC_PI_2).cos() * (1.0 - 0.3 * a);
                            if !f.lead_in { f.attack += 1 }
                            let (nl, nr) = (f.buf.pop_front().unwrap_or(0.0), f.buf.pop_front().unwrap_or(0.0));
                            out.push(fr[0] * ga + nl * gb); out.push(fr[1] * ga + nr * gb);
                            // The old song already went quiet (a silent tail): finish the blend sooner.
                            let quiet = fr[0].abs().max(fr[1].abs()) < SILENCE;
                            f.quiet = if quiet { f.quiet + 1 } else { 0 };
                            f.done += if f.quiet > out_rate as u64 / 4 { 4 } else { 1 };
                        }
                        out
                    }
                    None => pcm,
                };
                pushed += (out.len() / 2) as u64;
                ring.push(&out);
                if first_sound && !out.is_empty() { first_sound = false; timing("first sound queued") }
                if ring.len() > out_rate as usize / 2 { sh.buffering.store(false, Relaxed) }
                fade.as_ref().map_or(false, |f| f.done >= f.len)
            }
            Ok(None) => true,
            Err(e) => {
                if fade.is_none() && preload.is_none() {
                    finished = true;
                    if ring.is_empty() { let _ = events.send(Event::Error(e.to_string())); track = None; }
                    continue;
                }
                true
            }
        };
        if !ended { continue }
        // The current song is over (or fully blended out): continue with the next one, if it is ready.
        if fade.is_none() {
            // Still opening (a slow stream): what is decoded plays out; then the window goes on to that song, says that it is loading,
            // and takes over this very stream (Cmd::Go).
            if preload.as_mut().is_some_and(|p| !p.0.ready()) { finished = true; continue }
            if let Some((next, _, _, id)) = preload.take() {
                if let Ok(next) = next.take() { coming = id; fade = Some(Fade { next, len: 0, done: 0, buf: VecDeque::new(), next_dec: 0, next_eof: false, quiet: 0, lead_in: false, attack: 0, dropped: 0 }); marker = Some(pushed); next_start_ms = 0 }
            }
        }
        match fade.take() {
            Some(f) => {
                let rest: Vec<f32> = f.buf.into_iter().collect();
                pushed += (rest.len() / 2) as u64;
                ring.push(&rest);
                sh.duration_ms.store(f.next.len_ms.unwrap_or(0), Relaxed);
                track = Some(f.next); cur_base = 0; dec_frames = f.next_dec; finished = f.next_eof && f.next_dec == 0;
            }
            None => finished = true,
        }
    }
}

/// Leaves normal levels untouched and bends peaks above −1 dBFS smoothly under full scale (no hard clipping when the
/// volume is boosted over 100 % or the equalizer lifts a band).
#[inline]
fn soft_clip(x: f32) -> f32 {
    const T: f32 = 0.89;
    let a = x.abs();
    if a <= T { x } else { x.signum() * (T + (1.0 - T) * ((a - T) / (1.0 - T)).tanh()) }
}

/// PM_TIMING=1: prints how long a start takes (request → source open → first sound queued), for diagnosing delays.
pub fn timing(what: &str) {
    static ON: once_cell::sync::Lazy<bool> = once_cell::sync::Lazy::new(|| std::env::var_os("PM_TIMING").is_some());
    static T0: once_cell::sync::Lazy<parking_lot::Mutex<std::time::Instant>> = once_cell::sync::Lazy::new(|| parking_lot::Mutex::new(std::time::Instant::now()));
    if !*ON { return }
    if what == "click" { *T0.lock() = std::time::Instant::now() }
    eprintln!("[timing] {:>6} ms  {what}", T0.lock().elapsed().as_millis());
}

/// A song that is open, or being opened on its own thread (opening a stream waits for the network). Dropped while it opens, it
/// stops its download.
enum Next { Ready(anyhow::Result<Track>), Opening(Receiver<anyhow::Result<Track>>, Halt) }
struct Halt { cancel: Option<Arc<AtomicBool>>, hurry: Option<Arc<AtomicBool>> }
impl Drop for Halt { fn drop(&mut self) { if let Some(c) = &self.cancel { c.store(true, Relaxed) } } }
impl Next {
    fn open(src: Source) -> Self {
        if let Source::File(_) = &src { return Next::Ready(open(src)) } // a file opens at once
        Self::aside(src, 0)
    }
    /// Opened, and taken to its place, on a thread of its own.
    fn aside(src: Source, start_ms: u64) -> Self {
        let cancel = Arc::new(AtomicBool::new(false));
        let c = cancel.clone();
        Self::on_thread(Halt { cancel: Some(cancel), hurry: None }, move || { let mut t = open_cancellable(src, c)?; if start_ms > 0 { t.seek(start_ms); } Ok(t) })
    }
    /// Another place in a song that has not all come yet: it may still have to come over the network, and the engine does not wait
    /// for that itself (nothing answered then: not "pause", not "next").
    fn moved(mut t: Track, ms: u64) -> Self {
        let hurry = t.net.as_ref().map(|n| n.hurry.clone());
        if let Some(h) = &hurry { h.store(false, Relaxed) }
        Self::on_thread(Halt { cancel: Some(t.cancel.clone()), hurry }, move || { t.seek(ms); Ok(t) })
    }
    fn on_thread(halt: Halt, f: impl FnOnce() -> anyhow::Result<Track> + Send + 'static) -> Self {
        let (tx, rx) = crossbeam_channel::bounded(1);
        let _ = std::thread::Builder::new().name("audio-open".into()).spawn(move || { let _ = tx.send(f()); });
        Next::Opening(rx, halt)
    }
    /// Done opening (successfully or not)?
    fn ready(&mut self) -> bool {
        if let Next::Opening(rx, halt) = self {
            match rx.try_recv() {
                // From here on the song itself stops its download when it is dropped.
                Ok(r) => { halt.cancel = None; *self = Next::Ready(r) }
                Err(crossbeam_channel::TryRecvError::Disconnected) => *self = Next::Ready(Err(anyhow::anyhow!("the song could not be opened"))),
                Err(_) => return false,
            }
        }
        true
    }
    /// Open, and enough of it here to blend into (or it will never be).
    fn fed(&mut self) -> bool { self.ready() && match self { Next::Ready(Ok(t)) => t.fed(), _ => true } }
    fn take(mut self) -> anyhow::Result<Track> { self.ready(); match self { Next::Ready(r) => r, Next::Opening(..) => Err(anyhow::anyhow!("still opening")) } }
}

/// Below this a sample counts as silence (about −50 dBFS).
const SILENCE: f32 = 0.003;

/// The song being blended in during a crossfade (decoded ahead into `buf`).
struct Fade { next: Track, len: u64, done: u64, buf: VecDeque<f32>, next_dec: u64, next_eof: bool,
    /// Frames in a row the old song has been silent.
    quiet: u64,
    /// Still dropping the new song's leading silence (only for a blend: a gapless join keeps every sample).
    lead_in: bool,
    /// Frames of the new song mixed in so far (its short fade-in).
    attack: u64,
    /// Frames of leading silence dropped from the new song: its clock starts that far in.
    dropped: u64 }
impl Fade {
    fn fill(&mut self, need: usize, out_rate: u32, scratch: &mut Vec<f32>) {
        while self.buf.len() < need && !self.next_eof {
            match self.next.next(scratch) {
                Ok(Some(p)) => {
                    let mut p = self.next.resample(p, out_rate);
                    self.next_dec += (p.len() / 2) as u64;
                    if self.lead_in {
                        // Skip up to 4 s of silence at the start, so the blend meets the music, not an empty intro.
                        let first = p.chunks(2).position(|f| f[0].abs().max(f[1].abs()) >= SILENCE);
                        match first {
                            Some(i) => { p.drain(..i * 2); self.dropped += i as u64; self.lead_in = false }
                            None => { self.dropped += (p.len() / 2) as u64; p.clear(); if self.next_dec > out_rate as u64 * 4 { self.lead_in = false } }
                        }
                    }
                    self.buf.extend(p)
                }
                _ => self.next_eof = true,
            }
        }
    }
}

/// Self-test helper: decode up to `seconds` of audio without playing it. Returns seconds decoded.
/// How loud a song is along its length, for its time line: `n` values 0–255, read from a file on this computer.
pub fn waveform(path: std::path::PathBuf, n: usize) -> anyhow::Result<Vec<u8>> {
    let mut t = open(Source::File(path))?;
    let win = (t.src_rate as usize / 25).max(1); // 40 ms
    let (mut scratch, mut loud) = (Vec::new(), Vec::<f32>::new());
    let (mut sum, mut count) = (0f32, 0usize);
    while let Some(p) = t.next(&mut scratch)? {
        for f in p.chunks_exact(2) {
            let m = (f[0] + f[1]) * 0.5;
            sum += m * m; count += 1;
            if count == win { loud.push((sum / win as f32).sqrt()); sum = 0.0; count = 0 }
        }
    }
    anyhow::ensure!(loud.len() >= n, "too short");
    Ok(outline(&loud, n))
}
/// A song on this computer as the speech model hears it: one channel, 16,000 samples a second (align.rs).
pub fn speech(path: &std::path::Path) -> anyhow::Result<Vec<f32>> {
    let mut t = open(Source::File(path.to_path_buf()))?;
    let (mut scratch, mut mono) = (Vec::new(), Vec::<f32>::new());
    while let Some(p) = t.next(&mut scratch)? { mono.extend(p.chunks_exact(2).map(|f| (f[0] + f[1]) * 0.5)) }
    Ok(lower(&mono, t.src_rate, crate::whisper::RATE as u32))
}
/// To a lower rate, everything the lower rate can't hold taken out first (windowed sinc, exact for whole ratios).
fn lower(x: &[f32], from: u32, to: u32) -> Vec<f32> {
    if from <= to { return x.to_vec() }
    let gcd = |mut a: u32, mut b: u32| { while b > 0 { (a, b) = (b, a % b) } a };
    let g = gcd(from, to);
    let (up, down) = ((to / g) as usize, (from / g) as usize);
    let ratio = from as f64 / to as f64;
    let half = (16.0 * ratio).ceil() as usize;
    // One row of weights for every place an output sample can have between two input samples.
    let table: Vec<f32> = (0..up).flat_map(|p| {
        let frac = p as f64 / up as f64;
        let row: Vec<f64> = (0..2 * half).map(|k| {
            let d = k as f64 - (half as f64 - 1.0) - frac;
            let (a, t) = (std::f64::consts::PI * d * 0.95 / ratio, d / half as f64);
            let win = if t.abs() >= 1.0 { 0.0 } else { 0.42 + 0.5 * (std::f64::consts::PI * t).cos() + 0.08 * (2.0 * std::f64::consts::PI * t).cos() };
            win * if a.abs() < 1e-9 { 1.0 } else { a.sin() / a }
        }).collect();
        let sum: f64 = row.iter().sum();
        row.into_iter().map(move |w| (w / sum) as f32)
    }).collect();
    (0..x.len() * up / down).map(|n| {
        let (i, p) = (n * down / up, n * down % up);
        let row = &table[p * 2 * half..(p + 1) * 2 * half];
        // Input sample i + k − half + 1 meets weight k.
        let (skip, start) = if i + 1 >= half { (0, i + 1 - half) } else { (half - 1 - i, 0) };
        row[skip..].iter().zip(&x[start..]).map(|(w, s)| w * s).sum()
    }).collect()
}

/// Loudness turned into an outline that shows the song's shape: today's records are loud from end to end, so what is
/// drawn is the difference from the song's own quiet and loud parts, never zero.
fn outline(loud: &[f32], n: usize) -> Vec<u8> {
    let parts: Vec<f32> = (0..n).map(|i| {
        let part = &loud[i * loud.len() / n..((i + 1) * loud.len() / n).max(i * loud.len() / n + 1)];
        let peak = part.iter().cloned().fold(0.0, f32::max);
        (part.iter().sum::<f32>() / part.len() as f32) * 0.6 + peak * 0.4
    }).collect();
    let mut sorted = parts.clone();
    sorted.sort_by(f32::total_cmp);
    let (low, high) = (sorted[n / 12] * 0.7, sorted[n - 1 - n / 40].max(1e-6));
    parts.iter().map(|v| { let k = ((v - low) / (high - low).max(1e-6)).clamp(0.0, 1.0); ((0.14 + 0.86 * k.powf(1.25)) * 255.0) as u8 }).collect()
}

pub fn decode_test(src: Source, seconds: f64) -> anyhow::Result<f64> {
    let mut t = open(src)?;
    let mut scratch = Vec::new();
    let mut frames = 0usize;
    while (frames as f64) < seconds * t.src_rate as f64 {
        match t.next(&mut scratch)? { Some(p) => frames += p.len() / 2, None => break }
    }
    Ok(frames as f64 / t.src_rate as f64)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn outline_shows_the_shape() {
        // A quiet start, a loud middle, silence at the end.
        let loud: Vec<f32> = (0..1000).map(|i| if i < 300 { 0.1 } else if i < 800 { 0.5 } else { 0.0 }).collect();
        let o = outline(&loud, 100);
        assert_eq!(o.len(), 100);
        assert!(o[50] > 240 && o[10] < 110 && o[10] > o[95], "{o:?}");
        assert!(o.iter().all(|v| *v >= 30), "every bar is seen");
        assert!(outline(&vec![0.0; 500], 100).iter().all(|v| *v >= 30));
    }
    /// PM_SONGS=<folder with songs>: a seek lands where it was asked to, near the end too.
    #[test]
    #[ignore]
    fn seeks_land_where_asked() {
        let mut bad = 0;
        for f in std::fs::read_dir(std::env::var("PM_SONGS").unwrap()).unwrap().flatten() {
            let mut t = match open(Source::File(f.path())) { Ok(t) => t, Err(e) => { println!("{:?}: {e:#}", f.file_name()); continue } };
            let len = t.len_ms.unwrap_or(0);
            let mut scratch = vec![];
            for to in [30_000, len / 2, len.saturating_sub(20_000), len.saturating_sub(7_000), len.saturating_sub(2_000), 1000] {
                let at = t.seek(to);
                let left = { let mut n = 0u64; if to + 21_000 > len { while let Ok(Some(p)) = t.next(&mut scratch) { n += p.len() as u64 / 2 } } n * 1000 / t.src_rate as u64 };
                let ok = at.abs_diff(to) < 1500 && (to + 21_000 <= len || (at + left).abs_diff(len) < 1500);
                if !ok { bad += 1; println!("{:?} len {len}: asked {to}, landed {at}, {left} ms left after it", f.file_name()) }
            }
        }
        assert_eq!(bad, 0);
    }
    /// The same while the song is still arriving: `rate` bytes a second.
    #[test]
    #[ignore]
    fn seeks_while_it_downloads() {
        let mut bad = 0;
        let mut files: Vec<_> = std::fs::read_dir(std::env::var("PM_SONGS").unwrap()).unwrap().flatten().map(|f| f.path()).collect();
        files.sort_by_key(|f| std::cmp::Reverse(f.metadata().unwrap().len()));
        for f in files.into_iter().take(6) {
            for part in [2, 8] {
                let data = std::fs::read(&f).unwrap();
                let size = data.len() as u64;
                let buf = Arc::new((Mutex::new(Buf { data: vec![], done: false, failed: None }), Condvar::new()));
                let b = buf.clone();
                std::thread::spawn(move || { for c in data.chunks(64 * 1024) { std::thread::sleep(Duration::from_millis(20)); b.0.lock().data.extend_from_slice(c); b.1.notify_all(); } b.0.lock().done = true; b.1.notify_all(); });
                let src = RemoteSource { buf: buf.clone(), size, pos: Default::default(), cancel: Default::default(), hurry: Default::default() };
                let mut hint = Hint::new(); hint.with_extension("webm");
                let mut t = track_of(Box::new(src), hint, Arc::new(AtomicBool::new(false)), None).unwrap();
                while (buf.0.lock().data.len() as u64) < size / part { std::thread::sleep(Duration::from_millis(5)) }
                let len = t.len_ms.unwrap_or(0);
                let (to, t0) = (len.saturating_sub(7000), std::time::Instant::now());
                let at = t.seek(to);
                let ok = at.abs_diff(to) < 1500;
                if !ok { bad += 1 }
                println!("{:?} 1/{part} here: asked {to}, landed {at} after {:.1} s{}", f.file_name().unwrap(), t0.elapsed().as_secs_f32(), if ok { "" } else { "   WRONG" });
            }
        }
        assert_eq!(bad, 0);
    }
    #[test]
    fn lowering_keeps_speech_and_drops_the_rest() {
        for from in [44_100u32, 48_000] {
            let tone = |hz: f32| (0..from as usize).map(|i| (std::f32::consts::TAU * hz * i as f32 / from as f32).sin()).collect::<Vec<_>>();
            let loud = |x: &[f32]| (x[2000..14_000].iter().map(|v| v * v).sum::<f32>() / 12_000.0).sqrt();
            let low = lower(&tone(1000.0), from, 16_000);
            assert_eq!(low.len(), 16_000);
            assert!((loud(&low) - 0.7071).abs() < 0.01, "{from}: {}", loud(&low));
            // The same moment stays the same moment.
            assert!((low[8004] - (std::f32::consts::TAU * 1000.0 * 8004.0 / 16_000.0).sin()).abs() < 0.02, "{from}");
            assert!(loud(&lower(&tone(11_000.0), from, 16_000)) < 0.003, "{from}: folded back");
        }
    }
    #[test]
    fn sinc_resampler_is_clean() {
        // A 10 kHz tone at 44.1 kHz → 48 kHz, fed in uneven chunks: the right pitch and level, almost no error.
        let (src, out, f) = (44_100u32, 48_000u32, 10_000.0f64);
        let input: Vec<f32> = (0..44_100).flat_map(|n| { let v = (2.0 * std::f64::consts::PI * f * n as f64 / src as f64).sin() as f32 * 0.5; [v, -v] }).collect();
        let mut rs = Sinc::new(src, out);
        let mut got = Vec::new();
        let mut at = 0;
        for size in [960usize, 7, 1024, 2, 4096].iter().cycle() { if at >= input.len() { break } let end = (at + size * 2).min(input.len()); got.extend(rs.run(&input[at..end])); at = end; }
        assert!((got.len() as i64 / 2 - 48_000).abs() < 40, "{} frames", got.len() / 2);
        // Compare with the ideal tone well inside the signal (the filter's start-up is skipped).
        let mut err = 0.0f64; let mut sig = 0.0f64;
        for m in 2_000..46_000 {
            let ideal = (2.0 * std::f64::consts::PI * f * m as f64 / out as f64).sin() * 0.5;
            err += (got[m * 2] as f64 - ideal).powi(2); sig += ideal * ideal;
            assert!((got[m * 2] + got[m * 2 + 1]).abs() < 1e-6);
        }
        let snr = 10.0 * (sig / err).log10();
        assert!(snr > 60.0, "SNR {snr:.1} dB");
    }
    #[test]
    fn ring_keeps_order_and_clears() {
        let r = SampleRing::new(8);
        r.push(&[1.0, 2.0, 3.0, 4.0]);
        assert_eq!(r.len(), 4);
        assert_eq!((r.get(0), r.get(3)), (1.0, 4.0));
        r.tail.store(2, Relaxed); // the callback played one frame
        r.push(&[5.0, 6.0, 7.0, 8.0, 9.0, 10.0]); // wraps around
        assert_eq!(r.len(), 8);
        assert_eq!((r.get(8), r.get(9)), (9.0, 10.0));
        r.clear();
        assert!(r.is_empty());
        r.tail.store(10, Relaxed);
        r.push(&[11.0, 12.0]);
        assert_eq!((r.len(), r.get(10)), (2, 11.0));
    }
    #[test]
    fn soft_clip_keeps_normal_levels_and_caps_peaks() {
        assert_eq!(soft_clip(0.5), 0.5);
        assert_eq!(soft_clip(-0.8), -0.8);
        assert!(soft_clip(2.25) <= 1.0 && soft_clip(2.25) > 0.95 && soft_clip(0.95) < 0.95 && soft_clip(0.95) > 0.9);
        assert!(soft_clip(-3.0) >= -1.0);
    }
    #[test]
    fn eq_flat_is_off_and_boost_is_stable() {
        let mut eq = Eq::default();
        eq.set(Some([0.0; 10]), 48_000.0);
        assert_eq!(eq.process(0.5, -0.25), (0.5, -0.25));
        eq.set(Some([12.0, 12.0, 6.0, 0.0, -6.0, 0.0, 3.0, 6.0, 12.0, 12.0]), 48_000.0);
        let mut peak = 0f32;
        for n in 0..48_000 { let x = (n as f32 * 0.05).sin() * 0.9; let (l, r) = eq.process(x, x); assert!(l.is_finite() && r.is_finite()); peak = peak.max(l.abs()); }
        assert!(peak < 4.0, "peak {peak}");
    }
}

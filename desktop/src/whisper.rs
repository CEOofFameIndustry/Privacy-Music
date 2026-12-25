//! A small Whisper (OpenAI's speech model, the "tiny" and the "base" one, MIT), just enough of it to hear WHEN known words are sung.
//! The sound goes through the encoder and the known words through the decoder; where the decoder looks while it says a
//! word is where that word is. Nothing is written down and nothing leaves the computer. Plain processor code: the only
//! thing it needs is a matrix product. The model file is whisper.cpp's ("ggml"). What is done with the answer: align.rs.
use anyhow::{bail, ensure, Context, Result};
use std::collections::HashMap;

/// Sound samples a second the model listens to, samples between two columns of its picture of the sound, and columns a second
/// of what the decoder looks at (two of the former make one).
pub const RATE: usize = 16_000;
const HOP: usize = 160;
const FFT: usize = 400;
/// The model always listens to half a minute at a time.
pub const WINDOW: usize = 30;
pub const LOOKS: usize = 50;

const EOT: u32 = 50_257;
const SOT: u32 = 50_258;
const TRANSCRIBE: u32 = 50_359;
const NO_TIMES: u32 = 50_363;
pub const LANGS: [&str; 99] = ["en", "zh", "de", "es", "ru", "ko", "fr", "ja", "pt", "tr", "pl", "ca", "nl", "ar", "sv", "it", "id", "hi", "fi", "vi", "he", "uk", "el", "ms", "cs", "ro",
    "da", "hu", "ta", "no", "th", "ur", "hr", "bg", "lt", "la", "mi", "ml", "cy", "sk", "te", "fa", "lv", "bn", "sr", "az", "sl", "kn", "et", "mk", "br", "eu", "is", "hy", "ne", "mn", "bs",
    "kk", "sq", "sw", "gl", "mr", "pa", "si", "km", "sn", "yo", "so", "af", "oc", "ka", "be", "tg", "sd", "gu", "am", "yi", "lo", "uz", "fo", "ht", "ps", "tk", "nn", "mt", "sa", "lb", "my",
    "bo", "tl", "mg", "as", "tt", "haw", "ln", "ha", "ba", "jw", "su"];

/// Rows of equal length, one after another.
#[derive(Clone, Default)]
pub struct Mat { pub rows: usize, pub cols: usize, pub v: Vec<f32> }
impl Mat {
    fn new(rows: usize, cols: usize) -> Self { Mat { rows, cols, v: vec![0.0; rows * cols] } }
    pub fn row(&self, r: usize) -> &[f32] { &self.v[r * self.cols..(r + 1) * self.cols] }
}

/// e^x, close enough (1 in 50,000) and in a form the compiler turns into vector code.
#[inline(always)]
fn exp(x: f32) -> f32 {
    let t = x.clamp(-87.0, 87.0) * std::f32::consts::LOG2_E;
    // SAFETY: |t| < 126, always inside an i32.
    let i = unsafe { t.to_int_unchecked::<i32>() };
    let z = (t - i as f32) * std::f32::consts::LN_2;
    let p = 1.0 + z * (1.0 + z * (0.5 + z * (1.0 / 6.0 + z * (1.0 / 24.0 + z * (1.0 / 120.0 + z * (1.0 / 720.0))))));
    p * f32::from_bits(((i + 127) << 23) as u32)
}
/// The model's bend: x · Φ(x), in the usual shape with tanh.
fn gelu(v: &mut [f32]) { for x in v { let y = 0.797_884_6 * (*x + 0.044_715 * *x * *x * *x); *x /= 1.0 + exp(-2.0 * y) } }
fn softmax(row: &mut [f32]) {
    let max = row.iter().copied().fold(f32::NEG_INFINITY, f32::max);
    let mut sum = 0.0;
    for x in row.iter_mut() { *x = exp(*x - max); sum += *x }
    let k = 1.0 / sum;
    for x in row { *x *= k }
}

/// c = a · b. `a` is m rows of k (its rows `ra` apart), `b` is k rows of n with the given steps between rows and columns.
#[allow(clippy::too_many_arguments)]
fn mul(m: usize, k: usize, n: usize, a: &[f32], ra: usize, b: &[f32], rb: usize, cb: usize, c: &mut [f32], rc: usize) {
    if m == 0 || n == 0 { return }
    assert!(a.len() >= (m - 1) * ra + k && b.len() > (k - 1) * rb + (n - 1) * cb && c.len() >= (m - 1) * rc + n);
    // SAFETY: the sizes are checked above.
    unsafe { matrixmultiply::sgemm(m, k, n, 1.0, a.as_ptr(), ra as isize, 1, b.as_ptr(), rb as isize, cb as isize, 0.0, c.as_mut_ptr(), rc as isize, 1) }
}

/// Half of the processor at most: music plays meanwhile, and the window has to stay smooth.
fn hands() -> usize { (std::thread::available_parallelism().map_or(2, |n| n.get()) / 2).clamp(1, 6) }
/// `out` cut into rows of `w`, a share for each hand; `f(first row, its rows)`.
fn share(out: &mut [f32], w: usize, f: impl Fn(usize, &mut [f32]) + Sync) {
    let rows = out.len() / w.max(1);
    let part = rows.div_ceil(hands()).max(1);
    if rows <= part { return f(0, out) }
    std::thread::scope(|s| for (i, piece) in out.chunks_mut(part * w).enumerate() { let f = &f; s.spawn(move || f(i * part, piece)); });
}

#[derive(Debug)]
struct Shape { state: usize, heads: usize, layers: usize }

pub struct Model {
    audio: Shape, text: Shape, mels: usize, filters: Mat,
    pieces: HashMap<Vec<u8>, u32>, longest: usize,
    w: HashMap<String, Mat>,
}

/// What the decoder looked at while it said the words: for each piece a row over the columns of the sound, for every head
/// that follows the sound; and how sure it was of each piece.
pub struct Look { pub heads: Vec<Mat>, pub sure: Vec<f32> }

struct Read<'a>(&'a [u8]);
impl<'a> Read<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8]> { ensure!(self.0.len() >= n, "the model file is cut short"); let (a, b) = self.0.split_at(n); self.0 = b; Ok(a) }
    fn int(&mut self) -> Result<usize> { let v = i32::from_le_bytes(self.take(4)?.try_into()?); ensure!((0..100_000_000).contains(&v), "not a model file"); Ok(v as usize) }
}
fn f16(b: &[u8]) -> f32 {
    let h = u16::from_le_bytes([b[0], b[1]]) as u32;
    let (s, e, m) = ((h & 0x8000) << 16, h >> 10 & 31, h & 1023);
    match e { 0 => f32::from_bits(s) + if s == 0 { 1.0 } else { -1.0 } * m as f32 * 2f32.powi(-24), 31 => f32::NAN, _ => f32::from_bits(s | (e + 112) << 23 | m << 13) }
}
/// The numbers of a tensor: plain, half-width, or packed into 5 or 8 bits (blocks of 32 with their own scale).
fn unpack(kind: usize, b: &[u8], n: usize) -> Vec<f32> {
    let mut v = Vec::with_capacity(n);
    match kind {
        0 => v.extend(b.chunks_exact(4).map(|c| f32::from_le_bytes([c[0], c[1], c[2], c[3]]))),
        1 => v.extend(b.chunks_exact(2).map(f16)),
        7 => for c in b.chunks_exact(24) {
            let (d, m, high) = (f16(c), f16(&c[2..]), u32::from_le_bytes([c[4], c[5], c[6], c[7]]));
            for i in 0..32 { let q = c[8 + i % 16] >> (i / 16 * 4) & 15; v.push((q as u32 | (high >> i & 1) << 4) as f32 * d + m) }
        },
        _ => for c in b.chunks_exact(34) { let d = f16(c); v.extend(c[2..].iter().map(|q| *q as i8 as f32 * d)) },
    }
    v
}

impl Model {
    pub fn load(file: &std::path::Path) -> Result<Self> { Self::parse(&std::fs::read(file)?) }
    pub fn parse(bytes: &[u8]) -> Result<Self> {
        let mut r = Read(bytes);
        ensure!(r.take(4)? == b"lmgg", "not a model file");
        let mut h = [0usize; 11];
        for x in &mut h { *x = r.int()? }
        let [_, _, a_state, a_heads, a_layers, _, t_state, t_heads, t_layers, mels, _] = h;
        ensure!((1..=1280).contains(&a_state) && a_heads > 0 && t_heads > 0 && a_state % a_heads == 0 && t_state % t_heads == 0, "not a model file");
        let (fm, fb) = (r.int()?, r.int()?);
        ensure!(fm == mels && fb == FFT / 2 + 1, "a model of another kind");
        let filters = Mat { rows: fm, cols: fb, v: unpack(0, r.take(fm * fb * 4)?, fm * fb) };
        let mut pieces = HashMap::new();
        for id in 0..r.int()? { let n = r.int()?; let word = r.take(n)?.to_vec(); if (id as u32) < EOT { pieces.entry(word).or_insert(id as u32); } }
        let mut w = HashMap::new();
        while !r.0.is_empty() {
            let (dims, len, kind) = (r.int()?, r.int()?, r.int()?);
            ensure!((1..=4).contains(&dims), "not a model file");
            let mut ne = [1usize; 4];
            for x in ne.iter_mut().take(dims) { *x = r.int()? }
            let name = String::from_utf8(r.take(len)?.to_vec())?;
            let n: usize = ne.iter().product();
            let size = match kind { 0 => n * 4, 1 => n * 2, 7 => n / 32 * 24, 8 => n / 32 * 34, k => bail!("numbers of an unknown kind ({k})") };
            let v = unpack(kind, r.take(size)?, n);
            // The first size is the one that lies together; the kernels of the first layers keep theirs in one row.
            let cols = if dims >= 3 { ne[0] * ne[1] } else { ne[0] };
            w.insert(name, Mat { rows: n / cols, cols, v });
        }
        let longest = pieces.keys().map(Vec::len).max().context("no words in the model")?;
        Ok(Model { audio: Shape { state: a_state, heads: a_heads, layers: a_layers }, text: Shape { state: t_state, heads: t_heads, layers: t_layers }, mels, filters, pieces, longest, w })
    }
    fn at(&self, name: &str) -> Result<&Mat> { self.w.get(name).with_context(|| format!("{name} is missing in the model")) }

    /// The word in the model's own pieces (always the longest that fits next).
    pub fn pieces(&self, word: &str) -> Vec<u32> {
        let (b, mut i, mut out) = (word.as_bytes(), 0, vec![]);
        while i < b.len() {
            match (i + 1..=b.len().min(i + self.longest)).rev().find_map(|j| self.pieces.get(&b[i..j]).map(|id| (j, *id))) { Some((j, id)) => { out.push(id); i = j } None => i += 1 }
        }
        out
    }

    /// The picture of the sound the model was taught on: loudness (as a logarithm) by pitch, a row every hundredth of a second.
    pub fn picture(&self, x: &[f32]) -> Mat {
        let bins = FFT / 2 + 1;
        let tau = std::f32::consts::TAU;
        let window: Vec<f32> = (0..FFT).map(|i| 0.5 - 0.5 * (tau * i as f32 / FFT as f32).cos()).collect();
        // A Fourier transform as one matrix (cosines, then sines): with frames this short nothing cleverer is needed.
        let mut turn = vec![0f32; FFT * bins * 2];
        for t in 0..FFT { for f in 0..bins { let (s, c) = (std::f64::consts::TAU * ((t * f) % FFT) as f64 / FFT as f64).sin_cos(); turn[t * bins * 2 + f] = c as f32 * window[t]; turn[t * bins * 2 + bins + f] = s as f32 * window[t] } }
        let n = x.len() / HOP;
        let sample = |i: isize| { let l = x.len() as isize; let i = if i < 0 { -i } else if i >= l { 2 * l - 2 - i } else { i }; x.get(i as usize).copied().unwrap_or(0.0) };
        let mut out = Mat::new(n, self.mels);
        share(&mut out.v, self.mels, |first, part| {
            for (block, rows) in part.chunks_mut(256 * self.mels).enumerate() {
                let (at, m) = (first + block * 256, rows.len() / self.mels);
                let mut frames = vec![0f32; m * FFT];
                for i in 0..m { for (j, s) in frames[i * FFT..(i + 1) * FFT].iter_mut().enumerate() { *s = sample(((at + i) * HOP + j) as isize - FFT as isize / 2) } }
                let mut spec = vec![0f32; m * bins * 2];
                mul(m, FFT, bins * 2, &frames, FFT, &turn, bins * 2, 1, &mut spec, bins * 2);
                let mut power = vec![0f32; m * bins];
                for i in 0..m { for f in 0..bins { let (c, s) = (spec[i * bins * 2 + f], spec[i * bins * 2 + bins + f]); power[i * bins + f] = c * c + s * s } }
                mul(m, bins, self.mels, &power, bins, &self.filters.v, 1, bins, rows, self.mels);
                for v in rows { *v = v.max(1e-10).log10() }
            }
        });
        out
    }

    /// y = x·W + b
    fn lin(&self, x: &Mat, name: &str) -> Result<Mat> {
        let w = self.at(&format!("{name}.weight"))?;
        ensure!(w.cols == x.cols, "{name}: {} and {}", w.cols, x.cols);
        let mut y = Mat::new(x.rows, w.rows);
        let bias = self.w.get(&format!("{name}.bias"));
        share(&mut y.v, w.rows, |r, out| {
            mul(out.len() / w.rows, x.cols, w.rows, &x.v[r * x.cols..], x.cols, &w.v, 1, w.cols, out, w.rows);
            if let Some(b) = bias { for row in out.chunks_exact_mut(w.rows) { for (y, b) in row.iter_mut().zip(&b.v) { *y += b } } }
        });
        Ok(y)
    }
    fn norm(&self, x: &Mat, name: &str) -> Result<Mat> {
        let (w, b) = (self.at(&format!("{name}.weight"))?, self.at(&format!("{name}.bias"))?);
        let mut y = x.clone();
        for row in y.v.chunks_exact_mut(x.cols) {
            let n = row.len() as f32;
            let mean = row.iter().sum::<f32>() / n;
            let k = 1.0 / (row.iter().map(|v| (v - mean) * (v - mean)).sum::<f32>() / n + 1e-5).sqrt();
            for ((v, w), b) in row.iter_mut().zip(&w.v).zip(&b.v) { *v = (*v - mean) * k * w + b }
        }
        Ok(y)
    }
    /// Attention of `x` over `k`/`v`. `keep`: the heads whose looks are wanted (before they are made to add up to one).
    fn attend(&self, x: &Mat, k: &Mat, v: &Mat, name: &str, heads: usize, causal: bool, keep: &[usize]) -> Result<(Mat, Vec<Mat>)> {
        let q = self.lin(x, &format!("{name}.query"))?;
        let (n, m, d) = (x.rows, k.rows, x.cols);
        let dh = d / heads;
        let scale = 1.0 / (dh as f32).sqrt();
        // Each head by itself, then side by side.
        let one = |h: usize| {
            let mut look = Mat::new(n, m);
            mul(n, dh, m, &q.v[h * dh..], d, &k.v[h * dh..], 1, d, &mut look.v, m);
            for s in &mut look.v { *s *= scale }
            let kept = keep.contains(&h).then(|| look.clone());
            for (r, row) in look.v.chunks_exact_mut(m).enumerate() { if causal { row[r + 1..].fill(f32::NEG_INFINITY); let (a, b) = row.split_at_mut(r + 1); softmax(a); b.fill(0.0) } else { softmax(row) } }
            let mut out = vec![0f32; n * dh];
            mul(n, m, dh, &look.v, m, &v.v[h * dh..], d, 1, &mut out, dh);
            (h, out, kept)
        };
        let mut parts: Vec<(usize, Vec<f32>, Option<Mat>)> = vec![];
        let per = heads.div_ceil(hands());
        std::thread::scope(|s| {
            let jobs: Vec<_> = (0..heads).step_by(per).map(|a| { let one = &one; s.spawn(move || (a..(a + per).min(heads)).map(one).collect::<Vec<_>>()) }).collect();
            for j in jobs { parts.extend(j.join().unwrap_or_default()) }
        });
        ensure!(parts.len() == heads, "a head was lost");
        let mut all = Mat::new(n, d);
        let mut looks = vec![];
        for (h, out, kept) in parts {
            for r in 0..n { all.v[r * d + h * dh..r * d + (h + 1) * dh].copy_from_slice(&out[r * dh..(r + 1) * dh]) }
            looks.extend(kept);
        }
        Ok((self.lin(&all, &format!("{name}.out"))?, looks))
    }
    fn block_end(&self, x: &mut Mat, name: &str) -> Result<()> {
        let mut y = self.lin(&self.norm(x, &format!("{name}.mlp_ln"))?, &format!("{name}.mlp.0"))?;
        gelu(&mut y.v);
        add(x, &self.lin(&y, &format!("{name}.mlp.2"))?);
        Ok(())
    }
    /// One of the two first layers: three neighbouring columns at once.
    fn kernel(&self, x: &Mat, name: &str, step: usize) -> Result<Mat> {
        let mut near = Mat::new(x.rows.div_ceil(step), x.cols * 3);
        for r in 0..near.rows {
            let at = r * step;
            for (j, t) in [at.wrapping_sub(1), at, at + 1].into_iter().enumerate() { if t < x.rows { for c in 0..x.cols { near.v[r * x.cols * 3 + c * 3 + j] = x.v[t * x.cols + c] } } }
        }
        let mut y = self.lin(&near, name)?;
        gelu(&mut y.v);
        Ok(y)
    }

    /// Half a minute of sound (its picture, rows from `from`), listened to.
    pub fn hear(&self, picture: &Mat, from: usize) -> Result<Heard> {
        let n = WINDOW * RATE / HOP;
        let mut seg = Mat { rows: n, cols: self.mels, v: vec![-10.0; n * self.mels] };
        let have = picture.rows.saturating_sub(from).min(n);
        seg.v[..have * self.mels].copy_from_slice(&picture.v[from * self.mels..(from + have) * self.mels]);
        let max = seg.v.iter().copied().fold(f32::NEG_INFINITY, f32::max);
        for v in &mut seg.v { *v = (v.max(max - 8.0) + 4.0) / 4.0 }
        let mut x = self.kernel(&self.kernel(&seg, "encoder.conv1", 1)?, "encoder.conv2", 2)?;
        for (v, p) in x.v.iter_mut().zip(&self.at("encoder.positional_embedding")?.v) { *v += p }
        for i in 0..self.audio.layers {
            let b = format!("encoder.blocks.{i}");
            let y = self.norm(&x, &format!("{b}.attn_ln"))?;
            let (k, v) = (self.lin(&y, &format!("{b}.attn.key"))?, self.lin(&y, &format!("{b}.attn.value"))?);
            add(&mut x, &self.attend(&y, &k, &v, &format!("{b}.attn"), self.audio.heads, false, &[])?.0);
            self.block_end(&mut x, &b)?;
        }
        let x = self.norm(&x, "encoder.ln_post")?;
        let side = |what: &str| (0..self.text.layers).map(|i| self.lin(&x, &format!("decoder.blocks.{i}.cross_attn.{what}"))).collect::<Result<Vec<_>>>();
        Ok(Heard { keys: side("key")?, values: side("value")?, columns: have / 2 })
    }

    /// Says `ids` over the heard sound. Returns the last state of every piece, and the looks of the heads that follow the sound.
    fn say(&self, heard: &Heard, ids: &[u32]) -> Result<(Mat, Vec<Mat>)> {
        let (embed, place) = (self.at("decoder.token_embedding.weight")?, self.at("decoder.positional_embedding")?);
        ensure!(ids.len() <= place.rows, "too many words at once");
        let mut x = Mat::new(ids.len(), self.text.state);
        for (r, id) in ids.iter().enumerate() { for ((v, e), p) in x.v[r * embed.cols..(r + 1) * embed.cols].iter_mut().zip(embed.row(*id as usize)).zip(place.row(r)) { *v = e + p } }
        // The heads whose look moves along with the sound (OpenAI's own lists for the tiny and the base model): layer, head.
        let follow: &[(usize, usize)] = if self.text.layers == 4 { &[(2, 2), (3, 0), (3, 2), (3, 3), (3, 4), (3, 5)] } else { &[(3, 1), (4, 2), (4, 3), (4, 7), (5, 1), (5, 2), (5, 4), (5, 6)] };
        let mut looks = vec![];
        for i in 0..self.text.layers {
            let b = format!("decoder.blocks.{i}");
            let y = self.norm(&x, &format!("{b}.attn_ln"))?;
            let (k, v) = (self.lin(&y, &format!("{b}.attn.key"))?, self.lin(&y, &format!("{b}.attn.value"))?);
            add(&mut x, &self.attend(&y, &k, &v, &format!("{b}.attn"), self.text.heads, true, &[])?.0);
            let y = self.norm(&x, &format!("{b}.cross_attn_ln"))?;
            let keep: Vec<usize> = follow.iter().filter(|f| f.0 == i).map(|f| f.1).collect();
            let (y, l) = self.attend(&y, &heard.keys[i], &heard.values[i], &format!("{b}.cross_attn"), self.text.heads, false, &keep)?;
            add(&mut x, &y);
            looks.extend(l);
            self.block_end(&mut x, &b)?;
        }
        Ok((self.norm(&x, "decoder.ln")?, looks))
    }
    /// For every row of `x` the model's opinion on every piece it knows.
    fn opinion(&self, x: &Mat, rows: std::ops::Range<usize>) -> Result<Mat> {
        let embed = self.at("decoder.token_embedding.weight")?;
        let mut y = Mat::new(rows.len(), embed.rows);
        share(&mut y.v, embed.rows, |r, out| mul(out.len() / embed.rows, x.cols, embed.rows, &x.v[(rows.start + r) * x.cols..], x.cols, &embed.v, 1, embed.cols, out, embed.rows));
        Ok(y)
    }

    /// Which language is sung (its number in LANGS).
    pub fn language(&self, heard: &Heard) -> Result<usize> {
        let o = self.opinion(&self.say(heard, &[SOT])?.0, 0..1)?;
        Ok((0..LANGS.len()).max_by(|a, b| o.v[SOT as usize + 1 + a].total_cmp(&o.v[SOT as usize + 1 + b])).unwrap_or(0))
    }
    /// Where the model looks while it says the known `words` (pieces). Row r of every head belongs to piece r, one more
    /// row to the end of the text.
    pub fn look(&self, heard: &Heard, language: usize, words: &[u32]) -> Result<Look> {
        let mut ids = vec![SOT, SOT + 1 + language as u32, TRANSCRIBE, NO_TIMES];
        ids.extend(words);
        ids.push(EOT);
        let (x, looks) = self.say(heard, &ids)?;
        // A piece is said by the row before it: that is where its look is.
        let heads = looks.into_iter().map(|l| Mat { rows: words.len() + 1, cols: heard.columns.max(1), v: (3..words.len() + 4).flat_map(|r| l.row(r)[..heard.columns.max(1)].iter().copied()).collect() }).collect();
        // A few at a time: the opinions on all 52,000 pieces it knows take room.
        let mut sure = Vec::with_capacity(words.len());
        for (at, some) in words.chunks(48).enumerate().map(|(i, c)| (3 + i * 48, c)) {
            let mut o = self.opinion(&x, at..at + some.len())?;
            sure.extend(o.v.chunks_exact_mut(o.cols).zip(some).map(|(row, id)| { softmax(row); row[*id as usize] }));
        }
        Ok(Look { heads, sure })
    }
}

pub struct Heard { keys: Vec<Mat>, values: Vec<Mat>, columns: usize }
fn add(x: &mut Mat, y: &Mat) { for (a, b) in x.v.iter_mut().zip(&y.v) { *a += b } }

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_quick_exponent_is_close() {
        for i in -870..870 { let x = i as f32 / 10.0; assert!((exp(x) / x.exp() - 1.0).abs() < 4e-5, "{x}") }
        let mut v = [-3.0, -0.5, 0.0, 0.5, 3.0];
        gelu(&mut v);
        for (a, b) in v.iter().zip([-0.0036, -0.1543, 0.0, 0.3457, 2.9964]) { assert!((a - b).abs() < 1e-3, "{a} {b}") }
    }
    #[test]
    fn products_are_right() {
        // 2×3 · 3×2, the second one given as its rows lying across.
        let (a, bt) = ([1.0, 2.0, 3.0, 4.0, 5.0, 6.0], [7.0, 9.0, 11.0, 8.0, 10.0, 12.0]);
        let mut c = [0.0; 4];
        mul(2, 3, 2, &a, 3, &bt, 1, 3, &mut c, 2);
        assert_eq!(c, [58.0, 64.0, 139.0, 154.0]);
    }
    #[test]
    fn packed_numbers() {
        assert_eq!([f16(&[0x00, 0x3c]), f16(&[0x00, 0xc0]), f16(&[0x00, 0x38]), f16(&[0, 0])], [1.0, -2.0, 0.5, 0.0]);
        // One block of five-bit numbers: scale 0.5, lowest −1; number 0 is 3, number 17 is 16 + 2.
        let mut b = vec![0x00, 0x38, 0x00, 0xbc];
        b.extend((1u32 << 17).to_le_bytes());
        b.extend([3u8, 2 << 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
        let v = unpack(7, &b, 32);
        assert_eq!((v.len(), v[0], v[1], v[17]), (32, 0.5, -1.0, 8.0));
    }
    #[test]
    fn a_broken_file_is_refused() {
        assert!(Model::parse(b"").is_err());
        assert!(Model::parse(&[b"lmgg".as_slice(), &[0xff; 80]].concat()).is_err());
        assert!(Model::parse(&[b"lmgg".as_slice(), &[1, 0, 0, 0].repeat(12)].concat()).is_err());
    }
}

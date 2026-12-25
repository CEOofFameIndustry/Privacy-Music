//! Devices nearby: an end-to-end encrypted link between this computer and the user's own phone, only over the
//! local network (never through any server). Off by default.
//!
//! * Discovery: this computer broadcasts a small UDP beacon. It names no one: for each paired phone it carries an
//!   8-byte tag (HMAC of a fresh nonce under a key only that phone shares), so strangers on the network learn nothing
//!   linkable. Only while "add a phone" is open does it also show this computer's name.
//! * Pairing: P-256 keys on both sides; the phone commits to its hello before seeing ours, then both screens show a
//!   6-digit code derived from the whole exchange. The user checks they match (stops a man in the middle).
//! * Every session: fresh ephemeral ECDH + the paired static ECDH → HKDF-SHA256 → two AES-256-GCM keys (forward
//!   secrecy; only the paired phone can derive them). Same primitives as the phone (Link.kt), no extra libraries there.
//!
//! What travels: what is playing (to show and control it), the queue on hand-off, and — if turned on — likes,
//! playlists and saved albums/artists for library sync. Nothing else.
use crate::model::{Item, Ref, Song};
use aes_gcm::{aead::{Aead, KeyInit}, Aes256Gcm, Nonce};
use anyhow::{anyhow, bail, Result};
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use hmac::{Hmac, Mac};
use once_cell::sync::Lazy;
use p256::{ecdh::EphemeralSecret, PublicKey, SecretKey};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::net::Ipv4Addr;
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{mpsc, oneshot, watch};

pub const TCP_PORT: u16 = 47719;
pub const UDP_PORT: u16 = 47720;
/// The phone asks "who is here?" on this port (needed where the router drops broadcasts from the computer, or while
/// the phone's Wi‑Fi filters them): the answer is the same beacon, sent straight back to the phone.
pub const PROBE_PORT: u16 = 47721;
const PROBE: &[u8] = b"PMPROBE1";
/// A phone that can't get in says "call me" to where a beacon came from, with the port it waits on. Windows' firewall lets
/// nobody in until its user allows it (often nobody ever does), but a call that goes out is free, and so is the answer to a
/// packet that was sent to everybody. The rest is the same as if the phone had called.
const CALL: &[u8] = b"PMCALL1:";
fn call_port(msg: &[u8]) -> Option<u16> { std::str::from_utf8(msg.strip_prefix(CALL)?).ok()?.parse().ok().filter(|p| *p >= 1024) }
const MAX_FRAME: usize = 32 << 20;
const PROTO: &[u8] = b"PMLINK1";

// ---------- identity and paired devices (data_dir/link.json, private to this user) ----------
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Peer { pub id: String, pub name: String, #[serde(default)] pub kind: String, spk: String, #[serde(default)] pub paired_at: i64 }

#[derive(Serialize, Deserialize, Clone)]
struct Identity { id: String, sk: String, #[serde(default)] peers: Vec<Peer> }

fn ident_file() -> std::path::PathBuf { crate::settings::data_dir().join("link.json") }

static IDENT: Lazy<Mutex<Identity>> = Lazy::new(|| {
    if let Some(i) = std::fs::read_to_string(ident_file()).ok().and_then(|t| serde_json::from_str::<Identity>(&t).ok()) { return Mutex::new(i) }
    let sk = SecretKey::random(&mut p256::elliptic_curve::rand_core::OsRng);
    let i = Identity { id: hex::encode(rand::random::<[u8; 12]>()), sk: B64.encode(sk.to_bytes()), peers: vec![] };
    save_ident(&i);
    Mutex::new(i)
});

fn save_ident(i: &Identity) {
    let path = ident_file();
    let _ = std::fs::write(&path, serde_json::to_string_pretty(i).unwrap_or_default());
    #[cfg(unix)] { use std::os::unix::fs::PermissionsExt; let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)); }
}
fn secret() -> SecretKey { SecretKey::from_slice(&B64.decode(&IDENT.lock().sk).unwrap_or_default()).expect("link key") }
fn my_id() -> String { IDENT.lock().id.clone() }
fn sec1(pk: &PublicKey) -> Vec<u8> { use p256::elliptic_curve::sec1::ToEncodedPoint; pk.to_encoded_point(false).as_bytes().to_vec() }
fn parse_pk(bytes: &[u8]) -> Result<PublicKey> { PublicKey::from_sec1_bytes(bytes).map_err(|_| anyhow!("bad key")) }
pub fn peers() -> Vec<Peer> { IDENT.lock().peers.clone() }

pub fn device_name() -> String {
    std::fs::read_to_string("/etc/hostname").ok().map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
        .or_else(|| std::env::var("COMPUTERNAME").ok())
        .unwrap_or_else(|| crate::tr!("Комп'ютер"))
}

/// This computer's address on the local network (shown for typing it on the phone if broadcasts are blocked).
pub fn local_address() -> Option<String> {
    // Connecting a UDP socket sends nothing; it only picks the interface a packet would leave from.
    let s = std::net::UdpSocket::bind(("0.0.0.0", 0)).ok()?;
    s.connect(("10.255.255.255", 1)).ok()?;
    // (A VPN takes everything into its tunnel: its end here is no address for a phone. Then the first real network.)
    let (way, all) = (s.local_addr().ok()?.ip(), networks());
    Some(if all.is_empty() || all.iter().any(|(ip, _)| way == *ip) { way } else { all[0].0.into() }.to_string())
}

/// This computer's addresses and, for each, the address of everybody in that network. There are often several: Wi-Fi and a
/// cable, a VPN, on Windows the inner networks of WSL, Hyper-V and the like; a packet to 255.255.255.255 goes into one only,
/// and not always into the one the phone is in.
fn networks() -> Vec<(Ipv4Addr, Ipv4Addr)> {
    let mut all: Vec<(Ipv4Addr, Ipv4Addr)> = addresses().into_iter().filter(|(ip, bits)| (8..=30).contains(bits) && !ip.is_loopback() && is_local((*ip).into()))
        .map(|(ip, bits)| (ip, Ipv4Addr::from(u32::from(ip) | (u32::MAX >> bits)))).collect();
    all.dedup();
    all
}
/// Every IPv4 address of a network card that is on, with the length of its network's part.
#[cfg(unix)]
fn addresses() -> Vec<(Ipv4Addr, u32)> {
    const ON: libc::c_uint = (libc::IFF_UP | libc::IFF_RUNNING) as libc::c_uint;
    let mut out = vec![];
    unsafe {
        let mut list: *mut libc::ifaddrs = std::ptr::null_mut();
        if libc::getifaddrs(&mut list) != 0 { return out }
        let mut at = list;
        while !at.is_null() {
            let i = &*at; at = i.ifa_next;
            if i.ifa_addr.is_null() || i.ifa_netmask.is_null() || i.ifa_flags & ON != ON || (*i.ifa_addr).sa_family as i32 != libc::AF_INET { continue }
            let of = |a: *const libc::sockaddr| u32::from_be((*(a as *const libc::sockaddr_in)).sin_addr.s_addr);
            out.push((Ipv4Addr::from(of(i.ifa_addr)), of(i.ifa_netmask).leading_ones()));
        }
        libc::freeifaddrs(list);
    }
    out
}
#[cfg(windows)]
fn addresses() -> Vec<(Ipv4Addr, u32)> {
    use windows_sys::Win32::NetworkManagement::IpHelper::{GetAdaptersAddresses, GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_DNS_SERVER, GAA_FLAG_SKIP_MULTICAST, IP_ADAPTER_ADDRESSES_LH};
    use windows_sys::Win32::Networking::WinSock::{AF_INET, SOCKADDR_IN};
    const OVERFLOW: u32 = 111;
    let (mut out, mut size) = (vec![], 32 * 1024u32);
    for _ in 0..4 {
        let mut room = vec![0u64; size as usize / 8 + 1];
        let first = room.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH;
        match unsafe { GetAdaptersAddresses(AF_INET as u32, GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER, std::ptr::null(), first, &mut size) } { 0 => {} OVERFLOW => continue, _ => break }
        let mut at = first as *const IP_ADAPTER_ADDRESSES_LH;
        while !at.is_null() {
            unsafe {
                let card = &*at; at = card.Next;
                if card.OperStatus != 1 { continue }
                let mut one = card.FirstUnicastAddress as *const windows_sys::Win32::NetworkManagement::IpHelper::IP_ADAPTER_UNICAST_ADDRESS_LH;
                while !one.is_null() {
                    let a = &*one; one = a.Next;
                    let s = a.Address.lpSockaddr as *const SOCKADDR_IN;
                    if s.is_null() || (*s).sin_family != AF_INET { continue }
                    out.push((Ipv4Addr::from(u32::from_be((*s).sin_addr.S_un.S_addr)), a.OnLinkPrefixLength as u32));
                }
            }
        }
        break;
    }
    out
}

fn drop_peer(id: &str) { let mut i = IDENT.lock(); i.peers.retain(|p| p.id != id); save_ident(&i); }
pub fn forget(id: &str) {
    drop_peer(id);
    // The phone forgets this computer as well (when it is connected now): a phone that still knew it could not pair again.
    if let Some(tx) = SESSIONS.lock().remove(id) { let _ = tx.send(json!({"t": "bye", "forget": true})); }
    publish();
}

// ---------- crypto helpers (mirrored exactly in Link.kt) ----------
fn hkdf(salt: &[u8], ikm: &[u8], info: &str, len: usize) -> Vec<u8> {
    let mut out = vec![0u8; len];
    hkdf::Hkdf::<Sha256>::new(Some(salt), ikm).expand(info.as_bytes(), &mut out).expect("hkdf length");
    out
}
fn dh(sk: &SecretKey, pk: &PublicKey) -> Vec<u8> { p256::ecdh::diffie_hellman(sk.to_nonzero_scalar(), pk.as_affine()).raw_secret_bytes().to_vec() }
fn beacon_key(peer_spk: &[u8]) -> Option<Vec<u8>> { Some(hkdf(&[0u8; 32], &dh(&secret(), &parse_pk(peer_spk).ok()?), "pm-link-v1 beacon", 32)) }
fn lp(out: &mut Vec<u8>, b: &[u8]) { out.extend_from_slice(&(b.len() as u16).to_be_bytes()); out.extend_from_slice(b); }

struct Hello { id: String, name: String, kind: String, spk: Vec<u8>, epk: Vec<u8>, n: Vec<u8>, pair: bool }
impl Hello {
    fn to_json(&self) -> Value { json!({"v": 1, "id": self.id, "name": self.name, "kind": self.kind, "spk": B64.encode(&self.spk), "epk": B64.encode(&self.epk), "n": B64.encode(&self.n), "pair": self.pair}) }
    fn from_json(v: &Value) -> Result<Hello> {
        let b = |k: &str| B64.decode(v[k].as_str().unwrap_or("")).map_err(|_| anyhow!("bad {k}"));
        let h = Hello { id: v["id"].as_str().unwrap_or("").into(), name: v["name"].as_str().unwrap_or("").chars().take(64).collect(), kind: v["kind"].as_str().unwrap_or("").into(),
            spk: b("spk")?, epk: b("epk")?, n: b("n")?, pair: v["pair"].as_bool().unwrap_or(false) };
        if h.id.is_empty() || h.id.len() > 64 || h.n.len() != 32 { bail!("bad hello") }
        Ok(h)
    }
    fn transcript(&self, out: &mut Vec<u8>) { lp(out, self.id.as_bytes()); lp(out, &self.spk); lp(out, &self.epk); lp(out, &self.n); }
}

/// An encrypted, framed connection. Nonce = 4 zero bytes + 64-bit counter; one key per direction.
struct Channel { tx: Aes256Gcm, rx: Aes256Gcm, ntx: u64, nrx: u64 }
impl Channel {
    fn seal(&mut self, v: &Value) -> Vec<u8> {
        let mut nonce = [0u8; 12]; nonce[4..].copy_from_slice(&self.ntx.to_be_bytes()); self.ntx += 1;
        self.tx.encrypt(&Nonce::from(nonce), v.to_string().as_bytes()).expect("encrypt")
    }
    fn open(&mut self, data: &[u8]) -> Result<Value> {
        let mut nonce = [0u8; 12]; nonce[4..].copy_from_slice(&self.nrx.to_be_bytes()); self.nrx += 1;
        let plain = self.rx.decrypt(&Nonce::from(nonce), data).map_err(|_| anyhow!("decrypt"))?;
        Ok(serde_json::from_slice(&plain)?)
    }
}

async fn read_frame<R: AsyncReadExt + Unpin>(r: &mut R) -> Result<Vec<u8>> {
    let len = r.read_u32().await? as usize;
    if len > MAX_FRAME { bail!("frame too big") }
    let mut buf = vec![0u8; len];
    r.read_exact(&mut buf).await?;
    Ok(buf)
}
async fn write_frame<W: AsyncWriteExt + Unpin>(w: &mut W, data: &[u8]) -> Result<()> {
    w.write_u32(data.len() as u32).await?; w.write_all(data).await?; w.flush().await?; Ok(())
}

// ---------- state shown by the UI ----------
#[derive(Clone, Debug, PartialEq, Default)]
pub struct Remote { pub song: Option<Song>, pub playing: bool, pub pos: u64, pub dur: u64, pub vol: f32, pub title: Option<String>, pub received: i64 }
impl Remote {
    /// Position extrapolated from when the state arrived.
    pub fn position(&self) -> u64 {
        let p = if self.playing { self.pos + (crate::db::now_ms() - self.received).max(0) as u64 } else { self.pos };
        if self.dur > 0 { p.min(self.dur) } else { p }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Pairing { Idle, Waiting, /** `said`: confirmed here, the phone's own yes is still to come */ Confirm { code: String, name: String, said: bool }, Done(String), Failed(String) }

#[derive(Clone, Debug, PartialEq)]
pub struct DeviceView { pub id: String, pub name: String, pub kind: String, pub online: bool, pub remote: Option<Remote> }

#[derive(Clone, Debug, PartialEq)]
pub struct View { pub running: bool, pub error: Option<String>, pub devices: Vec<DeviceView>, pub pairing: Pairing, pub last_sync: Option<i64> }
impl Default for View { fn default() -> Self { View { running: false, error: None, devices: vec![], pairing: Pairing::Idle, last_sync: None } } }

pub static VIEW: Lazy<watch::Sender<View>> = Lazy::new(|| watch::channel(View::default()).0);
static REMOTES: Lazy<Mutex<HashMap<String, Remote>>> = Lazy::new(Default::default);
static SESSIONS: Lazy<Mutex<HashMap<String, mpsc::UnboundedSender<Value>>>> = Lazy::new(Default::default);
static TASKS: Lazy<Mutex<Vec<tokio::task::JoinHandle<()>>>> = Lazy::new(Default::default);
static PAIR_UNTIL: Lazy<Mutex<i64>> = Lazy::new(|| Mutex::new(0));
static ASKING: Lazy<Mutex<Option<Asking>>> = Lazy::new(Default::default);
static REFUSED: Lazy<Mutex<(u32, i64)>> = Lazy::new(Default::default);
static RT: once_cell::sync::OnceCell<tokio::runtime::Handle> = once_cell::sync::OnceCell::new();

fn publish() {
    let sessions: Vec<String> = SESSIONS.lock().keys().cloned().collect();
    let remotes = REMOTES.lock().clone();
    let devices = peers().into_iter().map(|p| DeviceView { online: sessions.contains(&p.id), remote: remotes.get(&p.id).cloned(), id: p.id, name: p.name, kind: p.kind }).collect();
    VIEW.send_modify(|v| v.devices = devices);
}

// ---------- start / stop ----------
pub fn init(rt: tokio::runtime::Handle) {
    let _ = RT.set(rt);
    apply();
    if std::env::var_os("PM_LINK_TEST").is_some() { start_pairing() }
    // Tell paired devices what plays here whenever it changes (and every few seconds while connected).
    spawn(async {
        let mut rx = crate::playback::STATE.subscribe();
        let mut was_playing = false;
        loop {
            let changed = tokio::time::timeout(Duration::from_secs(4), rx.changed()).await;
            if matches!(changed, Ok(Err(_))) { break }
            let playing = rx.borrow_and_update().playing;
            if playing && !was_playing && crate::settings::get().link_single { pause_others(None) }
            was_playing = playing;
            if !SESSIONS.lock().is_empty() { broadcast(state_msg()) }
        }
    });
    // Library changes (a like, a playlist edit…) reach the phone within a few seconds.
    spawn(async {
        let mut rx = crate::db::VERSION.subscribe();
        loop {
            if rx.changed().await.is_err() { break }
            tokio::time::sleep(Duration::from_secs(2)).await;
            rx.borrow_and_update();
            let fp = crate::db::sync_fingerprint();
            let changed = { let mut last = LAST_FP.lock(); let c = *last != fp; *last = fp; c };
            if changed && crate::settings::get().link_sync && !SESSIONS.lock().is_empty() { broadcast(sync_snapshot()) }
        }
    });
}
/// What the other device last saw of our library (no echo after merging its changes).
static LAST_FP: Lazy<Mutex<String>> = Lazy::new(|| Mutex::new(String::new()));
fn spawn<F: std::future::Future<Output = ()> + Send + 'static>(f: F) -> Option<tokio::task::JoinHandle<()>> { RT.get().map(|rt| rt.spawn(f)) }

/// Starts or stops the link to match the setting.
pub fn apply() {
    let on = crate::settings::get().link;
    let mut tasks = TASKS.lock();
    if on == !tasks.is_empty() { return }
    if !on {
        for t in tasks.drain(..) { t.abort() }
        for (_, tx) in SESSIONS.lock().drain() { let _ = tx.send(json!({"t": "bye"})); }
        REMOTES.lock().clear();
        VIEW.send_modify(|v| { v.running = false; v.pairing = Pairing::Idle });
        publish();
        return;
    }
    VIEW.send_modify(|v| { v.running = true; v.error = None });
    if let Some(t) = spawn(async { if let Err(e) = serve().await { VIEW.send_modify(|v| { v.running = false; v.error = Some(e.to_string()) }) } }) { tasks.push(t) }
    if let Some(t) = spawn(beacon()) { tasks.push(t) }
    if let Some(t) = spawn(answer_probes()) { tasks.push(t) }
    drop(tasks);
    publish();
}

async fn serve() -> Result<()> {
    let listener = TcpListener::bind(("0.0.0.0", TCP_PORT)).await
        .map_err(|e| anyhow!(crate::tr!("Не вдалося відкрити порт {0}: {1}", TCP_PORT, e)))?;
    loop {
        let (stream, addr) = listener.accept().await?;
        // Only the local network (private / link-local addresses) may connect.
        if !is_local(addr.ip()) { continue }
        let _ = stream.set_nodelay(true);
        tokio::spawn(async move { if let Err(e) = session(stream).await { crate::diag::log(&format!("link: {e:#}")) } });
    }
}

fn is_local(ip: std::net::IpAddr) -> bool {
    match ip { std::net::IpAddr::V4(ip) => ip.is_private() || ip.is_link_local() || ip.is_loopback(), std::net::IpAddr::V6(ip) => ip.is_loopback() || (ip.segments()[0] & 0xffc0) == 0xfe80 || (ip.segments()[0] & 0xfe00) == 0xfc00 }
}

/// One beacon: a fresh nonce, a tag per paired phone, and — while a phone may pair — this computer's name.
fn beacon_msg() -> String {
    let n: [u8; 16] = rand::random();
    let tags: Vec<String> = peers().iter().filter_map(|p| {
        let key = beacon_key(&B64.decode(&p.spk).ok()?)?;
        let mut m = <Hmac<Sha256> as Mac>::new_from_slice(&key).ok()?; m.update(&n);
        Some(hex::encode(&m.finalize().into_bytes()[..8]))
    }).collect();
    let mut msg = json!({"pm": 1, "p": TCP_PORT, "n": hex::encode(n), "t": tags});
    if pairable() { msg["pair"] = json!({"name": device_name(), "id": my_id()}) }
    msg.to_string()
}

/// Answers a phone's "who is here?" with a beacon sent back to it alone. Only from the local network, and at most
/// twice a second per address (the answer is a little bigger than the question).
async fn answer_probes() {
    let Ok(sock) = tokio::net::UdpSocket::bind(("0.0.0.0", PROBE_PORT)).await else { return };
    let mut buf = [0u8; 64];
    let mut last: HashMap<std::net::IpAddr, std::time::Instant> = HashMap::new();
    loop {
        let Ok((n, from)) = sock.recv_from(&mut buf).await else { tokio::time::sleep(Duration::from_millis(100)).await; continue };
        if let Some(port) = call_port(&buf[..n]) { call(from.ip(), port); continue }
        if &buf[..n] != PROBE || !is_local(from.ip()) { continue }
        let now = std::time::Instant::now();
        if last.get(&from.ip()).is_some_and(|t| now.duration_since(*t) < Duration::from_millis(500)) { continue }
        if last.len() > 256 { last.retain(|_, t| now.duration_since(*t) < Duration::from_secs(5)) }
        last.insert(from.ip(), now);
        let _ = sock.send_to(beacon_msg().as_bytes(), from).await;
    }
}

async fn beacon() {
    let Ok(sock) = tokio::net::UdpSocket::bind(("0.0.0.0", 0)).await else { return };
    let _ = sock.set_broadcast(true);
    let mut buf = [0u8; 64];
    loop {
        let bytes = beacon_msg();
        // "Ready to connect" is on the screen only while it is so.
        if !pairable() && VIEW.borrow().pairing == Pairing::Waiting { VIEW.send_modify(|v| v.pairing = Pairing::Idle) }
        let _ = sock.send_to(bytes.as_bytes(), ("255.255.255.255", UDP_PORT)).await;
        // Each network by its own address (e.g. 192.168.1.255): some routers drop 255.255.255.255, and it goes into one network only.
        for (_, all) in networks() { let _ = sock.send_to(bytes.as_bytes(), (all, UDP_PORT)).await; }
        // Until the next one: a phone that heard it but can't get in may answer here.
        let next = tokio::time::Instant::now() + Duration::from_secs(2);
        while let Ok(got) = tokio::time::timeout_at(next, sock.recv_from(&mut buf)).await {
            match got {
                Ok((n, from)) => if let Some(port) = call_port(&buf[..n]) { call(from.ip(), port) },
                // (Windows tells here that nobody listened to the last packet.)
                Err(_) => tokio::time::sleep(Duration::from_millis(50)).await,
            }
        }
    }
}

/// Calls a phone that asked for it: only one in the local network, and one call a second at most to the same one.
fn call(ip: std::net::IpAddr, port: u16) {
    static LAST: Lazy<Mutex<HashMap<std::net::IpAddr, std::time::Instant>>> = Lazy::new(Default::default);
    if !is_local(ip) { return }
    {
        let (mut last, now) = (LAST.lock(), std::time::Instant::now());
        last.retain(|_, t| now.duration_since(*t) < Duration::from_secs(1));
        if last.len() >= 8 || last.contains_key(&ip) { return }
        last.insert(ip, now);
    }
    tokio::spawn(async move {
        let Ok(Ok(stream)) = tokio::time::timeout(Duration::from_secs(4), TcpStream::connect((ip, port))).await else { return };
        let _ = stream.set_nodelay(true);
        if let Err(e) = session(stream).await { crate::diag::log(&format!("link (called): {e:#}")) }
    });
}

// ---------- pairing (the UI drives these) ----------
/// This computer shows itself (its name) to phones that look for one: after "Connect a phone", and always while no phone
/// is paired yet (the first pairing needs nothing but switching it on).
fn pairable() -> bool { *PAIR_UNTIL.lock() > crate::db::now_ms() || peers().is_empty() }
pub fn start_pairing() {
    *PAIR_UNTIL.lock() = crate::db::now_ms() + 600_000;
    *REFUSED.lock() = (0, 0);
    VIEW.send_modify(|v| v.pairing = Pairing::Waiting);
}
pub fn cancel_pairing() {
    *PAIR_UNTIL.lock() = 0;
    answer(false);
    VIEW.send_modify(|v| v.pairing = Pairing::Idle);
}
pub fn confirm_pairing(ok: bool) {
    if !ok { return cancel_pairing() }
    answer(true);
    VIEW.send_modify(|v| if let Pairing::Confirm { said, .. } = &mut v.pairing { *said = true });
}
fn answer(ok: bool) { if let Some(tx) = ASKING.lock().as_mut().and_then(|a| a.answer.take()) { let _ = tx.send(ok); } }

/// The phone whose code is on the screen: its key, which question of all this is, and where the user's answer goes.
struct Asking { spk: Vec<u8>, turn: u64, answer: Option<oneshot::Sender<bool>> }

/// A phone asks to pair: may its code be shown now? Any phone may ask, not only one this computer waits for — a phone whose
/// app was installed anew, or that forgot this computer, shows a code by then, and a computer that kept silent looked broken.
/// One code at a time: nobody takes the place of another phone's (`busy`). After a "no" it is `quiet` for a while, longer each
/// time: only phones that are known or waited for are heard, so a stranger on the network can't keep opening windows.
fn heard(known: bool, waited: bool, quiet: bool, busy: bool) -> bool { !busy && (known || waited || !quiet) }
fn ask(them: &Hello, known: bool) -> Option<(u64, oneshot::Receiver<bool>)> {
    static TURN: AtomicU64 = AtomicU64::new(0);
    let (waited, quiet) = (pairable(), REFUSED.lock().1 > crate::db::now_ms());
    let mut asking = ASKING.lock();
    // The same phone may ask again while its code is shown: the new code replaces the old one.
    if !heard(known, waited, quiet, asking.as_ref().is_some_and(|a| a.spk != them.spk)) { return None }
    let (tx, rx) = oneshot::channel();
    let turn = TURN.fetch_add(1, Relaxed) + 1;
    *asking = Some(Asking { spk: them.spk.clone(), turn, answer: Some(tx) });
    Some((turn, rx))
}
/// The question is over, however it went (also when the connection broke): the code leaves the screen and others may ask.
struct Asked { turn: u64, name: String, ok: bool, no: bool }
impl Drop for Asked {
    fn drop(&mut self) {
        { let mut a = ASKING.lock(); if a.as_ref().is_some_and(|a| a.turn == self.turn) { *a = None } else { return } }
        if self.ok { *PAIR_UNTIL.lock() = 0; *REFUSED.lock() = (0, 0) }
        if self.no { let mut r = REFUSED.lock(); r.0 += 1; r.1 = crate::db::now_ms() + (15_000i64 << r.0.min(8)) }
        let now = if self.ok { Pairing::Done(self.name.clone()) } else if self.no { Pairing::Idle } else { Pairing::Failed(crate::tr!("Пристрій не під'єднано")) };
        VIEW.send_modify(|v| v.pairing = now);
    }
}

// ---------- one connection from a phone ----------
async fn session(mut stream: TcpStream) -> Result<()> {
    // 1. The phone commits to its hello first (so neither side can grind its keys to fake a matching code).
    let commit = tokio::time::timeout(Duration::from_secs(10), read_frame(&mut stream)).await??;
    let commit: Value = serde_json::from_slice(&commit)?;
    let commit = B64.decode(commit["c"].as_str().unwrap_or(""))?;
    // 2. Our hello.
    let esk = EphemeralSecret::random(&mut p256::elliptic_curve::rand_core::OsRng);
    let sk = secret();
    // No name in the clear: the phone learns it from the pairing beacon, later inside the encrypted channel.
    let me = Hello { id: my_id(), name: String::new(), kind: "desktop".into(), spk: sec1(&sk.public_key()), epk: sec1(&esk.public_key()), n: rand::random::<[u8; 32]>().to_vec(), pair: false };
    write_frame(&mut stream, me.to_json().to_string().as_bytes()).await?;
    // 3. Their hello must match the commitment.
    let raw = tokio::time::timeout(Duration::from_secs(10), read_frame(&mut stream)).await??;
    if Sha256::digest(&raw).as_slice() != commit.as_slice() { bail!("commitment mismatch") }
    let them = Hello::from_json(&serde_json::from_slice(&raw)?)?;
    let known = peers().into_iter().any(|p| p.id == them.id && B64.decode(&p.spk).ok().as_deref() == Some(&them.spk[..]));
    // A phone we know may ask to pair too: it forgot this computer, and needs the code to know it again.
    if !known && !them.pair { bail!("unknown device") }
    run(stream, me, them, esk, sk, known).await
}

async fn run(stream: TcpStream, me: Hello, them: Hello, esk: EphemeralSecret, sk: SecretKey, known: bool) -> Result<()> {
    let (epk_them, spk_them) = (parse_pk(&them.epk)?, parse_pk(&them.spk)?);
    let mut t = PROTO.to_vec();
    them.transcript(&mut t); me.transcript(&mut t); // client first, then server
    let th = Sha256::digest(&t);
    let mut ikm = esk.diffie_hellman(&epk_them).raw_secret_bytes().to_vec();
    ikm.extend(dh(&sk, &spk_them));
    let keys = hkdf(&th, &ikm, "pm-link-v1 keys", 64);
    let mut ch = Channel { rx: Aes256Gcm::new_from_slice(&keys[..32])?, tx: Aes256Gcm::new_from_slice(&keys[32..])?, ntx: 0, nrx: 0 };
    let (mut rd, mut wr) = stream.into_split();

    if them.pair {
        let sas = hkdf(&th, &ikm, "pm-link-v1 sas", 4);
        let code = format!("{:06}", u32::from_be_bytes([sas[0], sas[1], sas[2], sas[3]]) % 1_000_000);
        let Some((turn, rx)) = ask(&them, known) else {
            // Said, not just hung up: the phone shows a code already, and must not wait for one here.
            crate::diag::log("link: a phone asked to pair and was not heard (another one is being paired, or it was refused a moment ago)");
            write_frame(&mut wr, &ch.seal(&json!({"t": "pair", "ok": false}))).await?;
            return Ok(());
        };
        let mut asked = Asked { turn, name: them.name.clone(), ok: false, no: false };
        if std::env::var_os("PM_LINK_TEST").is_some() { println!("link pairing code {code}"); }
        VIEW.send_modify(|v| v.pairing = Pairing::Confirm { code, name: them.name.clone(), said: false });
        crate::instance::SHOW.store(true, Relaxed); // the code is of no use in a hidden window
        if std::env::var_os("PM_LINK_TEST").is_some() { confirm_pairing(true) }
        // Wait for both: our user's answer and the phone's.
        let mut mine = Box::pin(tokio::time::timeout(Duration::from_secs(120), rx));
        let end = tokio::time::Instant::now() + Duration::from_secs(150);
        let mut theirs: Option<bool> = None;
        let mut ours: Option<bool> = None;
        while ours.is_none() || theirs.is_none() {
            tokio::select! {
                r = &mut mine, if ours.is_none() => {
                    let ok = matches!(r, Ok(Ok(true)));
                    asked.no = matches!(r, Ok(Ok(false)));
                    ours = Some(ok);
                    write_frame(&mut wr, &ch.seal(&json!({"t": "pair", "ok": ok}))).await?;
                    if !ok { break }
                }
                f = read_frame(&mut rd), if theirs.is_none() => {
                    let v = ch.open(&f?)?;
                    let ok = v["t"] == "pair" && v["ok"].as_bool() == Some(true);
                    theirs = Some(ok);
                    if !ok { break }
                }
                // The phone fell silent after our "yes" (out of reach): others may ask again.
                _ = tokio::time::sleep_until(end) => break,
            }
        }
        if ours != Some(true) || theirs != Some(true) { return Ok(()) }
        {
            let mut i = IDENT.lock();
            i.peers.retain(|p| p.id != them.id);
            i.peers.push(Peer { id: them.id.clone(), name: them.name.clone(), kind: them.kind.clone(), spk: B64.encode(&them.spk), paired_at: crate::db::now_ms() });
            save_ident(&i);
        }
        asked.ok = true;
    }

    let id = them.id.clone();
    if std::env::var_os("PM_LINK_TEST").is_some() { println!("link session {id}"); }
    let (tx, mut out) = mpsc::unbounded_channel::<Value>();
    if let Some(old) = SESSIONS.lock().insert(id.clone(), tx.clone()) { let _ = old.send(json!({"t": "bye"})); }
    publish();
    let _ = tx.send(json!({"t": "info", "name": device_name()}));
    let _ = tx.send(state_msg());
    let _ = tx.send(dirs_msg());
    if crate::settings::get().link_sync { let _ = tx.send(sync_snapshot()); }

    let tx_ch = std::sync::Arc::new(Mutex::new(ch));
    let rx_ch = tx_ch.clone();
    let writer = tokio::spawn(async move {
        loop {
            let msg = match tokio::time::timeout(Duration::from_secs(15), out.recv()).await { Ok(Some(m)) => m, Ok(None) => break, Err(_) => json!({"t": "ping"}) };
            let bye = msg["t"] == "bye";
            let data = tx_ch.lock().seal(&msg);
            if write_frame(&mut wr, &data).await.is_err() || bye { break }
        }
    });
    let reader = async {
        loop {
            let f = tokio::time::timeout(Duration::from_secs(45), read_frame(&mut rd)).await??;
            let v = rx_ch.lock().open(&f)?;
            if v["t"] == "bye" {
                if v["forget"].as_bool() == Some(true) { drop_peer(&id) }
                return Ok::<(), anyhow::Error>(());
            }
            handle(&id, v);
        }
    };
    let _ = reader.await;
    writer.abort();
    let mut s = SESSIONS.lock();
    if s.get(&id).map_or(false, |t| t.same_channel(&tx)) { s.remove(&id); REMOTES.lock().remove(&id); }
    drop(s);
    publish();
    Ok(())
}

// ---------- messages ----------
pub fn send(id: &str, v: Value) { if let Some(tx) = SESSIONS.lock().get(id) { let _ = tx.send(v); } }
fn broadcast(v: Value) { for tx in SESSIONS.lock().values() { let _ = tx.send(v.clone()); } }

fn state_msg() -> Value {
    let s = crate::playback::state();
    let sh = crate::playback::shared();
    let song = s.current().cloned();
    json!({"t": "state", "song": song.as_ref().map(song_to_wire), "playing": s.playing, "pos": sh.position_ms(),
        "dur": song.as_ref().and_then(|x| x.duration).map(|d| d as u64 * 1000).unwrap_or(0),
        "vol": crate::settings::get().volume, "title": s.title, "len": s.queue.len(), "idx": s.index})
}

/// Pauses every other device that is playing (one device plays at a time, like Spotify).
fn pause_others(except: Option<&str>) {
    let remotes = REMOTES.lock().clone();
    for (id, r) in remotes { if r.playing && Some(id.as_str()) != except { send(&id, json!({"t": "cmd", "c": "pause"})) } }
}

fn handle(from: &str, v: Value) {
    if std::env::var_os("PM_LINK_TEST").is_some() { println!("link recv {}", v); }
    let settings = crate::settings::get();
    match v["t"].as_str().unwrap_or("") {
        "ping" | "pong" => {}
        // The phone's (possibly new) name, sent only inside the encrypted channel.
        "info" => {
            let name: String = v["name"].as_str().unwrap_or("").chars().take(64).collect();
            let mut i = IDENT.lock();
            if let Some(p) = i.peers.iter_mut().find(|p| p.id == from) { if !name.is_empty() && p.name != name { p.name = name; save_ident(&i); drop(i); publish() } }
        }
        "state" => {
            let r = Remote { song: v.get("song").and_then(wire_to_song), playing: v["playing"].as_bool().unwrap_or(false), pos: v["pos"].as_u64().unwrap_or(0),
                dur: v["dur"].as_u64().unwrap_or(0), vol: v["vol"].as_f64().unwrap_or(1.0) as f32, title: v["title"].as_str().map(String::from), received: crate::db::now_ms() };
            REMOTES.lock().insert(from.to_string(), r);
            publish();
        }
        "cmd" if settings.link_control => match v["c"].as_str().unwrap_or("") {
            "toggle" => crate::playback::toggle(),
            "play" => crate::playback::set_playing(true),
            "pause" => crate::playback::set_playing(false),
            "next" => crate::playback::next(),
            "prev" => crate::playback::previous(),
            "seek" => crate::playback::seek(v["v"].as_u64().unwrap_or(0)),
            "vol" => { let x = v["v"].as_f64().unwrap_or(0.8).clamp(0.0, 1.0) as f32; crate::playback::set_volume(x); crate::settings::update(|s| s.volume = x) }
            "skip" => crate::playback::skip_to(v["v"].as_u64().unwrap_or(0) as usize),
            // The phone asks to continue here → there.
            "handoff" => hand_off(from),
            _ => {}
        },
        "take" => {
            let mut queue: Vec<Song> = Vec::new();
            let mut index = v["index"].as_u64().unwrap_or(0) as usize;
            for (i, s) in v["queue"].as_array().cloned().unwrap_or_default().iter().enumerate() {
                match wire_to_song(s) { Some(song) => queue.push(song), None => if i < index { index -= 1 } }
            }
            if queue.is_empty() { return }
            let pos = v["pos"].as_u64().unwrap_or(0);
            crate::playback::play_queue_at(queue, index, pos, v["title"].as_str().map(String::from), v["playing"].as_bool().unwrap_or(true));
            crate::ui::toast_from_bg(crate::tr!("Продовжено з пристрою «{0}»", peer_name(from)));
        }
        "enqueue" => {
            let songs: Vec<Song> = v["songs"].as_array().cloned().unwrap_or_default().iter().filter_map(wire_to_song).collect();
            if songs.is_empty() { return }
            let n = songs.len();
            if v["next"].as_bool().unwrap_or(false) { crate::playback::play_next(songs) } else { crate::playback::add_to_queue(songs) }
            crate::ui::toast_from_bg(crate::tr!("«{0}» надіслав пісень: {1}", peer_name(from), n));
        }
        // The phone changed what syncs and which way: same choice here, then send what is now allowed.
        "dirs" => if adopt_dirs(&v) { publish(); sync_now() },
        "sync" if settings.link_sync => {
            let changed = sync_merge(&v);
            *LAST_FP.lock() = crate::db::sync_fingerprint();
            VIEW.send_modify(|x| x.last_sync = Some(crate::db::now_ms()));
            if changed { crate::db::bump() }
        }
        _ => {}
    }
}

fn peer_name(id: &str) -> String { peers().into_iter().find(|p| p.id == id).map(|p| p.name).unwrap_or_default() }

/// Sends what plays here to `to` and pauses here (the music continues there).
pub fn hand_off(to: &str) {
    let s = crate::playback::state();
    if s.queue.is_empty() { return }
    let pos = crate::playback::shared().position_ms();
    send(to, json!({"t": "take", "queue": s.queue.iter().map(song_to_wire).collect::<Vec<_>>(), "index": s.index, "pos": pos, "title": s.title, "playing": true}));
    crate::playback::set_playing(false);
}
/// Asks `from` to continue its music here.
pub fn pull(from: &str) { send(from, json!({"t": "cmd", "c": "handoff"})); }
pub fn remote(id: &str, c: &str, v: Option<Value>) {
    let mut m = json!({"t": "cmd", "c": c});
    if let Some(v) = v { m["v"] = v }
    // Make the UI react at once instead of waiting for the device's next state.
    if c == "toggle" || c == "pause" || c == "play" {
        if let Some(r) = REMOTES.lock().get_mut(id) { r.pos = r.position(); r.received = crate::db::now_ms(); r.playing = match c { "play" => true, "pause" => false, _ => !r.playing } }
        publish();
    }
    send(id, m);
}
pub fn sync_now() { if crate::settings::get().link_sync { broadcast(sync_snapshot()) } }

// ---------- wire formats (the phone's JSON shapes) ----------
pub fn song_to_wire(s: &Song) -> Value {
    json!({"id": s.id, "title": s.title, "artists": s.artists.iter().map(|a| json!({"n": a.name, "i": a.id})).collect::<Vec<_>>(),
        "album": s.album.as_ref().map(|a| json!({"n": a.name, "i": a.id})), "duration": s.duration.map(|d| d as i64).unwrap_or(-1), "thumb": s.thumbnail})
}
pub fn wire_to_song(o: &Value) -> Option<Song> {
    let id = o["id"].as_str()?.to_string();
    if id.is_empty() || id.starts_with("content:") || id.starts_with("file:") { return None } // files that exist only on the phone
    let opt = |x: &Value| x.as_str().filter(|s| !s.is_empty() && *s != "null").map(String::from);
    let r = |x: &Value| Ref { name: x["n"].as_str().unwrap_or("").to_string(), id: opt(&x["i"]) };
    Some(Song { id, title: o["title"].as_str().unwrap_or("").to_string(),
        artists: o["artists"].as_array().map(|a| a.iter().map(r).collect()).unwrap_or_default(),
        album: o.get("album").filter(|a| a.is_object()).map(r),
        duration: o["duration"].as_i64().filter(|d| *d > 0).map(|d| d as u32), thumbnail: opt(&o["thumb"]) })
}
fn item_to_wire(item: &Item) -> Option<Value> {
    Some(match item {
        Item::Album { id, title, artists, thumbnail, .. } => json!({"kind": "album", "id": id, "title": title, "subtitle": artists.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", "), "thumb": thumbnail}),
        Item::Playlist { id, title, subtitle, thumbnail } => json!({"kind": "playlist", "id": id, "title": title, "subtitle": subtitle, "thumb": thumbnail}),
        Item::Artist { id, name, subtitle, thumbnail } => json!({"kind": "artist", "id": id, "title": name, "subtitle": subtitle, "thumb": thumbnail}),
        _ => return None,
    })
}
fn wire_to_item(o: &Value) -> Option<Item> {
    let s = |k: &str| o[k].as_str().unwrap_or("").to_string();
    let thumb = o["thumb"].as_str().filter(|t| !t.is_empty() && *t != "null").map(String::from);
    if s("id").is_empty() { return None }
    Some(match o["kind"].as_str()? {
        "album" => Item::Album { id: s("id"), title: s("title"), artists: vec![Ref { name: s("subtitle"), id: None }], year: None, thumbnail: thumb },
        "playlist" => Item::Playlist { id: s("id"), title: s("title"), subtitle: s("subtitle"), thumbnail: thumb },
        "artist" => Item::Artist { id: s("id"), name: s("title"), subtitle: s("subtitle"), thumbnail: thumb },
        _ => return None,
    })
}

// ---------- what syncs, and which way (same rules as the phone's net/SyncDirs.kt) ----------
/// Liked songs, playlists, saved albums / artists, listening statistics, equalizer presets.
pub const CATS: [&str; 5] = ["likes", "playlists", "saved", "stats", "eq"];
pub const DIRS: [&str; 4] = ["to_pc", "both", "to_phone", "off"];
/// What an older phone app sends and accepts (its messages have no "cats" list).
const LEGACY: [&str; 3] = ["likes", "playlists", "saved"];
pub fn dir(cat: &str) -> String { crate::settings::get().link_dirs.get(cat).filter(|d| DIRS.contains(&d.as_str())).cloned().unwrap_or_else(|| "both".into()) }
/// This computer sends / accepts these kinds.
fn sends() -> Vec<&'static str> { CATS.into_iter().filter(|c| matches!(dir(c).as_str(), "both" | "to_phone")).collect() }
fn accepts() -> Vec<&'static str> { CATS.into_iter().filter(|c| matches!(dir(c).as_str(), "both" | "to_pc")).collect() }
fn dirs_msg() -> Value {
    let v: serde_json::Map<String, Value> = CATS.iter().map(|c| (c.to_string(), json!(dir(c)))).collect();
    json!({"t": "dirs", "v": v, "at": crate::settings::get().link_dirs_at})
}
/// The user changed a direction here: remember it, tell the phone, send what may now be sent.
pub fn set_dir(cat: &str, d: &str) {
    let (c, d) = (cat.to_string(), d.to_string());
    crate::settings::update(move |s| { s.link_dirs.insert(c, d); s.link_dirs_at = crate::db::now_ms(); });
    broadcast(dirs_msg());
    sync_now();
}
/// The phone's choice, if newer. True when it changed here.
fn adopt_dirs(v: &Value) -> bool {
    let at = v["at"].as_i64().unwrap_or(0);
    if at <= crate::settings::get().link_dirs_at { return false }
    let m: std::collections::HashMap<String, String> = CATS.iter().map(|c| (c.to_string(),
        v["v"][*c].as_str().filter(|d| DIRS.contains(d)).unwrap_or("both").to_string())).collect();
    crate::settings::update(move |s| { s.link_dirs = m; s.link_dirs_at = at; });
    true
}

// ---------- library sync (likes, playlists, saved albums / playlists / artists, statistics, equalizer) ----------
fn sync_snapshot() -> Value {
    let cats = sends();
    let l = crate::db::sync_dump();
    let mut o = json!({"t": "sync", "cats": cats});
    if cats.contains(&"likes") {
        o["likes"] = json!(l.likes.iter().map(|(s, at)| json!([song_to_wire(s), at])).collect::<Vec<_>>());
        o["unlikes"] = json!(l.tombs.iter().filter(|(k, _, _)| k == "like").map(|(_, key, at)| json!([key, at])).collect::<Vec<_>>());
    }
    if cats.contains(&"saved") {
        o["saved"] = json!(l.saved.iter().filter_map(|(item, at)| Some(json!([item_to_wire(item)?, at]))).collect::<Vec<_>>());
        o["unsaved"] = json!(l.tombs.iter().filter(|(k, _, _)| k == "saved").map(|(_, key, at)| json!([key, at])).collect::<Vec<_>>());
    }
    if cats.contains(&"playlists") {
        o["playlists"] = json!(l.playlists.iter().map(|p| json!({"uid": p.uid, "name": p.name, "desc": p.description, "created": p.created, "modified": p.modified,
            "songs": p.songs.iter().map(song_to_wire).collect::<Vec<_>>()})).collect::<Vec<_>>());
        o["pldel"] = json!(l.tombs.iter().filter(|(k, _, _)| k == "playlist").map(|(_, key, at)| json!([key, at])).collect::<Vec<_>>());
    }
    if cats.contains(&"stats") {
        // Each song once, then [song id, start, ms heard] per play.
        let mut songs = serde_json::Map::new();
        let mut plays = Vec::new();
        for (s, at, ms) in crate::db::plays_for_sync() {
            if !songs.contains_key(&s.id) { songs.insert(s.id.clone(), song_to_wire(&s)); }
            plays.push(json!([s.id, at, ms]));
        }
        o["pl_songs"] = Value::Object(songs);
        o["plays"] = json!(plays);
    }
    if cats.contains(&"eq") {
        let s = crate::settings::get();
        o["eq"] = json!({"presets": s.eq_presets.iter().map(|(n, g)| json!([n, g])).collect::<Vec<_>>(),
            "songs": s.eq_songs.iter().map(|(k, g)| (k.clone(), json!(g))).collect::<serde_json::Map<String, Value>>()});
    }
    o
}

/// Equalizer presets and per-song settings from the phone: only what is missing here is added.
fn merge_eq(v: &Value) -> bool {
    let bands = |x: &Value| -> Option<[f32; 10]> { let a = x.as_array()?; if a.len() != 10 { return None } let mut g = [0f32; 10]; for (i, b) in a.iter().enumerate() { g[i] = (b.as_f64()? as f32).clamp(-12.0, 12.0) } Some(g) };
    let s = crate::settings::get();
    let mut presets = s.eq_presets.clone();
    let mut songs = s.eq_songs.clone();
    for p in v["presets"].as_array().cloned().unwrap_or_default() {
        let (Some(n), Some(g)) = (p[0].as_str(), bands(&p[1])) else { continue };
        if !n.trim().is_empty() && !presets.iter().any(|x| x.0 == n) { presets.push((n.to_string(), g)) }
    }
    if let Some(m) = v["songs"].as_object() { for (k, g) in m { if let Some(g) = bands(g) { songs.entry(k.clone()).or_insert(g); } } }
    if presets.len() == s.eq_presets.len() && songs.len() == s.eq_songs.len() { return false }
    crate::settings::update(move |st| { st.eq_presets = presets; st.eq_songs = songs; });
    true
}

fn sync_merge(v0: &Value) -> bool {
    // Only the kinds the phone sent AND this computer accepts (older phone apps send just the library).
    let sent: Vec<String> = v0["cats"].as_array().map(|a| a.iter().filter_map(|x| x.as_str().map(String::from)).collect()).unwrap_or_else(|| LEGACY.iter().map(|x| x.to_string()).collect());
    let acc = accepts();
    let take = |c: &str| sent.iter().any(|x| x == c) && acc.contains(&c);
    let mut v = v0.clone();
    if let Some(o) = v.as_object_mut() {
        if !take("likes") { o.remove("likes"); o.remove("unlikes"); }
        if !take("saved") { o.remove("saved"); o.remove("unsaved"); }
        if !take("playlists") { o.remove("playlists"); o.remove("pldel"); }
    }
    let mut extra = false;
    if take("eq") && merge_eq(&v["eq"]) { extra = true; crate::playback::apply_eq() }
    if take("stats") {
        let songs = v["pl_songs"].as_object().cloned().unwrap_or_default();
        let list: Vec<(Song, i64, i64)> = v["plays"].as_array().cloned().unwrap_or_default().iter().filter_map(|p| {
            let s = wire_to_song(songs.get(p[0].as_str()?)?)?;
            Some((s, p[1].as_i64()?, p[2].as_i64()?))
        }).collect();
        extra |= crate::db::merge_plays(list);
    }
    let v = &v;
    let arr = |k: &str| v[k].as_array().cloned().unwrap_or_default();
    let pair = |x: &Value| (x[0].clone(), x[1].as_i64().unwrap_or(0));
    let likes = arr("likes").iter().map(pair).filter_map(|(s, at)| Some((wire_to_song(&s)?, at))).collect();
    let unlikes = arr("unlikes").iter().map(pair).filter_map(|(k, at)| Some((k.as_str()?.to_string(), at))).collect();
    let saved = arr("saved").iter().map(pair).filter_map(|(i, at)| Some((wire_to_item(&i)?, at))).collect();
    let unsaved = arr("unsaved").iter().map(pair).filter_map(|(k, at)| Some((k.as_str()?.to_string(), at))).collect();
    let playlists = arr("playlists").iter().filter_map(|p| Some(crate::db::SyncPlaylist {
        uid: p["uid"].as_str()?.to_string(), name: p["name"].as_str().unwrap_or("").to_string(), description: p["desc"].as_str().unwrap_or("").to_string(),
        created: p["created"].as_i64().unwrap_or(0), modified: p["modified"].as_i64().unwrap_or(0),
        songs: p["songs"].as_array().map(|a| a.iter().filter_map(wire_to_song).collect()).unwrap_or_default() })).collect();
    let pldel = arr("pldel").iter().map(pair).filter_map(|(k, at)| Some((k.as_str()?.to_string(), at))).collect();
    crate::db::sync_merge(crate::db::SyncData { likes, saved, playlists, tombs: vec![] }, unlikes, unsaved, pldel) || extra
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn channel_roundtrip_and_tamper() {
        let k = [7u8; 32];
        let mk = || Channel { tx: Aes256Gcm::new_from_slice(&k).unwrap(), rx: Aes256Gcm::new_from_slice(&k).unwrap(), ntx: 0, nrx: 0 };
        let (mut a, mut b) = (mk(), mk());
        let m = a.seal(&json!({"t": "ping"}));
        assert_eq!(b.open(&m).unwrap()["t"], "ping");
        let mut bad = a.seal(&json!({"t": "x"})); bad[0] ^= 1;
        assert!(b.open(&bad).is_err());
    }
    #[test]
    fn whose_code_is_shown() {
        // The usual first time, a phone that forgot this computer, and one whose app is new although an older phone is still listed.
        assert!(heard(false, true, false, false) && heard(true, false, false, false) && heard(false, false, false, false));
        // After a "no" strangers wait; a phone that is known or waited for does not.
        assert!(!heard(false, false, true, false) && heard(true, false, true, false) && heard(false, true, true, false));
        // Another phone's code on the screen is never replaced: it could be confirmed by mistake.
        assert!(!heard(true, true, false, true));
    }
    #[test]
    fn a_call_is_asked_for_in_few_words() {
        assert_eq!(call_port(b"PMCALL1:40123"), Some(40123));
        for bad in [&b"PMCALL1:80"[..], b"PMCALL1:", b"PMCALL1:70000", b"PMCALL1:-1", b"PMPROBE1", b"PMCALL1:40123 ", b"\xff\xfe"] { assert_eq!(call_port(bad), None) }
    }
    #[test]
    fn networks_have_somebody_in_them() {
        for (ip, all) in networks() { assert!(!ip.is_loopback() && ip != all && u32::from(all) > u32::from(ip), "{ip} {all}") }
    }
    /// A phone that can't get in is called, and then speaks first, as always.
    #[tokio::test]
    async fn a_phone_that_waits_is_called() {
        let door = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
        let port = door.local_addr().unwrap().port();
        call(std::net::Ipv4Addr::LOCALHOST.into(), port);
        call(std::net::Ipv4Addr::LOCALHOST.into(), port); // (at once again: not heard)
        let (mut s, _) = tokio::time::timeout(Duration::from_secs(3), door.accept()).await.unwrap().unwrap();
        write_frame(&mut s, json!({"v": 1, "c": B64.encode([0u8; 32])}).to_string().as_bytes()).await.unwrap();
        let hello = Hello::from_json(&serde_json::from_slice(&read_frame(&mut s).await.unwrap()).unwrap()).unwrap();
        assert_eq!((hello.kind.as_str(), hello.n.len()), ("desktop", 32));
        assert!(tokio::time::timeout(Duration::from_millis(300), door.accept()).await.is_err());
    }
    #[test]
    fn wire_song_roundtrip() {
        let s = Song { id: "abc".into(), title: "T".into(), artists: vec![Ref { name: "A".into(), id: Some("UC1".into()) }], album: None, duration: Some(200), thumbnail: Some("https://x".into()) };
        assert_eq!(wire_to_song(&song_to_wire(&s)).unwrap(), s);
        assert!(wire_to_song(&json!({"id": "content://media/1", "title": "x"})).is_none());
    }
}

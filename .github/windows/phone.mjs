// phone.mjs [name]: a small phone for the check of the Windows version. It speaks "devices nearby" as the real one does
// (app/…/net/LinkProtocol.kt): hears the computer's beacon, comes in — or, where a firewall lets nobody in, asks to be called —,
// pairs, sends a library and what it plays. What happens is told on the standard output, a line each.
import net from 'node:net'; import dgram from 'node:dgram'; import crypto from 'node:crypto';
const say = (...a) => console.log(...a), sleep = ms => new Promise(ok => setTimeout(ok, ms));
const b64 = b => Buffer.from(b).toString('base64'), un = s => Buffer.from(s, 'base64'), sha = b => crypto.createHash('sha256').update(b).digest();
const hkdf = (salt, ikm, info, n) => Buffer.from(crypto.hkdfSync('sha256', ikm, salt, Buffer.from(info), n));
const name = process.argv[2] || 'Test phone', id = crypto.randomBytes(12).toString('hex'), key = crypto.createECDH('prime256v1'); key.generateKeys();

// ---------- finding the computer ----------
const ear = dgram.createSocket({ type: 'udp4', reuseAddr: true }); await new Promise(ok => ear.bind(47720, ok));
const beacon = await new Promise((ok, no) => {
  setTimeout(() => no(new Error('no beacon was heard')), 40000);
  ear.on('message', (m, from) => { try { const o = JSON.parse(m); if (o.pm === 1 && o.pair) ok({ from, port: o.p, name: o.pair.name }); } catch { } });
});
say('beacon', beacon.from.address, beacon.from.port, beacon.name);
const dial = ms => new Promise((ok, no) => { const s = net.connect({ host: beacon.from.address, port: beacon.port }); s.setTimeout(ms, () => { s.destroy(); no(new Error('timeout')); }); s.on('connect', () => { s.setTimeout(0); ok(s); }); s.on('error', no); });
const called = () => new Promise((ok, no) => {
  const door = net.createServer(s => { clearInterval(again); door.close(); ok(s); });
  let again; door.listen(0, '0.0.0.0', () => { const ask = () => ear.send(`PMCALL1:${door.address().port}`, beacon.from.port, beacon.from.address); ask(); again = setInterval(ask, 1300); });
  setTimeout(() => { clearInterval(again); door.close(); no(new Error('the computer did not call')); }, 9000);
});
async function reach() {
  try { const s = await dial(1500); say('way direct'); return s; } catch (e) { say('way direct is shut:', e.code || e.message); }
  const s = await called(); say('way called by', s.remoteAddress); return s;
}

// ---------- a session ----------
async function open(pair) {
  const s = await reach(); s.setNoDelay(true); const frames = [], wake = []; let buf = Buffer.alloc(0), shut = false; const up = () => wake.splice(0).forEach(f => f());
  s.on('data', d => { buf = Buffer.concat([buf, d]); while (buf.length >= 4 && buf.length >= 4 + buf.readUInt32BE(0)) { const n = buf.readUInt32BE(0); frames.push(buf.subarray(4, 4 + n)); buf = buf.subarray(4 + n); } up(); });
  s.on('close', () => { shut = true; up(); }); s.on('error', () => { });
  const raw = d => { const h = Buffer.alloc(4); h.writeUInt32BE(d.length); s.write(Buffer.concat([h, d])); };
  const frame = async (ms = 15000) => { const end = Date.now() + ms; while (!frames.length) { if (shut) return null; if (Date.now() > end) return undefined; await new Promise(ok => { wake.push(ok); setTimeout(ok, 200); }); } return frames.shift(); };
  const eph = crypto.createECDH('prime256v1'); eph.generateKeys(); const n = crypto.randomBytes(32), spk = key.getPublicKey(), epk = eph.getPublicKey();
  const mine = Buffer.from(JSON.stringify({ v: 1, id, name: pair ? name : '', kind: 'phone', spk: b64(spk), epk: b64(epk), n: b64(n), pair }));
  raw(Buffer.from(JSON.stringify({ v: 1, c: b64(sha(mine)) }))); const them = JSON.parse(await frame()); raw(mine);
  const lp = b => Buffer.concat([Buffer.from([b.length >> 8, b.length & 255]), b]), told = (i, a, b, c) => Buffer.concat([lp(Buffer.from(i)), lp(a), lp(b), lp(c)]);
  const th = sha(Buffer.concat([Buffer.from('PMLINK1'), told(id, spk, epk, n), told(them.id, un(them.spk), un(them.epk), un(them.n))]));
  const ikm = Buffer.concat([eph.computeSecret(un(them.epk)), key.computeSecret(un(them.spk))]), keys = hkdf(th, ikm, 'pm-link-v1 keys', 64), tx = keys.subarray(0, 32), rx = keys.subarray(32);
  let nt = 0n, nr = 0n; const nonce = i => { const b = Buffer.alloc(12); b.writeBigUInt64BE(i, 4); return b; };
  return {
    code: String(hkdf(th, ikm, 'pm-link-v1 sas', 4).readUInt32BE(0) % 1000000).padStart(6, '0'), close: () => s.destroy(),
    send(o) { const c = crypto.createCipheriv('aes-256-gcm', tx, nonce(nt++)), e = Buffer.concat([c.update(JSON.stringify(o)), c.final()]); raw(Buffer.concat([e, c.getAuthTag()])); },
    async receive(ms) { const f = await frame(ms); if (!f) return f; const d = crypto.createDecipheriv('aes-256-gcm', rx, nonce(nr++)); d.setAuthTag(f.subarray(f.length - 16)); return JSON.parse(Buffer.concat([d.update(f.subarray(0, f.length - 16)), d.final()])); },
  };
}

let s = await open(true); say('code', s.code);
const yes = await s.receive(60000); if (!yes?.ok) { say('refused'); process.exit(1); }
s.send({ t: 'pair', ok: true }); say('paired'); await sleep(600); s.close(); await sleep(1200);

// Known now: an ordinary session, with a small library, a month of listening, and a song that plays.
const songs = [['dQw4w9WgXcQ', 'Never Gonna Give You Up', 'Rick Astley', 213], ['9bZkp7q19f0', 'Gangnam Style', 'PSY', 252], ['kJQP7kiw5Fk', 'Despacito', 'Luis Fonsi', 281], ['fJ9rUzIMcZQ', 'Bohemian Rhapsody', 'Queen', 354], ['hTWKbfoikeg', 'Smells Like Teen Spirit', 'Nirvana', 278], ['YQHsXMglC9A', 'Hello', 'Adele', 366], ['JGwWNGJdvx8', 'Shape of You', 'Ed Sheeran', 263], ['djV11Xbc914', 'Take On Me', 'a-ha', 243]]
  .map(([i, title, artist, duration]) => ({ id: i, title, artists: [{ n: artist }], duration, thumb: `https://i.ytimg.com/vi/${i}/hqdefault.jpg` }));
s = await open(false); let m = await s.receive(); if (!m) { say('no session'); process.exit(1); } say('session', m.t);
const now = Date.now(), day = 86400000, plays = []; let r = 7; const dice = n => (r = r * 48271 % 2147483647) % n;
for (let d = 27; d >= 0; d--) for (let k = 2 + dice(14); k > 0; k--) { const x = songs[Math.min(dice(songs.length), dice(songs.length))]; plays.push([x.id, now - d * day - dice(day - 7200000) - 7200000 * !d, x.duration * 1000]); }
s.send({ t: 'info', name }); s.send({ t: 'sync', cats: ['likes', 'playlists', 'stats'], likes: songs.map((x, i) => [x, now - i * 1000]), unlikes: [], pldel: [], pl_songs: Object.fromEntries(songs.map(x => [x.id, x])), plays,
  playlists: ['Evening road', 'Morning coffee', 'Focus'].map((n, i) => ({ uid: 'check' + i, name: n, desc: '', created: now, modified: now, songs: songs.slice(i, i + 4) })) });
s.send({ t: 'state', playing: true, pos: 42000, dur: 213000, vol: .6, song: songs[0] }); say('library sent');
const end = Date.now() + 1000 * (process.env.STAY || 60); while (Date.now() < end) { m = await s.receive(20000); if (!m) break; if (m.t === 'cmd') say('command', m.c); }
say('done'); process.exit(0);

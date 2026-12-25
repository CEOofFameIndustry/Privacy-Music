// check.mjs <the app's folder> <folder for pictures> [command that runs the phone …]: the packed app on a real Windows. It starts, draws its
// pages without a mistake, and pairs with the phone (phone.mjs) over the dialog a person would use.
import { spawn, spawnSync } from 'node:child_process'; import { mkdirSync, rmSync, writeFileSync } from 'node:fs'; import { join } from 'node:path';
const [, , dir, out, ...phone] = process.argv, PORT = 9222, sleep = ms => new Promise(ok => setTimeout(ok, ms)); mkdirSync(out, { recursive: true }); let bad = 0;
const ok = (what, v, more = '') => { if (!v) bad++; console.log(v ? '  ok  ' : ' FAIL ', what, more); };
if (!process.env.CI) throw new Error('this begins with an empty library: only for a machine that is thrown away');
const home = join(process.env.APPDATA, 'privacy-music'), data = join(home, 'data'); rmSync(home, { recursive: true, force: true }); mkdirSync(data, { recursive: true }); writeFileSync(join(data, 'settings.json'), JSON.stringify({ link: true, ui_language: 'uk', library_width: 300 }));
const app = spawn(join(dir, 'privacy-music.exe'), [], { env: { ...process.env, PM_SIZE: '1300x780', WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: `--remote-debugging-port=${PORT}` }, stdio: 'inherit' }); let gone = null; app.on('exit', c => gone = c ?? 'killed');

// ---------- the page, over the browser's own inspector ----------
let page; for (let i = 0; i < 120 && !page && gone === null; i++) { await sleep(500); page = await fetch(`http://127.0.0.1:${PORT}/json`).then(r => r.json()).then(l => l.find(t => t.type === 'page')).catch(() => null); }
if (!page) { console.log(' FAIL  no window within a minute, the app', gone === null ? 'still runs' : 'ended with ' + gone); process.exit(1); }
const ws = new WebSocket(page.webSocketDebuggerUrl); await new Promise((y, n) => { ws.onopen = y; ws.onerror = n; }); let n = 0; const waits = new Map(), wrong = [];
ws.onmessage = e => { const m = JSON.parse(e.data); if (m.id) { waits.get(m.id)?.(m); waits.delete(m.id); } else if (m.method === 'Runtime.exceptionThrown') wrong.push(m.params.exceptionDetails.exception?.description?.slice(0, 300) || m.params.exceptionDetails.text); else if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') wrong.push(m.params.entry.text.slice(0, 200) + ' ' + (m.params.entry.url || '').slice(0, 120)); };
const cdp = (method, params = {}) => new Promise(y => { waits.set(++n, y); ws.send(JSON.stringify({ id: n, method, params })); });
const js = async text => { const r = await cdp('Runtime.evaluate', { expression: text, returnByValue: true, awaitPromise: true }); if (r.result.exceptionDetails) throw new Error(text.slice(0, 90) + ' → ' + r.result.exceptionDetails.exception?.description); return r.result.result.value; };
const until = async (text, ms = 15000) => { const end = Date.now() + ms; while (Date.now() < end) { const v = await js(text).catch(() => null); if (v) return v; await sleep(150); } return null; };
const shot = async name => { const r = await cdp('Page.captureScreenshot', { format: 'png' }); writeFileSync(join(out, name + '.png'), Buffer.from(r.result.data, 'base64')); };
const press = (sel, i = 0) => js(`(()=>{const e=[...document.querySelectorAll(${JSON.stringify(sel)})].filter(x=>x.offsetWidth).at(${i});if(!e)return false;e.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true}));e.click();return true})()`);
/** The whole screen, the window's frame included. */
const screen = name => spawnSync('powershell', ['-NoProfile', '-Command', `Add-Type -AssemblyName System.Windows.Forms,System.Drawing;$b=[System.Windows.Forms.SystemInformation]::VirtualScreen;$i=New-Object Drawing.Bitmap $b.Width,$b.Height;$g=[Drawing.Graphics]::FromImage($i);$g.CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size);$i.Save('${join(process.cwd(), out, name + '.png')}')`]);
/** Pictures a second and the longest pause while something moves. */
const smooth = async (what, act) => { const r = JSON.parse(await js(`new Promise(end=>{const g=[];let p=performance.now();const t0=p,f=()=>{const t=performance.now();g.push(t-p);p=t;t-t0<900?requestAnimationFrame(f):end(JSON.stringify([g.length,Math.round(Math.max(...g))]))};requestAnimationFrame(f);${act}})`)); console.log('       ', what + ':', Math.round(r[0] / .9), 'pictures a second, the longest pause', r[1], 'ms'); };
const click = s => `(()=>{const e=document.querySelector(${JSON.stringify(s)});e.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true}));e.click()})()`;
await cdp('Runtime.enable'); await cdp('Log.enable'); await cdp('Page.enable');

console.log('the window'); ok('the app is drawn', await until("document.querySelector('.app .sidebar')&&document.querySelector('.content .page')&&1", 30000)); await sleep(2500);
ok('its own letters are there', await js("document.fonts.check('700 20px \"PM Display\"')&&document.fonts.check('15px \"PM Text\"')")); ok('all the scripts run', await js("typeof window.pmPace==='number'&&!!document.querySelector('.content').dataset")); console.log('        ', await js('navigator.userAgent')); await shot('1-home');

if (phone.length) {
  console.log('the phone'); const p = spawn(phone[0], phone.slice(1), { stdio: ['ignore', 'pipe', 'inherit'] }), told = []; let done = null; p.on('exit', c => done = c); let rest = '';
  p.stdout.on('data', d => { rest += d; const l = rest.split(/\r?\n/); rest = l.pop(); for (const x of l) { console.log('   ·', x); told.push(x); } });
  const says = async (start, ms = 60000) => { const end = Date.now() + ms; while (Date.now() < end) { const x = told.find(t => t.startsWith(start)); if (x) return x; if (done !== null && !rest) { await sleep(300); return told.find(t => t.startsWith(start)); } await sleep(100); } };
  ok('hears this computer', await says('beacon', 90000)); const way = await says('way called', 20000) || await says('way direct', 1000); ok(process.env.WALL ? 'is called by it: the firewall lets nobody in' : 'comes in', process.env.WALL ? way?.startsWith('way called') : way, way);
  const code = (await says('code', 20000))?.slice(5); const seen = code && await until(`(()=>{const d=document.querySelector('.dialog:not(.leaving) .pair-code');const c=d?.textContent.replace(/\\D/g,'');return c==='${code}'&&c})()`, 6000); ok('the same code on both screens', seen, `${code} / ${seen}`); await shot('2-code');
  await js("[...document.querySelectorAll('.dialog:not(.leaving) button')].find(b=>/Код збігається/.test(b.textContent)).click()"); ok('paired', await says('paired', 20000)); ok('and connected again as a known one', await says('session', 30000)); ok('its library has come', await until("[...document.querySelectorAll('.yl-item')].some(x=>/Evening road/.test(x.textContent))", 15000));
}
console.log('the pages'); const tabs = ['home', 'search', 'stats', 'settings']; await press('.side-tabs button', 0); await sleep(3500); await shot('3-home'); screen('3-screen');
for (const i of [2, 1, 3]) { await press('.side-tabs button', i); await sleep(i === 2 ? 3000 : 1800); ok(tabs[i], await js("document.querySelector('.content .page').offsetHeight>300")); await shot(`4-${tabs[i]}`); }
if (phone.length) {
  await press('.side-tabs button', 2); await sleep(1500); await smooth('another period in the statistics', click('.seg button:nth-child(2)')); await sleep(900); await shot('5-stats-week');
  if (await press('.p-dev')) { await sleep(1200); await shot('6-devices'); await js("document.querySelector('.app').dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}));document.querySelector('.scrim')?.click();0"); await sleep(600); }
  await js("[...document.querySelectorAll('.yl-item')].find(x=>/Evening road/.test(x.textContent)).click()"); await sleep(1800); await shot('7-playlist'); await smooth('scrolling', "let y=0;const c=document.querySelector('.content'),go=()=>{c.scrollTop=y+=9;y<700&&requestAnimationFrame(go)};go()");
}
ok('nothing went wrong in the scripts', wrong.length === 0, wrong.slice(0, 5).join(' | '));
ok('the app still runs', gone === null, gone ?? ''); app.kill(); console.log(bad ? bad + ' FAILED' : 'all right'); process.exit(bad ? 1 : 0);

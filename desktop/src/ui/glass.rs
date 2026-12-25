//! Liquid glass on Linux.
//!
//! WebKit can blur what lies under an element, but not bend it. The bent rim, which makes a sheet look like glass and not like
//! fog, is drawn here: after the web view has drawn the page into the window, a small shader goes over the rims of the glass
//! things (`set`: where they are, told by assets/glass.js). The curved edge throws in a squeezed, mirrored picture of what lies
//! around it, a little of it split into colours, and catches the light: a steady one from above, and the pointer's.
//!
//! Only the rims are touched, so it costs next to nothing. Without OpenGL 3 (or with the switch off) the page draws plain rims itself.
use gtk::{gdk, glib, prelude::*};
use std::cell::{Cell, RefCell};
use std::ffi::{c_char, c_float, c_int, c_uint, c_void, CString};

/// One glass thing, in the page's pixels. `over`: what lies on top of it (nothing is drawn there).
#[derive(Clone, PartialEq, Debug)]
struct Shape { at: [f32; 4], round: f32, over: Vec<[f32; 5]> }
struct Seen { shape: Shape, since: i64 }

thread_local! {
    static SHAPES: RefCell<Vec<Seen>> = const { RefCell::new(Vec::new()) };
    static PAINTER: RefCell<Option<(usize, Option<Painter>)>> = const { RefCell::new(None) };
    /// How large the page was when it told where they lie (its own pixels: the interface may be scaled in Settings).
    static PAGE: Cell<(f32, f32)> = const { Cell::new((0.0, 0.0)) };
    /// Where the pointer is (the page's pixels).
    static POINTER: Cell<(f32, f32)> = const { Cell::new((-9999.0, -9999.0)) };
    static ON: Cell<bool> = const { Cell::new(true) };
    /// Light page: the glass is lit from behind instead of in front.
    static PALE: Cell<bool> = const { Cell::new(false) };
    static WORKS: Cell<Option<bool>> = const { Cell::new(None) };
}
/// A new rim comes up within this time (µs).
const RISE: i64 = 220_000;
/// Width of the curved rim, and how far out it looks (page pixels).
const RIM: f32 = 13.0;
const REACH: f32 = 30.0;
/// The pointer lights rims this near.
const GLOW: f32 = 190.0;

/// Can it be drawn here? (Known after the first picture.)
pub fn works() -> Option<bool> { WORKS.get() }
pub fn turn(on: bool, pale: bool) { ON.set(on); PALE.set(pale); super::smooth::again() }

/// "W,H|x,y,w,h,r;…|x,y,w,h,r;…": the size of the page, then the glass things from back to front, then what lies over all of them
/// (a hint). After a thing, "!x,y,w,h,r": a part of it that stands proud of the rim (a cover, a button).
pub fn set(told: &str) {
    let mut told = told.split('|');
    let mut size = told.next().unwrap_or("").split(',').filter_map(|n| n.parse().ok());
    PAGE.set((size.next().unwrap_or(0.0), size.next().unwrap_or(0.0)));
    let shapes = shapes(told.next().unwrap_or(""), told.next().unwrap_or(""));
    let now = glib::monotonic_time();
    SHAPES.with_borrow_mut(|old| {
        let new = shapes.into_iter().map(|s| { let since = old.iter().find(|o| o.shape.at == s.at).map_or(now, |o| o.since); Seen { shape: s, since } }).collect();
        *old = new;
    });
    super::smooth::again();
}
fn shapes(list: &str, hints: &str) -> Vec<Shape> {
    let box_ = |s: &str| -> Option<[f32; 5]> { s.split(',').filter_map(|n| n.parse().ok()).collect::<Vec<f32>>().try_into().ok() };
    let mut all: Vec<([f32; 5], Vec<[f32; 5]>)> = vec![];
    for s in list.split(';') {
        match s.strip_prefix('!') { Some(s) => if let (Some(b), Some(last)) = (box_(s), all.last_mut()) { last.1.push(b) }, None => if let Some(b) = box_(s) { all.push((b, vec![])) } }
    }
    let hints: Vec<[f32; 5]> = hints.split(';').filter_map(box_).collect();
    let meet = |a: &[f32; 5], b: &[f32; 5]| a[0] < b[0] + b[2] && b[0] < a[0] + a[2] && a[1] < b[1] + b[3] && b[1] < a[1] + a[3];
    all.iter().enumerate().map(|(i, (s, own))| Shape { at: [s[0], s[1], s[2], s[3]], round: s[4].min(s[2] / 2.0).min(s[3] / 2.0),
        over: hints.iter().chain(all[i + 1..].iter().map(|o| &o.0)).filter(|o| meet(s, o)).chain(own).take(MOST).copied().collect() }).collect()
}
/// So many things on top of one are looked at.
const MOST: usize = 6;

pub fn attach(view: &webkit2gtk::WebView) {
    view.connect_local("draw", true, |v| {
        if let (Ok(w), Ok(cr)) = (v[0].get::<gtk::Widget>(), v[1].get::<gtk::cairo::Context>()) { paint(&w, &cr) }
        Some(false.to_value())
    });
    // The rims near the pointer follow it. (Only what is already drawn is drawn again; the page has nothing to do.)
    view.connect_motion_notify_event(|v, e| { let (x, y) = e.position(); moved(v, x as f32, y as f32); glib::Propagation::Proceed });
    view.connect_leave_notify_event(|v, _| { moved(v, -9999.0, -9999.0); glib::Propagation::Proceed });
}
/// How many of the window's pixels one of the page's takes; None while the window has another size than the page knew (then what was
/// told is no longer true).
fn zoom(view: &impl IsA<gtk::Widget>) -> Option<f32> {
    let ((pw, ph), (w, h)) = (PAGE.get(), (view.allocated_width() as f32, view.allocated_height() as f32));
    if pw < 1.0 || ph < 1.0 { return None }
    let k = w / pw;
    ((h / ph - k).abs() * ph < 2.0 * k.max(1.0)).then_some(k)
}
fn moved(view: &webkit2gtk::WebView, x: f32, y: f32) {
    let Some(k) = zoom(view) else { return };
    let (x, y) = (x / k, y / k);
    let was = POINTER.replace((x, y));
    let near = |p: (f32, f32)| SHAPES.with_borrow(|s| s.iter().any(|s| {
        let [l, t, w, h] = s.shape.at;
        let (dx, dy) = ((l - p.0).max(p.0 - l - w).max(0.0), (t - p.1).max(p.1 - t - h).max(0.0));
        dx.hypot(dy) < GLOW && (dx > 0.0 || dy > 0.0 || (p.0 - l).min(l + w - p.0).min(p.1 - t).min(t + h - p.1) < GLOW)
    }));
    if ON.get() && WORKS.get() == Some(true) && (near(was) || near((x, y))) { super::smooth::again() }
}

fn paint(view: &gtk::Widget, cr: &gtk::cairo::Context) {
    if !ON.get() || SHAPES.with_borrow(|s| s.is_empty()) && WORKS.get().is_some() { return }
    // Drawn by OpenGL straight into the window? Otherwise there is nothing to work on.
    let Some(context) = gdk::GLContext::current() else { WORKS.set(Some(false)); return };
    let id = context.as_ptr() as usize;
    PAINTER.with_borrow_mut(|p| {
        if p.as_ref().is_none_or(|p| p.0 != id) {
            // SAFETY: the context is current.
            *p = Some((id, unsafe { Painter::new(&context) }));
        }
        let painter = p.as_mut().and_then(|p| p.1.as_mut());
        WORKS.set(Some(painter.is_some()));
        let Some(painter) = painter else { return };
        let Some(k) = zoom(view) else { return };
        let dots = view.scale_factor() as f32;
        let (size, scale) = ((view.allocated_width() as f32 * dots, view.allocated_height() as f32 * dots), dots * k);
        // Only what has just been drawn anew: elsewhere the rims of the last picture are still there.
        let fresh: Vec<[f32; 4]> = cr.copy_clip_rectangle_list().map(|l| l.iter().map(|r| [r.x() as f32 * dots, r.y() as f32 * dots, r.width() as f32 * dots, r.height() as f32 * dots]).collect()).unwrap_or_else(|_| vec![[0.0, 0.0, size.0, size.1]]);
        let now = glib::monotonic_time();
        let rising = SHAPES.with_borrow(|s| {
            // SAFETY: as above; everything that is changed is put back.
            unsafe { painter.draw(s, &fresh, size, scale, now) };
            s.iter().any(|s| now - s.since < RISE)
        });
        if rising { glib::idle_add_local_once(super::smooth::again); }
    });
}

macro_rules! functions { ($($name:ident($($t:ty),*) $(-> $r:ty)?;)*) => {
    /// The functions of OpenGL that are needed (GTK's own library for them, epoxy, keeps a pointer to each under its name).
    #[allow(non_snake_case)]
    struct Gl { $($name: unsafe extern "C" fn($($t),*) $(-> $r)?,)* }
    impl Gl {
        unsafe fn load() -> Option<Self> {
            let find = |name: &str| {
                let name = CString::new(name).ok()?;
                let p = libc::dlsym(libc::RTLD_DEFAULT, name.as_ptr()) as *const *const c_void;
                if p.is_null() || (*p).is_null() { None } else { Some(*p) }
            };
            #[allow(clippy::missing_transmute_annotations)]
            Some(Gl { $($name: std::mem::transmute(find(concat!("epoxy_gl", stringify!($name)))?),)* })
        }
    }
} }
functions! {
    GetIntegerv(c_uint, *mut c_int); CreateShader(c_uint) -> c_uint; ShaderSource(c_uint, c_int, *const *const c_char, *const c_int); CompileShader(c_uint);
    GetShaderiv(c_uint, c_uint, *mut c_int); GetShaderInfoLog(c_uint, c_int, *mut c_int, *mut c_char); CreateProgram() -> c_uint; AttachShader(c_uint, c_uint); LinkProgram(c_uint);
    GetProgramiv(c_uint, c_uint, *mut c_int); DeleteShader(c_uint); UseProgram(c_uint); GetUniformLocation(c_uint, *const c_char) -> c_int;
    Uniform1f(c_int, c_float); Uniform2f(c_int, c_float, c_float); Uniform4f(c_int, c_float, c_float, c_float, c_float); Uniform1i(c_int, c_int); Uniform4fv(c_int, c_int, *const c_float); Uniform1fv(c_int, c_int, *const c_float);
    GenVertexArrays(c_int, *mut c_uint); BindVertexArray(c_uint); GenTextures(c_int, *mut c_uint); BindTexture(c_uint, c_uint); TexParameteri(c_uint, c_uint, c_int);
    TexImage2D(c_uint, c_int, c_int, c_int, c_int, c_int, c_uint, c_uint, *const c_void); CopyTexSubImage2D(c_uint, c_int, c_int, c_int, c_int, c_int, c_int, c_int); ActiveTexture(c_uint);
    DrawArrays(c_uint, c_int, c_int); Enable(c_uint); Disable(c_uint); IsEnabled(c_uint) -> u8; Scissor(c_int, c_int, c_int, c_int);
}
const TEXTURE_2D: c_uint = 0x0DE1;
const BLEND: c_uint = 0x0BE2;
const SCISSOR: c_uint = 0x0C11;

struct Painter { gl: Gl, program: c_uint, vao: c_uint, copy: c_uint, size: (c_int, c_int), at: Names }
struct Names { win: c_int, rect: c_int, round: c_int, scale: c_int, rise: c_int, light: c_int, pale: c_int, over: c_int, overs: c_int, rounds: c_int }

const CORNERS: &str = "
uniform vec2 win; uniform vec4 rect;
void main() {
    vec2 k = vec2(gl_VertexID == 1 || gl_VertexID == 3 ? 1. : 0., gl_VertexID >= 2 ? 1. : 0.);
    vec2 p = (rect.xy + k * rect.zw) / win * 2. - 1.;
    gl_Position = vec4(p.x, -p.y, 0., 1.);
}";
const RIMS: &str = "
uniform sampler2D page; uniform vec2 win; uniform vec4 rect; uniform float roundness; uniform float scale; uniform float rise;
uniform vec2 light; uniform float pale; uniform int overs; uniform vec4 over[6]; uniform float rounds[6];
out vec4 color;
// How far outside of a rounded box a point is (inside: below zero).
float box(vec2 p, vec2 half_, float r) { vec2 q = abs(p) - half_ + r; return min(max(q.x, q.y), 0.) + length(max(q, 0.)) - r; }
vec3 look(vec2 p) { return texture(page, vec2(p.x, win.y - p.y) / win).rgb; }
void main() {
    vec2 at = vec2(gl_FragCoord.x, win.y - gl_FragCoord.y);
    for (int i = 0; i < overs; i++) if (box(at - over[i].xy - over[i].zw * .5, over[i].zw * .5, rounds[i]) < 1.) discard;
    vec2 mid = rect.zw * .5, p = at - rect.xy - mid;
    float r = roundness, d = box(p, mid, r), rim = RIM * scale;
    float in_ = -d;
    if (d > .5 || in_ > rim) discard;
    vec2 q = abs(p) - mid + r, side = vec2(p.x < 0. ? -1. : 1., p.y < 0. ? -1. : 1.);
    vec2 n = q.x > 0. && q.y > 0. ? normalize(q) * side : (q.x > q.y ? vec2(side.x, 0.) : vec2(0., side.y));
    float t = clamp(in_ / rim, 0., 1.);
    vec3 own = look(at);
    // The curve of the rim: steep at the edge, flat where the sheet begins. What lies outside is thrown in, mirrored and squeezed.
    float far = REACH * scale * (1. - sqrt(1. - t * t));
    vec2 edge = at + n * (in_ + 1.5 * scale);
    vec3 bent = vec3(0.);
    for (int i = 0; i < 4; i++) {
        float k = far * (.82 + .12 * float(i));
        bent += vec3(look(edge + n * k * .9).r, look(edge + n * k).g, look(edge + n * k * 1.1).b);
    }
    bent *= .25;
    float thin = (1. - smoothstep(.35, 1., t)) * .8;
    vec3 c = mix(own, mix(bent, own, .22) * 1.04, thin);
    // Light on the edge: from above on the left, its echo on the other side, and the pointer's own.
    vec2 up = normalize(vec2(-.55, -.84));
    float lit = pow(max(dot(n, up), 0.), 1.7) * .95 + pow(max(dot(n, -up), 0.), 2.6) * .5 + .13;
    vec2 to = light - at; float gone = length(to) / (GLOW * scale);
    float near = pow(max(1. - gone, 0.), 2.) * (.35 + .65 * max(dot(n, to / max(length(to), 1.)), 0.));
    float line = exp(-pow(max(in_ - .6 * scale, 0.) / (.75 * scale), 2.)), soft = exp(-in_ / (4.2 * scale));
    float shine = line * (lit * .62 + near * .9) + soft * (lit * .09 + near * .2);
    c += mix(vec3(1.), vec3(1.), pale) * shine * mix(1., .8, pale);
    // On a pale page the edge needs a breath of shadow to be seen.
    c *= 1. - pale * line * .10 * (1. - lit);
    color = vec4(mix(own, c, rise * clamp(.5 - d, 0., 1.)), 1.);
}";

impl Painter {
    unsafe fn new(context: &gdk::GLContext) -> Option<Self> {
        let gl = Gl::load()?;
        let head = match (context.uses_es(), context.version()) { (true, v) if v >= (3, 0) => "#version 300 es\nprecision highp float;\n", (false, v) if v >= (3, 2) => "#version 150\n", (false, v) if v >= (3, 0) => "#version 130\n", _ => return None };
        let compile = |kind: c_uint, body: &str| {
            let body = body.replace("RIM * scale", &format!("{RIM:.1} * scale")).replace("REACH * scale", &format!("{REACH:.1} * scale")).replace("GLOW * scale", &format!("{GLOW:.1} * scale"));
            let text = CString::new(format!("{head}{body}")).ok()?;
            let s = (gl.CreateShader)(kind);
            (gl.ShaderSource)(s, 1, &text.as_ptr(), std::ptr::null());
            (gl.CompileShader)(s);
            let mut ok = 0; (gl.GetShaderiv)(s, 0x8B81, &mut ok);
            if ok == 0 {
                let mut log = vec![0u8; 600]; let mut n = 0; (gl.GetShaderInfoLog)(s, 599, &mut n, log.as_mut_ptr() as *mut _);
                crate::diag::log(&format!("glass: {}", String::from_utf8_lossy(&log[..n.max(0) as usize])));
                return None;
            }
            Some(s)
        };
        let (v, f) = (compile(0x8B31, CORNERS)?, compile(0x8B30, RIMS)?);
        let program = (gl.CreateProgram)();
        (gl.AttachShader)(program, v); (gl.AttachShader)(program, f); (gl.LinkProgram)(program);
        (gl.DeleteShader)(v); (gl.DeleteShader)(f);
        let mut ok = 0; (gl.GetProgramiv)(program, 0x8B82, &mut ok);
        if ok == 0 { crate::diag::log("glass: the program does not link"); return None }
        let name = |n: &std::ffi::CStr| (gl.GetUniformLocation)(program, n.as_ptr());
        let at = Names { win: name(c"win"), rect: name(c"rect"), round: name(c"roundness"), scale: name(c"scale"), rise: name(c"rise"), light: name(c"light"), pale: name(c"pale"), over: name(c"over"), overs: name(c"overs"), rounds: name(c"rounds") };
        let (mut vao, mut copy) = (0, 0);
        (gl.GenVertexArrays)(1, &mut vao); (gl.GenTextures)(1, &mut copy);
        Some(Painter { gl, program, vao, copy, size: (0, 0), at })
    }

    /// `scale`: dots of the screen in one of the page's pixels. `fresh`: the parts of the window that were just drawn (in dots).
    unsafe fn draw(&mut self, shapes: &[Seen], fresh: &[[f32; 4]], size: (f32, f32), scale: f32, now: i64) {
        let gl = &self.gl;
        let get = |what: c_uint| { let mut v = [0; 4]; (gl.GetIntegerv)(what, v.as_mut_ptr()); v };
        // Only straight into the whole window: anything else is somebody's own picture.
        let view = get(0x0BA2);
        if get(0x8CA6)[0] != 0 || (view[2] as f32 - size.0).abs() > 2.0 || (view[3] as f32 - size.1).abs() > 2.0 { return }
        // GTK remembers what it has set and does not set it again: all of it is put back.
        let (program, vao, unit) = (get(0x8B8D)[0], get(0x85B5)[0], get(0x84E0)[0]);
        (gl.ActiveTexture)(0x84C0);
        let texture = get(0x8069)[0];
        let (blend, scissor, cut) = ((gl.IsEnabled)(BLEND) != 0, (gl.IsEnabled)(SCISSOR) != 0, get(0x0C10));
        (gl.Disable)(BLEND); (gl.Enable)(SCISSOR);
        (gl.UseProgram)(self.program); (gl.BindVertexArray)(self.vao); (gl.BindTexture)(TEXTURE_2D, self.copy);
        let (w, h) = (view[2], view[3]);
        if self.size != (w, h) {
            (gl.TexImage2D)(TEXTURE_2D, 0, 0x8058, w, h, 0, 0x1908, 0x1401, std::ptr::null());
            for (k, v) in [(0x2801, 0x2601), (0x2800, 0x2601), (0x2802, 0x812F), (0x2803, 0x812F)] { (gl.TexParameteri)(TEXTURE_2D, k, v) }
            self.size = (w, h);
        }
        (gl.Uniform2f)(self.at.win, w as f32, h as f32); (gl.Uniform1f)(self.at.scale, scale); (gl.Uniform1f)(self.at.pale, PALE.get() as u8 as f32);
        let p = POINTER.get();
        (gl.Uniform2f)(self.at.light, p.0 * scale, p.1 * scale);
        let around = ((REACH + 6.0) * scale) as c_int;
        for s in shapes {
            let [x, y, sw, sh] = s.shape.at.map(|v| v * scale);
            // The picture around and under it, as it is now: a thing on top sees the rims of what is below.
            let (l, t) = ((x as c_int - around).max(0), (y as c_int - around).max(0));
            let (r, b) = (((x + sw) as c_int + around).min(w), ((y + sh) as c_int + around).min(h));
            if r <= l || b <= t { continue }
            let parts: Vec<[c_int; 4]> = fresh.iter().filter_map(|f| {
                let (fl, ft, fr, fb) = (f[0].max(x.floor()), f[1].max(y.floor()), (f[0] + f[2]).min((x + sw).ceil()), (f[1] + f[3]).min((y + sh).ceil()));
                (fr > fl && fb > ft).then(|| [fl as c_int, h - fb.ceil() as c_int, (fr - fl).ceil() as c_int, (fb - ft).ceil() as c_int])
            }).collect();
            if parts.is_empty() { continue }
            (gl.CopyTexSubImage2D)(TEXTURE_2D, 0, l, h - b, l, h - b, r - l, b - t);
            (gl.Uniform4f)(self.at.rect, x, y, sw, sh); (gl.Uniform1f)(self.at.round, s.shape.round * scale);
            let k = ((now - s.since) as f32 / RISE as f32).clamp(0.0, 1.0);
            (gl.Uniform1f)(self.at.rise, k * k * (3.0 - 2.0 * k));
            let (mut over, mut rounds) = ([0f32; 4 * MOST], [0f32; MOST]);
            for (i, o) in s.shape.over.iter().enumerate() { for k in 0..4 { over[i * 4 + k] = o[k] * scale } rounds[i] = o[4] * scale }
            (gl.Uniform1i)(self.at.overs, s.shape.over.len() as c_int);
            (gl.Uniform4fv)(self.at.over, MOST as c_int, over.as_ptr()); (gl.Uniform1fv)(self.at.rounds, MOST as c_int, rounds.as_ptr());
            for [x, y, w, h] in parts { (gl.Scissor)(x, y, w, h); (gl.DrawArrays)(5, 0, 4); }
        }
        (gl.Scissor)(cut[0], cut[1], cut[2], cut[3]);
        (gl.BindTexture)(TEXTURE_2D, texture as c_uint); (gl.ActiveTexture)(unit as c_uint);
        (gl.BindVertexArray)(vao as c_uint); (gl.UseProgram)(program as c_uint);
        if blend { (gl.Enable)(BLEND) }
        if !scissor { (gl.Disable)(SCISSOR) }
    }
}

#[cfg(test)]
mod tests {
    use super::shapes;
    #[test]
    fn what_lies_on_top_is_left_alone() {
        let s = shapes("0,0,100,40,60;!10,10,20,20,10;200,0,50,50,9;80,10,60,60,12;rubbish;1,2", "210,40,30,20,5");
        // The menu (last) lies on the first one only, which has a button of its own; a radius never exceeds half of the thing.
        // The hint lies over the second.
        assert_eq!(s.iter().map(|s| s.over.len()).collect::<Vec<_>>(), [2, 1, 0]);
        assert_eq!((s[0].round, s[0].over[1]), (20.0, [10.0, 10.0, 20.0, 20.0, 10.0]));
        assert!(shapes("", "").is_empty());
    }
}

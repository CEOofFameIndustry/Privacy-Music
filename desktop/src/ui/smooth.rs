//! Smooth movement on Linux.
//!
//! GTK 3 draws a window by its own clock, 60 times a second whatever the screen can do, and WebKit keeps a page "near 60"
//! (72 on a 144 Hz screen). The two never meet, so movement stutters. Here the window is drawn as soon as the web view has a
//! new picture, but no more often than wanted: at the screen's own rate, or near 60 (Settings → Appearance).
use gtk::{gdk, glib, prelude::*};
use std::cell::{Cell, RefCell};
use std::time::Duration;

thread_local! {
    /// WebKit's own way of saying "there is a new picture".
    static TOLD: Cell<Option<unsafe extern "C" fn(*mut gtk::ffi::GtkWidget, *const gtk::cairo::ffi::cairo_region_t)>> = const { Cell::new(None) };
    /// When the last picture was drawn, and the least time between two (µs).
    static DRAWN: Cell<i64> = const { Cell::new(0) };
    static GAP: Cell<i64> = const { Cell::new(16_000) };
    /// The drawing that is to come.
    static NEXT: RefCell<Option<glib::SourceId>> = const { RefCell::new(None) };
    /// When the picture was drawn that has not been shown yet (0: it has).
    static ASKED: Cell<i64> = const { Cell::new(0) };
    static FULL: Cell<bool> = const { Cell::new(true) };
    static VIEW: RefCell<Option<gtk::Widget>> = const { RefCell::new(None) };
    /// What is to be drawn then.
    static DUE: RefCell<Option<gtk::cairo::Region>> = const { RefCell::new(None) };
}
/// Pictures a second the screen can show (for the settings).
pub static SCREEN: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(60);

/// How often a page is drawn on a screen of `hz`: as often as it can show, or — as WebKit does it — the nearest whole part
/// of that to 60.
fn rate(hz: f64, full: bool) -> f64 {
    if hz < 30.0 { return 60.0 }
    if full || hz <= 61.0 { return hz }
    let k = hz / 60.0;
    hz / if k.fract() <= 0.5 { k.floor() } else { k.ceil() }
}

/// Draws `view` by its pictures from now on. Once, when the window is made.
pub fn attach(view: &webkit2gtk::WebView, full: bool) {
    set(view, full);
    // SAFETY: a widget's first field is its class, and `queue_draw_region` is that class's public "please redraw me". It is
    // replaced once, on the thread all of GTK lives on, by one that calls it first.
    unsafe {
        let class = (*(view.as_ptr() as *mut glib::gobject_ffi::GTypeInstance)).g_class as *mut gtk::ffi::GtkWidgetClass;
        if TOLD.get().is_some() || (*class).queue_draw_region.is_none() { return }
        TOLD.set((*class).queue_draw_region);
        (*class).queue_draw_region = Some(told);
    }
    VIEW.set(Some(view.clone().upcast()));
    view.connect_draw(|_, _| { DRAWN.set(glib::monotonic_time()); glib::Propagation::Proceed });
    // Another screen, another rate.
    if let Some(top) = view.toplevel() {
        let v = view.clone();
        top.connect_configure_event(move |_, _| { measure(&v); false });
        top.connect_unmap(|_| shown::forget());
    }
}

/// `full`: the screen's own rate; else near 60. (Pictures come at the new rate at once; the page itself works slower only from the
/// next start on — WebKit never goes back to a lower rate.)
pub fn set(view: &webkit2gtk::WebView, full: bool) {
    FULL.set(full);
    measure(view);
    #[allow(clippy::missing_transmute_annotations)]
    // SAFETY: WebKit 2.42's own switches, looked up by name because older ones don't have them (then nothing is done).
    unsafe {
        use std::ffi::{c_char, c_int, c_void, CStr};
        let find = |name: &CStr| { let p = libc::dlsym(libc::RTLD_DEFAULT, name.as_ptr()); (!p.is_null()).then_some(p) };
        let (Some(all), Some(len), Some(get), Some(id), Some(put), Some(free)) = (find(c"webkit_settings_get_all_features"), find(c"webkit_feature_list_get_length"),
            find(c"webkit_feature_list_get"), find(c"webkit_feature_get_identifier"), find(c"webkit_settings_set_feature_enabled"), find(c"webkit_feature_list_unref")) else { return };
        let all: extern "C" fn() -> *mut c_void = std::mem::transmute(all);
        let len: extern "C" fn(*mut c_void) -> usize = std::mem::transmute(len);
        let get: extern "C" fn(*mut c_void, usize) -> *mut c_void = std::mem::transmute(get);
        let id: extern "C" fn(*mut c_void) -> *const c_char = std::mem::transmute(id);
        let put: extern "C" fn(*mut c_void, *mut c_void, c_int) = std::mem::transmute(put);
        let free: extern "C" fn(*mut c_void) = std::mem::transmute(free);
        use webkit2gtk::WebViewExt;
        let Some(settings) = WebViewExt::settings(view) else { return };
        let list = all();
        if list.is_null() { return }
        for i in 0..len(list) {
            let f = get(list, i);
            if CStr::from_ptr(id(f)) == c"PreferPageRenderingUpdatesNear60FPS" { put(settings.as_ptr() as *mut c_void, f, !full as c_int) }
        }
        free(list);
    }
}

fn measure(view: &webkit2gtk::WebView) {
    let hz = view.window().and_then(|w| w.display().monitor_at_window(&w)).map_or(60.0, |m| m.refresh_rate() as f64 / 1000.0);
    SCREEN.store(hz.round() as u32, std::sync::atomic::Ordering::Relaxed);
    // At full rate the screen's own answers are the measure where it gives any (Wayland). Near 60 this is what keeps it there.
    let full = FULL.get();
    GAP.set(if full && shown::told() { 0 } else { (1e6 / rate(hz, full) * if full { 0.9 } else { 0.97 }) as i64 });
}

/// The web view has a new picture. GTK would mark the place and draw it by its own clock too, so that pictures came from two clocks
/// at uneven moments: nothing is marked before the moment it is drawn.
unsafe extern "C" fn told(w: *mut gtk::ffi::GtkWidget, region: *const gtk::cairo::ffi::cairo_region_t) {
    let new = gtk::cairo::Region::from_raw_none(region as *mut _);
    DUE.with_borrow_mut(|due| match due { Some(r) => { let _ = r.union(&new); } None => *due = Some(new.copy()) });
    soon(&glib::translate::from_glib_none(w));
}

/// Draws what is due as soon as it is its turn: after the last picture was shown, and no more often than wanted.
fn soon(view: &gtk::Widget) {
    if NEXT.with_borrow(|n| n.is_some()) { return }
    let (asked, now) = (ASKED.get(), glib::monotonic_time());
    // Not shown yet. On another workspace, or put away, it never is: one picture a second then, for the page waits for its pictures
    // and the app for the page.
    let wait = if asked > 0 { asked + 1_000_000 - now } else { DRAWN.get() + GAP.get() - now };
    let v = view.clone();
    let draw = move || {
        NEXT.with_borrow_mut(|n| n.take());
        if let Some(top) = v.toplevel().and_then(|t| t.window()) {
            // Asked before it is drawn: the request goes out with the picture.
            let (told, before) = (shown::ask(&top), DRAWN.get());
            // SAFETY: the class's own "please redraw me", then what is marked is drawn, now. Not inside another drawing: this runs
            // from the main loop.
            unsafe {
                if let (Some(f), Some(r)) = (TOLD.get(), DUE.take()) { f(v.as_ptr(), r.to_raw_none()) }
                #[allow(deprecated)]
                gdk::ffi::gdk_window_process_updates(top.as_ptr(), glib::ffi::GTRUE);
            }
            // (Nothing was drawn: then there is nothing to wait for.)
            ASKED.set(if told && DRAWN.get() != before { DRAWN.get() } else { 0 });
        }
        glib::ControlFlow::Break
    };
    // Exactly the priority GTK draws at itself, below that of the window system's events. Before anything more urgent GDK is
    // still in the middle of reading those when this runs, and drawing — which reads them too — would wait for it for ever.
    let when: glib::Priority = unsafe { glib::translate::from_glib(gdk::ffi::GDK_PRIORITY_REDRAW) };
    // The main loop counts in whole milliseconds.
    let id = match (wait + 500) / 1000 {
        ms if ms > 0 => glib::source::timeout_add_local_full(Duration::from_millis(ms as u64), when, draw),
        _ => glib::source::idle_add_local_full(when, draw),
    };
    NEXT.set(Some(id));
}

/// Draws the page's last picture once more (what is drawn over it has changed: glass.rs).
pub fn again() {
    let Some(view) = VIEW.with_borrow(|v| v.clone()) else { return };
    let all = gtk::cairo::Region::create_rectangle(&gtk::cairo::RectangleInt::new(0, 0, view.allocated_width(), view.allocated_height()));
    // SAFETY: a widget of ours, a region of ours.
    unsafe { told(view.as_ptr(), all.to_raw_none()) }
}

/// Wayland says when a picture has been shown (`wl_surface.frame`). GTK keeps that to itself, so it is asked for here.
mod shown {
    use super::*;
    use std::ffi::{c_int, c_void, CStr};
    type Proxy = *mut c_void;
    #[repr(C)]
    struct Listener { done: unsafe extern "C" fn(*mut c_void, Proxy, u32) }
    static LISTENER: Listener = Listener { done };
    struct Api {
        surface: unsafe extern "C" fn(*mut gdk::ffi::GdkWindow) -> Proxy,
        request: unsafe extern "C" fn(Proxy, u32, *const c_void, ...) -> Proxy,
        listen: unsafe extern "C" fn(Proxy, *const Listener, *mut c_void) -> c_int,
        destroy: unsafe extern "C" fn(Proxy),
        callback: *const c_void,
    }
    thread_local! {
        /// The library's functions, by name: GTK may be built without Wayland, and on X11 there is nothing to ask.
        static API: Option<Api> = {
            let wayland = gdk::Display::default().is_some_and(|d| d.type_().name() == "GdkWaylandDisplay");
            // SAFETY: names and types as in wayland-client-core.h and gdkwaylandwindow.h.
            #[allow(clippy::missing_transmute_annotations)]
            unsafe {
                let find = |name: &CStr| { let p = libc::dlsym(libc::RTLD_DEFAULT, name.as_ptr()); (!p.is_null()).then_some(p) };
                (|| Some(Api {
                    surface: std::mem::transmute(find(c"gdk_wayland_window_get_wl_surface")?),
                    request: std::mem::transmute(find(c"wl_proxy_marshal_constructor")?),
                    listen: std::mem::transmute(find(c"wl_proxy_add_listener")?),
                    destroy: std::mem::transmute(find(c"wl_proxy_destroy")?),
                    callback: find(c"wl_callback_interface")?,
                }))().filter(|_| wayland)
            }
        };
        /// Asked and not answered yet: the surface, and the question.
        static OPEN: Cell<(Proxy, Proxy)> = const { Cell::new((std::ptr::null_mut(), std::ptr::null_mut())) };
    }
    /// Asks to be told when the next picture of `top` has been shown. False: there is nobody to ask.
    pub fn ask(top: &gdk::Window) -> bool {
        API.with(|api| {
            let Some(api) = api else { return false };
            const FRAME: u32 = 3;
            // SAFETY: `wl_surface.frame(callback)` on the window's own surface, on the thread that reads its events.
            unsafe {
                let surface = (api.surface)(top.as_ptr());
                if surface.is_null() { return false }
                // The last question is still open, and stands for this picture too.
                if OPEN.get().0 == surface { return true }
                forget();
                let c = (api.request)(surface, FRAME, api.callback, std::ptr::null_mut::<c_void>());
                if c.is_null() { return false }
                (api.listen)(c, &LISTENER, surface);
                OPEN.set((surface, c));
                true
            }
        })
    }
    unsafe extern "C" fn done(surface: *mut c_void, callback: Proxy, _: u32) {
        if OPEN.get() != (surface, callback) { return }
        forget();
        // Something waits: its turn is now, not at the end of the second.
        if let Some(id) = NEXT.take() { id.remove() }
        if DUE.with_borrow(|d| d.is_some()) { if let Some(v) = VIEW.with_borrow(|v| v.clone()) { soon(&v) } }
    }
    /// No answer is waited for any more. (A window that was hidden in the tray comes back as another surface.)
    pub fn forget() {
        let (_, callback) = OPEN.replace((std::ptr::null_mut(), std::ptr::null_mut()));
        // SAFETY: asked here, and answered at most once.
        if !callback.is_null() { API.with(|api| if let Some(api) = api { unsafe { (api.destroy)(callback) } }) }
        ASKED.set(0);
    }
    /// Pictures are drawn when the screen asks for them, so no other clock is needed to keep to its rate.
    pub fn told() -> bool { API.with(|a| a.is_some()) }
}

#[cfg(test)]
mod tests {
    use super::rate;
    #[test]
    fn rates_of_screens() {
        assert_eq!([rate(144.0, false), rate(120.0, false), rate(60.0, false), rate(165.0, false).round(), rate(75.0, false)], [72.0, 60.0, 60.0, 55.0, 75.0]);
        assert_eq!([rate(144.0, true), rate(60.0, true), rate(0.0, true)], [144.0, 60.0, 60.0]);
    }
}

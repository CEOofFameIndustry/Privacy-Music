use super::*;
use crate::db;
use crate::model::{fmt_dur, Item, Shelf, Song};

/// A Material Symbols Rounded icon, drawn as an inline SVG path (sharp at any size or interface scale).
#[component]
pub fn Icon(#[props(into)] name: String, #[props(default)] fill: bool, #[props(default)] size: Option<u32>) -> Element {
    let (d, vb) = match super::icon_map::extra(&name, fill) { Some(d) => (d, super::icon_map::VIEWBOX2), None => (super::icon_map::path(&name, fill), super::icon_map::VIEWBOX) };
    let px = size.unwrap_or(22);
    rsx! { svg { class: "ms", width: "{px}", height: "{px}", view_box: vb, "aria-hidden": "true", path { d: "{d}" } } }
}

/// The row above the page: back / forward, the search field, and a note when a new version is out.
#[component]
pub fn TopNav() -> Element {
    let can_back = STACK.read().len() > 1;
    let can_fwd = has_forward();
    let searching = matches!(route(), Route::Search | Route::Results(_));
    rsx! {
        header { class: "topnav",
            div { class: "tn-left",
                button { class: "tn-round", disabled: !can_back, title: tr!("Назад"), onclick: move |_| back(), Icon { name: "chevron_left", size: 24 } }
                button { class: "tn-round", disabled: !can_fwd, title: tr!("Вперед"), onclick: move |_| forward(), Icon { name: "chevron_right", size: 24 } }
                if let Some((_, name, play)) = STUCK.read().clone() {
                    div { class: "stick", button { class: "round-play", title: tr!("Відтворити"), onclick: move |_| play.call(()), Icon { name: "play_arrow", fill: true } } b { class: "ellipsis", "{name}" } }
                }
            }
            // A real field: what is typed here is the search (the Search page shows the suggestions under it).
            label { class: if searching { "tn-search on" } else { "tn-search" },
                Icon { name: "search", size: 20 }
                input { class: "tn-input", placeholder: tr!("Що хочете послухати?"), value: "{QUERY}", spellcheck: "false",
                    onmounted: move |e| async move { if *FOCUS_SEARCH.peek() { let _ = e.set_focus(true).await; } },
                    onfocus: move |_| { if !matches!(route(), Route::Search | Route::Results(_)) { tab(Route::Search) } },
                    oninput: move |e| { *QUERY.write() = e.value(); *super::pages::PICK_SEL.write() = -1; if route() != Route::Search { tab(Route::Search) } },
                    onkeydown: move |e: KeyboardEvent| {
                        let n = super::pages::PICKS.peek().len() as i32;
                        match e.key() {
                            Key::ArrowDown => { e.prevent_default(); let v = *super::pages::PICK_SEL.peek(); *super::pages::PICK_SEL.write() = if n == 0 { -1 } else { (v + 1).min(n - 1) } }
                            Key::ArrowUp => { e.prevent_default(); let v = *super::pages::PICK_SEL.peek(); *super::pages::PICK_SEL.write() = (v - 1).max(-1) }
                            Key::Enter => super::pages::submit_pick(),
                            Key::Escape => { *super::pages::PICK_SEL.write() = -1 }
                            _ => {}
                        }
                    } }
                if !QUERY.read().is_empty() { button { class: "icon-btn", title: tr!("Очистити"), onclick: move |e| { e.prevent_default(); QUERY.write().clear() }, Icon { name: "close", size: 18 } } }
            }
            div { class: "tn-right", if let Some(u) = UPDATE.read().clone() { UpdateCard { rel: u } } }
        }
    }
}

/// Home, search, statistics and settings in one strip: the open one widens and shows its name.
#[component]
fn SideTabs() -> Element {
    let r = route();
    let tabs = [
        ("home", tr!("Головна"), Route::Home, r == Route::Home),
        ("search", tr!("Пошук"), Route::Search, matches!(r, Route::Search | Route::Results(_) | Route::Genre(..))),
        ("bar_chart", tr!("Статистика"), Route::Stats, r == Route::Stats),
        ("settings", tr!("Налаштування"), Route::Settings, matches!(r, Route::Settings | Route::Privacy | Route::Appearance | Route::Support | Route::Import | Route::Transfer)),
    ];
    rsx! {
        div { class: "side-tabs",
            for (icon, label, to, on) in tabs {
                button { key: "{icon}", class: if on { "on" } else { "" }, title: if on { String::new() } else { label.clone() },
                    onclick: move |_| {
                        let t = to.clone();
                        // Search puts the caret into the field; statistics and settings open on top of the current page.
                        if t == Route::Search { document::eval("document.querySelector('.tn-input')?.focus()"); }
                        if matches!(t, Route::Home | Route::Search) { tab(t) } else { go(t) }
                    },
                    Icon { name: icon, fill: on, size: 21 } span { "{label}" } }
            }
        }
    }
}

/// Four bars that move while the music plays (and rest on pause): marks the song, playlist or album that is on.
#[component]
pub fn Bars() -> Element { rsx! { span { class: "bars", "aria-hidden": "true", i {} i {} i {} i {} } } }

/// The name and play button of the open page (and whose they are), for the top row: they come there once the page's own
/// header has scrolled away. The page itself melts away under that row, so they can't lie in the page.
static STUCK: GlobalSignal<Option<(ScopeId, String, EventHandler<()>)>> = Signal::global(|| None);
#[component]
pub fn Stick(title: String, onplay: EventHandler<()>) -> Element {
    let me = dioxus::core::current_scope_id();
    use_effect(use_reactive!(|title| *STUCK.write() = Some((me, title, onplay))));
    use_drop(move || if STUCK.peek().as_ref().is_some_and(|s| s.0 == me) { *STUCK.write() = None });
    rsx! {}
}

/// Quiet shapes of rows that are still loading.
#[component]
pub fn SkeletonRows(n: usize) -> Element {
    rsx! { div { "aria-busy": "true", for i in 0..n { div { key: "{i}", class: "sk-row", div { class: "sk" } div { class: "sk-lines", div { class: "sk", style: "width:{26 + (i * 17) % 34}%" } div { class: "sk", style: "width:{16 + (i * 11) % 22}%" } } } } } }
}
/// …and of a row of cards.
#[component]
pub fn SkeletonShelf() -> Element {
    rsx! { div { "aria-busy": "true", div { class: "sk sk-title" } div { class: "sk-cards", for i in 0..8 { div { key: "{i}", div { class: "sk" } div { class: "sk", style: "width:{60 + (i * 13) % 36}%" } } } } } }
}

/// The library panel: create / import, type filters, search, sort and view, then every playlist, album and artist with
/// its cover. Its width is dragged at the right edge; it folds to covers only (button, or a narrow window).
#[component]
pub fn Sidebar() -> Element {
    // Read again only when the library changes, not on every settings change (dragging the volume is dozens a second).
    let lib = use_memo(|| { let _ = LIBV.read(); (db::liked_count(), db::downloads_count(), db::playlists(), db::saved("playlist"), db::saved("album"), db::saved("artist")) });
    let lib = lib.read();
    let (liked, downloads, playlists, s_playlists, s_albums, s_artists) = &*lib;
    let r = route();
    #[derive(Clone, PartialEq)]
    struct View { library_view: String, library_sort: String, library_collapsed: bool, library_width: u32 }
    let st = use_memo(|| { let s = SETTINGS.read(); View { library_view: s.library_view.clone(), library_sort: s.library_sort.clone(), library_collapsed: s.library_collapsed, library_width: s.library_width } });
    let st = st.read().clone();
    let mut filter = use_signal(|| "");
    let mut search = use_signal(|| None::<String>);
    let mut menu = use_signal(|| None::<&'static str>);
    let f = *filter.read();
    let q = search.read().clone().unwrap_or_default().trim().to_lowercase();
    let view = if st.library_view.is_empty() { "list" } else { st.library_view.as_str() }.to_string();
    let sort = if st.library_sort.is_empty() { "recent" } else { st.library_sort.as_str() }.to_string();
    let collapsed = st.library_collapsed;
    let dl_active = super::dl::DOWNLOADS.read().iter().filter(|e| e.1 != super::dl::DlState::Failed).count();
    // Everything as plain entries first, so search / sort / view work the same for every kind.
    struct Entry { key: String, to: Route, cover: Element, title: String, sub: String, creator: String, menu: Option<Item> }
    // The page the music plays from gets the moving bars.
    let from = use_memo(|| { let st = PSTATE.read(); st.title.as_deref().and_then(super::queue_source).filter(|_| st.current().is_some()) });
    let from = from.read().clone();
    let mut entries: Vec<Entry> = Vec::new();
    if f.is_empty() || f == "playlists" {
        for p in playlists.iter() {
            let it = Item::Local { id: p.id, title: p.name.clone(), count: p.count, thumbnail: p.thumbnail.clone() };
            entries.push(Entry { key: format!("pl{}", p.id), to: Route::Local(p.id), cover: rsx! { PlaylistCover { pl: p.clone(), class: "yl-cover".to_string() } },
                title: p.name.clone(), sub: tr!("Плейлист • {0} пісень", p.count), creator: String::new(), menu: Some(it) });
        }
        for it in s_playlists.iter() {
            let Item::Playlist { id, title, subtitle, .. } = it else { continue };
            entries.push(Entry { key: format!("sp{id}"), to: Route::Playlist(id.clone()), cover: rsx! { Thumb { url: it.thumbnail().map(String::from), class: "yl-cover".to_string(), round: false, fallback: "queue_music" } },
                title: title.clone(), sub: if subtitle.is_empty() { tr!("Плейлист") } else { tr!("Плейлист • {0}", subtitle) }, creator: subtitle.clone(), menu: Some(it.clone()) });
        }
    }
    if f.is_empty() || f == "albums" {
        for it in s_albums.iter() {
            let Item::Album { id, title, artists, .. } = it else { continue };
            let who = artists.iter().map(|a| a.name.clone()).collect::<Vec<_>>().join(", ");
            entries.push(Entry { key: format!("al{id}"), to: Route::Album(id.clone()), cover: rsx! { Thumb { url: it.thumbnail().map(String::from), class: "yl-cover".to_string(), round: false, fallback: "album" } },
                title: title.clone(), sub: tr!("Альбом • {0}", who), creator: who, menu: Some(it.clone()) });
        }
    }
    if f.is_empty() || f == "artists" {
        for it in s_artists.iter() {
            let Item::Artist { id, name, .. } = it else { continue };
            entries.push(Entry { key: format!("ar{id}"), to: Route::Artist(id.clone()), cover: rsx! { Thumb { url: it.thumbnail().map(String::from), class: "yl-cover".to_string(), round: true, fallback: "person" } },
                title: name.clone(), sub: tr!("Виконавець"), creator: name.clone(), menu: Some(it.clone()) });
        }
    }
    if !q.is_empty() { entries.retain(|e| e.title.to_lowercase().contains(&q) || e.creator.to_lowercase().contains(&q)) }
    match sort.as_str() {
        "alpha" => entries.sort_by_key(|e| e.title.to_lowercase()),
        "creator" => entries.sort_by_key(|e| (e.creator.is_empty(), e.creator.to_lowercase(), e.title.to_lowercase())),
        _ => {}
    }
    let tile = |icon: &'static str, cls: &'static str| rsx! { div { class: "yl-tile {cls}", Icon { name: icon, fill: true, size: 22 } } };
    let mut fixed: Vec<Entry> = Vec::new();
    if f.is_empty() || f == "playlists" {
        for (key, to, cover, title, sub) in [
            ("liked", Route::Liked, tile("favorite", "liked"), tr!("Сподобалися"), tr!("Плейлист • {0} пісень", liked)),
            ("dl", Route::Downloads, tile(if dl_active > 0 { "download" } else { "download_done" }, "dl"), tr!("Завантажено"), if dl_active > 0 { tr!("Завантажується: {0}", dl_active) } else { tr!("Плейлист • {0} пісень", downloads) }),
            ("hist", Route::History, tile("history", "hist"), tr!("Історія"), tr!("Нещодавно прослухані")),
        ] {
            if q.is_empty() || title.to_lowercase().contains(&q) { fixed.push(Entry { key: key.into(), to, cover, title, sub, creator: String::new(), menu: None }) }
        }
    }
    let view_icon = match view.as_str() { "compact" => "menu", "grid" => "grid_view", _ => "format_list_bulleted" };
    let searching = search.read().is_some();
    rsx! {
        nav { class: if collapsed { "sidebar folded" } else { "sidebar" }, "data-view": "{view}",
            SideTabs {}
            div { class: "yl-head",
                // Its name folds the panel to covers and opens it again.
                button { class: "yl-name", title: if collapsed { tr!("Розгорнути медіатеку") } else { tr!("Згорнути медіатеку") }, onclick: move |_| set(move |s| s.library_collapsed = !collapsed),
                    Icon { name: if collapsed { "dock_to_left" } else { "dock_to_right" }, size: 20 } span { {tr!("Медіатека")} } }
                div { class: "yl-actions",
                    button { class: if searching { "icon-btn on" } else { "icon-btn" }, title: tr!("Шукати в медіатеці"), onclick: move |_| { let v = if search.peek().is_some() { None } else { Some(String::new()) }; search.set(v) }, Icon { name: "search", size: 19 } }
                    button { class: "icon-btn", title: tr!("Сортування й подання"), onclick: move |_| { let v = if menu.peek().is_some() { None } else { Some("sort") }; menu.set(v) }, Icon { name: view_icon, size: 19 } }
                    button { class: "icon-btn", title: tr!("Створити або імпортувати"), onclick: move |_| { let v = if menu.peek().is_some() { None } else { Some("add") }; menu.set(v) }, Icon { name: "add", size: 21 } }
                    button { class: "icon-btn", title: if st.library_width >= 480 { tr!("Звузити медіатеку") } else { tr!("Ширша медіатека (сітка обкладинок)") },
                        onclick: move |_| { let wide = SETTINGS.peek().library_width >= 480; set(move |s| { if wide { s.library_width = 300; s.library_view = "list".into() } else { s.library_width = 560; s.library_view = "grid".into() } }) },
                        Icon { name: if st.library_width >= 480 { "close_fullscreen" } else { "open_in_full" }, size: 17 } }
                }
                if *menu.read() == Some("add") {
                    div { class: "dev-scrim", onclick: move |_| menu.set(None) }
                    div { class: "yl-pop",
                        button { class: "sort-item", onclick: move |_| { menu.set(None); *NEW_PLAYLIST.write() = true }, Icon { name: "queue_music", size: 20 } div { class: "grow", div { {tr!("Створити плейлист")} } div { class: "dim small", {tr!("Порожній плейлист на цьому пристрої")} } } }
                        button { class: "sort-item", onclick: move |_| { menu.set(None); go(Route::Import) }, Icon { name: "upload_file", size: 20 } div { class: "grow", div { {tr!("Імпортувати музику")} } div { class: "dim small", {tr!("Telegram, Spotify, YouTube Music, CSV, резервна копія з телефона")} } } }
                    }
                }
                if *menu.read() == Some("sort") {
                    div { class: "dev-scrim", onclick: move |_| menu.set(None) }
                    div { class: "yl-pop right",
                        div { class: "sort-head", {tr!("Сортування")} }
                        for (id, label) in [("recent", tr!("Нещодавні")), ("alpha", tr!("За алфавітом")), ("creator", tr!("За автором"))] {
                            button { class: if sort == id { "sort-item on" } else { "sort-item" }, onclick: move |_| set(move |s| s.library_sort = id.into()), span { class: "grow", "{label}" } if sort == id { Icon { name: "check", size: 18 } } }
                        }
                        div { class: "sort-head", {tr!("Подання")} }
                        for (id, icon, label) in [("list", "format_list_bulleted", tr!("Список")), ("compact", "menu", tr!("Компактний")), ("grid", "grid_view", tr!("Сітка"))] {
                            button { class: if view == id { "sort-item on" } else { "sort-item" }, onclick: move |_| set(move |s| s.library_view = id.into()), Icon { name: icon, size: 18 } span { class: "grow", "{label}" } if view == id { Icon { name: "check", size: 18 } } }
                        }
                    }
                }
            }
            if searching {
                div { class: "yl-search",
                    Icon { name: "search", size: 18 }
                    input { placeholder: tr!("Шукати в медіатеці"), value: "{search.read().clone().unwrap_or_default()}",
                        onmounted: move |e| async move { let _ = e.set_focus(true).await; },
                        oninput: move |e| search.set(Some(e.value())),
                        onkeydown: move |e| if e.key() == Key::Escape { search.set(None) } }
                    button { class: "icon-btn", title: tr!("Закрити пошук"), onclick: move |_| search.set(None), Icon { name: "close", size: 16 } }
                }
            }
            div { class: "yl-chips",
                if !f.is_empty() { button { class: "chip x", title: tr!("Усе"), onclick: move |_| filter.set(""), Icon { name: "close", size: 16 } } }
                for (id, label) in [("playlists", tr!("Плейлисти")), ("albums", tr!("Альбоми")), ("artists", tr!("Виконавці"))] {
                    if f.is_empty() || f == id { button { key: "{id}", class: if f == id { "chip on" } else { "chip" }, onclick: move |_| { let v = if *filter.peek() == id { "" } else { id }; filter.set(v) }, "{label}" } }
                }
            }
            div { class: "yl-list",
                for e in fixed.into_iter().chain(entries) {
                    {
                        let on = from.as_ref() == Some(&e.to);
                        let cls = match (r == e.to, on) { (true, true) => "yl-item active playing", (true, false) => "yl-item active", (false, true) => "yl-item playing", _ => "yl-item" };
                        let (to, m1, m2, pre) = (e.to.clone(), e.menu.clone(), e.menu.clone(), e.menu.clone());
                        rsx! {
                            div { key: "{e.key}", class: "{cls}", title: "{e.title}", "data-tip-narrow": "",
                                onclick: move |_| { if let Some(it) = &pre { super::preview(it) } go(to.clone()) },
                                oncontextmenu: move |ev| { ev.prevent_default(); if let Some(it) = m1.clone() { open_menu(&ev, it, None, None) } },
                                {e.cover}
                                div { class: "yl-text", div { class: "yl-title ellipsis", "{e.title}" } div { class: "yl-sub ellipsis", "{e.sub}" } }
                                if on { Bars {} }
                                if let Some(it) = m2 { button { class: "icon-btn side-more", title: tr!("Більше"), onclick: move |ev| { ev.stop_propagation(); open_menu(&ev, it.clone(), None, None) }, Icon { name: "more_horiz", size: 20 } } }
                            }
                        }
                    }
                }
                if !q.is_empty() && search.read().is_some() { div { class: "yl-empty dim small", {tr!("Шукаються назви плейлистів, альбомів і виконавців у медіатеці")} } }
            }
            // Drag to change the panel's width: assets/ui.js moves the edge live and reports the final width here once.
            div { class: "lib-resize", title: tr!("Перетягніть, щоб змінити ширину") }
            input { class: "lib-w-sink", r#type: "hidden", oninput: move |e| if let Ok(w) = e.value().parse::<u32>() { set(move |s| s.library_width = w.clamp(220, 640)) } }
        }
    }
}


/// "Create playlist" from the sidebar (any screen): a name, then the new playlist opens.
pub static NEW_PLAYLIST: GlobalSignal<bool> = Signal::global(|| false);

#[component]
pub fn NewPlaylistDialog() -> Element {
    let mut name = use_signal(String::new);
    let close = move || *NEW_PLAYLIST.write() = false;
    let create = move || { let n = name.peek().trim().to_string(); if n.is_empty() { return } let id = db::create_playlist(&n); *NEW_PLAYLIST.write() = false; go(Route::Local(id)); toast(tr!("Плейлист створено")) };
    rsx! {
        div { class: "scrim dim", onclick: move |_| close() }
        div { class: "dialog",
            h3 { {tr!("Новий плейлист")} }
            input { class: "field wide", placeholder: tr!("Назва"), value: "{name}", autofocus: true, maxlength: "100",
                oninput: move |e| name.set(e.value()),
                onkeydown: move |e: KeyboardEvent| { if e.key() == Key::Enter { create() } else if e.key() == Key::Escape { close() } } }
            div { class: "pills",
                button { class: "btn", onclick: move |_| close(), {tr!("Скасувати")} }
                button { class: "btn accent", disabled: name.read().trim().is_empty(), onclick: move |_| create(), {tr!("Створити")} }
            }
        }
    }
}

/// Page header: back button, big title, accent-coloured actions on the right.
#[component]
pub fn TopBar(title: String, children: Element) -> Element {
    // With the player page open, "back" closes it.
    let can_back = STACK.read().len() > 1 || *FULL.read();
    rsx! {
        div { class: "topbar",
            if can_back { button { class: "icon-btn back", title: tr!("Назад"), onclick: move |_| back(), Icon { name: "chevron_left", size: 30 } } }
            h1 { class: "page-title ellipsis", "{title}" }
            div { class: "actions", {children} }
        }
    }
}

/// The library panel shows a grid of covers (they are big there).
static GRID_LIBRARY: GlobalMemo<bool> = Signal::global_memo(|| { let s = SETTINGS.read(); s.library_view == "grid" && !s.library_collapsed });

#[component]
pub fn Thumb(url: Option<String>, class: String, round: bool, #[props(default = "music_note".to_string())] fallback: String) -> Element {
    // Small places get a small copy (enough for a 2× screen); cards and big covers the full one.
    let src = match class.as_str() {
        "t40" | "t44" | "t48" | "t56" => img_small(url.as_deref(), 120),
        "yl-cover" => img_small(url.as_deref(), if *GRID_LIBRARY.read() { 400 } else { 120 }),
        _ => img(url.as_deref()),
    };
    let r = if round { "round" } else { "" };
    rsx! {
        div { class: "thumb {class} {r}",
            if !src.is_empty() { img { src: "{src}", loading: "lazy", decoding: "async", draggable: "false" } } else { Icon { name: fallback } }
        }
    }
}

pub fn open_menu(e: &MouseEvent, item: Item, queue_index: Option<usize>, local: Option<(i64, usize)>) {
    let p = e.client_coordinates();
    *MENU.write() = Some(MenuReq { item, queue_index, local_playlist: local, x: p.x, y: p.y });
}

fn fallback_icon(item: &Item) -> &'static str {
    match item { Item::Artist { .. } => "person", Item::Album { .. } => "album", Item::Playlist { .. } | Item::Local { .. } => "queue_music", _ => "music_note" }
}

/// Rows share one snapshot of the playback queue. Only a playback or edit action copies it.
#[derive(Clone)]
pub struct RowQueue(std::rc::Rc<Vec<Song>>);

impl RowQueue {
    pub fn new(songs: Vec<Song>) -> Self { Self(std::rc::Rc::new(songs)) }
}

impl std::ops::Deref for RowQueue {
    type Target = [Song];
    fn deref(&self) -> &[Song] { &self.0 }
}

impl PartialEq for RowQueue {
    fn eq(&self, other: &Self) -> bool { std::rc::Rc::ptr_eq(&self.0, &other.0) }
}

/// The song the pointer rests on (its stream is resolved ahead after a moment).
/// Where the glass things of the page lie (assets/glass.js), for the shader that bends the picture at their rims.
#[component]
pub fn GlassSink() -> Element {
    rsx! { input { class: "glass-sink", r#type: "hidden", oninput: move |e| {
        #[cfg(target_os = "linux")]
        super::glass::set(&e.value());
        #[cfg(not(target_os = "linux"))]
        let _ = e;
    } } }
}
/// A song the pointer rests on, or that is being pressed (`data-warm`): it is looked up, so that it starts at once. Told by
/// assets/ui.js: a handler on every row would be called for each one that scrolls by under the pointer.
#[component]
pub fn WarmSink() -> Element {
    rsx! { input { class: "warm-sink", r#type: "hidden", oninput: move |e| { let id = e.value(); if !id.is_empty() { spawn(async move { bg(async move { playback::warm(&id) }).await }); } } } }
}

#[component]
pub fn ItemRow(item: Item, context: Option<RowQueue>, ctx_title: Option<String>, index: Option<usize>, queue_index: Option<usize>, local: Option<(i64, usize)>) -> Element {
    // Each row redraws only when its own state changes, not with every song or library change.
    let sid = if let Item::Song(s) = &item { s.id.clone() } else { String::new() };
    let playing = use_memo(use_reactive!(|sid| !sid.is_empty() && *CURRENT.read() == sid));
    let playing = *playing.read();
    let (it, it2, it3) = (item.clone(), item.clone(), item.clone());
    let cls = if playing { "row playing" } else { "row" };
    let dur = if let Item::Song(s) = &item { s.duration.map(fmt_dur).unwrap_or_default() } else { String::new() };
    let sub = match &item { Item::Song(s) => s.artist_text() + &s.album.as_ref().map(|a| format!(" — {}", a.name)).unwrap_or_default(), _ => item.subtitle() };
    // Songs get a ♥ that shows on hover (and stays lit when liked). Its sparks: assets/motion.js.
    let is_song = matches!(item, Item::Song(_));
    let like_song = if let Item::Song(s) = &item { (!s.id.starts_with("file:")).then(|| s.clone()) } else { None };
    let like_id = like_song.as_ref().map(|s| s.id.clone());
    let liked = use_memo(use_reactive!(|like_id| { let _ = LIBV.read(); like_id.is_some_and(|id| db::is_liked(&id)) }));
    let liked = *liked.read();
    let warm_id = if let Item::Song(s) = &item { s.id.clone() } else { String::new() };
    rsx! {
        div { class: "{cls}",
            // Resolve the song's stream while the pointer rests on it, so a click starts the sound at once.
            "data-warm": (!warm_id.is_empty()).then(|| warm_id.clone()),
            onclick: move |_| { match queue_index { Some(q) => playback::skip_to(q), None => open(&it, context.as_ref().map(|c| (c.to_vec(), ctx_title.clone()))) } },
            oncontextmenu: move |e| { e.prevent_default(); open_menu(&e, it2.clone(), queue_index, local) },
            if let Some(i) = index { div { class: "idx", if playing { Bars {} } else { span { "{i}" } Icon { name: "play_arrow", fill: true, size: 20 } } } }
            else {
                div { class: if item.is_round() { "row-art round" } else { "row-art" },
                    Thumb { url: item.thumbnail().map(String::from), class: "t40".to_string(), round: item.is_round(), fallback: fallback_icon(&item) }
                    if is_song { span { class: "over", if playing { Bars {} } else { Icon { name: "play_arrow", fill: true, size: 24 } } } }
                }
            }
            div { class: "row-text",
                div { class: "row-title ellipsis", "{item.title()}" }
                div { class: "row-sub ellipsis", "{sub}" }
            }
            if let Some(s) = like_song {
                button { class: if liked { "icon-btn like on" } else { "icon-btn like" }, title: if liked { tr!("Прибрати з «Сподобалися»") } else { tr!("Подобається") },
                    onclick: move |e| { e.stop_propagation(); db::set_liked(&s, !liked); toast(if liked { tr!("Прибрано з «Сподобалися»") } else { tr!("Додано в «Сподобалися»") }) },
                    Icon { name: "favorite", fill: liked, size: 19 } }
            }
            // Always there (empty when unknown), so like / ⋯ buttons line up in every row.
            span { class: "dur", "{dur}" }
            button { class: "icon-btn more", title: tr!("Більше"), onclick: move |e| { e.stop_propagation(); open_menu(&e, it3.clone(), queue_index, local) }, Icon { name: "more_horiz", size: 20 } }
        }
    }
}

#[component]
pub fn ItemCard(item: Item) -> Element {
    let (it, it2, it3) = (item.clone(), item.clone(), item.clone());
    rsx! {
        div { class: "card",
            onclick: move |_| open(&it, None),
            oncontextmenu: move |e| { e.prevent_default(); open_menu(&e, it2.clone(), None, None) },
            div { class: "card-art", style: super::light_of(item.thumbnail()).replacen("background-image", "--glow", 1),
                Thumb { url: item.thumbnail().map(String::from), class: "cover".to_string(), round: item.is_round(), fallback: fallback_icon(&item) }
                // The round play button that springs up on hover plays the whole album / playlist / artist mix.
                button { class: "card-play", title: tr!("Відтворити"), onclick: move |e| { e.stop_propagation(); let it = it3.clone(); play_item(it) },
                    Icon { name: "play_arrow", fill: true, size: 26 } }
            }
            div { class: "card-title ellipsis", "{item.title()}" }
            div { class: "card-sub ellipsis", "{item.subtitle()}" }
        }
    }
}

#[component]
pub fn ShelfView(shelf: Shelf, #[props(default)] on_refresh: Option<EventHandler<()>>, /** At the top of its page: drawn at once. The others wait until they come near (assets/ui.js). */ #[props(default)] eager: bool) -> Element {
    let mut near = use_signal(move || eager);
    // A row of cards has as many as were scrolled to, and a few more.
    let mut cards = use_signal(|| 9usize);
    let songs: Vec<Song> = shelf.items.iter().filter_map(|i| if let Item::Song(s) = i { Some(s.clone()) } else { None }).collect();
    let ctx = if shelf.list && !songs.is_empty() { Some(RowQueue::new(songs)) } else { None };
    // "Title ›" opens everything in the shelf (as a grid / the full list) right here; again = back to one row.
    let mut all = use_signal(|| false);
    let expanded = *all.read();
    if !*near.read() {
        return rsx! { section { class: "shelf later", h2 { class: "shelf-title", span { "{shelf.title}" } } input { class: "near-sink", r#type: "hidden", oninput: move |_| near.set(true) } } };
    }
    let shown = if expanded { usize::MAX } else { *cards.read() };
    // 12 rows fill 1, 2, 3 or 4 columns evenly (16 left a lone row under the last column).
    let rows = if expanded { usize::MAX } else { 12 };
    let more = if shelf.list { shelf.items.len() > 12 } else { shelf.items.len() > 5 };
    rsx! {
        section { class: "shelf",
            h2 { class: "shelf-title",
                if more {
                    button { class: "shelf-open", title: if expanded { tr!("Згорнути") } else { tr!("Показати всі") }, onclick: move |_| { let v = *all.peek(); all.set(!v) },
                        span { "{shelf.title}" } span { class: if expanded { "chev open" } else { "chev" }, Icon { name: "chevron_right" } } }
                } else { span { "{shelf.title}" } }
                if let Some(r) = on_refresh {
                    button { class: "icon-btn shelf-refresh", title: tr!("Оновити добірку"), onclick: move |_| r.call(()), Icon { name: "refresh", size: 20 } }
                }
            }
            if shelf.list {
                div { class: "list-grid",
                    for item in shelf.items.iter().take(rows) { ItemRow { key: "{item.key()}", item: item.clone(), context: ctx.clone(), ctx_title: Some(shelf.title.clone()) } }
                }
            } else {
                div { class: "shelf-body",
                    div { class: if expanded { "grid shelf-grid" } else { "carousel" },
                        for (i, item) in shelf.items.iter().enumerate().take(shown) { ItemCard { key: "{i}:{item.key()}", item: item.clone() } }
                    }
                    if shown < shelf.items.len() { input { class: "near-sink", r#type: "hidden", oninput: move |_| cards += 10 } }
                    if !expanded {
                        button { class: "shelf-nav prev", hidden: true, tabindex: "-1", "aria-hidden": "true", Icon { name: "chevron_left", size: 26 } }
                        button { class: "shelf-nav next", hidden: true, tabindex: "-1", "aria-hidden": "true", Icon { name: "chevron_right", size: 26 } }
                    }
                }
            }
        }
    }
}

pub fn share_link(item: &Item) -> Option<String> {
    Some(match item {
        Item::Song(s) if s.id.starts_with("file:") => return None,
        Item::Song(s) => format!("https://music.youtube.com/watch?v={}", s.id),
        Item::Album { id, .. } => format!("https://music.youtube.com/browse/{id}"),
        Item::Playlist { id, .. } if id == "__liked" => return None,
        Item::Playlist { id, .. } => format!("https://music.youtube.com/playlist?list={id}"),
        Item::Artist { id, .. } => format!("https://music.youtube.com/channel/{id}"),
        Item::Local { .. } => return None,
    })
}

pub fn copy(text: &str) {
    let js = format!("navigator.clipboard.writeText({})", serde_json::to_string(text).unwrap_or_default());
    document::eval(&js);
}

/// Songs of any item (for play / shuffle / queue / download from a menu).
/// Plays an album / playlist / artist / song from its card.
pub fn play_item(it: Item) {
    if let Item::Song(s) = &it { return playback::play_song(s.clone()) }
    dioxus::dioxus_core::spawn_forever(async move { let s = songs_of(&it).await; let t = it.title().to_string(); playback::play_queue(s, 0, Some(t), false) });
}

pub async fn songs_of(item: &Item) -> Vec<Song> {
    match item.clone() {
        Item::Song(s) => vec![s],
        Item::Album { id, .. } => bg(async move { crate::yt::album_page(&id).await.map(|p| p.songs).unwrap_or_default() }).await,
        Item::Playlist { id, .. } if id == "__liked" => db::liked(),
        Item::Playlist { id, .. } => bg(async move { crate::yt::playlist_page(&id).await.map(|p| p.songs).unwrap_or_default() }).await,
        Item::Artist { id, .. } => bg(async move {
            crate::yt::artist_page(&id).await.map(|p| p.shelves.into_iter().next().map(|s| s.items.into_iter().filter_map(|i| if let Item::Song(s) = i { Some(s) } else { None }).collect()).unwrap_or_default()).unwrap_or_default()
        }).await,
        Item::Local { id, .. } => db::playlist_songs(id),
    }
}

/// "Delete playlist?" with its name — deleting is never one click away.
pub fn confirm_delete_playlist(id: i64, name: String) {
    ask(tr!("Видалити плейлист «{0}»?", name), tr!("Плейлист і порядок пісень у ньому буде видалено з цього пристрою. Самі пісні, лайки й завантаження залишаться."),
        tr!("Видалити"), true, move || { db::delete_playlist(id); if route() == Route::Local(id) { back() } toast(tr!("Плейлист видалено")) });
}

/// A yes / no question before an action that can't be undone.
#[derive(Clone)]
pub struct Ask { pub title: String, pub text: String, pub ok: String, pub danger: bool, pub action: std::rc::Rc<dyn Fn()> }
pub static ASK: GlobalSignal<Option<Ask>> = Signal::global(|| None);
pub fn ask(title: String, text: String, ok: String, danger: bool, action: impl Fn() + 'static) {
    *ASK.write() = Some(Ask { title, text, ok, danger, action: std::rc::Rc::new(action) });
}
#[component]
pub fn AskDialog() -> Element {
    let Some(a) = ASK.read().clone() else { return rsx! {} };
    let act = a.action.clone();
    rsx! {
        div { class: "scrim dim", onclick: move |_| *ASK.write() = None }
        div { class: "dialog", role: "alertdialog",
            h3 { "{a.title}" }
            p { class: "pre", "{a.text}" }
            div { class: "pills dialog-btns",
                button { class: "btn", onclick: move |_| *ASK.write() = None, {tr!("Скасувати")} }
                button { class: if a.danger { "btn danger" } else { "btn accent" }, onmounted: move |e| async move { let _ = e.set_focus(true).await; },
                    onclick: move |_| { *ASK.write() = None; act() }, "{a.ok}" }
            }
        }
    }
}

/// "Share playlist": a link that opens as a playlist (YouTube or Privacy Music), a playlist file, or plain text.
#[derive(Clone, PartialEq)]
pub struct ShareReq { pub name: String, pub desc: String, pub songs: Vec<Song> }
pub static SHARE: GlobalSignal<Option<ShareReq>> = Signal::global(|| None);
pub fn share_playlist(id: i64) {
    let Some(p) = db::playlists().into_iter().find(|p| p.id == id) else { return };
    *SHARE.write() = Some(ShareReq { name: p.name.clone(), desc: p.description.clone(), songs: db::playlist_songs(id) });
}
#[component]
pub fn ShareDialog() -> Element {
    let Some(r) = SHARE.read().clone() else { return rsx! {} };
    let online: Vec<Song> = r.songs.iter().filter(|s| !s.id.starts_with("file:")).cloned().collect();
    let link = crate::share::link(&r.name, &online);
    let in_link = crate::share::link_count(&online);
    let close = move || *SHARE.write() = None;
    let (r1, r2, l1) = (r.clone(), r.clone(), link.clone());
    rsx! {
        div { class: "scrim dim", onclick: move |_| close() }
        div { class: "dialog share-dialog", role: "dialog",
            h3 { {tr!("Поділитися плейлистом")} }
            p { class: "dim small", "{r.name} · " {tr!("{0} пісень", online.len())} }
            if online.len() < r.songs.len() { p { class: "dim small", {tr!("Файли з цього комп'ютера не передаються — лише пісні з YouTube Music.")} } }
            button { class: "share-opt", disabled: link.is_none(), onclick: move |_| { if let Some(l) = l1.clone() { copy(&l); toast(tr!("Посилання скопійовано")) } close() },
                Icon { name: "link", size: 24 }
                div { b { {tr!("Скопіювати посилання")} }
                    span { class: "dim small", {tr!("Відкриває сторінку зі списком пісень і кнопкою «Відкрити в Privacy Music» (телефон і комп'ютер). Без Privacy Music пісні можна слухати в YouTube Music.")}
                        if online.len() > in_link { " " {tr!("У посиланні — перші {0} пісень; усі пісні — у файлі плейлиста.", in_link)} } } }
            }
            button { class: "share-opt", disabled: online.is_empty(), onclick: move |_| {
                    let r = r1.clone();
                    spawn(async move {
                        let file = format!("{}.pmplaylist.json", r.name.chars().map(|c| if c.is_alphanumeric() || c == ' ' || c == '-' || c == '_' { c } else { '_' }).collect::<String>().trim());
                        let Some(f) = rfd::AsyncFileDialog::new().set_file_name(file).add_filter(tr!("Плейлист Privacy Music"), &["json"]).save_file().await else { return };
                        match std::fs::write(f.path(), crate::share::file_json(&r.name, &r.desc, &r.songs)) {
                            Ok(_) => toast(tr!("Файл плейлиста збережено")),
                            Err(e) => toast(e.to_string()),
                        }
                    });
                    close()
                },
                Icon { name: "upload_file", size: 24 }
                div { b { {tr!("Зберегти файл плейлиста")} } span { class: "dim small", {tr!("Усі пісні з назвами — відкривається в Privacy Music, навіть без інтернету")} } }
            }
            button { class: "share-opt", onclick: move |_| { copy(&crate::share::as_text(&r2.name, &r2.songs)); toast(tr!("Список скопійовано")); close() },
                Icon { name: "format_list_bulleted", size: 24 }
                div { b { {tr!("Скопіювати текстом")} } span { class: "dim small", {tr!("Список «виконавець — назва» з посиланнями")} } }
            }
            div { class: "pills dialog-btns", button { class: "btn", onclick: move |_| close(), {tr!("Закрити")} } }
        }
    }
}

/// Someone sent a playlist (link or file): shown, then saved to the library or played.
#[derive(Clone, PartialEq)]
pub struct Incoming { pub name: String, pub desc: String, pub songs: Option<Vec<Song>>, pub failed: bool }
pub static INCOMING: GlobalSignal<Option<Incoming>> = Signal::global(|| None);
/// Opens a shared link: the songs' titles are looked up, then the "save it?" dialog shows them.
/// `from_link`: the titles the link itself carries — used for any song YouTube doesn't describe (no network, a VPN
/// that YouTube refuses), so the playlist can still be saved.
pub fn open_shared_link(name: String, ids: Vec<String>, from_link: Vec<Song>) {
    *INCOMING.write() = Some(Incoming { name, desc: String::new(), songs: None, failed: false });
    spawn(async move {
        let found = bg(crate::share::resolve(ids.clone())).await;
        let songs: Vec<Song> = ids.iter().filter_map(|id| found.iter().find(|s| &s.id == id).or_else(|| from_link.iter().find(|s| &s.id == id)).cloned()).collect();
        if let Some(i) = INCOMING.write().as_mut() { if songs.is_empty() { i.failed = true } else { i.songs = Some(songs) } }
    });
}
#[component]
pub fn IncomingDialog() -> Element {
    let Some(inc) = INCOMING.read().clone() else { return rsx! {} };
    let name = if inc.name.trim().is_empty() { tr!("Плейлист від друга") } else { inc.name.clone() };
    let close = move || *INCOMING.write() = None;
    let (n1, n2, s1, s2, desc) = (name.clone(), name.clone(), inc.songs.clone(), inc.songs.clone(), inc.desc.clone());
    rsx! {
        div { class: "scrim dim", onclick: move |_| close() }
        div { class: "dialog", role: "dialog",
            h3 { "{name}" }
            match &inc.songs {
                Some(list) => rsx! {
                    p { class: "dim", {tr!("{0} пісень", list.len())} }
                    div { class: "dialog-list",
                        for (i, s) in list.iter().take(200).enumerate() { div { key: "{i}", class: "set-row", span { class: "grow ellipsis", {format!("{} — {}", s.artists.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", "), s.title)} } } }
                    }
                },
                None if inc.failed => rsx! { p { class: "dim", {tr!("Не вдалося отримати пісні. Перевірте з'єднання.")} } },
                None => rsx! { div { class: "loading", span { class: "spinner" } } },
            }
            div { class: "pills dialog-btns",
                button { class: "btn", onclick: move |_| close(), {tr!("Скасувати")} }
                button { class: "btn", disabled: s1.is_none(), onclick: move |_| { if let Some(l) = s1.clone() { playback::play_queue(l, 0, Some(n1.clone()), false) } close() }, Icon { name: "play_arrow" } {tr!("Відтворити")} }
                button { class: "btn accent", disabled: s2.is_none(), onclick: move |_| {
                        if let Some(l) = s2.clone() {
                            let id = db::create_playlist(&n2);
                            db::add_to_playlist(id, &l);
                            if !desc.trim().is_empty() { db::rename_playlist(id, &n2, desc.trim()) }
                            toast(tr!("Плейлист «{0}» збережено", n2.clone()));
                            go(Route::Local(id));
                        }
                        close()
                    }, {tr!("Зберегти в медіатеку")} }
            }
        }
    }
}

#[component]
pub fn Menu() -> Element {
    let Some(req) = MENU.read().clone() else { return rsx!{} };
    let item = req.item.clone();
    let close = move || *MENU.write() = None;
    let (x, y) = (req.x, req.y);
    let song = if let Item::Song(s) = &item { Some(s.clone()) } else { None };
    let liked = song.as_ref().map(|s| db::is_liked(&s.id)).unwrap_or(false);
    let pinned = db::is_pinned(&item.key());
    let saved_kind = match &item { Item::Album { id, .. } => Some(("album", id.clone())), Item::Playlist { id, .. } if id != "__liked" => Some(("playlist", id.clone())), Item::Artist { id, .. } => Some(("artist", id.clone())), _ => None };
    let saved = saved_kind.as_ref().map(|(k, id)| db::is_saved(k, id)).unwrap_or(false);
    let downloaded = song.as_ref().map(|s| db::download_path(&s.id).is_some()).unwrap_or(false);
    macro_rules! act { ($label:expr, $icon:expr, $body:expr) => {{
        let it = item.clone();
        let label: String = ($label).to_string();
        let icon: String = ($icon).to_string();
        let body = $body;
        rsx! { button { class: "menu-item", onclick: move |_| { close(); body(it.clone()); }, span { class: "grow", "{label}" } Icon { name: icon } } }
    }}}
    rsx! {
        div { class: "scrim", onclick: move |_| close(), oncontextmenu: move |e| { e.prevent_default(); close() } }
        // Placed by assets/ui.js once its height is known: kept inside the window, opening upwards near the bottom edge.
        div { class: "menu", "data-x": "{x}", "data-y": "{y}", style: "left:{x}px; top:{y}px; visibility:hidden;",
            div { class: "menu-head",
                Thumb { url: item.thumbnail().map(String::from), class: "t48".to_string(), round: item.is_round(), fallback: fallback_icon(&item) }
                div { class: "row-text", div { class: "row-title ellipsis2", title: "{item.title()}", "{item.title()}" } div { class: "row-sub ellipsis2", "{item.subtitle()}" } }
            }
            {act!(tr!("Відтворити"), "play_arrow", |it: Item| { dioxus::dioxus_core::spawn_forever(async move { let s = songs_of(&it).await; let t = it.title().to_string(); playback::play_queue(s, 0, Some(t), false) }); })}
            if !matches!(item, Item::Song(_)) {
                {act!(tr!("Перемішати"), "shuffle", |it: Item| { dioxus::dioxus_core::spawn_forever(async move { let s = songs_of(&it).await; let t = it.title().to_string(); playback::play_queue(s, 0, Some(t), true) }); })}
            }
            {act!(tr!("Відтворити наступним"), "queue_play_next", |it: Item| { dioxus::dioxus_core::spawn_forever(async move { playback::play_next(songs_of(&it).await); toast(tr!("Буде відтворено наступним")) }); })}
            {act!(tr!("Додати в чергу"), "playlist_play", |it: Item| { dioxus::dioxus_core::spawn_forever(async move { playback::add_to_queue(songs_of(&it).await); toast(tr!("Додано в чергу")) }); })}
            if let Some(s) = song.clone().filter(|s| !s.id.starts_with("file:")) {
                {act!(tr!("Почати радіо"), "sensors", move |_| playback::start_radio(s.clone()))}
            }
            {act!(tr!("Зберегти в плейлист"), "playlist_add", |it: Item| { dioxus::dioxus_core::spawn_forever(async move { *ADD_TO.write() = Some(songs_of(&it).await) }); })}
            if let Some(s) = song.clone() {
                {act!(if liked { tr!("Прибрати з «Сподобалися»") } else { tr!("Подобається") }, if liked { "heart_check" } else { "favorite" }, move |_| db::set_liked(&s, !liked))}
            }
            if let Some(s) = song.clone().filter(|s| !s.id.starts_with("file:")) {
                if downloaded { {act!(tr!("Видалити завантаження"), "file_download_off", move |_| db::remove_download(&s.id))} }
                else { {act!(tr!("Завантажити"), "download", move |_| player::download(vec![s.clone()]))} }
            }
            if !matches!(item, Item::Song(_) | Item::Local { .. }) {
                {act!(tr!("Завантажити"), "download", |it: Item| { dioxus::dioxus_core::spawn_forever(async move { player::download(songs_of(&it).await) }); })}
            }
            if saved_kind.is_some() {
                {act!(if saved { tr!("Видалити з медіатеки") } else { tr!("Додати в медіатеку") }, if saved { "library_add_check" } else { "library_add" }, move |it: Item| db::save(&it, !saved))}
            }
            if let Some(s) = song.clone() {
                for a in s.artists.iter().filter(|a| a.id.is_some()).take(2).cloned() {
                    {act!(tr!("Перейти до виконавця: {0}", a.name), "person", move |_| { go(Route::Artist(a.id.clone().unwrap())); *FULL.write() = false })}
                }
                if let Some(al) = s.album.clone().filter(|a| a.id.is_some()) {
                    {act!(tr!("Перейти до альбому"), "album", move |_| { go(Route::Album(al.id.clone().unwrap())); *FULL.write() = false })}
                }
            }
            if let Some(q) = req.queue_index {
                {act!(tr!("Видалити з черги"), "close", move |_| playback::remove_at(q))}
            }
            if let Some(s) = song.clone().filter(|_| route() == Route::History) {
                {act!(tr!("Видалити з історії"), "history", move |_| { db::remove_history(&s.id); toast(tr!("Прибрано з історії")) })}
            }
            if let Some((pid, pos)) = req.local_playlist {
                {act!(tr!("Видалити з плейлиста"), "close", move |_| { let mut v = db::playlist_songs(pid); if pos < v.len() { v.remove(pos); db::set_playlist_songs(pid, &v) } })}
            }
            {act!(if pinned { tr!("Відкріпити з головної") } else { tr!("Закріпити на головній") }, "push_pin", move |it: Item| db::pin(&it, !pinned))}
            if let Some(link) = share_link(&item) {
                {act!(tr!("Копіювати посилання"), "link", move |_| { copy(&link); toast(tr!("Посилання скопійовано")) })}
            }
            if let Item::Local { id, .. } = item.clone() {
                {act!(tr!("Поділитися плейлистом"), "share", move |_| share_playlist(id))}
                {act!(tr!("Видалити плейлист"), "delete", move |it: Item| confirm_delete_playlist(id, it.title().to_string()))}
            }
        }
    }
}

#[component]
pub fn AddToPlaylist() -> Element {
    let _ = LIBV.read();
    let songs = ADD_TO.read().clone().unwrap_or_default();
    let mut name = use_signal(String::new);
    let close = move || *ADD_TO.write() = None;
    let s2 = songs.clone();
    rsx! {
        div { class: "scrim dim", onclick: move |_| close() }
        div { class: "dialog",
            h3 { {tr!("Зберегти в плейлист")} }
            div { class: "dialog-list",
                for p in db::playlists() {
                    {
                        let s = songs.clone();
                        rsx! { button { key: "{p.id}", class: "menu-item", onclick: move |_| { db::add_to_playlist(p.id, &s); close(); toast(tr!("Збережено в «{0}»", p.name)) },
                            Icon { name: "queue_music" } span { class: "grow", "{p.name}" } span { class: "dim", "{p.count}" } } }
                    }
                }
            }
            div { class: "row-form",
                input { class: "field", placeholder: tr!("Новий плейлист"), value: "{name}", oninput: move |e| name.set(e.value()) }
                button { class: "btn accent", disabled: name.read().trim().is_empty(), onclick: move |_| {
                    let id = db::create_playlist(name.read().trim()); db::add_to_playlist(id, &s2); close(); toast(tr!("Плейлист створено"))
                }, {tr!("Створити")} }
            }
            div { class: "pills", button { class: "btn", onclick: move |_| close(), {tr!("Скасувати")} } }
        }
    }
}

// ---------- drag to reorder ----------
/// Put into a list marked data-reorder (its rows: data-i, their place, and data-key): a row is taken anywhere and moved by
/// assets/drag.js, which tells here once where it was let go: (from, to).
#[component]
pub fn MoveSink(onmove: EventHandler<(usize, usize)>) -> Element {
    rsx! { input { class: "move-sink", r#type: "hidden", oninput: move |e| {
        let v = e.value();
        if let Some((f, t)) = v.split_once(',').and_then(|(f, t)| Some((f.parse().ok()?, t.parse().ok()?))) { if f != t { onmove.call((f, t)) } }
    } } }
}
/// The list with its row `from` moved to the place `to`.
pub fn moved<T>(mut v: Vec<T>, from: usize, to: usize) -> Vec<T> {
    if from < v.len() && to < v.len() { let x = v.remove(from); v.insert(to, x); }
    v
}

/// A plain-language error (the technical text stays in the tooltip, for bug reports).
#[component]
pub fn ErrorNote(err: String) -> Element {
    let l = err.to_lowercase();
    let msg = if !err.is_ascii() { err.clone() } // already a sentence of ours (e.g. offline mode)
        else if ["connect", "dns", "timed out", "timeout", "network", "error sending request", "proxy"].iter().any(|k| l.contains(k)) { tr!("Немає з'єднання з YouTube Music. Перевірте інтернет і спробуйте ще раз.") }
        else { tr!("YouTube Music зараз не віддає цю сторінку. Спробуйте пізніше.") };
    rsx! { div { class: "error", title: "{err}", "{msg}" } }
}

// ---------- song lists: search, sorting, compact view ----------
/// Sort options (id, label). "custom" = the list's own order (a playlist's order, an album's track order).
fn sort_options(list: &str, custom: bool) -> Vec<(&'static str, String)> {
    let mut v = vec![];
    let recent = if list == "history" { tr!("Нещодавні") } else { tr!("Нещодавно додано") };
    if custom { v.push(("custom", tr!("Власний порядок"))) }
    v.extend([("recent", recent), ("title", tr!("Назва")), ("artist", tr!("Виконавець")), ("album", tr!("Альбом")), ("duration", tr!("Тривалість"))]);
    v
}
pub fn list_sort(list: &str, custom: bool) -> String {
    // Playlists and albums open in their own order; "Liked" and "Downloads" newest first until you choose otherwise.
    let own = custom && !matches!(list, "liked" | "downloads");
    SETTINGS.read().list_sort.get(list).cloned().unwrap_or_else(|| if own { "custom".into() } else { "recent".into() })
}
/// Which songs to show, in which order: indexes into `songs`. `newest_first` = the list is already stored newest first
/// (liked songs, history); otherwise later songs were added later (playlists, downloads).
pub fn arrange_songs(songs: &[Song], sort: &str, query: &str, newest_first: bool) -> Vec<usize> {
    let q = query.trim().to_lowercase();
    let mut idx: Vec<usize> = (0..songs.len()).filter(|&i| {
        if q.is_empty() { return true }
        let s = &songs[i];
        s.title.to_lowercase().contains(&q) || s.artist_text().to_lowercase().contains(&q) || s.album.as_ref().map_or(false, |a| a.name.to_lowercase().contains(&q))
    }).collect();
    let (key, desc) = match sort.split_once(':') { Some((k, d)) => (k, d == "desc"), None => (sort, false) };
    let low = |t: &str| t.to_lowercase();
    match key {
        "recent" => if !newest_first { idx.reverse() },
        "title" => idx.sort_by_key(|&i| low(&songs[i].title)),
        "artist" => idx.sort_by_key(|&i| (low(&songs[i].artist_text()), low(&songs[i].title))),
        "album" => idx.sort_by_key(|&i| (songs[i].album.as_ref().map(|a| low(&a.name)).unwrap_or_else(|| "\u{10ffff}".into()), i)),
        "duration" => idx.sort_by_key(|&i| songs[i].duration.unwrap_or(0)),
        _ => {}
    }
    if desc { idx.reverse() }
    idx
}

/// Search in the list + "Sort / View" menu (like Spotify). Changes are remembered per list on this computer.
#[component]
pub fn ListTools(list: String, custom: bool, query: Signal<String>) -> Element {
    let mut open = use_signal(|| false);
    let mut searching = use_signal(|| false);
    let sort = list_sort(&list, custom);
    let compact = SETTINGS.read().list_compact;
    let (key, desc) = match sort.split_once(':') { Some((k, d)) => (k.to_string(), d == "desc"), None => (sort.clone(), false) };
    let opts = sort_options(&list, custom);
    let label = opts.iter().find(|o| o.0 == key).map(|o| o.1.clone()).unwrap_or_default();
    let show_field = *searching.read() || !query.read().is_empty();
    rsx! {
        div { class: "list-tools",
            // One box that widens smoothly into a field (neighbours slide aside instead of jumping).
            div { class: if show_field { "list-search open" } else { "list-search" },
                button { class: "icon-btn ls-icon", title: tr!("Шукати в списку"), tabindex: if show_field { "-1" } else { "0" },
                    onclick: move |_| { searching.set(true); document::eval("setTimeout(() => document.querySelector('.list-search input')?.focus(), 60)"); }, Icon { name: "search", size: 20 } }
                input { class: "search-input", placeholder: tr!("Шукати в списку"), value: "{query}", tabindex: if show_field { "0" } else { "-1" },
                    oninput: move |e| query.set(e.value()),
                    onkeydown: move |e| if e.key() == Key::Escape { query.set(String::new()); searching.set(false) } }
                button { class: "icon-btn ls-close", title: tr!("Очистити"), tabindex: if show_field { "0" } else { "-1" }, onclick: move |_| { query.set(String::new()); searching.set(false) }, Icon { name: "close", size: 18 } }
            }
            div { class: "sort-wrap",
                button { class: "sort-btn", title: tr!("Сортування й подання"), onclick: move |_| { let v = *open.peek(); open.set(!v) },
                    span { "{label}" } Icon { name: if compact { "menu" } else { "format_list_bulleted" }, size: 20 } }
                if *open.read() {
                    div { class: "dev-scrim", onclick: move |_| open.set(false) }
                    div { class: "sort-menu",
                        div { class: "sort-head", {tr!("Сортування")} }
                        for (id, text) in opts.clone() {
                            {
                                let l = list.clone();
                                let on = id == key;
                                rsx! {
                                    button { class: if on { "sort-item on" } else { "sort-item" },
                                        onclick: move |_| {
                                            // The same option again flips the direction.
                                            let v = if on && !desc && id != "custom" { format!("{id}:desc") } else { id.to_string() };
                                            let l = l.clone();
                                            set(move |s| { s.list_sort.insert(l, v); });
                                        },
                                        span { class: "grow", "{text}" }
                                        if on && id != "custom" { Icon { name: if desc { "arrow_upward" } else { "arrow_downward" }, size: 18 } }
                                    }
                                }
                            }
                        }
                        div { class: "sort-head", {tr!("Подання")} }
                        button { class: if compact { "sort-item on" } else { "sort-item" }, onclick: move |_| set(|s| s.list_compact = true),
                            Icon { name: "menu", size: 18 } span { class: "grow", {tr!("Компактний")} } if compact { Icon { name: "check", size: 18 } } }
                        button { class: if !compact { "sort-item on" } else { "sort-item" }, onclick: move |_| set(|s| s.list_compact = false),
                            Icon { name: "format_list_bulleted", size: 18 } span { class: "grow", {tr!("Список")} } if !compact { Icon { name: "check", size: 18 } } }
                    }
                }
            }
        }
    }
}

/// A playlist's cover: the user's own picture, else a 2×2 mosaic of its songs' covers, else the first cover.
#[component]
pub fn PlaylistCover(pl: crate::db::Playlist, class: String) -> Element {
    if pl.custom_cover || pl.covers.len() < 4 {
        return rsx! { Thumb { url: pl.thumbnail.clone(), class: class, round: false, fallback: "queue_music" } };
    }
    let px = if class == "yl-cover" && !*GRID_LIBRARY.read() { 120 } else { 226 };
    rsx! {
        div { class: "thumb mosaic {class}",
            for u in pl.covers.iter().take(4) { img { key: "{u}", src: "{img_small(Some(u), px)}", loading: "lazy", decoding: "async", draggable: "false" } }
        }
    }
}

// ---------- long lists: only the rows near the screen are in the page ----------
/// A list of thousands of rows took seconds of layout and hundreds of megabytes. Now a list draws the rows around the
/// visible part, with an empty space of the right height above and below; assets/ui.js reports what is visible.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Rows { pub from: usize, pub to: usize, /** Height of one row in px. */ pub h: f64 }
/// Lists up to this long are drawn whole (the same number is in assets/ui.js).
const WHOLE: usize = 48;
/// Rows drawn before the page has reported what it shows: a window full of them, so that a page opens without a hitch.
const FIRST: usize = 28;
/// Last measured row height (normal, compact), so the next list starts with the right one.
static ROW_H: parking_lot::Mutex<[f64; 2]> = parking_lot::Mutex::new([56.0, 45.0]);

/// The drawn part of a list, starting around row `at`.
pub fn use_rows(at: usize, compact: bool) -> Signal<Rows> {
    use_signal(move || { let from = at.saturating_sub(FIRST / 3); Rows { from, to: from + FIRST, h: ROW_H.lock()[compact as usize] } })
}
impl Rows {
    /// What to draw of a list that has `len` rows now (it may have become shorter than when this was reported).
    pub fn of(self, len: usize) -> Rows {
        if len <= WHOLE { return Rows { from: 0, to: len, h: self.h } }
        let to = self.to.clamp(FIRST, len);
        Rows { from: self.from.min(to - FIRST), to, h: self.h }
    }
    fn parse(v: &str) -> Option<Rows> {
        let mut p = v.split(',');
        let r = Rows { from: p.next()?.parse().ok()?, to: p.next()?.parse().ok()?, h: p.next()?.parse().ok()? };
        (r.from < r.to && r.h > 8.0 && r.h < 400.0).then_some(r)
    }
}
/// The empty space before and after the drawn rows; the second one also carries the page's reports.
#[component]
pub fn RowsBefore(rows: Rows) -> Element { rsx! { if rows.from > 0 { div { class: "rows-pad", style: "height:{rows.from as f64 * rows.h}px" } } } }
#[component]
pub fn RowsAfter(rows: Rows, len: usize, compact: bool, state: Signal<Rows>) -> Element {
    let mut state = state;
    rsx! {
        if rows.to < len { div { class: "rows-pad", style: "height:{(len - rows.to) as f64 * rows.h}px" } }
        input { class: "rows-sink", r#type: "hidden", oninput: move |e| if let Some(r) = Rows::parse(&e.value()) {
            ROW_H.lock()[compact as usize] = r.h;
            if *state.peek() != r { state.set(r) }
        } }
    }
}

/// Songs of a list as shown: sorted and filtered, with where each one is in the original list.
#[derive(Clone)]
pub struct Shown { pub order: std::rc::Rc<Vec<usize>>, pub songs: RowQueue, pub keys: std::rc::Rc<Vec<String>> }
impl PartialEq for Shown { fn eq(&self, o: &Self) -> bool { self.songs == o.songs } }
impl Shown {
    pub fn new(all: &[Song], sort: &str, query: &str, newest_first: bool) -> Self {
        let order = arrange_songs(all, sort, query, newest_first);
        let songs = RowQueue::new(order.iter().map(|&i| all[i].clone()).collect());
        Shown { keys: std::rc::Rc::new(stable_keys(&songs)), order: std::rc::Rc::new(order), songs }
    }
    /// (key, song, place in the original list) of the rows to draw.
    pub fn rows(&self, r: Rows) -> impl Iterator<Item = (String, Song, usize)> + '_ {
        (r.from..r.to.min(self.songs.len())).map(|n| (self.keys[n].clone(), self.songs[n].clone(), self.order[n]))
    }
}

/// Keys that stay with a song when the list is sorted or reordered (a song twice in a list gets "id#1").
pub fn stable_keys(songs: &[Song]) -> Vec<String> {
    let mut seen: std::collections::HashMap<&str, usize> = Default::default();
    songs.iter().map(|s| { let n = seen.entry(s.id.as_str()).or_default(); *n += 1; if *n == 1 { s.id.clone() } else { format!("{}#{}", s.id, *n - 1) } }).collect()
}

/// "A new version is out" in the sidebar: what to run to update (one command), the release page, or skip it.
#[component]
fn UpdateCard(rel: crate::update::Release) -> Element {
    let mut open = use_signal(|| false);
    let cmd = crate::update::install_command();
    let (url, ver) = (rel.url.clone(), rel.version.clone());
    rsx! {
        div { class: "update-card",
            div { class: "update-title", title: tr!("Доступна версія {0}", rel.version), Icon { name: "upgrade", size: 18 } span { {tr!("Версія {0}", rel.version)} } }
            div { class: "update-btns",
                button { class: "btn small accent", onclick: move |_| open.set(true), {tr!("Оновити")} }
                button { class: "icon-btn", title: tr!("Не нагадувати про цю версію"), onclick: move |_| { let v = ver.clone(); set(move |s| s.update_skipped = v); *UPDATE.write() = None }, Icon { name: "close", size: 18 } }
            }
        }
        if *open.read() {
            div { class: "scrim dim", onclick: move |_| open.set(false) }
            div { class: "dialog",
                h3 { {tr!("Оновлення до версії {0}", rel.version)} }
                if !rel.notes.trim().is_empty() { p { class: "dim pre update-notes", "{rel.notes}" } }
                p { if cfg!(windows) { {tr!("Відкрийте PowerShell і виконайте команду — вона завантажить нову версію й замінить стару. Бібліотека й налаштування збережуться.")} } else { {tr!("Виконайте в терміналі — команда завантажить нову версію й замінить стару. Бібліотека й налаштування збережуться.")} } }
                div { class: "cmd-box", code { "{cmd}" } button { class: "icon-btn", title: tr!("Копіювати"), onclick: move |_| { copy(cmd); toast(tr!("Команду скопійовано")) }, Icon { name: "content_copy", size: 18 } } }
                div { class: "pills",
                    button { class: "btn", onclick: move |_| crate::sys::open_url(&url), Icon { name: "open_in_new", size: 18 } {tr!("Сторінка випуску")} }
                    button { class: "btn accent", onclick: move |_| open.set(false), {tr!("Готово")} }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn drawn_and_moved_rows_stay_inside_the_list() {
        let r = |from, to| Rows { from, to, h: 56.0 };
        assert_eq!(r(0, 28).of(20), r(0, 20));
        assert_eq!(r(900, 1020).of(2000), r(900, 1020));
        // The list got shorter (a search in it): still a full screen of existing rows.
        assert_eq!(r(900, 1020).of(200), r(200 - FIRST, 200));
        assert_eq!(moved(vec![1, 2, 3, 4], 0, 2), [2, 3, 1, 4]);
        assert_eq!(moved(vec![1, 2, 3, 4], 3, 1), [1, 4, 2, 3]);
        assert_eq!(moved(vec![1, 2], 5, 0), [1, 2]);
        assert_eq!(r(900, 1020).of(1000), r(900, 1000));
        assert_eq!(r(0, 60).of(0), r(0, 0));
        assert_eq!(Rows::parse("40,160,56"), Some(r(40, 160)));
        for bad in ["", "1,2", "9,3,56", "0,10,0", "0,10,NaN", "a,b,c"] { assert_eq!(Rows::parse(bad), None, "{bad}") }
    }
    #[test]
    fn shown_keeps_the_original_places() {
        let s = |id: &str, t: &str| Song { id: id.into(), title: t.into(), artists: vec![], album: None, duration: None, thumbnail: None };
        let all = [s("1", "Б"), s("2", "А"), s("1", "Б")];
        let v = Shown::new(&all, "title", "", false);
        assert_eq!(v.rows(Rows { from: 0, to: 9, h: 56.0 }).map(|(k, s, i)| (k, s.title, i)).collect::<Vec<_>>(),
            [("2".into(), "А".into(), 1), ("1".into(), "Б".into(), 0), ("1#1".into(), "Б".to_string(), 2)]);
        assert_eq!(Shown::new(&all, "custom", "а", false).songs.len(), 1);
    }
}

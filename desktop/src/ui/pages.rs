use super::components::*;
use super::*;
use crate::db;
use crate::model::{Item, Shelf, Song};

// ---------- user layouts (same model as the phone: "id,-hidden,id") ----------
pub fn arrange(saved: &str, available: &[String]) -> Vec<(String, bool)> {
    let clean = |s: &str| s.replace(',', " ");
    let ids: Vec<String> = available.iter().map(|s| clean(s)).collect();
    let mut out: Vec<(String, bool)> = Vec::new();
    for part in saved.split(',').filter(|p| !p.trim().is_empty()) {
        let (id, on) = match part.strip_prefix('-') { Some(x) => (x.to_string(), false), None => (part.to_string(), true) };
        if ids.contains(&id) && !out.iter().any(|(i, _)| *i == id) { out.push((id, on)) }
    }
    for (i, id) in ids.iter().enumerate() { if !out.iter().any(|(x, _)| x == id) { out.insert(i.min(out.len()), (id.clone(), true)) } }
    out
}
pub fn visible(saved: &str, available: &[String]) -> Vec<String> { arrange(saved, available).into_iter().filter(|x| x.1).map(|x| x.0).collect() }
pub fn encode(l: &[(String, bool)]) -> String { l.iter().map(|(id, on)| format!("{}{}", if *on { "" } else { "-" }, id.replace(',', " "))).collect::<Vec<_>>().join(",") }
pub fn default_tabs() -> Vec<String> {
    if SETTINGS.read().ui_style == "minimal" { vec!["home".into(), "library".into(), "search".into()] } else { vec!["home".into(), "search".into(), "library".into()] }
}
pub fn ordered_tabs() -> Vec<String> { visible(&SETTINGS.read().layout_tabs, &default_tabs()) }

/// Drag ≡ to reorder, eye to hide — plus the sidebar tabs. Saved locally only.
#[component]
pub fn LayoutEditor(title: String, which: String, entries: Vec<(String, String)>, on_done: EventHandler<()>) -> Element {
    let saved = { let s = SETTINGS.read(); match which.as_str() { "home" => s.layout_home.clone(), "library" => s.layout_library.clone(), _ => s.layout_search.clone() } };
    let ids: Vec<String> = entries.iter().map(|e| e.0.clone()).collect();
    let mut blocks = use_signal(|| arrange(&saved, &ids));
    let mut tabs = use_signal(|| arrange(&SETTINGS.read().layout_tabs, &default_tabs()));
    let mut drag_b = use_signal(|| None::<(usize, usize)>);
    let mut drag_t = use_signal(|| None::<(usize, usize)>);
    let labels: std::collections::HashMap<String, String> = entries.iter().map(|(a, b)| (a.replace(',', " "), b.clone())).collect();
    let tab_labels = |id: &str| match id { "search" => tr!("Пошук"), "library" => tr!("Медіатека"), _ => tr!("Головна") };
    let w = which.clone();
    let save = move || {
        let b = encode(&blocks.read()); let t = encode(&tabs.read());
        let w = w.clone();
        set(move |s| { match w.as_str() { "home" => s.layout_home = b, "library" => s.layout_library = b, _ => s.layout_search = b }; s.layout_tabs = t });
    };
    let ids2 = ids.clone();
    rsx! {
        div { class: "page editor",
            div { class: "topbar",
                h1 { class: "page-title", "{title}" }
                div { class: "actions",
                    button { class: "btn", onclick: move |_| { blocks.set(arrange("", &ids2)); tabs.set(arrange("", &default_tabs())) }, {tr!("Скинути")} }
                    button { class: "btn accent", onclick: { let save = save.clone(); move |_| { save(); on_done.call(()) } }, {tr!("Готово")} }
                }
            }
            p { class: "dim", {tr!("Перетягніть ≡, щоб змінити порядок. Око — показати або сховати блок. Зберігається лише на цьому пристрої.")} }
            div { onmouseup: move |_| if let Some((f, t)) = reorder_end(drag_b) { let mut b = blocks.write(); let x = b.remove(f); b.insert(t, x); },
                onmouseleave: move |_| if let Some((f, t)) = reorder_end(drag_b) { let mut b = blocks.write(); let x = b.remove(f); b.insert(t, x); },
            for (i, (id, on)) in blocks.read().clone().into_iter().enumerate() {
                div { key: "{id}", class: reorder_class(*drag_b.read(), i, if on { "drag-row" } else { "drag-row off" }),
                    onmouseenter: move |_| { let d = *drag_b.peek(); if let Some((f, _)) = d { drag_b.set(Some((f, i))) } },
                    span { class: "handle", onmousedown: move |e| { e.prevent_default(); drag_b.set(Some((i, i))) }, Icon { name: "drag_indicator" } }
                    span { class: "grow", {labels.get(&id).cloned().unwrap_or(id.clone())} }
                    button { class: "icon-btn", title: if on { tr!("Сховати") } else { tr!("Показати") }, onclick: move |_| { blocks.write()[i].1 = !on }, Icon { name: if on { "visibility" } else { "visibility_off" } } }
                }
            }
            }
            h3 { {tr!("Вкладки внизу")} }
            div { onmouseup: move |_| if let Some((f, t)) = reorder_end(drag_t) { let mut v = tabs.write(); let x = v.remove(f); v.insert(t, x); },
                onmouseleave: move |_| if let Some((f, t)) = reorder_end(drag_t) { let mut v = tabs.write(); let x = v.remove(f); v.insert(t, x); },
            for (i, (id, _)) in tabs.read().clone().into_iter().enumerate() {
                div { key: "t{id}", class: reorder_class(*drag_t.read(), i, "drag-row"),
                    onmouseenter: move |_| { let d = *drag_t.peek(); if let Some((f, _)) = d { drag_t.set(Some((f, i))) } },
                    span { class: "handle", onmousedown: move |e| { e.prevent_default(); drag_t.set(Some((i, i))) }, Icon { name: "drag_indicator" } } span { class: "grow", {tab_labels(&id)} }
                }
            }
            }
        }
    }
}

// ---------- home ----------
pub fn home_blocks() -> Vec<(String, String)> {
    vec![("greeting".into(), tr!("Привітання")), ("pins".into(), tr!("Закріплене")), ("quick".into(), tr!("Швидкий вибір")), ("for_you".into(), tr!("Для вас")),
        ("again".into(), tr!("Слухати знову")), ("recent".into(), tr!("Нещодавно додане")), ("my_artists".into(), tr!("Ваші виконавці")),
        ("forgotten".into(), tr!("Давно не слухали")), ("new".into(), tr!("Нові альбоми й сингли")), ("top_tracks".into(), tr!("Топ треків")),
        ("top_artists".into(), tr!("Топ виконавців")), ("charts".into(), tr!("Чарти"))]
}

/// The song in the player at the top of Home: carry on with one click, and see what comes next.
#[component]
fn Hero() -> Element {
    let st = PSTATE.read();
    let Some(song) = st.current().cloned() else { return rsx! {} };
    let playing = st.playing;
    let next: Vec<(usize, Song)> = st.queue.iter().cloned().enumerate().skip(st.index + 1).take(3).collect();
    let cover = song.thumbnail.as_deref().map(|u| crate::yt::resize(u, 400));
    rsx! {
        div { class: "hero", onclick: move |_| *FULL.write() = true,
            div { class: "hero-light", style: light_of(song.thumbnail.as_deref()) }
            Thumb { url: cover, class: "hero-art".to_string(), round: false }
            div { class: "hero-t",
                span { if playing { {tr!("Зараз грає")} } else { {tr!("Продовжити")} } }
                h2 { class: "ellipsis2", "{song.title}" }
                div { class: "ellipsis", "{song.artist_text()}" }
            }
            if !next.is_empty() {
                div { class: "hero-next", onclick: move |e| e.stop_propagation(),
                    span { {tr!("Далі")} }
                    for (i, s) in next {
                        button { key: "{i}", onclick: move |_| playback::skip_to(i), Thumb { url: s.thumbnail.clone(), class: "t40".to_string(), round: false }
                            div { class: "row-text", div { class: "row-title ellipsis", "{s.title}" } div { class: "row-sub ellipsis", "{s.artist_text()}" } } }
                    }
                }
            }
            button { class: "round-play", title: tr!("Відтворити/пауза"), onclick: move |e| { e.stop_propagation(); playback::toggle() }, player::PlayPause { playing, size: 34 } }
        }
    }
}

/// Pinned things as small tiles: they are few and opened often.
#[component]
fn Tiles(items: Vec<Item>) -> Element {
    rsx! {
        section { class: "shelf",
            h2 { class: "shelf-title", {tr!("Закріплене")} }
            div { class: "tiles",
                for it in items {
                    {
                        let (a, b, c) = (it.clone(), it.clone(), it.clone());
                        let icon = match &it { Item::Artist { .. } => "person", Item::Album { .. } => "album", Item::Song(_) => "music_note", _ => "queue_music" };
                        rsx! {
                            div { key: "{it.key()}", class: "tile card", onclick: move |_| open(&a, None), oncontextmenu: move |e| { e.prevent_default(); open_menu(&e, b.clone(), None, None) },
                                Thumb { url: it.thumbnail().map(String::from), class: "tile-art".to_string(), round: it.is_round(), fallback: icon.to_string() }
                                div { class: "row-text", div { class: "row-title ellipsis", "{it.title()}" } div { class: "row-sub ellipsis", "{it.subtitle()}" } }
                                button { class: "card-play", title: tr!("Відтворити"), onclick: move |e| { e.stop_propagation(); play_item(c.clone()) }, Icon { name: "play_arrow", fill: true, size: 24 } }
                            }
                        }
                    }
                }
            }
        }
    }
}

#[component]
pub fn Home() -> Element {
    let _ = (LIBV.read(), HISTV.read());
    // Personal shelves are computed on this computer from the local history — nothing is sent anywhere.
    // "Refresh" picks other seeds from what you play most and like, so the selection changes each time.
    let mut quick_round = use_signal(|| 0u32);
    let quick = use_resource(move || async move {
        let _ = quick_round.read();
        use rand::seq::SliceRandom;
        let mut seeds = db::top_songs(15);
        seeds.extend(db::liked().into_iter().take(30));
        seeds.retain(|s| !s.id.starts_with("file:"));
        seeds.dedup_by(|a, b| a.id == b.id);
        seeds.shuffle(&mut rand::rng());
        let mut out: Vec<Song> = Vec::new();
        for s in seeds.into_iter().take(3) {
            let id = s.id.clone();
            if let Ok(mut r) = bg(async move { crate::yt::radio(&id).await }).await {
                let mut rest = r.split_off(1.min(r.len()));
                rest.shuffle(&mut rand::rng());
                for x in rest.into_iter().take(6) { if !out.iter().any(|o| o.id == x.id) && !db::is_disliked(&x.id) { out.push(x) } }
            }
        }
        out.shuffle(&mut rand::rng());
        out
    });
    let explore = use_resource(|| async { bg(crate::yt::explore()).await });
    // "For you": what YouTube Music lists as related to a song you play a lot (playlists, similar songs, artists);
    // a different song each time it's refreshed. Picked on this computer from the local history.
    let mut fy_round = use_signal(|| 0u32);
    let for_you = use_resource(move || async move {
        let _ = fy_round.read();
        let mut seeds = db::top_songs(20);
        seeds.extend(db::liked().into_iter().take(20));
        seeds.retain(|s| !s.id.starts_with("file:"));
        let Some(seed) = rand::prelude::IndexedRandom::choose(seeds.as_slice(), &mut rand::rng()).cloned() else { return (None, Vec::new()) };
        let id = seed.id.clone();
        let shelves = bg(async move { crate::yt::related(&id).await.unwrap_or_default() }).await;
        (Some(seed), shelves.into_iter().filter(|s| s.items.len() >= 3).take(3).collect::<Vec<_>>())
    });
    // Which blocks and in what order: Settings → Home page.
    let order = visible(&SETTINGS.read().layout_home, &home_blocks().into_iter().map(|b| b.0).collect::<Vec<_>>());
    let history = db::history(16);
    // Liked songs not heard lately: a different random dozen on every "pick again".
    let mut fg_round = use_signal(|| 0u32);
    let forgotten_m = use_memo(move || {
        use rand::seq::SliceRandom;
        let _ = fg_round.read();
        let recent: std::collections::HashSet<String> = db::history(60).into_iter().map(|s| s.id).collect();
        let mut v: Vec<Song> = db::liked().into_iter().filter(|s| !recent.contains(&s.id)).collect();
        v.shuffle(&mut rand::rng());
        v.truncate(12);
        v
    });
    let forgotten = forgotten_m.read().clone();
    let pins = db::pins();
    let mut added: Vec<Item> = db::saved("album");
    added.extend(db::saved("playlist"));
    added.extend(db::playlists().into_iter().map(|p| Item::Local { id: p.id, title: p.name, count: p.count, thumbnail: p.thumbnail }));
    let my_artists = db::saved("artist");
    let yt = explore.read().as_ref().and_then(|r| r.as_ref().ok()).cloned().unwrap_or_default();
    let yt_loading = explore.read().is_none();
    rsx! {
        div { class: "page",
            for block in order {
                match block.as_str() {
                    "greeting" => rsx! {
                        h1 { class: "greeting", {greeting()} }
                        Hero {}
                        if history.is_empty() && pins.is_empty() {
                            div { class: "card-note",
                                b { {tr!("Ваші добірки з'являться тут")} }
                                p { class: "dim", {tr!("Слухайте й ставте лайки — і тут з'являться «Швидкий вибір», мікси й новинки ваших виконавців. ")} {tr!("Рекомендації рахуються на цьому пристрої, ваші смаки нікуди не надсилаються.")} }
                            }
                        }
                    },
                    "pins" => rsx! { if !pins.is_empty() { Tiles { items: pins.clone() } } },
                    "quick" => rsx! {
                        if let Some(q) = quick.read().as_ref().filter(|q| !q.is_empty()) {
                            ShelfView { shelf: Shelf { id: None, title: tr!("Швидкий вибір"), items: q.iter().cloned().map(Item::Song).collect(), list: true },
                                on_refresh: move |_| *quick_round.write() += 1 }
                        } else if quick.read().is_none() && !history.is_empty() { div { class: "sk sk-title" } div { class: "list-grid", for i in 0..3 { SkeletonRows { key: "{i}", n: 4 } } } }
                    },
                    "for_you" => rsx! {
                        if let Some((Some(seed), shelves)) = for_you.read().as_ref().filter(|f| !f.1.is_empty()) {
                            section { class: "shelf for-you",
                                h2 { class: "shelf-title",
                                    span { {tr!("Для вас")} }
                                    button { class: "icon-btn shelf-refresh", title: tr!("Підібрати наново"), onclick: move |_| *fy_round.write() += 1, Icon { name: "refresh", size: 20 } }
                                }
                                p { class: "dim small for-you-why", {tr!("Бо ви слухаєте «{0}»", seed.title)} }
                                for s in shelves.clone() { ShelfView { key: "{s.title}", shelf: s } }
                            }
                        }
                    },
                    "again" => rsx! { if !history.is_empty() { ShelfView { shelf: Shelf { id: None, title: tr!("Слухати знову"), items: history.iter().cloned().map(Item::Song).collect(), list: false } } } },
                    "recent" => rsx! { if !added.is_empty() { ShelfView { shelf: Shelf { id: None, title: tr!("Нещодавно додане"), items: added.clone(), list: false } } } },
                    "my_artists" => rsx! { if !my_artists.is_empty() { ShelfView { shelf: Shelf { id: None, title: tr!("Ваші виконавці"), items: my_artists.clone(), list: false } } } },
                    "forgotten" => rsx! { if forgotten.len() >= 3 { ShelfView { shelf: Shelf { id: None, title: tr!("Давно не слухали"), items: forgotten.iter().cloned().map(Item::Song).collect(), list: true }, on_refresh: move |_| *fg_round.write() += 1 } } },
                    id => rsx! {
                        if let Some(sh) = yt.iter().find(|s| s.id.as_deref() == Some(id)) { ShelfView { key: "{id}", shelf: sh.clone() } }
                        else if yt_loading && id == "new" { SkeletonShelf {} }
                    },
                }
            }
        }
    }
}

// ---------- search ----------
#[component]
pub fn Search() -> Element {
    let _ = LIBV.read();
    let mut editing = use_signal(|| false);
    let q = QUERY.read().clone();
    let suggest = use_resource(move || async move {
        let q = QUERY.read().clone();
        let s = SETTINGS.read().clone();
        if q.trim().is_empty() || !s.search_suggestions || s.offline { return (vec![], vec![]) }
        sleep_ms(250).await;
        if *QUERY.peek() != q { return (vec![], vec![]) }
        bg(async move { crate::yt::suggestions(&q).await.unwrap_or_default() }).await
    });
    let explore = use_resource(|| async { bg(crate::yt::explore()).await });
    let explore_titles: Vec<(String, String)> = explore.read().as_ref().and_then(|r| r.as_ref().ok()).map(|v| v.iter().map(|s| (format!("x:{}", s.title), s.title.clone())).collect()).unwrap_or_default();
    if *editing.read() {
        let mut entries = vec![("history".to_string(), tr!("Історія пошуку"))];
        entries.extend(explore_titles.clone());
        return rsx! { LayoutEditor { title: tr!("Пошук"), which: "search", entries, on_done: move |_| editing.set(false) } };
    }
    let mut ids = vec!["history".to_string()];
    ids.extend(explore_titles.iter().map(|x| x.0.clone()));
    let order = visible(&SETTINGS.read().layout_search, &ids);
    let history = if order.contains(&"history".to_string()) { db::searches(&q) } else { vec![] };
    let (terms, items) = suggest.read().clone().unwrap_or_default();
    // What ↑ / ↓ and Enter in the search field move through: past searches, suggested searches, suggested items.
    let mut picks: Vec<Pick> = history.iter().map(|h| Pick::Text(h.clone())).collect();
    picks.extend(terms.iter().map(|t| Pick::Text(t.clone())));
    picks.extend(items.iter().cloned().map(Pick::Item));
    let n_hist = history.len();
    let n_terms = terms.len();
    if *PICKS.peek() != picks { *PICKS.write() = picks }
    let sel = *PICK_SEL.read();
    let genres = use_resource(|| async { bg(crate::yt::genres()).await.unwrap_or_default() });
    rsx! {
        div { class: "page",
            div { class: "topbar",
                h1 { class: "page-title", {tr!("Пошук")} }
            }
            if !SETTINGS.read().search_history && q.is_empty() { p { class: "dim", {tr!("Історію пошуку вимкнено в налаштуваннях приватності — запити не зберігаються.")} } }
            if !q.is_empty() && (n_hist + n_terms + items.len()) > 0 { p { class: "dim small kbd-hint", {tr!("↑ ↓ — вибрати, Enter — відкрити, Enter без вибору — усі результати")} } }
            for (i, h) in history.iter().enumerate() {
                div { key: "h{h}", class: if sel == i as i32 { "suggest sel" } else { "suggest" },
                    Icon { name: "history" }
                    span { class: "grow", onclick: { let h = h.clone(); move |_| submit_search(h.clone()) }, "{h}" }
                    button { class: "icon-btn", title: tr!("Видалити з історії"), onclick: { let h = h.clone(); move |_| db::remove_search(&h) }, Icon { name: "close", size: 18 } }
                }
            }
            for (i, t) in terms.iter().enumerate() {
                div { key: "s{t}", class: if sel == (n_hist + i) as i32 { "suggest sel" } else { "suggest" }, onclick: { let t = t.clone(); move |_| submit_search(t.clone()) }, Icon { name: "search" } span { class: "grow", "{t}" } }
            }
            for (i, it) in items.iter().enumerate() {
                div { key: "{it.key()}", class: if sel == (n_hist + n_terms + i) as i32 { "pick-row sel" } else { "pick-row" }, ItemRow { item: it.clone() } }
            }
            if q.is_empty() {
                if let Some(g) = genres.read().as_ref().filter(|g| !g.is_empty()) {
                    section { class: "shelf",
                        h2 { class: "shelf-title", {tr!("Жанри й настрій")} }
                        div { class: "genre-tiles",
                            for (id, name, color) in g.iter().cloned() {
                                button { key: "{id}", class: "genre-tile", style: "--c:#{color & 0xffffff:06x}", onclick: move |_| go(Route::Genre(id.clone(), name.clone())), "{name}" }
                            }
                        }
                    }
                }
            }
            if q.is_empty() {
                match &*explore.read() {
                    None => rsx! { SkeletonShelf {} SkeletonShelf {} },
                    Some(Err(e)) => rsx! { ErrorNote { err: e.to_string() } },
                    Some(Ok(sh)) => rsx! {
                        for id in order.iter().filter(|i| i.starts_with("x:")) {
                            if let Some(s) = sh.iter().find(|s| format!("x:{}", s.title) == **id) { ShelfView { key: "{id}", shelf: s.clone() } }
                        }
                    },
                }
            }
        }
    }
}

#[component]
pub fn Results(query: String) -> Element {
    let q = query.clone();
    let res = use_resource(move || { let q = q.clone(); async move { bg(async move { crate::yt::search_all(&q).await }).await } });
    let mut filter = use_signal(|| "all".to_string());
    let filters = [("all", tr!("Усе")), ("songs", tr!("Пісні")), ("albums", tr!("Альбоми")), ("artists", tr!("Виконавці")), ("playlists", tr!("Плейлисти"))];
    let out = rsx! {
        div { class: "page",
            TopBar { title: query.clone() }
            div { class: "chips",
                for (id, f) in filters { button { class: if *filter.read() == id { "chip on" } else { "chip" }, onclick: move |_| filter.set(id.to_string()), "{f}" } }
            }
            match &*res.read() {
                None => rsx! { SkeletonRows { n: 8 } SkeletonShelf {} },
                Some(Err(e)) => rsx! { ErrorNote { err: e.to_string() } },
                Some(Ok(shelves)) => {
                    let f = filter.read().clone();
                    rsx! {
                        for sh in shelves.iter().filter(|s| f == "all" || s.id.as_deref() == Some(f.as_str())) {
                            if f == "all" { ShelfView { key: "{sh.title}", shelf: Shelf { items: sh.items.iter().take(if sh.list { 8 } else { 20 }).cloned().collect(), ..sh.clone() } } }
                            else if sh.list {
                                {
                                    let songs: Vec<Song> = sh.items.iter().filter_map(|i| if let Item::Song(s) = i { Some(s.clone()) } else { None }).collect();
                                    let songs = RowQueue::new(songs);
                                    rsx! { for it in sh.items.clone() { ItemRow { key: "{it.key()}", item: it, context: Some(songs.clone()), ctx_title: Some(query.clone()) } } }
                                }
                            } else { div { class: "grid", for it in sh.items.clone() { ItemCard { key: "{it.key()}", item: it } } } }
                        }
                    }
                }
            }
        }
    };
    out
}

// ---------- library ----------
fn lib_entries() -> Vec<(&'static str, &'static str, String, Route)> {
    vec![("PLAYLISTS", "queue_music", tr!("Плейлисти"), Route::LibSection("playlists".into())), ("SONGS", "favorite", tr!("Сподобалися"), Route::Liked),
        ("ALBUMS", "album", tr!("Альбоми"), Route::LibSection("albums".into())), ("ARTISTS", "mic", tr!("Виконавці"), Route::LibSection("artists".into())),
        ("DOWNLOADS", "download_done", tr!("Завантажено"), Route::Downloads), ("HISTORY", "history", tr!("Історія"), Route::History)]
}

#[component]
pub fn Library() -> Element {
    let _ = LIBV.read();
    let mut editing = use_signal(|| false);
    let all = lib_entries();
    let mut ids: Vec<String> = all.iter().map(|a| a.0.to_string()).collect();
    ids.push("RECENT".into());
    if *editing.read() {
        let mut entries: Vec<(String, String)> = all.iter().map(|a| (a.0.to_string(), a.2.clone())).collect();
        entries.push(("RECENT".into(), tr!("Нещодавно додане")));
        return rsx! { LayoutEditor { title: tr!("Медіатека"), which: "library", entries, on_done: move |_| editing.set(false) } };
    }
    let order = visible(&SETTINGS.read().layout_library, &ids);
    let shown: Vec<_> = order.iter().filter_map(|id| all.iter().find(|a| a.0 == id)).cloned().collect();
    let mut recent: Vec<Item> = db::saved("album");
    recent.extend(db::saved("playlist"));
    recent.extend(db::playlists().into_iter().map(|p| Item::Local { id: p.id, title: p.name, count: p.count, thumbnail: p.thumbnail }));
    rsx! {
        div { class: "page",
            TopBar { title: tr!("Медіатека"),
            }
            div { class: "lib-list",
                for (_, icon, label, to) in shown { button { class: "lib-row", onclick: move |_| go(to.clone()), Icon { name: icon } span { class: "grow", "{label}" } span { class: "chev", Icon { name: "chevron_right" } } } }
            }
            if order.contains(&"RECENT".to_string()) {
                h2 { class: "section-head", {tr!("Нещодавно додане")} }
                if recent.is_empty() { p { class: "dim", {tr!("Тут з'являться альбоми й плейлисти, які ви додасте в медіатеку.")} } }
                div { class: "grid", for it in recent { ItemCard { key: "{it.key()}", item: it } } }
            }
        }
    }
}

#[component]
pub fn LibSection(kind: String) -> Element {
    let title = match kind.as_str() { "albums" => tr!("Альбоми"), "artists" => tr!("Виконавці"), _ => tr!("Плейлисти") };
    rsx! {
        div { class: "page",
            TopBar { title }
            match kind.as_str() {
                "albums" => rsx! { SavedGrid { kind: "album" } },
                "artists" => rsx! { SavedGrid { kind: "artist" } },
                _ => rsx! { PlaylistsList {} },
            }
        }
    }
}

#[component]
fn PlaylistsList() -> Element {
    let _ = LIBV.read();
    let mut name = use_signal(String::new);
    rsx! {
        div { class: "row-form",
            input { class: "field", placeholder: tr!("Новий плейлист"), value: "{name}", oninput: move |e| name.set(e.value()) }
            button { class: "btn accent", disabled: name.read().trim().is_empty(), onclick: move |_| { let id = db::create_playlist(name.read().trim()); name.set(String::new()); go(Route::Local(id)) }, {tr!("Створити")} }
            button { class: "btn", onclick: move |_| go(Route::Import), Icon { name: "upload_file" } {tr!("Імпортувати плейлист")} }
        }
        ItemRow { item: Item::Playlist { id: "__liked".into(), title: tr!("Сподобалися"), subtitle: tr!("Автоплейлист • {0}", db::liked_count()), thumbnail: None } }
        for p in db::playlists() { ItemRow { key: "{p.id}", item: Item::Local { id: p.id, title: p.name, count: p.count, thumbnail: p.thumbnail } } }
        for it in db::saved("playlist") { ItemRow { key: "{it.key()}", item: it } }
    }
}

#[component]
fn SavedGrid(kind: String) -> Element {
    let _ = LIBV.read();
    let items = db::saved(&kind);
    rsx! {
        if items.is_empty() { p { class: "dim", if kind == "album" { {tr!("Натисніть «Додати в медіатеку» на сторінці альбому.")} } else { {tr!("Натисніть «Підписатися» на сторінці виконавця. Підписки зберігаються тільки на цьому пристрої.")} } } }
        div { class: "grid", for it in items { ItemCard { key: "{it.key()}", item: it } } }
    }
}

#[component]
pub fn SongList(kind: String) -> Element {
    rsx! { div { class: "page", SongListInner { kind } } }
}

#[component]
fn SongListInner(kind: String) -> Element {
    let can_order = kind != "history";
    let title = match kind.as_str() { "liked" => tr!("Сподобалися"), "downloads" => tr!("Завантажено"), _ => tr!("Історія") };
    let query = use_signal(String::new);
    let mut drag = use_signal(|| None::<(usize, usize)>);
    let k = kind.clone();
    let sort_m = use_memo(use_reactive!(|k| list_sort(&k, k != "history")));
    let k = kind.clone();
    // Read again only when the library changes; "Your order" is the order you dragged songs into (Liked / Downloads).
    let all_m = use_memo(use_reactive!(|k| {
        let _ = LIBV.read();
        match k.as_str() {
            "history" => { let _ = HISTV.read(); db::history(500) }
            _ => { let raw = if k == "liked" { db::liked() } else { db::downloads() }; if *sort_m.read() == "custom" { db::custom_order(&k, raw) } else { raw } }
        }
    }));
    let k = kind.clone();
    // What is shown is also what plays (sorted / filtered).
    let shown_m = use_memo(use_reactive!(|k| { let v = Shown::new(&all_m.read(), &sort_m.read(), &query.read(), k != "downloads"); playback::fill_durations(&v.songs); v }));
    let shown = shown_m.read();
    let songs = shown.songs.clone();
    let all = all_m.read();
    let reorderable = can_order && *sort_m.read() == "custom" && query.read().is_empty();
    let compact_m = use_memo(|| SETTINGS.read().list_compact);
    let compact = *compact_m.read();
    let state = use_rows(0, compact);
    let rows = state.read().of(songs.len());
    let (s1, s2, t1, t2) = (songs.clone(), songs.clone(), title.clone(), title.clone());
    let (k1, k2) = (kind.clone(), kind.clone());
    let commit = move |list: &str, v: &[Song], f: usize, t: usize| { let mut v = v.to_vec(); let x = v.remove(f); v.insert(t, x); db::set_custom_order(list, &v) };
    let (tile, icon) = match kind.as_str() { "liked" => ("liked", "favorite"), "downloads" => ("dl", "download_done"), _ => ("hist", "history") };
    let (s3, t3) = (songs.clone(), title.clone());
    rsx! {
        PageLight { tint: match tile { "liked" => "tint-liked", "dl" => "tint-dl", _ => "tint-hist" } }
        Stick { title: title.clone(), onplay: move |_| playback::play_queue(s3.to_vec(), 0, Some(t3.clone()), false) }
        div { class: "collection-head",
            div { class: "big-art", div { class: "thumb big-cover yl-tile {tile}", Icon { name: icon, fill: true, size: 96 } } }
            div { class: "collection-info",
                h1 { "{title}" }
                div { class: "meta", {tr!("{0} пісень", all.len())} }
                div { class: "pills",
                    button { class: "btn accent", disabled: songs.is_empty(), onclick: move |_| playback::play_queue(s1.to_vec(), 0, Some(t1.clone()), false), Icon { name: "play_arrow", fill: true } {tr!("Відтворити")} }
                    button { class: "btn", disabled: songs.is_empty(), onclick: move |_| playback::play_queue(s2.to_vec(), 0, Some(t2.clone()), true), Icon { name: "shuffle" } {tr!("Перемішати")} }
                }
            }
        }
        div { class: "list-bar",
            if kind == "history" && !songs.is_empty() {
                button { class: "btn", onclick: move |_| ask(tr!("Очистити історію прослуховування?"), tr!("Усі записи історії буде видалено з цього пристрою. Статистика, лайки й плейлисти залишаться."), tr!("Очистити"), true, || db::clear_history()), {tr!("Очистити історію прослуховування")} }
            }
            div { class: "grow" }
            if !all.is_empty() { ListTools { list: kind.clone(), custom: can_order, query } }
        }
        if kind == "downloads" { ActiveDownloads {} }
        if songs.is_empty() && !(kind == "downloads" && !super::dl::DOWNLOADS.read().is_empty()) && all.is_empty() {
            p { class: "dim", match kind.as_str() {
                "liked" => tr!("Натисніть ♥ у плеєрі або в меню пісні. Лайки зберігаються лише на цьому пристрої."),
                "downloads" => tr!("Завантажені пісні грають без інтернету."),
                _ => tr!("Тут з'являться пісні, які ви слухали."),
            } }
        }
        if !all.is_empty() && songs.is_empty() { p { class: "dim", {tr!("Нічого не знайдено")} } }
        if reorderable && songs.len() > 1 { p { class: "dim small", {tr!("Перетягніть ⠿, щоб змінити порядок.")} } }
        div { class: if compact { "tracklist compact" } else { "tracklist" }, "data-flip": "", "data-rows": "{songs.len()}", "data-from": "{rows.from}", "data-to": "{rows.to}", "data-h": "{rows.h}",
            onmouseup: move |_| if let Some((f, t)) = reorder_end(drag) { let v = all_m.peek().clone(); commit(&k1, &v, f, t) },
            onmouseleave: move |_| if let Some((f, t)) = reorder_end(drag) { let v = all_m.peek().clone(); commit(&k2, &v, f, t) },
            RowsBefore { rows }
            for (k, s, i) in shown.rows(rows) {
                div { key: "{k}", "data-key": "{k}", class: reorder_class(*drag.read(), i, "drag-wrap"),
                    onmouseenter: move |_| { let d = *drag.peek(); if let Some((f, _)) = d { drag.set(Some((f, i))) } },
                    if reorderable { span { class: "handle", title: tr!("Перетягнути"), onmousedown: move |e| { e.prevent_default(); drag.set(Some((i, i))) }, Icon { name: "drag_indicator" } } }
                    ItemRow { item: Item::Song(s), context: Some(songs.clone()), ctx_title: Some(title.clone()) }
                }
            }
            RowsAfter { rows, len: songs.len(), compact, state }
        }
    }
}

/// Songs being downloaded now: progress, queued, failed (retry), cancel.
#[component]
fn ActiveDownloads() -> Element {
    use super::dl::{DlState, DOWNLOADS};
    let list = DOWNLOADS.read().clone();
    if list.is_empty() { return rsx! {} }
    let failed = list.iter().any(|e| e.1 == DlState::Failed);
    rsx! {
        div { class: "dl-box",
            div { class: "dl-head",
                b { class: "grow", {tr!("Завантажується: {0}", list.iter().filter(|e| e.1 != DlState::Failed).count())} }
                if failed { button { class: "btn small", onclick: move |_| super::dl::clear_failed(), {tr!("Прибрати невдалі")} } }
                button { class: "btn small", onclick: move |_| super::dl::cancel_all(), {tr!("Скасувати всі")} }
                button { class: "icon-btn", title: tr!("Налаштування завантажень"), onclick: move |_| { *SETTINGS_SECTION.write() = Some("downloads"); go(Route::Settings) }, Icon { name: "settings", size: 20 } }
            }
            for (song, st) in list {
                {
                    let (id1, id2) = (song.id.clone(), song.id.clone());
                    let artist = song.artists.iter().map(|a| a.name.clone()).collect::<Vec<_>>().join(", ");
                    rsx! {
                        div { key: "{song.id}", class: "dl-row",
                            Thumb { url: song.thumbnail.clone(), class: "t40".to_string(), round: false }
                            div { class: "grow row-text",
                                div { class: "row-title ellipsis", "{song.title}" }
                                match st {
                                    DlState::Running(p) => rsx! { div { class: "dl-bar", div { style: "width:{p}%" } } div { class: "dim small", "{p:.0}%" } },
                                    DlState::Queued => rsx! { div { class: "dim small ellipsis", {tr!("У черзі")} " · {artist}" } },
                                    DlState::Failed => rsx! { div { class: "small dl-failed", {tr!("Не вдалося завантажити")} } },
                                }
                            }
                            if st == DlState::Failed { button { class: "icon-btn", title: tr!("Спробувати ще раз"), onclick: move |_| super::dl::retry(&id1), Icon { name: "refresh", size: 20 } } }
                            button { class: "icon-btn", title: tr!("Скасувати"), onclick: move |_| super::dl::cancel(&id2), Icon { name: "close", size: 20 } }
                        }
                    }
                }
            }
        }
    }
}

// ---------- album / playlist ----------
#[component]
pub fn Collection(id: String, album: bool) -> Element {
    let _ = LIBV.read();
    let i2 = id.clone();
    let page = use_resource(move || { let id = i2.clone(); async move {
        if id == "__liked" { return Ok(crate::yt::AlbumPage { title: tr!("Сподобалися"), artists: vec![], subtitle: String::new(), thumbnail: None, description: None, songs: db::liked() }) }
        bg(async move { if album { crate::yt::album_page(&id).await } else { crate::yt::playlist_page(&id).await } }).await
    } });
    let kind = if album { "album" } else { "playlist" };
    let saved = db::is_saved(kind, &id);
    let query = use_signal(String::new);
    let list_id = format!("{kind}:{id}");
    let l = list_id.clone();
    let sort_m = use_memo(use_reactive!(|l| list_sort(&l, true)));
    let newest_first = id == "__liked";
    let shown_m = use_memo(use_reactive!(|newest_first| match &*page.read() {
        Some(Ok(p)) => Shown::new(&p.songs, &sort_m.read(), &query.read(), newest_first),
        _ => Shown::new(&[], "custom", "", false),
    }));
    let compact_m = use_memo(|| SETTINGS.read().list_compact);
    let compact = *compact_m.read();
    let state = use_rows(0, compact);
    let out = match &*page.read() {
        // The cover and the name are known from the card that was clicked: they are here at once, the songs follow.
        None => { let seen = previewed(&if album { Route::Album(id.clone()) } else { Route::Playlist(id.clone()) }); rsx! {
            div { class: "page",
                if let Some(v) = seen {
                    PageLight { style: light_of(v.thumb.as_deref()) }
                    TopBar { title: "".to_string() }
                    div { class: "collection-head",
                        div { class: "big-art", Thumb { url: v.thumb.clone(), class: "big-cover".to_string(), round: false } }
                        div { class: "collection-info", h1 { "{v.title}" } div { class: "meta", "{v.sub}" } div { class: "pills", div { class: "sk", style: "width:138px;height:40px;border-radius:20px" } div { class: "sk", style: "width:138px;height:40px;border-radius:20px" } } }
                    }
                } else { TopBar { title: "".to_string() } }
                SkeletonRows { n: 10 }
            }
        } },
        Some(Err(e)) => rsx! { div { class: "page", TopBar { title: "".to_string() } ErrorNote { err: e.to_string() } } },
        Some(Ok(p)) => {
            let item = if album { Item::Album { id: id.clone(), title: p.title.clone(), artists: p.artists.clone(), year: None, thumbnail: p.thumbnail.clone() } }
                else { Item::Playlist { id: id.clone(), title: p.title.clone(), subtitle: p.subtitle.clone(), thumbnail: p.thumbnail.clone() } };
            let shown = shown_m.read();
            let original = *sort_m.read() == "custom" && query.read().is_empty();
            let songs = shown.songs.clone();
            let rows = state.read().of(songs.len());
            let (s1, s2, s3) = (songs.clone(), songs.clone(), songs.clone());
            let (t1, t2) = (p.title.clone(), p.title.clone());
            let it = item.clone();
            let link = share_link(&item).unwrap_or_default();
            let (s4, t4) = (songs.clone(), p.title.clone());
            rsx! {
                div { class: "page",
                    PageLight { style: light_of(p.thumbnail.as_deref()) }
                    Stick { title: p.title.clone(), onplay: move |_| playback::play_queue(s4.to_vec(), 0, Some(t4.clone()), false) }
                    TopBar { title: "".to_string(),
                        if id != "__liked" {
                            button { class: "icon-btn", title: if saved { tr!("У медіатеці") } else { tr!("Додати в медіатеку") }, onclick: move |_| { db::save(&it, !saved); toast(if saved { tr!("Видалено з медіатеки") } else { tr!("Додано в медіатеку") }) }, Icon { name: if saved { "library_add_check" } else { "library_add" } } }
                            button { class: "icon-btn", title: tr!("Копіювати посилання"), onclick: move |_| { copy(&link); toast(tr!("Посилання скопійовано")) }, Icon { name: "link" } }
                        }
                        button { class: "icon-btn", title: tr!("Завантажити"), onclick: move |_| player::download(s3.to_vec()), Icon { name: "download" } }
                    }
                    div { class: "collection-head",
                        div { class: "big-art", Thumb { url: p.thumbnail.clone(), class: "big-cover".to_string(), round: false } }
                        div { class: "collection-info",
                            h1 { "{p.title}" }
                            if !p.artists.is_empty() {
                                div { class: "artists",
                                    for (i, a) in p.artists.clone().into_iter().enumerate() {
                                        if i > 0 { ", " }
                                        span { key: "{i}", class: if a.id.is_some() { "link" } else { "" }, onclick: move |_| if let Some(i) = a.id.clone() { go(Route::Artist(i)) }, "{a.name}" }
                                    }
                                }
                            }
                            div { class: "meta", if !p.subtitle.is_empty() { "{p.subtitle} • " } {tr!("{0} треків", p.songs.len())} }
                            if let Some(d) = &p.description { p { class: "desc", "{d}" } }
                            div { class: "pills",
                                button { class: "btn accent", onclick: move |_| playback::play_queue(s1.to_vec(), 0, Some(t1.clone()), false), Icon { name: "play_arrow", fill: true } {tr!("Відтворити")} }
                                button { class: "btn", onclick: move |_| playback::play_queue(s2.to_vec(), 0, Some(t2.clone()), true), Icon { name: "shuffle" } {tr!("Перемішати")} }
                            }
                        }
                    }
                    div { class: "list-bar", div { class: "grow" } ListTools { list: list_id.clone(), custom: true, query } }
                    if songs.is_empty() && !p.songs.is_empty() { p { class: "dim", {tr!("Нічого не знайдено")} } }
                    div { class: if compact { "tracklist compact" } else { "tracklist" }, "data-flip": "", "data-rows": "{songs.len()}", "data-from": "{rows.from}", "data-to": "{rows.to}", "data-h": "{rows.h}",
                        RowsBefore { rows }
                        for (k, s, i) in shown.rows(rows) {
                            div { key: "{k}", "data-key": "{k}",
                                ItemRow { item: Item::Song(s), context: Some(songs.clone()), ctx_title: Some(p.title.clone()), index: if album && original { Some(i + 1) } else { None } }
                            }
                        }
                        RowsAfter { rows, len: songs.len(), compact, state }
                    }
                }
            }
        }
    };
    out
}

// ---------- artist ----------
#[component]
pub fn Artist(id: String) -> Element {
    let _ = LIBV.read();
    let i2 = id.clone();
    let page = use_resource(move || { let id = i2.clone(); async move { bg(async move { crate::yt::artist_page(&id).await }).await } });
    let subscribed = db::is_saved("artist", &id);
    let out = match &*page.read() {
        None => { let seen = previewed(&Route::Artist(id.clone())); rsx! {
            div { class: "page",
                if let Some(v) = seen {
                    div { class: "artist-hero", style: "background-image:url('{img(v.thumb.as_deref())}')", div { class: "hero-shade" } }
                    div { class: "artist-name-row", div { class: "grow", h1 { "{v.title}" } } }
                } else { TopBar { title: "".to_string() } }
                div { class: "sk sk-title" } SkeletonRows { n: 5 } SkeletonShelf {}
            }
        } },
        Some(Err(e)) => rsx! { div { class: "page", TopBar { title: "".to_string() } ErrorNote { err: e.to_string() } } },
        Some(Ok(a)) => {
            let item = Item::Artist { id: id.clone(), name: a.name.clone(), subtitle: a.subscribers.clone().unwrap_or_default(), thumbnail: a.image.clone() };
            let radio = a.radio.clone();
            let name = a.name.clone();
            let bgimg = img(a.image.as_deref());
            rsx! {
                div { class: "page",
                    div { class: "artist-hero", style: "background-image:url('{bgimg}')", div { class: "hero-shade" } }
                    if let Some(r) = radio.clone() { { let n = name.clone(); rsx! { Stick { title: a.name.clone(), onplay: move |_| playback::play_radio_playlist(r.clone(), tr!("Радіо: {0}", n)) } } } }
                    div { class: "artist-name-row",
                        div { class: "grow", h1 { "{a.name}" } if let Some(s) = &a.subscribers { div { class: "dim", "{s}" } } }
                        if let Some(r) = radio.clone() {
                            { let n = name.clone(); rsx! { button { class: "round-play", title: tr!("Радіо"), onclick: move |_| playback::play_radio_playlist(r.clone(), tr!("Радіо: {0}", n)), Icon { name: "play_arrow", fill: true } } } }
                        }
                    }
                    div { class: "pills",
                        button { class: "btn", onclick: move |_| { db::save(&item, !subscribed) }, Icon { name: "star", fill: subscribed } if subscribed { {tr!("Ви підписані")} } else { {tr!("Підписатися")} } }
                        if let Some(r) = radio.clone() { button { class: "btn", onclick: move |_| playback::play_radio_playlist(r.clone(), tr!("Радіо: {0}", name)), Icon { name: "sensors" } {tr!("Радіо")} } }
                    }
                    for s in a.shelves.clone() { ShelfView { key: "{s.title}", shelf: s } }
                    if let Some(d) = &a.description { section { class: "shelf", h2 { class: "shelf-title", {tr!("Про виконавця")} } p { class: "desc", "{d}" } } }
                }
            }
        }
    };
    out
}

// ---------- local playlist (rename, cover, sort, search, reorder by dragging, remove) ----------
#[component]
pub fn LocalPlaylist(id: i64) -> Element {
    let mut renaming = use_signal(|| false);
    let mut name = use_signal(String::new);
    let mut drag = use_signal(|| None::<(usize, usize)>);
    let query = use_signal(String::new);
    let mut adding = use_signal(|| false);
    // Selection mode: positions (in the playlist) of the ticked songs.
    let mut picked = use_signal(|| None::<std::collections::BTreeSet<usize>>);
    // Read again only when the library changes; sorted again only when the songs, the sorting or the search do.
    let head_m = use_memo(use_reactive!(|id| { let _ = LIBV.read(); db::playlist(id) }));
    let all_m = use_memo(use_reactive!(|id| { let _ = LIBV.read(); db::playlist_songs(id) }));
    let sort_m = use_memo(use_reactive!(|id| list_sort(&format!("local:{id}"), true)));
    let shown_m = use_memo(move || { let v = Shown::new(&all_m.read(), &sort_m.read(), &query.read(), false); playback::fill_durations(&v.songs); v });
    let compact_m = use_memo(|| SETTINGS.read().list_compact);
    let compact = *compact_m.read();
    let state = use_rows(0, compact);
    let Some(p) = head_m.read().clone() else { return rsx! { div { class: "page", TopBar { title: "".to_string() } p { class: "dim", {tr!("Плейлист не знайдено")} } } } };
    let all = all_m.read();
    let list_id = format!("local:{id}");
    // Dragging only makes sense in the playlist's own order, with nothing filtered out.
    let reorderable = *sort_m.read() == "custom" && query.read().is_empty();
    let shown = shown_m.read();
    let songs = shown.songs.clone();
    let rows = state.read().of(songs.len());
    let (s1, s2, s3) = (songs.clone(), songs.clone(), songs.clone());
    let (t1, t2) = (p.name.clone(), p.name.clone());
    let selecting = picked.read().is_some();
    let n_picked = picked.read().as_ref().map_or(0, |p| p.len());
    let all_positions = shown.order.clone();
    let remove_picked = move |_| {
        let Some(set) = picked.peek().clone() else { return };
        if set.is_empty() { return }
        let keep: Vec<Song> = all_m.peek().iter().enumerate().filter(|(i, _)| !set.contains(i)).map(|(_, s)| s.clone()).collect();
        let n = set.len();
        ask(tr!("Прибрати {0} пісень із плейлиста?", n), tr!("Сам плейлист і решта пісень залишаться."), tr!("Прибрати"), true,
            move || { let mut p = picked; db::set_playlist_songs(id, &keep); p.set(None); toast(tr!("Прибрано пісень: {0}", n)) });
    };
    let missing_art = all.iter().filter(|s| s.id.starts_with("file:") && s.thumbnail.is_none()).count();
    let covers = *COVERS.read();
    let custom_cover = p.custom_cover;
    let pick_cover = move |_| { spawn(async move {
        let Some(f) = rfd::AsyncFileDialog::new().add_filter(tr!("Зображення"), &["jpg", "jpeg", "png", "webp"]).pick_file().await else { return };
        let path = f.path().to_path_buf();
        if !bg(async move { db::set_playlist_cover(id, Some(&path)) }).await { toast(tr!("Не вдалося відкрити зображення")) }
    }); };
    let commit = move |f: usize, t: usize| { let mut v = all_m.peek().clone(); let x = v.remove(f); v.insert(t, x); db::set_playlist_songs(id, &v) };
    let commit2 = commit.clone();
    let light = light_of(p.thumbnail.as_deref());
    let (s4, t4) = (songs.clone(), p.name.clone());
    rsx! {
        div { class: "page",
            PageLight { style: light }
            Stick { title: p.name.clone(), onplay: move |_| playback::play_queue(s4.to_vec(), 0, Some(t4.clone()), false) }
            TopBar { title: "".to_string(),
                button { class: "icon-btn", title: tr!("Перейменувати"), onclick: { let n = p.name.clone(); move |_| { name.set(n.clone()); renaming.set(true) } }, Icon { name: "edit" } }
                button { class: "icon-btn", title: tr!("Змінити обкладинку"), onclick: pick_cover, Icon { name: "add_photo_alternate" } }
                button { class: "icon-btn", title: tr!("Завантажити"), onclick: move |_| player::download(s3.to_vec()), Icon { name: "download" } }
                button { class: "icon-btn", title: tr!("Поділитися плейлистом"), onclick: move |_| share_playlist(id), Icon { name: "share" } }
                button { class: "icon-btn", title: tr!("Видалити плейлист"), onclick: { let n = p.name.clone(); move |_| confirm_delete_playlist(id, n.clone()) }, Icon { name: "delete" } }
            }
            div { class: "collection-head",
                div { class: "big-art cover-edit", title: tr!("Змінити обкладинку"), onclick: pick_cover,
                    PlaylistCover { pl: p.clone(), class: "big-cover".to_string() }
                    div { class: "cover-hint", Icon { name: "add_photo_alternate", size: 36 } span { {tr!("Змінити обкладинку")} } }
                    if custom_cover {
                        button { class: "icon-btn cover-reset", title: tr!("Прибрати власну обкладинку"), onclick: move |e| { e.stop_propagation(); db::set_playlist_cover(id, None); }, Icon { name: "close", size: 18 } }
                    }
                }
                div { class: "collection-info",
                    if *renaming.read() {
                        div { class: "row-form",
                            input { class: "field", value: "{name}", oninput: move |e| name.set(e.value()), onmounted: move |e| async move { let _ = e.set_focus(true).await; },
                                onkeydown: move |e| if e.key() == Key::Enter { db::rename_playlist(id, name.read().trim(), ""); renaming.set(false) } }
                            button { class: "btn accent", onclick: move |_| { db::rename_playlist(id, name.read().trim(), ""); renaming.set(false) }, {tr!("Зберегти")} }
                        }
                    } else { h1 { "{p.name}" } }
                    div { class: "meta", {tr!("Плейлист на пристрої • {0} треків • {1}", all.len(), crate::model::fmt_dur(all.iter().filter_map(|s| s.duration).sum()))} }
                    div { class: "pills",
                        button { class: "btn accent", disabled: songs.is_empty(), onclick: move |_| playback::play_queue(s1.to_vec(), 0, Some(t1.clone()), false), Icon { name: "play_arrow", fill: true } {tr!("Відтворити")} }
                        button { class: "btn", disabled: songs.is_empty(), onclick: move |_| playback::play_queue(s2.to_vec(), 0, Some(t2.clone()), true), Icon { name: "shuffle" } {tr!("Перемішати")} }
                        button { class: "btn", title: tr!("Знайти пісні серед «Сподобалися», історії або на YouTube Music і додати сюди"), onclick: move |_| adding.set(true), Icon { name: "add" } {tr!("Додати пісні")} }
                        if let Some((d, t)) = covers {
                            span { class: "dim small", {tr!("Пошук обкладинок: {0} з {1}", d, t)} }
                        } else if missing_art > 0 {
                            {
                                let songs = all.clone();
                                rsx! { button { class: "btn", title: tr!("Для файлів без обкладинки шукає пісню на YouTube Music за назвою й виконавцем (як звичайний пошук) і бере її обкладинку. Музика й далі грає з ваших файлів."),
                                    onclick: move |_| { let songs = songs.clone(); spawn_bg(async move { crate::covers::find(songs).await; }) },
                                    Icon { name: "image_search" } {tr!("Знайти обкладинки ({0})", missing_art)} } }
                            }
                        }
                    }
                }
            }
            if all.is_empty() { p { class: "dim", {tr!("Порожньо. Натисніть «Додати пісні» або виберіть «Зберегти в плейлист» у меню пісні.")} } }
            else if selecting {
                div { class: "list-bar select-bar",
                    span { class: "grow", b { {tr!("Вибрано: {0}", n_picked)} } }
                    button { class: "btn", onclick: move |_| picked.set(Some(all_positions.iter().copied().collect())), {tr!("Вибрати всі")} }
                    button { class: "btn danger", disabled: n_picked == 0, onclick: remove_picked, Icon { name: "delete" } {tr!("Прибрати з плейлиста")} }
                    button { class: "btn", onclick: move |_| picked.set(None), {tr!("Готово")} }
                }
            } else {
                div { class: "list-bar",
                    button { class: "btn", title: tr!("Позначити кілька пісень, щоб прибрати їх разом"), onclick: move |_| picked.set(Some(Default::default())), Icon { name: "checklist", size: 20 } {tr!("Вибрати")} }
                    div { class: "grow" } ListTools { list: list_id.clone(), custom: true, query } }
            }
            if *adding.read() { AddSongs { id, on_close: move |_| adding.set(false) } }
            if songs.is_empty() && !all.is_empty() { p { class: "dim", {tr!("Нічого не знайдено")} } }
            div { class: if compact { "tracklist compact" } else { "tracklist" }, "data-flip": "", "data-rows": "{songs.len()}", "data-from": "{rows.from}", "data-to": "{rows.to}", "data-h": "{rows.h}",
                onmouseup: move |_| if let Some((f, t)) = reorder_end(drag) { commit(f, t) },
                onmouseleave: move |_| if let Some((f, t)) = reorder_end(drag) { commit2(f, t) },
                RowsBefore { rows }
                for (k, s, i) in shown.rows(rows) {
                    if selecting {
                        {
                            let on = picked.read().as_ref().map_or(false, |p| p.contains(&i));
                            rsx! {
                                div { key: "{k}", "data-key": "{k}", class: if on { "row pick on" } else { "row pick" },
                                    onclick: move |_| { let mut v = picked.peek().clone().unwrap_or_default(); if !v.remove(&i) { v.insert(i); } picked.set(Some(v)) },
                                    input { r#type: "checkbox", class: "pick-box", checked: on, tabindex: "-1" }
                                    Thumb { url: s.thumbnail.clone(), class: "t40".to_string(), round: false }
                                    div { class: "row-text", div { class: "row-title ellipsis", "{s.title}" } div { class: "row-sub ellipsis", "{s.artist_text()}" } }
                                    span { class: "dur", {s.duration.map(crate::model::fmt_dur).unwrap_or_default()} }
                                }
                            }
                        }
                    } else {
                    div { key: "{k}", "data-key": "{k}", class: reorder_class(*drag.read(), i, "drag-wrap"),
                        onmouseenter: move |_| { let d = *drag.peek(); if let Some((f, _)) = d { drag.set(Some((f, i))) } },
                        if reorderable {
                            span { class: "handle", title: tr!("Перетягнути"), onmousedown: move |e| { e.prevent_default(); drag.set(Some((i, i))) }, Icon { name: "drag_indicator" } }
                        }
                        ItemRow { item: Item::Song(s), context: Some(songs.clone()), ctx_title: Some(p.name.clone()), local: Some((id, i)) }
                    }
                    }
                }
                RowsAfter { rows, len: songs.len(), compact, state }
            }
        }
    }
}

/// "Add songs" on a playlist page: pick from Liked, from recently played, or search YouTube Music — without leaving.
#[component]
fn AddSongs(id: i64, on_close: EventHandler<()>) -> Element {
    let _ = (LIBV.read(), HISTV.read());
    let mut q = use_signal(String::new);
    let mut tab = use_signal(|| "liked");
    let have: std::collections::HashSet<String> = db::playlist_songs(id).into_iter().map(|s| s.id).collect();
    let cur = *tab.read();
    let needle = q.read().trim().to_lowercase();
    let local: Vec<Song> = match cur { "liked" => db::liked(), "recent" => db::history(300), _ => vec![] }.into_iter()
        .filter(|s| needle.is_empty() || s.title.to_lowercase().contains(&needle) || s.artist_text().to_lowercase().contains(&needle)).take(200).collect();
    let remote = use_resource(move || async move {
        let text = q.read().trim().to_string();
        if *tab.read() != "search" || text.chars().count() < 2 { return Vec::new() }
        sleep_ms(350).await;
        if q.peek().trim() != text { return Vec::new() }
        bg(async move { crate::yt::search_songs(&text).await.unwrap_or_default() }).await
    });
    let shown: Vec<Song> = if cur == "search" { remote.read().clone().unwrap_or_default() } else { local };
    rsx! {
        div { class: "scrim dim", onclick: move |_| on_close.call(()) }
        div { class: "dialog add-songs",
            div { class: "add-head", h3 { {tr!("Додати пісні")} } button { class: "icon-btn", title: tr!("Закрити"), onclick: move |_| on_close.call(()), Icon { name: "close" } } }
            div { class: "seg", style: "--n:3;--i:{[\"liked\", \"recent\", \"search\"].iter().position(|k| *k == cur).unwrap_or(0)}",
                for (k, label) in [("liked", tr!("Сподобалися")), ("recent", tr!("Нещодавні")), ("search", tr!("YouTube Music"))] {
                    button { class: if cur == k { "on" } else { "" }, onclick: move |_| tab.set(k), "{label}" }
                }
            }
            div { class: "search-box",
                Icon { name: "search" }
                input { class: "search-input", value: "{q}", placeholder: if cur == "search" { tr!("Назва пісні або виконавець") } else { tr!("Шукати в списку") },
                    onmounted: move |e| async move { let _ = e.set_focus(true).await; }, oninput: move |e| q.set(e.value()) }
            }
            div { class: "dialog-list tall",
                if cur == "search" && remote.read().is_none() { div { class: "loading", span { class: "spinner" } } }
                if shown.is_empty() && !(cur == "search" && remote.read().is_none()) {
                    p { class: "dim center", if cur == "search" && q.read().trim().chars().count() < 2 { {tr!("Введіть назву пісні або виконавця")} } else { {tr!("Нічого не знайдено")} } }
                }
                for s in shown {
                    {
                        let added = have.contains(&s.id);
                        let s2 = s.clone();
                        rsx! {
                            div { key: "{s.id}", class: "row",
                                Thumb { url: s.thumbnail.clone(), class: "t40".to_string(), round: false }
                                div { class: "row-text", div { class: "row-title ellipsis", "{s.title}" } div { class: "row-sub ellipsis", "{s.artist_text()}" } }
                                if added { span { class: "added", title: tr!("Уже в плейлисті"), Icon { name: "check", size: 20 } } }
                                else { button { class: "icon-btn add-one", title: tr!("Додати в плейлист"), onclick: move |_| db::add_to_playlist(id, &[s2.clone()]), Icon { name: "add" } } }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A suggestion the keyboard can select in the search field.
#[derive(Clone, Debug, PartialEq)]
pub enum Pick { Text(String), Item(Item) }
pub static PICKS: GlobalSignal<Vec<Pick>> = Signal::global(Vec::new);
/// Selected suggestion (-1 = none: Enter searches for what was typed).
pub static PICK_SEL: GlobalSignal<i32> = Signal::global(|| -1);

/// Runs a search (or opens a pasted YouTube Music link).
pub fn submit_search(text: String) {
    let t = text.trim().to_string(); if t.is_empty() { return }
    *PICK_SEL.write() = -1;
    if let Some((name, ids)) = crate::share::parse_link(&t) { QUERY.write().clear(); open_shared_link(name, ids, crate::share::link_songs(&t)); return }
    if let Some((k, id)) = crate::yt::parse_link(&t) {
        match k { 'a' => go(Route::Album(id)), 'p' => go(Route::Playlist(id)), 'r' => go(Route::Artist(id)),
            _ => { spawn(async move { if let Ok(s) = bg(async move { crate::yt::track(&id).await }).await { playback::play_song(s) } }); } }
        return;
    }
    db::add_search(&t);
    *QUERY.write() = t.clone();
    go(Route::Results(t));
}
/// Enter in the search field: the selected suggestion, or a search for the text.
pub fn submit_pick() {
    let sel = *PICK_SEL.peek();
    let pick = (sel >= 0).then(|| PICKS.peek().get(sel as usize).cloned()).flatten();
    match pick {
        Some(Pick::Text(t)) => submit_search(t),
        Some(Pick::Item(it)) => { *PICK_SEL.write() = -1; open(&it, None) }
        // Its own statement on purpose: written inside the call, the borrow of QUERY lasts until submit_search returns,
        // and submit_search writes QUERY: "AlreadyBorrowed", the app closed on every Enter without a selection.
        None => { let typed = QUERY.peek().clone(); submit_search(typed) }
    }
}

/// A genre or mood: its sections of playlists.
#[component]
pub fn Genre(id: String, name: String) -> Element {
    let i2 = id.clone();
    let page = use_resource(move || { let id = i2.clone(); async move { bg(async move { crate::yt::genre(&id).await }).await } });
    rsx! {
        div { class: "page",
            TopBar { title: name.clone() }
            match &*page.read() {
                None => rsx! { SkeletonShelf {} SkeletonShelf {} },
                Some(Err(e)) => rsx! { ErrorNote { err: e.to_string() } },
                Some(Ok(sh)) => rsx! { for s in sh.clone() { ShelfView { key: "{s.title}", shelf: s } } },
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    /// Enter in the search field with nothing selected: submit_search writes QUERY, so nothing may still borrow it.
    /// A shared playlist's link takes the branch that clears the field and leaves the library on disk alone.
    #[test]
    fn enter_does_not_hold_the_query() {
        let mut dom = VirtualDom::new(|| rsx! { "" });
        dom.rebuild_in_place();
        dom.in_scope(ScopeId::ROOT, || {
            *QUERY.write() = "https://music.youtube.com/playlist?pmlist=dQw4w9WgXcQ&pmtitle=t".to_string();
            submit_pick();
            assert_eq!(*QUERY.peek(), "");
        });
    }
}

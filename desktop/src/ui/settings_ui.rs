use super::components::*;
use super::*;
use crate::db;
use crate::model::{Item, Song};

// Settings rows: a small accent-coloured icon, title + description, control on the right.
const BLUE: &str = ""; const GREEN: &str = ""; const ORANGE: &str = ""; const RED: &str = "";
const PURPLE: &str = ""; const GRAY: &str = ""; const PINK: &str = ""; const TEAL: &str = ""; const INDIGO: &str = "";

#[component]
fn Ic(name: &'static str, #[props(default = "")] color: &'static str) -> Element { let _ = color; rsx! { span { class: "set-ic", Icon { name, size: 20 } } } }

#[component]
fn Toggle(icon: &'static str, #[props(default = "")] color: &'static str, title: String, sub: Option<String>, on: bool, onchange: EventHandler<bool>) -> Element {
    rsx! {
        label { class: "set-row",
            Ic { name: icon, color }
            div { class: "grow", div { "{title}" } if let Some(s) = sub { div { class: "dim small", "{s}" } } }
            input { r#type: "checkbox", class: "switch", checked: on, onchange: move |e| onchange.call(e.checked()) }
        }
    }
}

#[component]
fn SyncedLyricsSetting(enabled: bool) -> Element {
    rsx! {
        Toggle { icon: "lyrics", title: tr!("Синхронізовані тексти (LRCLIB)"),
            sub: Some(tr!("Вимкнено: тексти лише з YouTube Music. Увімкнено: назва й виконавець надсилаються на lrclib.net")),
            on: enabled, onchange: move |v| { crate::lyrics::clear(); set(|s| s.lrclib = v) } }
    }
}

#[component]
fn WordLyricsSetting(enabled: bool) -> Element {
    rsx! {
        Toggle { icon: "lyrics", title: tr!("Текст слово в слово (Better Lyrics, NetEase)"),
            sub: Some(tr!("Час кожного слова, як в Apple Music. Увімкнено: назва, виконавець, альбом і тривалість пісні надсилаються на api.betterlyrics.org і music.163.com")),
            on: enabled, onchange: move |v| { crate::lyrics::clear(); set(|s| s.word_lyrics = v) } }
    }
}

#[component]
fn Link(icon: &'static str, #[props(default = "")] color: &'static str, title: String, sub: Option<String>, onclick: EventHandler<()>) -> Element {
    rsx! { button { class: "set-row", onclick: move |_| onclick.call(()), Ic { name: icon, color } div { class: "grow", div { "{title}" } if let Some(s) = sub { div { class: "dim small", "{s}" } } } span { class: "chev", Icon { name: "chevron_right" } } } }
}

#[component]
fn Group(title: String, children: Element) -> Element { rsx! { div { class: "group-title", "{title}" } div { class: "group", {children} } } }

const HL: &[(&str, &str)] = &[("uk", "Українська"), ("en", "English"), ("pl", "Polski"), ("de", "Deutsch"), ("fr", "Français"), ("es", "Español"), ("it", "Italiano"), ("pt", "Português"), ("cs", "Čeština"), ("ja", "日本語")];
const GL: &[&str] = &["UA", "PL", "DE", "US", "GB", "FR", "CZ", "CA", "ES", "IT", "JP"];

#[component]
pub fn Settings() -> Element {
    let s = SETTINGS.read().clone();
    let mut confirm = use_signal(|| None::<&'static str>);
    let mut sec = use_signal(|| "general");
    let sections = [("general", "settings", tr!("Загальні")), ("home", "home", tr!("Головна сторінка")), ("playback", "play_arrow", tr!("Відтворення")), ("downloads", "download", tr!("Завантаження")), ("devices", "devices", tr!("Пристрої поруч")), ("content", "language", tr!("Вміст")),
        ("privacy", "shield", tr!("Приватність")), ("stats", "bar_chart", tr!("Статистика")), ("data", "storage", tr!("Дані")),
        ("support", "volunteer_activism", tr!("Підтримка")), ("about", "info", tr!("Про застосунок"))];
    // Opened from elsewhere at a given section (e.g. the devices pop-up).
    // Read first, then clear: the read guard must be gone before the write (else AlreadyBorrowed panic).
    use_effect(move || { let want = *SETTINGS_SECTION.read(); if let Some(x) = want { sec.set(x); *SETTINGS_SECTION.write() = None } });
    let cur = *sec.read();
    rsx! {
        div { class: "page settings wide",
            TopBar { title: tr!("Налаштування") }
            div { class: "set-layout",
                nav { class: "set-nav",
                    for (id, icon, label) in sections.clone() {
                        button { class: if cur == id { "on" } else { "" }, onclick: move |_| sec.set(id), Icon { name: icon, size: 20 } span { "{label}" } }
                    }
                }
                div { class: "set-body",
                    match cur {
                        "general" => rsx! {
                            h2 { {tr!("Загальні")} }
                            div { class: "group",
                                label { class: "set-row", Ic { name: "translate" } div { class: "grow", {tr!("Мова інтерфейсу")} }
                                    select { value: "{s.ui_language}", onchange: move |e| { let v = e.value(); crate::i18n::set_language(&v); set(|s| s.ui_language = v) },
                                        option { value: "system", selected: s.ui_language == "system", {tr!("Як у системі")} }
                                        for (c, n) in crate::i18n::LANGUAGES { option { value: "{c}", selected: s.ui_language == *c, "{n}" } }
                                    }
                                }
                                label { class: "set-row", Ic { name: "open_in_full" } div { class: "grow", div { {tr!("Масштаб інтерфейсу")} } div { class: "dim small", {tr!("Розмір тексту, іконок і всіх елементів")} } }
                                    select { value: "{s.ui_scale}", onchange: move |e| if let Ok(v) = e.value().parse::<u32>() { set(|s| s.ui_scale = v) },
                                        for v in [75u32, 80, 90, 100, 110, 125, 150, 175, 200] { option { value: "{v}", selected: v == s.ui_scale, "{v}%" } }
                                    }
                                }
                                AutostartRow {}
                                Toggle { icon: "close_fullscreen", title: tr!("Згортати в трей при закритті"), sub: Some(tr!("Хрестик і комбінація закриття ховають вікно, музика грає далі. Повністю вийти — Ctrl+Q або «Закрити Privacy Music» у меню трею")), on: s.close_to_tray, onchange: move |v| set(|s| s.close_to_tray = v) }
                                label { class: "set-row", Ic { name: "tune" } div { class: "grow", div { {tr!("Апаратне прискорення")} } div { class: "dim small", {tr!("Якщо інтерфейс гальмує, спробуйте інший варіант. Застосовується після перезапуску")} } }
                                    select { onchange: move |e| { let v = e.value(); set(|s| s.gpu = v) },
                                        option { value: "auto", selected: s.gpu == "auto", {tr!("Авто")} }
                                        option { value: "on", selected: s.gpu == "on", {tr!("Увімкнено")} }
                                        option { value: "off", selected: s.gpu == "off", {tr!("Вимкнено")} }
                                    }
                                }
                                Link { icon: "palette", title: tr!("Кольори, фон і обкладинки"), sub: Some(tr!("Колір фону й акценту")), onclick: move |_| go(Route::Appearance) }
                            }
                            div { class: "group-title", {tr!("Оновлення")} }
                            UpdateSettings {}
                        },
                        "home" => rsx! {
                            h2 { {tr!("Головна сторінка")} }
                            p { class: "dim", {tr!("Виберіть, що показувати на головній, і перетягніть, щоб змінити порядок.")} }
                            HomeBlocks {}
                        },
                        "playback" => rsx! {
                            h2 { {tr!("Відтворення")} }
                            div { class: "group",
                                Toggle { icon: "all_inclusive", title: tr!("Автовідтворення"), sub: Some(tr!("Коли черга закінчується, продовжувати схожими піснями (як у YouTube Music)")), on: s.autoplay, onchange: move |v| set(|s| s.autoplay = v) }
                                label { class: "set-row", Ic { name: "graphic_eq" } div { class: "grow", div { {tr!("Плавний перехід між піснями")} } div { class: "dim small", {tr!("Кінець однієї пісні м'яко перетікає в наступну. Наступна пісня завантажується заздалегідь, тож перемикання миттєве")} } }
                                    select { onchange: move |e| if let Ok(v) = e.value().parse::<u32>() { set(|s| s.crossfade_secs = v) },
                                        for v in [0u32, 2, 4, 6, 8, 10, 12] { option { value: "{v}", selected: v == s.crossfade_secs, if v == 0 { {tr!("Вимкнено")} } else { {tr!("{0} с", v)} } } }
                                    }
                                }
                                Toggle { icon: "album", title: tr!("Альбоми без переходу"), sub: Some(tr!("Пісні одного альбому йдуть одна за одною без накладання, як задумав виконавець. Вимкніть, щоб плавний перехід був і в альбомах (наприклад, у збірках і саундтреках)")), on: s.album_gapless, onchange: move |v| set(|s| s.album_gapless = v) }
                                Toggle { icon: "headphones", title: tr!("Моноаудіо"), sub: Some(tr!("Однаковий звук в обох каналах: зручно з одним навушником")), on: s.mono, onchange: move |v| { playback::set_mono(v); *SETTINGS.write() = crate::settings::get() } }
                                OutputDevice {}
                                Toggle { icon: "volume_up", title: tr!("Підсилення гучності до 150%"), sub: Some(tr!("Для тихих записів і слабких динаміків. Обмежувач не дає звуку хрипіти")), on: s.volume_boost,
                                    onchange: move |v| { set(|s| { s.volume_boost = v; if !v && s.volume > 1.0 { s.volume = 1.0 } }); playback::set_volume(crate::settings::get().volume) } }
                                Toggle { icon: "tune", title: tr!("Еквалайзер"), sub: Some(tr!("Налаштування смуг — кнопкою еквалайзера біля гучності")), on: s.eq_on, onchange: move |v| { set(|s| s.eq_on = v); playback::apply_eq() } }
                                Toggle { icon: "data_saver_on", title: tr!("Економна якість"), sub: Some(tr!("Менший бітрейт, щоб заощадити трафік")), on: s.economy, onchange: move |v| set(|s| s.economy = v) }
                                Toggle { icon: "queue_music", title: tr!("Пам'ятати чергу"), sub: Some(tr!("Зберігати поточну чергу на пристрої між запусками")), on: s.persist_queue, onchange: move |v| { set(|s| s.persist_queue = v); if !v { playback::forget_queue_file() } } }
                                SyncedLyricsSetting { enabled: s.lrclib }
                                WordLyricsSetting { enabled: s.word_lyrics }
                                if s.lrclib || s.word_lyrics {
                                    Toggle { icon: "format_quote", title: tr!("Поступове заповнення тексту"), sub: Some(tr!("Увімкнено: рядок заповнюється так, як його співають. Вимкнено: рядок підсвічується цілком")), on: s.lyrics_flow, onchange: move |v| set(|s| s.lyrics_flow = v) }
                                }
                            }
                        },
                        "downloads" => rsx! {
                            h2 { {tr!("Завантаження")} }
                            DownloadSettings {}
                        },
                        "devices" => rsx! {
                            h2 { {tr!("Пристрої поруч")} }
                            DevicesSettings {}
                        },
                        "content" => rsx! {
                            h2 { {tr!("Вміст")} }
                            p { class: "dim", {tr!("Це те, що віддає YouTube Music. Мова самого застосунку (меню, кнопки) — у розділі «Загальні».")} " "
                                button { class: "link-btn", onclick: move |_| sec.set("general"), {tr!("Змінити мову інтерфейсу")} } }
                            div { class: "group",
                                label { class: "set-row", Ic { name: "language" } div { class: "grow", div { {tr!("Мова вмісту YouTube")} } div { class: "dim small", {tr!("Мова назв розділів, описів, підказок пошуку й жанрів від YouTube. Назви пісень лишаються такими, як їх завантажили виконавці")} } }
                                    select { value: "{s.hl}", onchange: move |e| { let v = e.value(); set(|s| s.hl = v); toast(tr!("Збережено. Розділи оновляться, коли ви їх відкриєте")) }, for (c, n) in HL { option { value: "{c}", selected: s.hl == *c, "{n}" } } } }
                                label { class: "set-row", Ic { name: "public" } div { class: "grow", div { {tr!("Регіон вмісту")} } div { class: "dim small", {tr!("Країна для нових релізів, чартів і жанрових добірок. Рекомендації «Для вас» і «Схожі» залежать від пісень, які ви слухаєте, тож мова в них може відрізнятися")} } }
                                    select { value: "{s.gl}", onchange: move |e| { let v = e.value(); set(|s| s.gl = v); toast(tr!("Збережено. Розділи оновляться, коли ви їх відкриєте")) }, for c in GL { option { value: "{c}", selected: s.gl == *c, "{c}" } } } }
                            }
                        },
                        "privacy" => rsx! {
                            h2 { {tr!("Приватність")} }
                            div { class: "group",
                                Link { icon: "security", title: tr!("Що бачить YouTube"), sub: Some(tr!("Що він отримує, а що ні • журнал мережі")), onclick: move |_| go(Route::Privacy) }
                                Link { icon: "shield", title: tr!("Максимальна приватність"), sub: Some(tr!("Вимкнути все необов'язкове одним натиском")), onclick: move |_| confirm.set(Some("max")) }
                                Toggle { icon: "cloud_off", title: tr!("Офлайн-режим"), sub: Some(tr!("Застосунок не виходить у мережу взагалі: грають лише завантажені пісні й файли з пристрою")), on: s.offline, onchange: move |v| set(|s| s.offline = v) }
                                Toggle { icon: "manage_search", title: tr!("Підказки під час пошуку"), sub: Some(tr!("Вимкнено: YouTube отримує запит лише після натискання «Шукати», а не кожну набрану літеру")), on: s.search_suggestions, onchange: move |v| set(|s| s.search_suggestions = v) }
                                Toggle { icon: "history", title: tr!("Історія прослуховування"), sub: Some(tr!("Записується тільки на цьому пристрої")), on: s.history, onchange: move |v| set(|s| s.history = v) }
                                Toggle { icon: "search", title: tr!("Історія пошуку"), sub: Some(tr!("Записується тільки на цьому пристрої")), on: s.search_history, onchange: move |v| set(|s| s.search_history = v) }
                                Toggle { icon: "image_search", title: tr!("Обкладинки для імпортованих файлів"), sub: Some(tr!("Після імпорту з Telegram шукати кожну пісню на YouTube Music за назвою й виконавцем і брати її обкладинку")), on: s.auto_covers, onchange: move |v| set(|s| s.auto_covers = v) }
                                SyncedLyricsSetting { enabled: s.lrclib }
                                WordLyricsSetting { enabled: s.word_lyrics }
                                Link { icon: "delete_sweep", title: tr!("Очистити історію прослуховування"), sub: None, onclick: move |_| { db::clear_history(); toast(tr!("Історію очищено")) } }
                                Link { icon: "search_off", title: tr!("Очистити історію пошуку"), sub: None, onclick: move |_| { db::clear_searches(); toast(tr!("Історію пошуку очищено")) } }
                            }
                        },
                        "stats" => rsx! {
                            h2 { {tr!("Статистика")} }
                            div { class: "group",
                                Toggle { icon: "bar_chart", title: tr!("Збирати статистику прослуховування"), sub: Some(tr!("Хвилини, топ пісень і виконавців, години — лише на цьому пристрої")), on: s.stats, onchange: move |v| set(|s| s.stats = v) }
                                Link { icon: "insights", title: tr!("Відкрити статистику"), sub: None, onclick: move |_| go(Route::Stats) }
                            }
                        },
                        "data" => rsx! {
                            h2 { {tr!("Дані")} }
                            div { class: "group",
                                Link { icon: "upload_file", title: tr!("Імпорт"), sub: Some(tr!("Telegram, посилання, таблиця CSV, резервна копія; перенесення на інший комп'ютер")), onclick: move |_| go(Route::Import) }
                                StorageRows {}
                                Link { icon: "delete_forever", title: tr!("Стерти всі дані"), sub: Some(tr!("Медіатека, лайки, плейлисти, історія, статистика, завантаження й кеш на цьому комп'ютері")), onclick: move |_| confirm.set(Some("wipe")) }
                            }
                        },
                        "support" => rsx! {
                            h2 { {tr!("Підтримка")} }
                            div { class: "group",
                                Link { icon: "volunteer_activism", title: tr!("Підтримати автора"), sub: None, onclick: move |_| go(Route::Support) }
                                Link { icon: "bug_report", title: tr!("Повідомити про помилку"), sub: Some(tr!("Або запропонувати ідею")), onclick: move |_| confirm.set(Some("report")) }
                            }
                        },
                        _ => rsx! {
                            h2 { {tr!("Про застосунок")} }
                            div { class: "group",
                                div { class: "set-row", Ic { name: "info" } div { class: "grow", div { "Privacy Music {env!(\"CARGO_PKG_VERSION\")}" } div { class: "dim small", {tr!("Без Google SDK, без аналітики. Каталог — YouTube Music, потоки — yt-dlp.")} } } }
                                div { class: "set-row", Ic { name: "shield" } div { class: "grow", {tr!("Гостьовий режим")} div { class: "dim small", {tr!("Без акаунта, без cookie, без ідентифікаторів пристрою")} } } }
                            }
                        },
                    }
                }
            }
        }
        if *confirm.read() == Some("report") { ReportDialog { onclose: move |_| confirm.set(None) } }
        else if let Some(c) = *confirm.read() {
            div { class: "scrim dim", onclick: move |_| confirm.set(None) }
            div { class: "dialog",
                if c == "max" {
                    h3 { {tr!("Максимальна приватність")} }
                    p { class: "pre", {tr!("Буде вимкнено:\n• тексти в такт (LRCLIB, Better Lyrics, NetEase)\n• підказки під час пошуку\n• історію прослуховування й пошуку\n• статистику\n• збереження черги між запусками\n• персональну головну й надсилання дій в акаунт (якщо ви увійшли)\n\n")} {tr!("Також: перевірку оновлень і пошук обкладинок для імпортованих файлів.")} " " {tr!("Ще більше: офлайн-режим (нуль запитів, грають лише завантаження), не входити в акаунт і VPN, щоб YouTube не бачив вашу IP-адресу.")} }
                    div { class: "pills",
                        button { class: "btn", onclick: move |_| confirm.set(None), {tr!("Скасувати")} }
                        button { class: "btn accent", onclick: move |_| { set(|s| { s.lrclib = false; s.word_lyrics = false; s.search_suggestions = false; s.history = false; s.search_history = false; s.stats = false; s.persist_queue = false; s.update_check = false; s.auto_covers = false }); playback::forget_queue_file(); confirm.set(None); toast(tr!("Максимальну приватність увімкнено")) }, {tr!("Увімкнути")} }
                    }
                } else {
                    h3 { {tr!("Стерти всі дані?")} }
                    p { class: "pre", {tr!("З цього комп'ютера буде видалено:\n• медіатеку: лайки, плейлисти, збережені альбоми й виконавців\n• історію прослуховування й пошуку, статистику\n• завантажені пісні й кеш\n• збережену чергу\n\nНалаштування залишаться. Акаунта в застосунку немає, тож нічого поза цим комп'ютером не зміниться. Це не можна скасувати.")} }
                    div { class: "pills",
                        button { class: "btn", onclick: move |_| confirm.set(None), {tr!("Скасувати")} }
                        button { class: "btn danger", onclick: move |_| {
                            for s in db::downloads() { db::remove_download(&s.id) }
                            db::wipe_all(); playback::forget_queue_file();
                            let _ = std::fs::remove_dir_all(crate::settings::cache_dir());
                            confirm.set(None); toast(tr!("Усі дані стерто"))
                        }, {tr!("Стерти")} }
                    }
                }
            }
        }
    }
}

#[component]
fn DownloadSettings() -> Element {
    let _ = LIBV.read();
    let s = SETTINGS.read().clone();
    let dir = crate::settings::download_dir();
    let dir_s = dir.display().to_string();
    // Only songs downloaded here: the user's own imported files are never counted or deleted.
    let count = db::downloads().iter().filter(|x| !x.id.starts_with("file:")).count();
    let used = super::dl::used_bytes();
    let mut confirm = use_signal(|| false);
    let active = super::dl::DOWNLOADS.read().len();
    rsx! {
        div { class: "group",
            div { class: "set-row", Ic { name: "folder_open" }
                div { class: "grow", div { {tr!("Папка для завантажень")} } div { class: "dim small ellipsis", title: "{dir_s}", "{dir_s}" } }
                button { class: "btn small", onclick: move |_| { let d = dir.clone(); let _ = std::fs::create_dir_all(&d); crate::sys::open_url(&d.display().to_string()) }, {tr!("Відкрити")} }
                button { class: "btn small", onclick: move |_| { spawn(async move {
                    if let Some(f) = rfd::AsyncFileDialog::new().set_title(tr!("Папка для завантажень")).pick_folder().await {
                        let p = f.path().display().to_string(); set(move |s| s.dl_dir = p); toast(tr!("Нові пісні завантажуватимуться сюди"))
                    } }); }, {tr!("Змінити")} }
                if !s.dl_dir.is_empty() { button { class: "btn small", title: tr!("Повернути стандартну папку"), onclick: move |_| set(|s| s.dl_dir.clear()), Icon { name: "history", size: 18 } } }
            }
            Toggle { icon: "data_saver_on", title: tr!("Менші файли"), sub: Some(tr!("Нижчий бітрейт: пісня займає приблизно вдвічі менше місця")), on: s.dl_economy, onchange: move |v| set(|s| s.dl_economy = v) }
            Link { icon: "download_done", title: tr!("Завантажені пісні"), sub: Some(if active > 0 { tr!("{0} пісень • {1} МБ • зараз завантажується: {2}", count, used / 1_000_000, active) } else { tr!("{0} пісень • {1} МБ", count, used / 1_000_000) }), onclick: move |_| go(Route::Downloads) }
            if count > 0 { Link { icon: "delete_sweep", title: tr!("Видалити всі завантаження"), sub: Some(tr!("Файли буде стерто з диска, пісні залишаться в медіатеці")), onclick: move |_| confirm.set(true) } }
        }
        p { class: "dim small", {tr!("Уже завантажені пісні залишаються там, де були; у нову папку потраплять наступні.")} }
        if *confirm.read() {
            div { class: "scrim dim", onclick: move |_| confirm.set(false) }
            div { class: "dialog",
                h3 { {tr!("Видалити всі завантаження?")} }
                p { {tr!("Буде стерто {0} файлів ({1} МБ). Пісні залишаться в медіатеці й гратимуть з інтернету.", count, used / 1_000_000)} }
                div { class: "pills",
                    button { class: "btn", onclick: move |_| confirm.set(false), {tr!("Скасувати")} }
                    button { class: "btn danger", onclick: move |_| { for x in db::downloads() { if !x.id.starts_with("file:") { db::remove_download(&x.id) } } confirm.set(false); toast(tr!("Завантаження видалено")) }, {tr!("Видалити")} }
                }
            }
        }
    }
}

/// Home page blocks: switch each on / off, drag to reorder. Saved locally.
#[component]
fn HomeBlocks() -> Element {
    let entries = super::pages::home_blocks();
    let ids: Vec<String> = entries.iter().map(|e| e.0.clone()).collect();
    let list = super::pages::arrange(&SETTINGS.read().layout_home, &ids);
    let mut drag = use_signal(|| None::<(usize, usize)>);
    let save = |l: Vec<(String, bool)>| { let v = super::pages::encode(&l); set(move |s| s.layout_home = v) };
    let (lu, ll) = (list.clone(), list.clone());
    rsx! {
        div { class: if drag.read().is_some() { "group reordering" } else { "group" },
            onmouseup: move |_| if let Some((f, t)) = reorder_end(drag) { let mut v = lu.clone(); let x = v.remove(f); v.insert(t, x); save(v) },
            onmouseleave: move |_| if let Some((f, t)) = reorder_end(drag) { let mut v = ll.clone(); let x = v.remove(f); v.insert(t, x); save(v) },
            for (i, (id, on)) in list.clone().into_iter().enumerate() {
                {
                    let label = entries.iter().find(|e| e.0 == id).map(|e| e.1.clone()).unwrap_or(id.clone());
                    let l2 = list.clone();
                    rsx! {
                        div { key: "{id}", class: reorder_class(*drag.read(), i, "set-row"),
                            onmouseenter: move |_| { let d = *drag.peek(); if let Some((f, _)) = d { drag.set(Some((f, i))) } },
                            span { class: "handle", title: tr!("Перетягнути"), onmousedown: move |e| { e.prevent_default(); drag.set(Some((i, i))) }, Icon { name: "drag_indicator", size: 20 } }
                            div { class: "grow", "{label}" }
                            input { r#type: "checkbox", class: "switch", checked: on, onchange: move |e| { let mut v = l2.clone(); v[i].1 = e.checked(); save(v) } }
                        }
                    }
                }
            }
        }
        div { class: "pills", button { class: "btn", onclick: move |_| set(|s| s.layout_home = String::new()), Icon { name: "settings_backup_restore" } {tr!("Скинути")} } }
    }
}

pub const RELEASES: &str = "https://github.com/CEOofFameIndustry/Privacy-Music/releases";
const REPORT_TO: &str = "1glimmery.bedabble.ceaseless@protonmail.com";
/// What a bug report starts with: the version and system, nothing personal.
fn report_template() -> String {
    format!("Privacy Music {} · {} {}\n\n{}\n\n{}\n\n{}\n", env!("CARGO_PKG_VERSION"), std::env::consts::OS, std::env::consts::ARCH,
        tr!("Що сталося:"), tr!("Що ви робили перед цим:"), tr!("Що мало статися:"))
}
fn mail(subject: &str) {
    let url = format!("mailto:{REPORT_TO}?subject={}&body={}", urlencoding::encode(&format!("Privacy Music desktop: {subject}")), urlencoding::encode(&report_template()));
    crate::sys::open_url(&url);
}

/// Bug report: works without a mail app too (address and a ready text to copy).
#[component]
fn ReportDialog(onclose: EventHandler<()>) -> Element {
    rsx! {
        div { class: "scrim dim", onclick: move |_| onclose.call(()) }
        div { class: "dialog",
            h3 { {tr!("Повідомити про помилку")} }
            p { {tr!("Напишіть на адресу нижче з будь-якої пошти. Скріншот дуже допомагає. Нічого не надсилається автоматично.")} }
            p { class: "key-show", "{REPORT_TO}" }
            div { class: "pills",
                button { class: "btn", onclick: move |_| { copy(REPORT_TO); toast(tr!("Адресу скопійовано")) }, Icon { name: "content_copy" } {tr!("Копіювати адресу")} }
                button { class: "btn", onclick: move |_| { copy(&report_template()); toast(tr!("Шаблон звіту скопійовано")) }, Icon { name: "edit" } {tr!("Копіювати шаблон")} }
                button { class: "btn accent", onclick: move |_| { mail(&tr!("Повідомлення про помилку")); onclose.call(()) }, Icon { name: "mail" } {tr!("Відкрити пошту")} }
            }
        }
    }
}

#[component]
pub fn Privacy() -> Element {
    let s = SETTINGS.read().clone();
    let mut tick = use_signal(|| 0u32);
    use_future(move || async move { loop { sleep_ms(1000).await; tick += 1 } });
    let _ = tick.read();
    let blocked = crate::firewall::BLOCKED.lock().clone();
    let allowed = crate::firewall::ALLOWED.load(std::sync::atomic::Ordering::Relaxed);
    rsx! {
        div { class: "page settings",
            TopBar { title: tr!("Приватність") }
            div { class: "card-note",
                b { {tr!("Що бачить YouTube")} }
                ul {
                    li { {tr!("IP-адресу пристрою — як і будь-який сайт. Щоб приховати її, використовуйте VPN або Tor (Orbot) на рівні системи.")} }
                    li { {tr!("Те, що ви шукаєте й відкриваєте: пошуковий запит, сторінку альбому, виконавця чи плейлиста та ID пісні, яку вмикаєте. Без цього музику не отримати.")} }
                    li { {tr!("Тимчасовий гостьовий токен сесії. Він живе лише в пам'яті й зникає, щойно ви закриваєте застосунок.")} }
                    if s.search_suggestions { li { {tr!("Підказки пошуку: текст, який ви друкуєте, ще до натискання «Шукати». Це можна вимкнути в налаштуваннях.")} } }
                    if s.offline { li { {tr!("Зараз нічого: увімкнено офлайн-режим, і фаєрвол блокує всі запити.")} } }
                }
            }
            div { class: "card-note",
                b { {tr!("Чого YouTube не отримує")} }
                ul {
                    li { {tr!("Жодних cookie, входу в акаунт, ID пристрою чи рекламного ID.")} }
                    li { {tr!("Звітів про відтворення (playback, watchtime, qoe, ptracking). Тому прослуховування не потрапляють в історію Google.")} }
                    li { {tr!("Вашої медіатеки, лайків, плейлистів, історії й статистики: вони лише в базі на цьому пристрої.")} }
                }
            }
            div { class: "card-note",
                b { {tr!("Інші сервіси")} }
                ul {
                    li { if s.lrclib { {tr!("LRCLIB (тексти в такт): отримує назву, виконавця й тривалість пісні, текст якої ви відкриваєте.")} } else { {tr!("LRCLIB (тексти в такт) вимкнено, тож запитів туди немає.")} } }
                    li { if s.word_lyrics { {tr!("Better Lyrics і NetEase (текст слово в слово): отримують назву, виконавця, альбом і тривалість пісні, текст якої ви відкриваєте.")} } else { {tr!("Текст слово в слово вимкнено, тож запитів до Better Lyrics і NetEase немає.")} } }
                    li { {tr!("Spotify: лише під час імпорту за посиланням — відкривається публічна сторінка плейлиста, без входу.")} }
                    if s.update_check { li { {tr!("GitHub (api.github.com): двічі на день — лише запит про номер нової версії. Вимикається в налаштуваннях.")} } }
                    if s.auto_covers { li { {tr!("Обкладинки для файлів з Telegram: назва й виконавець шукаються на YouTube Music, як звичайний пошук.")} } }
                    li { {tr!("Сервери обкладинок Google (i.ytimg.com, googleusercontent.com): бачать IP-адресу, коли завантажується картинка.")} }
                }
            }
            div { class: "group-title", {tr!("Мережевий фаєрвол")} }
            div { class: "group",
                div { class: "set-row", Ic { name: "security", color: GREEN } div { class: "grow", {tr!("Дозволено запитів: {0} • заблоковано: {1}", allowed, blocked.len())} } }
                if blocked.is_empty() { div { class: "set-row", Ic { name: "check", color: GRAY } div { class: "grow dim", {tr!("За цю сесію нічого не довелося блокувати.")} } } }
                for b in blocked { div { class: "set-row", Ic { name: "close", color: RED } span { class: "grow", "{b.host}" } } }
            }
        }
    }
}

// ---------- statistics (Spotify rules: a stream = ≥30 s or ≥90 % of a shorter track) ----------
#[component]
pub fn Stats() -> Element {
    let mut range = use_signal(|| 28i64);
    // Refreshes while open, so the song playing now is counted as it plays.
    let mut tick = use_signal(|| 0u32);
    use_future(move || async move { loop { sleep_ms(5000).await; *tick.write() += 1 } });
    let _ = tick.read();
    let now = db::now_ms();
    let plays = db::plays();
    // -1 = today (since local midnight); otherwise the last N days; 0 = all time.
    let from = match *range.read() {
        -1 => { use chrono::TimeZone; let d = chrono::Local::now().date_naive().and_hms_opt(0, 0, 0).unwrap(); chrono::Local.from_local_datetime(&d).single().map(|t| t.timestamp_millis()).unwrap_or(now - 86_400_000) }
        n if n > 0 => now - n * 86_400_000,
        _ => 0,
    };
    let rows: Vec<&(Song, i64, i64)> = plays.iter().filter(|p| p.1 >= from).collect();
    // The year-in-review cards (with real photos of the top artists once they are fetched).
    let mut photos_v = use_signal(|| 0u32);
    let _ = photos_v.read();
    let wrap = super::wrapped::with_photos(super::wrapped::compute(&plays, from));
    let want: Vec<String> = wrap.artists.iter().take(5).filter_map(|a| a.id.clone()).filter(|i| i.starts_with("UC")).collect();
    use_effect(use_reactive!(|want| { spawn(async move { if super::wrapped::fetch_photos(want).await { *photos_v.write() += 1 } }); }));
    let mut story = use_signal(|| false);
    let period = match *range.read() { -1 => tr!("Сьогодні"), 7 => tr!("7 днів"), 28 => tr!("4 тижні"), 183 => tr!("6 місяців"), _ => tr!("Весь час") };
    let cards = super::wrapped::cards(&wrap);
    let is_stream = |r: &(Song, i64, i64)| { let d = r.0.duration.map(|d| d as i64 * 1000).unwrap_or(0); r.2 >= 30_000 || (d > 0 && d < 30_000 && r.2 >= d * 9 / 10) };
    let minutes: i64 = rows.iter().map(|r| r.2).sum::<i64>() / 60_000;
    let streams = rows.iter().filter(|r| is_stream(r)).count();
    let mut songs: std::collections::HashMap<String, (Song, usize, i64)> = Default::default();
    let mut artists: std::collections::HashMap<String, (i64, usize)> = Default::default();
    for r in &rows {
        let e = songs.entry(r.0.id.clone()).or_insert((r.0.clone(), 0, 0));
        if is_stream(r) { e.1 += 1 } e.2 += r.2;
        for a in &r.0.artists { let x = artists.entry(a.name.clone()).or_insert((0, 0)); x.0 += r.2; if is_stream(r) { x.1 += 1 } }
    }
    let mut top_songs: Vec<_> = songs.into_values().filter(|s| s.1 > 0).collect();
    top_songs.sort_by(|a, b| b.1.cmp(&a.1).then(b.2.cmp(&a.2)));
    let mut top_artists: Vec<_> = artists.into_iter().collect();
    top_artists.sort_by(|a, b| b.1.0.cmp(&a.1.0).then(b.1.1.cmp(&a.1.1)));
    rsx! {
        div { class: "page",
            TopBar { title: tr!("Статистика") }
            div { class: "chips",
                for (d, l) in [(-1, tr!("Сьогодні")), (7, tr!("7 днів")), (28, tr!("4 тижні")), (183, tr!("6 місяців")), (0, tr!("Весь час"))] { button { class: if *range.read() == d { "chip on" } else { "chip" }, onclick: move |_| range.set(d), "{l}" } }
            }
            if !SETTINGS.read().stats { p { class: "dim", {tr!("Збір статистики вимкнено в налаштуваннях.")} } }
            if rows.is_empty() { p { class: "dim", {tr!("За цей час ще нічого не прослухано.")} } }
            else {
                div { class: "wr-carousel",
                    for c in cards.clone() { super::wrapped::WrapCard { key: "{c:?}", card: c, w: wrap.clone(), period: period.clone() } }
                }
                div { class: "wr-actions",
                    button { class: "btn accent", onclick: move |_| story.set(true), Icon { name: "play_arrow" } {tr!("Переглянути як історію")} }
                }
                h2 { class: "section-head", {tr!("Детальніше")} }
                div { class: "stat-cards",
                    div { class: "stat", b { "{minutes}" } span { {tr!("хвилин прослухано")} } }
                    div { class: "stat", b { "{streams}" } span { {tr!("прослуховувань")} } }
                    div { class: "stat", b { "{wrap.streak}" } span { {tr!("днів поспіль")} } }
                    div { class: "stat", b { "{wrap.new_artists}" } span { {tr!("нових виконавців")} } }
                }
            }
            if *story.read() { super::wrapped::Story { w: wrap.clone(), period: period.clone(), on_close: move |_| story.set(false) } }
            // Wide window: artists next to the songs (not lost under a long list); narrow: one under the other.
            div { class: "stats-cols",
                div {
                    h2 { class: "section-head", {tr!("Топ пісень")} }
                    for (i, (s, n, _)) in top_songs.iter().take(20).enumerate() {
                        div { key: "{s.id}", class: "stat-row", span { class: "idx", "{i + 1}" } ItemRow { item: Item::Song(s.clone()) } span { class: "stat-n", {tr!("{0} разів", n)} } }
                    }
                }
                div {
                    h2 { class: "section-head", {tr!("Топ виконавців")} }
                    div { class: "artist-stats",
                        for (i, (a, (ms, n))) in top_artists.iter().take(20).enumerate() {
                            div { key: "{a}", class: "artist-stat",
                                span { class: "idx", "{i + 1}" }
                                span { class: "artist-ini", {a.chars().next().map(|c| c.to_uppercase().to_string()).unwrap_or_default()} }
                                div { class: "grow", div { class: "artist-name ellipsis", "{a}" }
                                    div { class: "dim small", {tr!("{0} хв", ms / 60_000)} " · " {tr!("{0} прослуховувань", n)} } }
                            }
                        }
                    }
                }
            }
        }
    }
}

// ---------- appearance ----------
const BG: &[(u32, &str)] = &[(crate::settings::NIGHT, "Night"), (0x000000, "AMOLED"), (0x141416, "Graphite"), (0x0b1020, "Midnight"), (0x0c1a12, "Forest"), (0x1a0c12, "Wine"), (0x140c24, "Violet"),
    (0xffffff, "White"), (0xf6f5fa, "Mist"), (0xfbf6ee, "Warm")];
const ACCENT: &[u32] = &[crate::settings::EMBER, 0xff8a3d, 0xffc233, 0x9bd64a, 0x35c98a, 0x2fc4d4, 0x4a9dff, 0x7d7bff, 0xb876ff, 0xff6fae, 0xc2a07c, 0xffffff];

#[component]
pub fn Appearance() -> Element {
    let s = SETTINGS.read().clone();
    // Same rule as the app: a pale background means the light theme (dark text).
    let light = { let c = s.theme_bg; (0.2126 * (c >> 16 & 255) as f32 + 0.7152 * (c >> 8 & 255) as f32 + 0.0722 * (c & 255) as f32) / 255.0 > 0.5 };
    rsx! {
        div { class: "page settings",
            TopBar { title: tr!("Оформлення") }
            Group { title: tr!("Тема"),
                div { class: "seg theme-seg", style: "--n:2;--i:{light as u8}",
                    button { class: if !light { "on" } else { "" }, onclick: move |_| set(|s| s.theme_bg = crate::settings::NIGHT), {tr!("Темна")} }
                    button { class: if light { "on" } else { "" }, onclick: move |_| set(|s| { s.theme_bg = 0xf6f5fa; if s.theme_accent == 0xffffff { s.theme_accent = crate::settings::EMBER } }), {tr!("Світла")} }
                }
                Toggle { icon: "blur_on", title: tr!("Живе світло"), sub: Some(tr!("Вікно підсвічується кольорами обкладинки, що грає")), on: s.theme_aura, onchange: move |v| set(|s| s.theme_aura = v) }
            }
            Group { title: tr!("Колір фону"),
                div { class: "swatches",
                    for (c, n) in BG { button { class: if s.theme_bg == *c { "swatch on" } else { "swatch" }, title: "{n}", style: "background:#{c:06x}", onclick: move |_| set(|s| s.theme_bg = *c) } }
                    input { r#type: "color", title: tr!("Свій"), value: "#{s.theme_bg:06x}", onchange: move |e| if let Ok(v) = u32::from_str_radix(e.value().trim_start_matches('#'), 16) { set(|s| s.theme_bg = v) } }
                }
            }
            Group { title: tr!("Фонове зображення"),
                div { class: "set-row",
                    Ic { name: "palette" }
                    div { class: "grow", if s.theme_image { {tr!("Встановлено власне зображення")} } else { {tr!("Не вибрано")} } }
                    button { class: "btn", onclick: move |_| { spawn(async move {
                        let Some(f) = rfd::AsyncFileDialog::new().add_filter("Images", &["jpg", "jpeg", "png", "webp"]).pick_file().await else { return };
                        let path = f.path().to_path_buf();
                        let ok = bg(async move { tokio::fs::copy(&path, crate::settings::background_file()).await.is_ok() }).await;
                        if ok { set(|s| { s.theme_image = true; s.theme_image_v += 1 }) } else { toast(tr!("Не вдалося відкрити зображення")) }
                    }); }, Icon { name: "folder_open" } {tr!("Вибрати зображення")} }
                    if s.theme_image { button { class: "btn", onclick: move |_| { let _ = std::fs::remove_file(crate::settings::background_file()); set(|s| s.theme_image = false) }, Icon { name: "close" } {tr!("Прибрати")} } }
                }
                if s.theme_image {
                    label { class: "set-row", Ic { name: "visibility" } div { class: "grow", {tr!("Затемнення")} }
                        input { class: "volume", r#type: "range", min: "0", max: "90", value: "{s.theme_dim}", style: "--p:{s.theme_dim as f32 / 0.9}%",
                            oninput: move |e| if let Ok(v) = e.value().parse::<u32>() { set(|s| s.theme_dim = v) } }
                        span { class: "dim small", "{s.theme_dim}%" }
                    }
                    label { class: "set-row", Ic { name: "palette" } div { class: "grow", div { {tr!("Розмиття")} } div { class: "dim small", {tr!("Розмитий фон не заважає читати текст")} } }
                        input { class: "volume", r#type: "range", min: "0", max: "40", value: "{s.theme_blur}", style: "--p:{s.theme_blur as f32 / 0.4}%",
                            oninput: move |e| if let Ok(v) = e.value().parse::<u32>() { set(|s| s.theme_blur = v) } }
                        span { class: "dim small", "{s.theme_blur} px" }
                    }
                }
            }
            Group { title: tr!("Акцентний колір"),
                div { class: "swatches",
                    button { class: if s.theme_auto { "swatch auto on" } else { "swatch auto" }, title: tr!("Авто: колір обкладинки, що грає"), onclick: move |_| set(|s| s.theme_auto = true), Icon { name: "wand_stars", size: 20 } }
                    for c in ACCENT { button { class: if !s.theme_auto && s.theme_accent == *c { "swatch on" } else { "swatch" }, style: "background:#{c:06x}", onclick: move |_| set(|s| { s.theme_accent = *c; s.theme_auto = false }) } }
                    input { r#type: "color", title: tr!("Свій"), value: "#{s.theme_accent:06x}", onchange: move |e| if let Ok(v) = u32::from_str_radix(e.value().trim_start_matches('#'), 16) { set(|s| { s.theme_accent = v; s.theme_auto = false }) } }
                }
            }
        }
    }
}

/// QR code as inline SVG (drawn locally; the address never leaves the screen).
fn qr_svg(text: &str) -> String {
    qrcode::QrCode::new(text.as_bytes()).map(|c| c.render::<qrcode::render::svg::Color>().min_dimensions(200, 200).dark_color(qrcode::render::svg::Color("#000")).light_color(qrcode::render::svg::Color("#fff")).build()).unwrap_or_default()
}

#[component]
pub fn Support() -> Element {
    let mut shown = use_signal(|| None::<usize>);
    rsx! {
        div { class: "page settings",
            TopBar { title: tr!("Підтримати автора") }
            div { class: "card-note",
                b { {tr!("Дякуємо, що слухаєте з Privacy Music")} }
                p { class: "dim", {tr!("Застосунок безкоштовний, без реклами й стеження. Ось як можна допомогти йому розвиватися:")} }
            }
            div { class: "group-title", {tr!("Криптовалюта")} }
            p { class: "dim", {tr!("Підтримка приймається лише в криптовалюті. Monero рекомендовано: перекази в ній приватні за замовчуванням. Для USDT використовуйте лише мережу Arbitrum One — кошти з інших мереж буде втрачено.")} }
            for (i, d) in crate::links::DONATIONS.iter().enumerate() {
                div { key: "{d.coin}{d.network}", class: "coin",
                    div { class: "coin-head",
                        span { class: "coin-ic", "aria-hidden": "true", dangerous_inner_html: crate::links::coin_svg(d.coin) }
                        div { class: "grow", b { "{d.coin}" } span { class: "dim", " · " {tr!("мережа {0}", d.network)} } if d.recommended { span { class: "badge", {tr!("Рекомендовано")} } } }
                        if !d.address.is_empty() {
                            button { class: "btn", onclick: move |_| shown.set(if *shown.read() == Some(i) { None } else { Some(i) }), Icon { name: "table_view" } {tr!("QR-код")} }
                            button { class: "btn accent", onclick: move |_| { copy(d.address); toast(tr!("Адресу скопійовано")) }, Icon { name: "content_copy" } {tr!("Скопіювати")} }
                        }
                    }
                    if d.address.is_empty() { div { class: "coin-addr", {tr!("Адресу буде додано незабаром")} } } else { div { class: "coin-addr", "{d.address}" } }
                    if *shown.read() == Some(i) { div { class: "qr", dangerous_inner_html: "{qr_svg(d.address)}" } }
                }
            }
        }
    }
}

// ---------- moving data from the phone ----------
#[component]
pub fn Transfer() -> Element { rsx! { div { class: "page settings", TopBar { title: tr!("Імпорт") } TransferPanel {} } } }

#[component]
fn TransferPanel() -> Element {
    let mut file = use_signal(|| None::<std::path::PathBuf>);
    // Whether the picked file is encrypted (then it needs the recovery key); plain backups open as they are.
    let mut locked = use_signal(|| false);
    let mut key = use_signal(String::new);
    let mut state = use_signal(|| None::<Result<crate::backup::Summary, String>>);
    let mut busy = use_signal(|| false);
    let mut confirm = use_signal(|| false);
    let mut run = move || {
        let (Some(path), k) = (file.read().clone(), key.read().clone()) else { return };
        busy.set(true);
        spawn(async move {
            let r = bg(async move {
                let bytes = tokio::fs::read(&path).await.map_err(|e| e.to_string())?;
                let payload = crate::backup::open(&bytes, &k).map_err(|e| e.to_string())?;
                crate::backup::restore(&payload).map_err(|e| e.to_string())
            }).await;
            *SETTINGS.write() = crate::settings::get();
            crate::i18n::set_language(&crate::settings::get().ui_language);
            busy.set(false); state.set(Some(r));
        });
    };
    let name = file.read().as_ref().and_then(|p| p.file_name()).map(|n| n.to_string_lossy().to_string());
    rsx! {
        div {
            div { class: "card-note",
                b { {tr!("Перенести дані з телефона або іншого комп'ютера")} }
                p { {tr!("З іншого комп'ютера: там відкрийте Налаштування → Дані → Імпорт → «З резервної копії» і натисніть «Створити резервну копію».")} }
                p { {tr!("1. На телефоні: Налаштування → Резервні копії. Створіть копію й збережіть файл .pmbackup туди, звідки його можна взяти на комп'ютері (Proton Drive, Google Drive, кабель).")} }
                p { {tr!("2. Тут виберіть цей файл. Якщо копію зашифровано, введіть ще ключ відновлення з телефона (52 символи) — розшифрування відбувається лише на цьому комп'ютері.")} }
                p { class: "dim", {tr!("Перенесуться медіатека, плейлисти, лайки, збережені альбоми й виконавці, історія, статистика, закріплене й налаштування приватності. Поточна медіатека на комп'ютері буде замінена. Пісні з файлів телефона не переносяться.")} }
            }
            div { class: "group",
                button { class: "set-row", onclick: move |_| { spawn(async move {
                        if let Some(f) = rfd::AsyncFileDialog::new().add_filter("Privacy Music backup", &["pmbackup"]).pick_file().await {
                            let path = f.path().to_path_buf();
                            let head = { let p = path.clone(); bg(async move { tokio::fs::read(&p).await.map(|b| b.into_iter().take(16).collect::<Vec<u8>>()).unwrap_or_default() }).await };
                            locked.set(crate::backup::is_encrypted(&head));
                            file.set(Some(path)); state.set(None)
                        }
                    }); },
                    Ic { name: "folder_open", color: BLUE } div { class: "grow", div { {tr!("Файл резервної копії")} } div { class: "dim small", {name.clone().unwrap_or_else(|| tr!("Вибрати файл"))} } } span { class: "chev", Icon { name: "chevron_right" } } }
                if *locked.read() {
                    div { class: "set-row", Ic { name: "key", color: ORANGE }
                        input { class: "field key-field", placeholder: tr!("Ключ відновлення: XXXX-XXXX-XXXX-…"), value: "{key}", oninput: move |e| key.set(e.value()) } }
                }
            }
            div { class: "pills",
                button { class: "btn accent", disabled: file.read().is_none() || (*locked.read() && key.read().trim().is_empty()) || *busy.read(), onclick: move |_| confirm.set(true),
                    if *busy.read() { span { class: "spinner" } } else { Icon { name: "settings_backup_restore" } } {tr!("Перенести")} }
            }
            match state.read().clone() {
                Some(Ok(s)) => rsx! { div { class: "card-note", b { {tr!("Готово")} } p { {tr!("Пісень: {0} • лайків: {1} • плейлистів: {2} • збережено: {3} • історія: {4} • прослуховувань: {5}", s.songs, s.liked, s.playlists, s.saved, s.history, s.plays)} } } },
                Some(Err(e)) => rsx! { ErrorNote { err: e.to_string() } },
                None => rsx! {},
            }
        }
        ExportPanel {}
        if *confirm.read() {
            div { class: "scrim dim", onclick: move |_| confirm.set(false) }
            div { class: "dialog",
                h3 { {tr!("Замінити медіатеку на комп'ютері?")} }
                p { {tr!("Медіатека, історія й статистика на цьому комп'ютері будуть замінені даними з резервної копії.")} }
                div { class: "pills",
                    button { class: "btn", onclick: move |_| confirm.set(false), {tr!("Скасувати")} }
                    button { class: "btn accent", onclick: move |_| { confirm.set(false); run() }, {tr!("Перенести")} }
                }
            }
        }
    }
}

/// This computer's library as a backup (plain, or encrypted if chosen), for another computer (Windows ↔ Linux) or the phone.
#[component]
fn ExportPanel() -> Element {
    let mut encrypt = use_signal(|| false);
    let mut key = use_signal(|| None::<(String, String)>);
    let mut err = use_signal(|| None::<String>);
    let mut busy = use_signal(|| false);
    let export = move |_| { spawn(async move {
        let stamp = chrono::Local::now().format("%Y-%m-%d_%H%M").to_string();
        let Some(f) = rfd::AsyncFileDialog::new().set_file_name(format!("privacymusic-{stamp}.pmbackup")).add_filter("Privacy Music backup", &["pmbackup"]).save_file().await else { return };
        let path = f.path().to_path_buf();
        busy.set(true);
        let enc = *encrypt.peek();
        let r = bg(async move { let (bytes, k) = crate::backup::create(enc).map_err(|e| e.to_string())?; tokio::fs::write(&path, bytes).await.map_err(|e| e.to_string())?; Ok::<_, String>((k, path.display().to_string())) }).await;
        busy.set(false);
        match r {
            Ok((Some(k), path)) => { err.set(None); key.set(Some((k, path))) }
            Ok((None, _)) => { err.set(None); toast(tr!("Резервну копію збережено")) }
            Err(e) => err.set(Some(e)),
        }
    }); };
    rsx! {
        div { class: "card-note",
            b { {tr!("Перенести дані з цього комп'ютера")} }
            p { {tr!("Створює резервну копію: медіатека, лайки, плейлисти, збережені альбоми й виконавці, історія, статистика й налаштування приватності. Її відкриває інший комп'ютер (Windows чи Linux) і телефон.")} }
            p { class: "dim", {tr!("Самі музичні файли (імпортовані з Telegram чи з диска) у копію не входять: скопіюйте їх окремо. Пісні з них залишаться в плейлистах і лайках і гратимуть, щойно файли будуть на тому самому місці.")} }
            div { class: "group",
                Toggle { icon: "lock", title: tr!("Зашифрувати копію"), sub: Some(tr!("Файл відкривається лише з ключем відновлення, який буде показано один раз. Без шифрування файл може прочитати будь-хто, у кого він опиниться.")),
                    on: *encrypt.read(), onchange: move |v| encrypt.set(v) }
            }
            div { class: "pills",
                button { class: "btn accent", disabled: *busy.read(), onclick: export, if *busy.read() { span { class: "spinner" } } else { Icon { name: "backup" } } {tr!("Створити резервну копію")} }
            }
        }
        if let Some(e) = err.read().clone() { ErrorNote { err: e } }
        if let Some((k, path)) = key.read().clone() {
            div { class: "scrim dim" }
            div { class: "dialog",
                h3 { {tr!("Ключ відновлення")} }
                p { {tr!("Без цього ключа копію не відкрити. Він показується лише зараз: збережіть його в менеджері паролів або запишіть.")} }
                p { class: "key-show", "{k}" }
                p { class: "dim small", {tr!("Файл: {0}", path)} }
                div { class: "pills",
                    { let k2 = k.clone(); rsx! { button { class: "btn", onclick: move |_| { copy(&k2); toast(tr!("Ключ скопійовано")) }, Icon { name: "content_copy" } {tr!("Копіювати")} } } }
                    button { class: "btn accent", onclick: move |_| key.set(None), {tr!("Ключ збережено")} }
                }
            }
        }
    }
}

// ---------- import ----------
#[derive(Clone, PartialEq)]
enum Step { Idle, Working(String), Review { name: String, entries: Vec<crate::importer::Entry>, songs: Vec<Song> }, Done(String) }

#[component]
pub fn Import() -> Element {
    let mut step = use_signal(|| Step::Idle);
    let mut link = use_signal(String::new);
    let mut progress = use_signal(|| (0usize, 0usize));
    let mut keep_files = use_signal(|| true);
    let mut src_tab = use_signal(|| "telegram");
    let pick = move |kind: &'static str| async move {
        let mut d = rfd::AsyncFileDialog::new();
        d = if kind == "tg" { d.set_title(tr!("Файл result.json з експорту Telegram")).add_filter("Telegram export", &["json"]) } else { d.add_filter("CSV / TSV", &["csv", "tsv", "txt"]) };
        let Some(f) = d.pick_file().await else { return };
        let path = f.path().to_path_buf();
        step.set(Step::Working(tr!("Читаю файл…")));
        let r = if kind == "tg" { crate::importer::telegram(&path) } else { crate::importer::table(&path).map(|e| (path.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default(), e)) };
        match r {
            Ok((name, entries)) if !entries.is_empty() => step.set(Step::Review { name, entries, songs: vec![] }),
            Ok(_) => step.set(Step::Done(tr!("У файлі не знайдено пісень"))),
            Err(e) => step.set(Step::Done(e.to_string())),
        }
    };
    let finish = move |name: String, entries: Vec<crate::importer::Entry>, songs: Vec<Song>| async move {
        let mut found = songs;
        let mut missing = 0;
        let keep = *keep_files.read();
        // Telegram files that were exported play from disk; the rest are looked up on YouTube Music.
        let (local, remote): (Vec<_>, Vec<_>) = entries.into_iter().partition(|e| keep && e.file.is_some());
        let local_songs: Vec<Song> = local.iter().filter_map(crate::importer::local_song).collect();
        if !remote.is_empty() {
            step.set(Step::Working(tr!("Шукаю пісні на YouTube Music…")));
            let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
            let job = bg(crate::importer::match_all(remote, move |d, t| { let _ = tx.send((d, t)); }));
            let mut job = Box::pin(job);
            let (m, miss) = loop {
                tokio::select! {
                    r = &mut job => break r,
                    Some(p) = rx.recv() => progress.set(p),
                }
            };
            found.extend(m); missing = miss.len();
        }
        let mut all = local_songs; all.extend(found);
        if all.is_empty() { step.set(Step::Done(tr!("Нічого не вдалося знайти"))); return }
        let id = db::create_playlist(&name);
        db::add_to_playlist(id, &all);
        // Telegram files have no artwork: look it up on YouTube Music in the background (Settings → Privacy can turn it off).
        if SETTINGS.peek().auto_covers { let a = all.clone(); spawn_bg(async move { crate::covers::find(a).await; }) }
        let n = all.len();
        step.set(Step::Done(tr!("Імпортовано {0} пісень у «{1}». Не знайдено: {2}", n, name, missing)));
    };
    rsx! {
        div { class: "page settings",
            TopBar { title: tr!("Імпорт") }
            match step.read().clone() {
                Step::Idle => rsx! {
                    p { class: "dim import-intro", {tr!("Перенесіть музику, яку вже зібрали деінде: аудіо з чатів Telegram, плейлисти Spotify і YouTube Music за посиланням, таблиці CSV / Excel (Exportify, TuneMyMusic, Google Takeout) або всю медіатеку з телефона. Усе стає плейлистами на цьому комп'ютері.")} }
                    div { class: "chips",
                        for (id, label) in [("telegram", "Telegram".to_string()), ("link", tr!("Посилання")), ("pmfile", tr!("Файл плейлиста")), ("table", tr!("Таблиця")), ("phone", tr!("З резервної копії"))] {
                            button { class: if *src_tab.read() == id { "chip on" } else { "chip" }, onclick: move |_| src_tab.set(id), "{label}" }
                        }
                    }
                    if *src_tab.read() == "telegram" { div { class: "card-note",
                        b { "Telegram" }
                        p { class: "dim", {tr!("У Telegram Desktop: Налаштування → Додатково → Експорт даних (або ⋮ у чаті → Експорт історії чату), формат JSON, з аудіофайлами. Потім виберіть файл result.json. Застосунок не входить у ваш Telegram — він лише читає експорт.")} }
                        Toggle { icon: "music_note", color: BLUE, title: tr!("Зберегти аудіофайли з експорту"), sub: Some(tr!("Пісні, файли яких є в експорті, гратимуть з диска без інтернету. Решту знайдемо на YouTube Music.")), on: *keep_files.read(), onchange: move |v| keep_files.set(v) }
                        button { class: "btn accent", onclick: move |_| { spawn(pick("tg")); }, Icon { name: "folder_open" } {tr!("Вибрати result.json")} }
                    } }
                    if *src_tab.read() == "link" { div { class: "card-note",
                        b { {tr!("Посилання")} }
                        p { class: "dim", {tr!("Плейлист або альбом YouTube Music, публічний плейлист Spotify або посилання на плейлист з Privacy Music.")} }
                        div { class: "row-form",
                            input { class: "field", placeholder: "https://…", value: "{link}", oninput: move |e| link.set(e.value()) }
                            button { class: "btn accent", disabled: link.read().trim().is_empty(), onclick: move |_| {
                                let url = link.read().trim().to_string();
                                spawn(async move {
                                    step.set(Step::Working(tr!("Завантажую список…")));
                                    match bg(async move { crate::importer::link(&url).await }).await {
                                        Ok((name, entries, songs)) => step.set(Step::Review { name, entries, songs }),
                                        Err(e) => step.set(Step::Done(e.to_string())),
                                    }
                                });
                            }, {tr!("Імпортувати")} }
                        }
                    } }
                    if *src_tab.read() == "pmfile" { div { class: "card-note",
                        b { {tr!("Файл плейлиста")} }
                        p { class: "dim", {tr!("Файл «….pmplaylist.json», яким з вами поділилися з Privacy Music на телефоні чи комп'ютері.")} }
                        button { class: "btn accent", onclick: move |_| { spawn(async move {
                            let Some(f) = rfd::AsyncFileDialog::new().add_filter(tr!("Плейлист Privacy Music"), &["json"]).pick_file().await else { return };
                            match std::fs::read_to_string(f.path()).ok().and_then(|t| crate::share::parse_file(&t)) {
                                Some((name, desc, songs)) if !songs.is_empty() => *INCOMING.write() = Some(Incoming { name, desc, songs: Some(songs), failed: false }),
                                _ => step.set(Step::Done(tr!("Це не файл плейлиста Privacy Music"))),
                            }
                        }); }, Icon { name: "folder_open" } {tr!("Вибрати файл")} }
                    } }
                    if *src_tab.read() == "table" { div { class: "card-note",
                        b { {tr!("Таблиця")} }
                        p { class: "dim", {tr!("CSV або TSV з колонками назви й виконавця (Exportify, TuneMyMusic, Google Takeout…).")} }
                        button { class: "btn", onclick: move |_| { spawn(pick("csv")); }, Icon { name: "table_view" } {tr!("Вибрати файл")} }
                    } }
                    if *src_tab.read() == "phone" { TransferPanel {} }
                },
                Step::Working(msg) => rsx! { div { class: "card-note center", p { "{msg}" } if progress.read().1 > 0 { progress { max: "{progress.read().1}", value: "{progress.read().0}" } p { class: "dim", "{progress.read().0} / {progress.read().1}" } } } },
                Step::Review { name, entries, songs } => {
                    let files = entries.iter().filter(|e| e.file.is_some()).count();
                    let (n2, e2, s2) = (name.clone(), entries.clone(), songs.clone());
                    rsx! {
                        div { class: "card-note",
                            b { "{name}" }
                            p { {tr!("Знайдено пісень: {0}", entries.len() + songs.len())} if files > 0 { " • " {tr!("з файлами: {0}", files)} } }
                            div { class: "pills",
                                button { class: "btn", onclick: move |_| step.set(Step::Idle), {tr!("Скасувати")} }
                                button { class: "btn accent", onclick: move |_| { spawn(finish(n2.clone(), e2.clone(), s2.clone())); }, {tr!("Створити плейлист")} }
                            }
                        }
                        for (i, e) in entries.iter().take(200).enumerate() { div { key: "{i}", class: "set-row", span { class: "grow", "{e.artist} — {e.title}" } if e.file.is_some() { span { class: "dim small", "♪ file" } } } }
                    }
                },
                Step::Done(msg) => rsx! { div { class: "card-note center", p { "{msg}" } button { class: "btn", onclick: move |_| step.set(Step::Idle), {tr!("Готово")} } } },
            }
        }
    }
}

/// One row per kind of data with four choices, drawn as icons: phone → computer, both ways, computer → phone, off.
/// The choice is the same on both devices (changed here → changed on the phone).
#[component]
fn SyncDirections() -> Element {
    let _ = SETTINGS.read();
    let rows = [("likes", "favorite", tr!("Вподобані пісні")), ("playlists", "queue_music", tr!("Плейлисти")), ("saved", "library_music", tr!("Збережені альбоми й виконавці")),
        ("stats", "bar_chart", tr!("Статистика й історія прослуховувань")), ("eq", "equalizer", tr!("Пресети еквалайзера"))];
    rsx! {
        div { class: "sync-dirs",
            for (cat, icon, title) in rows {
                {
                    let cur = crate::link::dir(cat);
                    let label = match cur.as_str() { "to_pc" => tr!("Телефон → комп'ютер"), "to_phone" => tr!("Комп'ютер → телефон"), "off" => tr!("Не синхронізується"), _ => tr!("В обидва боки") };
                    rsx! {
                        div { key: "{cat}", class: "sync-dir",
                            div { class: "sync-dir-head", Icon { name: icon, size: 20 } span { class: "grow", "{title}" } span { class: "dim small", "{label}" } }
                            div { class: "seg sync-seg",
                                for d in crate::link::DIRS {
                                    button { class: if cur == d { "on" } else { "" },
                                        title: match d { "to_pc" => tr!("Телефон → комп'ютер"), "to_phone" => tr!("Комп'ютер → телефон"), "off" => tr!("Не синхронізувати"), _ => tr!("В обидва боки") },
                                        onclick: move |_| { crate::link::set_dir(cat, d); *SETTINGS.write() = crate::settings::get() },
                                        match d {
                                            "off" => rsx! { Icon { name: "sync_disabled", size: 20 } },
                                            "to_phone" => rsx! { Icon { name: "computer", size: 20 } Icon { name: "arrow_forward", size: 16 } Icon { name: "mobile", size: 20 } },
                                            "both" => rsx! { Icon { name: "mobile", size: 20 } Icon { name: "sync_alt", size: 16 } Icon { name: "computer", size: 20 } },
                                            _ => rsx! { Icon { name: "mobile", size: 20 } Icon { name: "arrow_forward", size: 16 } Icon { name: "computer", size: 20 } },
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            p { class: "dim small", {tr!("Вибір однаковий на обох пристроях: змінили тут — зміниться й на телефоні. Файли, що є лише на комп'ютері, не передаються.")} }
        }
    }
}

/// Connecting a phone: what to do on it, this computer's address, and the code to compare.
/// Shown in Settings → Devices nearby and in the devices popup.
#[component]
pub fn PairingPanel() -> Element {
    let pairing = LINK.read().pairing.clone();
    let none_yet = LINK.read().devices.is_empty();
    rsx! {
                match pairing {
                    crate::link::Pairing::Waiting => rsx! {
                        PairHelp {}
                        button { class: "btn small", onclick: move |_| crate::link::cancel_pairing(), {tr!("Скасувати")} }
                    },
                    crate::link::Pairing::Confirm { code, name } => rsx! {
                        div { class: "pair-box",
                            div { {tr!("Перевірте, що на «{0}» показано той самий код:", name)} }
                            div { class: "pair-code", "{&code[..3]} {&code[3..]}" }
                            div { class: "dim small", {tr!("Якщо коди відрізняються, хтось у мережі намагається втрутитися — скасуйте.")} }
                            div { class: "row-btns",
                                button { class: "btn accent", onclick: move |_| crate::link::confirm_pairing(true), {tr!("Код збігається")} }
                                button { class: "btn", onclick: move |_| crate::link::confirm_pairing(false), {tr!("Скасувати")} }
                            }
                        }
                    },
                    other if none_yet && !matches!(other, crate::link::Pairing::Done(_)) => rsx! {
                        if let crate::link::Pairing::Failed(msg) = &other { div { class: "set-row", Ic { name: "info" } div { class: "grow dim", "{msg}" } } }
                        PairHelp {}
                    },
                    other => rsx! {
                        if let crate::link::Pairing::Done(name) = &other { div { class: "set-row", Ic { name: "check" } div { class: "grow", {tr!("«{0}» під'єднано", name)} } } }
                        if let crate::link::Pairing::Failed(msg) = &other { div { class: "set-row", Ic { name: "info" } div { class: "grow dim", "{msg}" } } }
                        Link { icon: "add", title: tr!("Під'єднати телефон"), sub: Some(tr!("Потрібен Privacy Music на телефоні в тій самій мережі Wi‑Fi")), onclick: move |_| crate::link::start_pairing() }
                    },
                }
    }
}

/// The steps on the phone, in plain words, with this computer's name and address.
#[component]
fn PairHelp() -> Element {
    let name = crate::link::device_name();
    rsx! {
        div { class: "pair-box pair-help",
            div { class: "pair-wait", span { class: "spinner small" } b { {tr!("Комп'ютер готовий до під'єднання")} } }
            ol {
                li { {tr!("Телефон і цей комп'ютер — в одній мережі Wi‑Fi.")} }
                li { {tr!("На телефоні в Privacy Music натисніть кнопку пристроїв у плеєрі (або Налаштування → Пристрої поруч) і виберіть «{0}».", name)} }
                li { {tr!("Порівняйте шестизначний код на обох екранах і підтвердьте.")} }
            }
            if let Some(ip) = crate::link::local_address() { div { class: "dim small", {tr!("Комп'ютера немає в списку на телефоні? Виберіть там «Ввести адресу вручну» і введіть: {0}", ip)} } }
            div { class: "dim small", {tr!("На телефоні ще немає Privacy Music? Встановіть застосунок для Android зі сторінки випусків: ")}
                span { class: "link", onclick: move |_| crate::sys::open_url(RELEASES), "{RELEASES}" } }
        }
    }
}

/// The code to compare, wherever you are in the app, as soon as a phone asks to connect.
#[component]
pub fn PairDialog() -> Element {
    let pairing = LINK.read().pairing.clone();
    let crate::link::Pairing::Confirm { code, name } = pairing else { return rsx! {} };
    rsx! {
        div { class: "scrim dim" }
        div { class: "dialog", role: "alertdialog",
            h3 { {tr!("Під'єднати «{0}»?", name)} }
            p { {tr!("Перевірте, що на «{0}» показано той самий код:", name)} }
            div { class: "pair-code", "{&code[..3]} {&code[3..]}" }
            p { class: "dim small", {tr!("Якщо коди відрізняються, хтось у мережі намагається втрутитися — скасуйте.")} }
            div { class: "pills dialog-btns",
                button { class: "btn", onclick: move |_| crate::link::confirm_pairing(false), {tr!("Скасувати")} }
                button { class: "btn accent", onclick: move |_| crate::link::confirm_pairing(true), {tr!("Код збігається")} }
            }
        }
    }
}

/// Settings → Devices nearby: turn the link on, pair the phone, choose what is shared.
#[component]
fn DevicesSettings() -> Element {
    let s = SETTINGS.read().clone();
    let link = LINK.read().clone();
    let pairing = link.pairing.clone();
    rsx! {
        p { class: "dim", {tr!("Ваш телефон і цей комп'ютер знаходять одне одного лише у вашій локальній мережі (Wi‑Fi) і спілкуються напряму, з наскрізним шифруванням. Жодних серверів чи акаунтів: якщо вимкнено, застосунок нічого не надсилає й не слухає.")} }
        div { class: "group",
            Toggle { icon: "devices", title: tr!("Пристрої поруч"), sub: Some(tr!("Перемикати, де грає музика, керувати з телефона, синхронізувати медіатеку")), on: s.link,
                onchange: move |v| { set(|s| s.link = v); crate::link::apply() } }
            if let Some(err) = link.error.clone() { div { class: "set-row", Ic { name: "info" } div { class: "grow dim small", "{err}" } } }
        }
        if s.link {
            div { class: "group-title", {tr!("Під'єднані пристрої")} }
            div { class: "group",
                for d in link.devices.clone() {
                    {
                        let id = d.id.clone();
                        rsx! {
                            div { class: "set-row", Ic { name: "mobile" }
                                div { class: "grow", div { "{d.name}" } div { class: "dim small", if d.online { {tr!("У мережі")} } else { {tr!("Не в мережі")} } } }
                                button { class: "btn", onclick: move |_| { crate::link::forget(&id); toast(tr!("Пристрій забуто")) }, {tr!("Забути")} }
                            }
                        }
                    }
                }
                PairingPanel {}
            }
            div { class: "group-title", {tr!("Що спільне")} }
            div { class: "group",
                Toggle { icon: "sync", title: tr!("Синхронізація"), sub: Some(tr!("Телефон і комп'ютер обмінюються даними, щойно бачать одне одного. Нижче — що саме і в який бік.")), on: s.link_sync,
                    onchange: move |v| { set(|s| s.link_sync = v); if v { crate::link::sync_now() } } }
                if s.link_sync {
                    SyncDirections {}
                    Link { icon: "sync_alt", title: tr!("Синхронізувати зараз"), sub: link.last_sync.map(|_| tr!("Останній обмін — у цьому сеансі")), onclick: move |_| { crate::link::sync_now(); toast(tr!("Надіслано на телефон")) } }
                }
                Toggle { icon: "tune", title: tr!("Керування з інших пристроїв"), sub: Some(tr!("Телефон може ставити на паузу, перемикати пісні, змінювати гучність і забирати музику на себе")), on: s.link_control, onchange: move |v| set(|s| s.link_control = v) }
                Toggle { icon: "devices", title: tr!("Грати лише на одному пристрої"), sub: Some(tr!("Коли музика вмикається тут, вона ставиться на паузу на іншому пристрої (як у Spotify)")), on: s.link_single, onchange: move |v| set(|s| s.link_single = v) }
            }
        }
    }
}

/// Where the sound goes: the system default (follows headphones being plugged in / out) or a fixed output.
/// A list of rows rather than a drop-down: output names are long, and the system drop-down wrapped them into a narrow column.
#[component]
fn OutputDevice() -> Element {
    let _ = SETTINGS.read();
    let mut cur = use_signal(crate::outputs::current);
    let list = use_resource(|| async { bg(async { tokio::task::spawn_blocking(crate::outputs::list).await.unwrap_or_default() }).await });
    let devices = list.read().clone().unwrap_or_default();
    let names: Vec<(String, String)> = devices.iter().map(|o| (o.id.clone(), o.name.clone())).collect();
    let now = cur.read().clone();
    let mut rows: Vec<(String, String, String)> = vec![(String::new(), tr!("Як у системі"), tr!("Під'єднані навушники вмикаються одразу, а після від'єднання звук повертається на динаміки"))];
    rows.extend(devices.iter().map(|d| (d.id.clone(), d.name.clone(), d.card.clone())));
    if !now.is_empty() && !devices.iter().any(|d| d.id == now) { rows.push((now.clone(), tr!("{0} (не під'єднано)", now), String::new())) }
    rsx! {
        div { class: "set-row out-head", Ic { name: "speaker" } div { class: "grow", {tr!("Пристрій виводу звуку")} } }
        for (id, name, sub) in rows {
            {
                let on = id == now;
                let names = names.clone();
                let id2 = id.clone();
                rsx! {
                    button { key: "{id}", class: if on { "set-row out-row on" } else { "set-row out-row" },
                        onclick: move |_| { let id = id2.clone(); let names = names.clone(); cur.set(id.clone()); spawn(async move { player::switch_output(id, names, cur).await; }); },
                        span { class: "set-ic" }
                        div { class: "grow", div { "{name}" } if !sub.is_empty() { div { class: "dim small", "{sub}" } } }
                        if on { Icon { name: "check", size: 20 } }
                    }
                }
            }
        }
    }
}

/// Update notice: on / off, "check now", and what to run to update.
#[component]
fn UpdateSettings() -> Element {
    let s = SETTINGS.read().clone();
    let mut state = use_signal(|| None::<Result<Option<crate::update::Release>, String>>);
    let mut busy = use_signal(|| false);
    rsx! {
        div { class: "group",
            Toggle { icon: "upgrade", title: tr!("Повідомляти про оновлення"), sub: Some(tr!("Двічі на день запитувати в GitHub номер нової версії. GitHub бачить лише IP-адресу")), on: s.update_check, onchange: move |v| set(|s| s.update_check = v) }
            div { class: "set-row", Ic { name: "info" }
                div { class: "grow", div { {tr!("Версія {0}", crate::update::VERSION)} }
                    div { class: "dim small",
                        match &*state.read() {
                            None => rsx! {},
                            Some(Ok(None)) => rsx! { {tr!("У вас найновіша версія")} },
                            Some(Ok(Some(r))) => rsx! { {tr!("Доступна версія {0}", r.version)} },
                            Some(Err(_)) => rsx! { {tr!("Не вдалося перевірити. Спробуйте пізніше.")} },
                        }
                    }
                }
                button { class: "btn", disabled: *busy.read() || s.offline, onclick: move |_| {
                    busy.set(true);
                    // A one-off check asked for by the user works even with the automatic notice turned off.
                    spawn(async move {
                        let was = SETTINGS.peek().update_check;
                        if !was { crate::settings::update(|s| s.update_check = true) }
                        let r = bg(crate::update::check()).await.map_err(|e| e.to_string());
                        if !was { crate::settings::update(|s| s.update_check = false) }
                        if let Ok(Some(rel)) = &r { *UPDATE.write() = Some(rel.clone()) }
                        state.set(Some(r)); busy.set(false);
                    });
                }, if *busy.read() { span { class: "spinner" } } else { Icon { name: "refresh", size: 18 } } {tr!("Перевірити зараз")} }
            }
        }
    }
}

/// "Start at login": reflects whether the system entry really exists (not only the setting).
#[component]
fn AutostartRow() -> Element {
    let mut on = use_signal(crate::sys::autostart::enabled);
    let v = *on.read();
    rsx! {
        label { class: "set-row", Ic { name: "power_settings_new" }
            div { class: "grow", div { {tr!("Запускати під час входу в систему")} } div { class: "dim small", {tr!("Privacy Music відкривається в треї, без вікна")} } }
            input { r#type: "checkbox", class: "switch", checked: v, onchange: move |e| {
                let want = e.checked();
                let ok = crate::sys::autostart::set(want);
                set(move |s| s.autostart = want);
                on.set(crate::sys::autostart::enabled());
                if !ok { toast(tr!("Не вдалося змінити автозапуск")) }
            } }
        }
    }
}

fn dir_size(p: &std::path::Path) -> u64 {
    let Ok(rd) = std::fs::read_dir(p) else { return 0 };
    rd.flatten().map(|e| match e.metadata() { Ok(m) if m.is_dir() => dir_size(&e.path()), Ok(m) => m.len(), _ => 0 }).sum()
}
pub fn fmt_size(b: u64) -> String {
    if b >= 1 << 30 { tr!("{0} ГБ", format!("{:.1}", b as f64 / (1u64 << 30) as f64)) } else if b >= 1 << 20 { tr!("{0} МБ", format!("{:.0}", b as f64 / (1u64 << 20) as f64)) } else { tr!("{0} КБ", b / 1024) }
}

/// How much space the cache and the downloads take, and clearing the cache (after a yes).
#[component]
fn StorageRows() -> Element {
    let mut ver = use_signal(|| 0u32);
    let sizes = use_resource(move || async move {
        let _ = ver.read();
        bg(async { tokio::task::spawn_blocking(|| {
            let c = crate::settings::cache_dir();
            let cache = dir_size(&c.join("audio")) + dir_size(&c.join("img")) + dir_size(&c.join("art"));
            let dl: u64 = db::downloads().iter().filter_map(|s| db::download_path(&s.id)).filter_map(|p| std::fs::metadata(p).ok()).map(|m| m.len()).sum();
            (cache, dl)
        }).await.unwrap_or((0, 0)) }).await
    });
    let (cache, dl) = sizes.read().unwrap_or((0, 0));
    let known = sizes.read().is_some();
    rsx! {
        div { class: "set-row", Ic { name: "download_done" }
            div { class: "grow", div { {tr!("Завантажені пісні")} } div { class: "dim small", if known { {tr!("Займають {0}. Грають без інтернету; видаляються в «Завантажено» або в меню пісні", fmt_size(dl))} } else { {tr!("Рахую…")} } } }
            button { class: "btn", onclick: move |_| go(Route::Downloads), {tr!("Відкрити")} }
        }
        div { class: "set-row", Ic { name: "cleaning_services" }
            div { class: "grow", div { {tr!("Кеш")} } div { class: "dim small", if known { {tr!("Займає {0}: прослухані пісні й обкладинки, щоб наступного разу вони вмикалися одразу. Завантаження не зачіпає", fmt_size(cache))} } else { {tr!("Рахую…")} } } }
            button { class: "btn", disabled: !known || cache == 0, onclick: move |_| {
                ask(tr!("Очистити кеш ({0})?", fmt_size(cache)), tr!("Будуть видалені збережені копії прослуханих пісень і обкладинок. Завантажені пісні, медіатека й налаштування залишаться. Пісні знову завантажуватимуться з мережі."),
                    tr!("Очистити"), true, move || {
                        let c = crate::settings::cache_dir();
                        for d in ["audio", "img", "art", "waves"] { let _ = std::fs::remove_dir_all(c.join(d)); }
                        let mut v = ver; v += 1;
                        toast(tr!("Кеш очищено"));
                    });
            }, {tr!("Очистити")} }
        }
    }
}

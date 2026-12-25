// Small page helpers: styled tooltips for every [title], and smooth movement of reordered rows.
(() => {
    // Space in a text field types a space; it must not reach the app's play / pause shortcut.
    window.addEventListener('keydown', e => {
        const t = e.target;
        if (e.key === ' ' && t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)) && !/^(checkbox|range|radio|button)$/.test(t.type || '')) e.stopPropagation();
    }, true);
    // Side mouse buttons must not trigger the web view's own (empty) history.
    window.addEventListener('mouseup', e => { if (e.button === 3 || e.button === 4) e.preventDefault(); }, true);
    // ---------- tooltips ----------
    // The native tooltip is slow, plain and sometimes off-screen. Every element with a title gets a styled one
    // instead (the title moves to data-tip so the system one never shows on top).
    let tip = null, timer = 0, cur = null;
    function hide() {
        clearTimeout(timer); timer = 0; cur = null;
        if (tip) tip.classList.remove('on');
    }
    function show(el, text) {
        if (!el.isConnected || cur !== el) return;
        // Inside .app: the theme colours are defined there (on <body> the tip had no background and showed through).
        const host = document.querySelector('.app') || document.body;
        if (!tip || tip.parentNode !== host) { tip?.remove(); tip = document.createElement('div'); tip.className = 'pm-tip'; tip.setAttribute('role', 'tooltip'); host.appendChild(tip); }
        tip.textContent = text;
        const r = el.getBoundingClientRect();
        tip.style.left = '0px'; tip.style.top = '0px';
        tip.classList.add('measure');
        const w = tip.offsetWidth, h = tip.offsetHeight;
        tip.classList.remove('measure');
        // Over a bar of a chart: above it, where the bar ends.
        const bar = el.dataset.now !== undefined && el.querySelector(':scope > i')?.getBoundingClientRect(), edge = bar ? bar.top - 22 : r.top;
        const below = !(el.dataset.now !== undefined && edge - h - 8 > 4) && r.bottom + 8 + h < innerHeight - 4;
        const x = Math.max(6, Math.min(innerWidth - w - 6, r.left + r.width / 2 - w / 2));
        const y = below ? r.bottom + 8 : edge - h - 8;
        tip.style.left = x + 'px'; tip.style.top = Math.max(4, y) + 'px';
        tip.classList.toggle('up', !below);
        tip.classList.add('on');
    }
    document.addEventListener('mouseover', e => {
        const el = e.target.closest && e.target.closest('[title],[data-tip]');
        if (el === cur) return;
        hide();
        if (!el) return;
        const text = el.getAttribute('title') || el.dataset.tip;
        if (!text) return;
        // Labels shown next to their icon need no tooltip; only the folded (narrow) sidebar does.
        if (el.dataset.tipNarrow !== undefined && matchMedia('(min-width: 981px)').matches) { if (el.hasAttribute('title')) { el.dataset.tip = text; el.removeAttribute('title'); } return; }
        if (el.hasAttribute('title')) { el.dataset.tip = text; el.removeAttribute('title'); }
        cur = el;
        // Quick for icon buttons, a bit slower for long explanations.
        // Data (a bar of a chart) answers at once.
        timer = setTimeout(() => show(el, el.dataset.tip || text), el.dataset.now !== undefined ? 0 : text.length > 60 ? 650 : 380);
    }, true);
    document.addEventListener('mouseout', e => { if (!e.relatedTarget) hide(); }, true);
    for (const ev of ['mousedown', 'wheel', 'keydown']) document.addEventListener(ev, hide, {capture: true, passive: true});

    // ---------- a new page opens at its top ----------
    // All pages share one scrolling area, so the next page used to open as far down as the previous one was left.
    // Runs right after the page is swapped, before anything is painted.
    new MutationObserver(ms => { for (const m of ms) if (m.target.dataset.page !== m.oldValue) m.target.scrollTop = 0; })
        .observe(document, {subtree: true, attributes: true, attributeFilter: ['data-page'], attributeOldValue: true});

    // ---------- FLIP: rows glide to their new place ----------
    // A list marked data-flip whose children carry data-key: when the children are reordered (drag and drop,
    // sorting, a song moved in the queue), each row starts where it was and slides to where it is now.
    const reduced = matchMedia('(prefers-reduced-motion: reduce)');
    const snaps = new WeakMap();
    function snap(c) {
        const m = new Map();
        for (const ch of c.children) { const k = ch.dataset.key; if (k) m.set(k, ch.offsetTop); }
        snaps.set(c, m);
    }
    function snapAll() { for (const c of document.querySelectorAll('[data-flip]')) snap(c); }
    // Every reorder starts with a press (the handle, a sort option, a menu item): remember positions then.
    document.addEventListener('pointerdown', snapAll, {capture: true, passive: true});
    const pace = t => reduced.matches ? 0 : t * (window.pmPace ?? 1);
    function flip(c) {
        const old = snaps.get(c);
        // A row that was dragged there (assets/drag.js): everything already stands in its place.
        if (!old || !pace(1) || c.dataset.dropping || c.children.length > 600) { snap(c); return; }
        const moved = [];
        for (const ch of c.children) {
            const k = ch.dataset.key;
            if (!k || !old.has(k)) continue;
            const dy = old.get(k) - ch.offsetTop;
            if (Math.abs(dy) > 1 && Math.abs(dy) < 4000) moved.push([ch, dy]);
        }
        snap(c);
        if (!moved.length) return;
        for (const [ch, dy] of moved) { ch.style.transition = 'none'; ch.style.transform = `translateY(${dy}px)`; }
        void c.offsetHeight;
        requestAnimationFrame(() => {
            for (const [ch] of moved) { ch.style.transition = `transform ${pace(520)}ms cubic-bezier(.36,0,.1,1)`; ch.style.transform = ''; }
            setTimeout(() => { for (const [ch] of moved) ch.style.transition = ''; }, pace(520) + 40);
        });
    }
    new MutationObserver(muts => {
        const lists = new Set();
        for (const m of muts) if (m.type === 'childList' && m.target.dataset && m.target.dataset.flip !== undefined) lists.add(m.target);
        for (const c of lists) flip(c);
        watchLists();
        watchShelves();
        watchWheels();
    }).observe(document.documentElement, {childList: true, subtree: true});

    // ---------- the wheel over a volume or an equalizer band ----------
    // Listened to on these alone. One listener for the whole window that may say "no" would have every step of every scroll wait
    // for its answer.
    const wheeled = new WeakSet();
    function watchWheels() {
        for (const v of document.querySelectorAll('.vol, .eq-band')) {
            if (wheeled.has(v)) continue;
            wheeled.add(v);
            let rest = 0;
            v.addEventListener('wheel', e => {
                e.preventDefault();
                const s = v.querySelector('input[type=range]'), step = v.classList.contains('vol') ? 5 : 1;
                // A touchpad comes in crumbs: a step for every notch's worth of them.
                rest += e.deltaMode ? Math.sign(e.deltaY) * 40 : e.deltaY;
                const n = Math.trunc(rest / 40);
                if (!s || !n) return;
                rest -= n * 40;
                const to = Math.max(+s.min, Math.min(+s.max, +s.value - n * step));
                if (to !== +s.value) { s.value = to; s.dispatchEvent(new Event('input', {bubbles: true})); }
            }, {passive: false});
        }
    }

    // ---------- the pointer over songs ----------
    // A song it rests on for a moment, or that is being pressed, is looked up ahead ([data-warm], components.rs WarmSink).
    let restId = '', restTimer = 0, scrolledAt = -1e9, entered = null;
    const warm = id => { const s = document.querySelector('.warm-sink'); if (s && id) { s.value = id; s.dispatchEvent(new Event('input', {bubbles: true})); } };
    document.addEventListener('pointermove', e => {
        const id = e.target.closest?.('[data-warm]')?.dataset.warm || '';
        if (id === restId) return;
        restId = id; clearTimeout(restTimer);
        if (id) restTimer = setTimeout(() => warm(id), 220);
    }, {passive: true});
    document.addEventListener('pointerdown', e => { const id = e.target.closest?.('[data-warm]')?.dataset.warm; if (id && !e.button) { clearTimeout(restTimer); restId = id; warm(id); } }, {passive: true, capture: true});
    // While something scrolls, rows pass under the pointer: that is not pointing at them.
    document.addEventListener('scroll', () => {
        const now = performance.now();
        if (now - scrolledAt > 160) { clearTimeout(restTimer); restId = ''; const was = entered; entered = null; if (was?.isConnected) was.dispatchEvent(new MouseEvent('mouseleave')); }
        scrolledAt = now;
    }, {capture: true, passive: true});
    for (const t of ['mouseenter', 'mouseleave']) window.addEventListener(t, e => {
        if (e.isTrusted && performance.now() - scrolledAt < 160) e.stopImmediatePropagation();
        else if (e.isTrusted) entered = t === 'mouseenter' && e.target.dataset?.dioxusId ? e.target : entered === e.target ? null : entered;
    }, true);

    // ---------- pictures that do not come ----------
    // Offline, or gone: the quiet place for them stays, not the browser's sign of a broken picture.
    for (const t of ['error', 'load']) document.addEventListener(t, e => { if (e.target.tagName === 'IMG') e.target.style.visibility = t === 'error' ? 'hidden' : ''; }, true);

    // ---------- long lists ----------
    // A long list ([data-rows] = its length) has only the rows data-from…data-to in the page. When the visible part
    // comes near the end of those, the app is told which rows to draw next, through a hidden input.
    // Few at a time (AHEAD - NEAR): a big portion of new rows is a jerk in the middle of a scroll.
    const AHEAD = 30, NEAR = 25, WHOLE = 48;   // the same WHOLE as in components.rs
    function checkRows(l) {
        const total = +l.dataset.rows, sink = l.querySelector(':scope > .rows-sink');
        if (!sink || total <= WHOLE || !l.offsetParent) return;
        const from = +l.dataset.from, to = +l.dataset.to;
        const drawn = l.querySelectorAll(':scope > [data-key]');
        if (drawn.length < 2) return;
        const a = drawn[0].getBoundingClientRect().top, b = drawn[drawn.length - 1].getBoundingClientRect().top;
        let h = (b - a) / (drawn.length - 1);
        if (!(h > 8)) return;
        // While a row glides to its new place the measure is off: keep the known height unless it clearly changed.
        if (Math.abs(h - l.dataset.h) < .05) h = +l.dataset.h;
        const box = l.closest('.q-scroll, .full-body, .sp-body, .content').getBoundingClientRect(), top = l.getBoundingClientRect().top;
        const first = Math.floor((box.top - top) / h), last = Math.ceil((box.bottom - top) / h);
        const clamp = n => Math.max(0, Math.min(total, n));
        const short = clamp(first - NEAR) < from || clamp(last + NEAR) > to;
        if (!short && h === +l.dataset.h) return;
        const f = clamp(Math.min(first, total - 28) - AHEAD), t = clamp(Math.max(last, 28) + AHEAD);
        const v = f + ',' + t + ',' + Math.round(h * 1000) / 1000;
        if (sink.dataset.sent === v && !short) return;
        sink.dataset.sent = sink.value = v;
        sink.dispatchEvent(new Event('input', {bubbles: true}));
    }
    const sized = new WeakSet();
    const sizes = new ResizeObserver(es => { for (const e of es) if (e.target.isConnected) checkRows(e.target); });
    function watchLists() {
        for (const l of document.querySelectorAll('[data-rows]')) { if (!sized.has(l)) { sized.add(l); sizes.observe(l); } jump(l); checkRows(l); }
    }
    // A queue opened, or its next song: the one that plays is taken to the top of the list, with one played song above it.
    // Before the rows are looked at, or the list, still standing where it was, would ask for the rows there.
    const jumped = new WeakMap();
    function jump(l) {
        const n = l.dataset.jump, sc = n && jumped.get(l) !== n && l.closest('.q-scroll');
        if (!sc || !sc.clientHeight) return;
        const seen = jumped.has(l), was = sc.scrollTop;
        jumped.set(l, n);
        const row = l.querySelector(':scope > .current'), h = +l.dataset.h || 58;
        const at = row ? row.getBoundingClientRect().top : l.getBoundingClientRect().top + l.dataset.current * h;
        sc.scrollTop = Math.max(0, sc.scrollTop + at - sc.getBoundingClientRect().top - h - 6);
        // The next song while the list is looked at: the rows glide up to their new places.
        const by = sc.scrollTop - was, box = sc.getBoundingClientRect();
        if (!seen || !pace(1) || Math.abs(by) < 2 || Math.abs(by) > sc.clientHeight) return;
        for (const r of l.children) { const b = r.getBoundingClientRect(); if (b.bottom + Math.max(by, 0) > box.top && b.top + Math.min(by, 0) < box.bottom) r.animate([{translate: `0 ${by}px`}, {translate: '0 0'}], {duration: pace(640), easing: 'cubic-bezier(.36,0,.1,1)'}); }
    }
    window.pmJump = () => watchLists();
    document.addEventListener('scroll', e => { if (e.target.querySelectorAll) for (const l of e.target.querySelectorAll('[data-rows]')) checkRows(l); }, {capture: true, passive: true});
    window.addEventListener('resize', watchLists);

    // ---------- shelves out of sight ----------
    // A shelf far below is only its title until it comes near; a row of cards has as many cards as were scrolled to.
    const scrollers = new WeakMap();
    function near(shelf) {
        const root = shelf.closest('.sp-body, .full-body, .content');
        let o = scrollers.get(root);
        if (!o) scrollers.set(root, o = new IntersectionObserver(es => { for (const e of es) if (e.isIntersecting) { o.unobserve(e.target); ask(e.target.querySelector(':scope > .near-sink')); } }, {root, rootMargin: '700px 0px'}));
        o.observe(shelf);
    }
    const ask = sink => { if (sink) { sink.value = '1'; sink.dispatchEvent(new Event('input', {bubbles: true})); } };
    function moreCards(row) {
        const sink = row.parentElement.querySelector(':scope > .near-sink');
        if (sink && row.clientWidth && row.scrollWidth - row.scrollLeft - row.clientWidth < 420) ask(sink);
    }
    function watchShelves() {
        for (const s of document.querySelectorAll('.shelf.later')) if (!sized.has(s)) { sized.add(s); near(s); }
        for (const r of document.querySelectorAll('.shelf-body > .near-sink')) { const row = r.parentElement.querySelector('.carousel'); if (row && row.childElementCount !== row.pmCards) { row.pmCards = row.childElementCount; moreCards(row); } }
    }
    document.addEventListener('scroll', e => { if (e.target.classList?.contains('carousel')) moreCards(e.target); }, {capture: true, passive: true});

    // ---------- context menu placement ----------
    // A menu opens at the pointer; near the right / bottom edge it moves left / opens upwards, and a menu taller than
    // the window scrolls, so its last item is never cut off at the edge.
    function placeMenu(m) {
        const pad = 8, x = +m.dataset.x, y = +m.dataset.y;
        m.style.maxHeight = (innerHeight - pad * 2) + 'px';
        const w = m.offsetWidth, h = m.offsetHeight;
        let left = Math.min(x, innerWidth - w - pad), top = y;
        if (y + h > innerHeight - pad) top = y - h >= pad ? y - h : Math.max(pad, innerHeight - h - pad);
        m.style.left = Math.max(pad, left) + 'px'; m.style.top = top + 'px';
        m.style.transformOrigin = (top < y ? 'bottom' : 'top') + ' left';
        m.style.visibility = 'visible';
    }
    new MutationObserver(() => { for (const m of document.querySelectorAll('.menu[data-x]')) if (m.style.visibility === 'hidden') placeMenu(m); })
        .observe(document.documentElement, {childList: true, subtree: true});

    // ---------- drop-downs ----------
    // The system's list of a <select> has its own font and colours, and the window stands still while it is open. Every
    // <select> opens a menu like all the others instead; what was picked is put into it and told as usual.
    let pick = null;
    function closePick(back) {
        if (!pick) return;
        const {menu, scrim, sel, keys} = pick; pick = null;
        sel.removeAttribute('data-open');
        scrim.remove();
        const t = pace(150);
        if (t) { menu.classList.add('leaving'); setTimeout(() => menu.remove(), t); } else menu.remove();
        if (back && keys) sel.focus({preventScroll: true});
    }
    function openPick(sel, keys) {
        closePick();
        if (sel.disabled || !sel.options.length) return;
        const host = document.querySelector('.app') || document.body, scrim = document.createElement('div'), menu = document.createElement('div');
        scrim.className = 'scrim'; menu.className = 'menu options'; menu.setAttribute('role', 'listbox'); menu.tabIndex = -1;
        [...sel.options].forEach((o, i) => {
            const b = document.createElement('button');
            b.className = 'menu-item' + (i === sel.selectedIndex ? ' on' : ''); b.setAttribute('role', 'option'); b.setAttribute('aria-selected', i === sel.selectedIndex); b.disabled = o.disabled;
            const t = document.createElement('span'); t.textContent = o.textContent.trim(); b.append(t);
            b.addEventListener('click', () => { closePick(true); if (sel.selectedIndex !== i) { sel.selectedIndex = i; sel.dispatchEvent(new Event('input', {bubbles: true})); sel.dispatchEvent(new Event('change', {bubbles: true})); } });
            menu.append(b);
        });
        host.append(scrim, menu);
        sel.dataset.open = '1';
        const r = sel.getBoundingClientRect(), pad = 8;
        menu.style.minWidth = Math.max(r.width, 120) + 'px'; menu.style.maxHeight = Math.min(420, innerHeight - pad * 2) + 'px';
        const w = menu.offsetWidth, h = menu.offsetHeight, below = innerHeight - r.bottom - pad - 6, up = below < h && r.top - pad - 6 > below;
        menu.style.maxHeight = Math.min(420, up ? r.top - pad - 6 : below) + 'px';
        menu.style.left = Math.max(pad, Math.min(r.right - w, innerWidth - w - pad)) + 'px';
        menu.style.top = up ? Math.max(pad, r.top - 6 - Math.min(h, r.top - pad - 6)) + 'px' : r.bottom + 6 + 'px';
        menu.style.transformOrigin = up ? '80% 100%' : '80% 0';
        pick = {menu, scrim, sel, keys, typed: '', at: 0};
        const now = menu.children[sel.selectedIndex] || menu.firstElementChild;
        now.scrollIntoView({block: 'center'}); now.focus({preventScroll: true});
        scrim.addEventListener('pointerdown', e => { e.preventDefault(); closePick(true); });
    }
    document.addEventListener('mousedown', e => { const s = e.target.closest?.('select'); if (s && !e.button) { e.preventDefault(); e.stopPropagation(); openPick(s); } }, true);
    // The focus was on something that is gone (a menu that closed): the keyboard still belongs to the window, so that the space
    // bar goes on pausing the music.
    window.addEventListener('keydown', e => {
        const app = document.querySelector('.app');
        if (!app || (e.target !== document.body && e.target !== document.documentElement)) return;
        e.stopImmediatePropagation();
        app.focus({preventScroll: true});
        const {key, code, ctrlKey, shiftKey, altKey, metaKey, repeat} = e;
        if (!app.dispatchEvent(new KeyboardEvent('keydown', {key, code, ctrlKey, shiftKey, altKey, metaKey, repeat, bubbles: true, cancelable: true}))) e.preventDefault();
    }, true);
    window.addEventListener('keydown', e => {
        if (!pick) {
            if (e.target.tagName === 'SELECT' && ['Enter', ' ', 'ArrowDown', 'ArrowUp'].includes(e.key)) { e.preventDefault(); e.stopPropagation(); openPick(e.target, true); }
            // Escape closes what lies on top, one thing at a time, just as a click beside it does. (A name being typed in the
            // equalizer takes its own Escape.)
            else if (e.key === 'Escape' && !e.isComposing && !document.querySelector('.drag-cover') && !e.target.closest?.('.eq-pop input:not([type=range])')) {
                const top = [...document.querySelectorAll('.scrim, .dev-scrim, .vol-scrim')].filter(s => !s.classList.contains('leaving')).at(-1);
                if (top) { e.preventDefault(); e.stopPropagation(); top.click(); }
            }
            return;
        }
        const all = [...pick.menu.children], i = all.indexOf(document.activeElement);
        const go = n => { const b = all[Math.max(0, Math.min(all.length - 1, n))]; b.focus(); };
        e.stopPropagation();
        if (e.key === 'Escape' || e.key === 'Tab') { e.preventDefault(); closePick(true); }
        else if (e.key === 'ArrowDown') { e.preventDefault(); go(i + 1); } else if (e.key === 'ArrowUp') { e.preventDefault(); go(i - 1); }
        else if (e.key === 'Home') { e.preventDefault(); go(0); } else if (e.key === 'End') { e.preventDefault(); go(all.length - 1); }
        else if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); document.activeElement.click(); }
        else if (e.key.length === 1) {
            // Typing goes to the first name that begins so.
            const t = performance.now(); pick.typed = (t - pick.at < 900 ? pick.typed : '') + e.key.toLowerCase(); pick.at = t;
            const n = all.findIndex(b => b.textContent.trim().toLowerCase().startsWith(pick.typed)); if (n >= 0) go(n);
        }
    }, true);
    window.addEventListener('resize', () => closePick());

    // ---------- library panel width ----------
    // Dragging its right edge moves the two things that depend on it, not --lib-w: every element inherits a variable, so
    // the whole window would be restyled for each move. The final width is handed to the app once, through a hidden input.
    document.addEventListener('pointerdown', e => {
        const h = e.target.closest && e.target.closest('.lib-resize');
        if (!h) return;
        e.preventDefault();
        const app = document.querySelector('.app'), side = h.closest('.sidebar');
        const left = side.getBoundingClientRect().left;
        let w = side.offsetWidth;
        const cover = document.createElement('div'); cover.className = 'drag-cover resizing'; app.appendChild(cover);
        let due = 0;
        const show = () => { due = 0; app.style.gridTemplateColumns = `${w + left}px minmax(0, 1fr) auto`; const bar = document.querySelector('.playerbar'); if (bar && innerWidth > 1100) bar.style.left = w + left + 18 + 'px'; };
        const move = ev => { w = Math.round(Math.min(640, innerWidth * .42, Math.max(220, ev.clientX - left))); due ||= requestAnimationFrame(show); };
        const up = () => {
            removeEventListener('pointermove', move); removeEventListener('pointerup', up);
            cover.remove();
            // The app sets the variable; until then the window keeps these.
            setTimeout(() => { cancelAnimationFrame(due); app.style.gridTemplateColumns = ''; const bar = document.querySelector('.playerbar'); if (bar) bar.style.left = ''; }, 150);
            const sink = side.querySelector('.lib-w-sink');
            if (sink) { sink.value = String(w); sink.dispatchEvent(new Event('input', {bubbles: true})); }
        };
        addEventListener('pointermove', move); addEventListener('pointerup', up);
    }, true);

})();

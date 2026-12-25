// Movement that CSS alone can't do: covers that fly between places, things that leave the way they came, the arrows of a
// row of cards, the time under the pointer, a cover that leans, sparks of a like. Everything is started by an event and
// ends by itself: nothing here runs while the window rests.
(() => {
    const calm = matchMedia('(prefers-reduced-motion: reduce)');
    const app = () => document.querySelector('.app');
    // Every duration follows the chosen speed (Settings → Appearance; 0 = no movement at all).
    const ms = t => t * (window.pmPace ?? 1), still = () => calm.matches || window.pmPace === 0;
    const OPEN = 800, FLY = 620;   // out of the dock, and the way back; the page waits for that (.player-overlay)
    // A page that comes into sight is laid out and painted first, which takes a few pictures: nothing sets off before that is over, or
    // the gentle beginning would be among those that are missing.
    const READY = 45;
    // The curves of style.css (its tokens tell what they are for). Not read from there: this runs before that sheet is on the page, and a
    // curve that is not there yet reads as "none", which sets off at full speed.
    const GLIDE = 'cubic-bezier(.36, 0, .1, 1)', SOFT = 'cubic-bezier(.4, 0, .4, 1)';
    /** From box `a` to box `b`, as the transform that makes an element lying at `b` look as if it lay at `a`. */
    const over = (a, b) => `translate(${a.left - b.left}px, ${a.top - b.top}px) scale(${a.width / b.width}, ${a.height / b.height})`;

    // ---------- things that close ----------
    // Dioxus takes a closed menu or dialog out of the page at once. A copy of it stays for the fraction of a second it
    // needs to leave (.leaving in style.css); it can't be clicked and knows nothing of the app.
    const LEAVE = ['menu', 'dialog', 'scrim', 'toast', 'dev-pop', 'yl-pop', 'sort-menu', 'vol-pop', 'pb-error', 'wr-story'];
    function leave(node, parent) {
        if (node.nodeType !== 1 || node.classList.contains('leaving') || !LEAVE.some(c => node.classList.contains(c))) return;
        if (node.classList.contains('scrim') && !node.classList.contains('dim')) return;
        if (!parent.isConnected || still() || node.getElementsByTagName('*').length > 700) return;
        const ghost = node.cloneNode(true);
        for (const el of [ghost, ...ghost.querySelectorAll('[data-dioxus-id]')]) el.removeAttribute('data-dioxus-id');
        ghost.classList.add('leaving');
        ghost.setAttribute('inert', '');
        parent.appendChild(ghost);
        ghost.addEventListener('animationend', e => { if (e.target === ghost) ghost.remove(); });
        setTimeout(() => ghost.remove(), ms(300) + 60);
    }

    // ---------- the player page grows out of the dock ----------
    // The dock's cover becomes the big one, and goes back when the page closes; the buttons glide to their new place. The dock's plate
    // and its words fade where they lay: they must not turn up a second time where the wider dock is.
    let lastCover = '';
    const artImage = box => box?.querySelector('.full-art img')?.src || '';
    /** Where something lies in the window, whatever movement it is in. */
    const place = el => {
        if (!el?.offsetWidth) return null;
        let left = 0, top = 0;
        for (let p = el; p && !p.classList.contains('app'); p = p.offsetParent) { left += p.offsetLeft; top += p.offsetTop; }
        return {left, top, width: el.offsetWidth, height: el.offsetHeight};
    };
    const dockNow = () => {
        const bar = document.querySelector('.playerbar'); if (!bar) return null;
        return {bar: place(bar), cover: place(bar.querySelector('.pb-cover')), song: place(bar.querySelector('.pb-song')),
            parts: [...bar.querySelectorAll(':scope > .pb-center, :scope > .pb-right')].map(el => [el, place(el)])};
    };
    // Noted at every press, before the app hears of it: once the page is open the dock has already changed.
    let dock = null, wide = null, dockBar = null;
    const note = () => { if (app()?.classList.contains('stage')) wide = dockNow() || wide; else dock = dockNow(); };
    addEventListener('pointerdown', e => { note(); if (e.target.closest?.('.pb-song, .pb-cover, .pb-open')) layers(1500); }, {capture: true, passive: true});
    /** The layers of what is about to fade are made now and kept for so long (style.css). */
    let nearTimer = 0;
    function layers(time) { const a = app(); if (!a) return; a.dataset.near = '1'; clearTimeout(nearTimer); nearTimer = setTimeout(() => delete app()?.dataset.near, time); }
    addEventListener('keydown', note, true);
    let noting = 0;
    const noteSoon = () => { if (!noting) noting = requestAnimationFrame(() => { noting = 0; note(); keep(); }); };
    const dockSize = new ResizeObserver(() => { note(); keepLater(); });
    function watchDock() { const bar = document.querySelector('.playerbar'); if (bar && bar !== dockBar) { dockBar = bar; dockSize.disconnect(); dockSize.observe(bar); } }
    function glideDock(was, now) {
        for (const [el, to] of now?.parts || []) {
            const from = was?.parts.find(p => p[0] === el)?.[1];
            if (!from || !to || Math.abs(from.left - to.left) + Math.abs(from.top - to.top) < 2) continue;
            el.animate([{transform: `translate(${from.left + from.width / 2 - to.left - to.width / 2}px, ${from.top - to.top}px)`}, {transform: 'none'}], {delay: READY, duration: ms(app()?.classList.contains('stage') ? OPEN : FLY), easing: GLIDE, fill: 'backwards'});
        }
    }
    /** `el` flies between `there` and its own place. Turned back halfway, it goes on from where it is. */
    function fly(el, there, open) {
        const live = el.getAnimations().some(a => a.id === 'fly' && a.playState === 'running') ? getComputedStyle(el).transform : '';
        for (const a of el.getAnimations()) if (a.id === 'fly') a.cancel();
        el.style.transformOrigin = '0 0'; el.style.transition = 'none';
        const far = {transform: live || there}, here = {transform: 'none'};
        const a = el.animate(open ? [far, here] : [live ? {...here, transform: live} : here, {transform: there}], {id: 'fly', delay: READY, duration: ms(open ? OPEN : FLY), easing: GLIDE, fill: open ? 'backwards' : 'both'});
        const done = () => { if (el.getAnimations().some(x => x.id === 'fly' && x !== a)) return; el.style.transition = el.style.transformOrigin = ''; };
        a.onfinish = a.oncancel = done;
        return a;
    }
    function stage(open) {
        const box = document.querySelector('.art-box'), page = box?.closest('.player-overlay'), bar = document.querySelector('.playerbar');
        const was = open ? dock : wide, now = dockNow();
        if (open) wide = now; else dock = now;
        lastCover = artImage(box);
        if (!bar || !now) return;
        // The plate stays where it was.
        const b0 = was?.bar, b1 = now.bar;
        for (const [k, v] of Object.entries(open && b0 && b1 ? {'--gt': b0.top - b1.top, '--gl': b0.left - b1.left, '--gr': b1.left + b1.width - b0.left - b0.width, '--gb': b1.top + b1.height - b0.top - b0.height} : {'--gt': 0, '--gl': 0, '--gr': 0, '--gb': 0})) bar.style.setProperty(k, v + 'px');
        if (still()) return;
        layers(READY + ms(OPEN) + 500);
        glideDock(was, now);
        const small = open ? was : now, to = place(box);
        if (!page || !to || !small?.cover) {
            // No cover in the dock (a very narrow window): there is nowhere to fly, it just goes.
            if (!open && box) box.animate([{opacity: 1}, {opacity: 0}], {duration: ms(260), easing: SOFT, fill: 'forwards'});
            return;
        }
        page.style.zIndex = '21';
        // A paused cover is drawn smaller than its box; it is the cover that has to fit, not the box.
        const a = small.cover, art = box.querySelector('.full-art'), k = box.classList.contains('paused') ? .86 : 1, w = a.width / k, off = (w - a.width) / 2;
        box.style.zIndex = '5';
        const flight = fly(box, over({left: a.left - off, top: a.top - off, width: w, height: w}, to), open);
        // Its corners are the small cover's when it is small.
        const far = {borderRadius: getComputedStyle(art).borderRadius}, near = {borderRadius: `${parseFloat(getComputedStyle(bar.querySelector('.pb-cover .thumb')).borderRadius) * to.width / a.width}px`};
        art.animate(open ? [near, far] : [far, near], {delay: READY, duration: ms(open ? OPEN : FLY), easing: GLIDE, fill: open ? 'backwards' : 'both'});
        // The words. (In a narrow window the song's place in the dock is taken by its buttons.)
        const song = bar.querySelector('.pb-song'), words = song.querySelector('.row-text'), whole = getComputedStyle(song).opacity === '0' ? song : song.querySelector('.pb-open');
        if (open) {
            const p = was.song, q = now.song, stay = p && q ? `translate(${p.left - q.left}px, ${p.top - q.top}px)` : 'none';
            whole.animate([{opacity: 1, transform: stay}, {opacity: 0, transform: stay}], {duration: ms(260), easing: SOFT});
            song.querySelector('.pb-cover').animate([{opacity: 0}, {opacity: 0}], {duration: ms(260)});
        } else {
            words?.animate([{opacity: 0}, {opacity: 0, offset: .45}, {opacity: 1}], {delay: READY, duration: ms(FLY), fill: 'backwards'});
            for (const b of song.querySelectorAll(':scope > .icon-btn')) b.animate([{opacity: 0}, {opacity: 0, offset: .45}, {opacity: 1}], {delay: READY, duration: ms(FLY), fill: 'backwards'});
            // The dock shows its own cover again when this one has landed on it.
            song.querySelector('.pb-cover').animate([{opacity: 0}, {opacity: 0}], {duration: ms(FLY) + READY});
        }
        flight.finished.then(() => { if (!box.getAnimations().some(x => x.id === 'fly' && x.playState === 'running')) box.style.zIndex = page.style.zIndex = ''; }, () => {});
    }
    /** Another song while the page is open: its cover comes in from the side of the skip and the old one leaves the other way. */
    function nextCover(box) {
        const old = lastCover, now = artImage(box);
        lastCover = now;
        if (!old || old === now || still() || !app()?.classList.contains('stage')) return;
        const way = +box.dataset.skip < 0 ? -1 : 1;
        const art = box.querySelector('.full-art'), r = art.getBoundingClientRect();
        const ghost = document.createElement('div');
        ghost.className = 'fly';
        ghost.style.cssText = `left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${r.height}px;border-radius:${getComputedStyle(art).borderRadius};background-image:url("${old}");transform-origin:50% 50%;z-index:14`;
        app().appendChild(ghost);
        ghost.animate([{transform: 'none', opacity: 1}, {transform: `translateX(${-way * 46}%) scale(.82) rotate(${-way * 5}deg)`, opacity: 0}], {duration: ms(460), easing: SOFT, fill: 'forwards'}).onfinish = () => ghost.remove();
        const img = art.querySelector('img');
        let shown = false;
        const show = () => {
            if (shown) return; shown = true;
            box.style.opacity = '';
            box.style.transformOrigin = '50% 50%';
            box.animate([{transform: `translateX(${way * 46}%) scale(.86) rotate(${way * 4}deg)`, opacity: 0}, {opacity: 1, offset: .3}, {transform: 'none', opacity: 1}], {duration: ms(680), easing: GLIDE});
        };
        box.style.opacity = '0';
        if (img?.complete) show(); else { img?.addEventListener('load', show, {once: true}); setTimeout(show, 450); }
    }
    // Another song: its words and small covers are replaced at once. A copy of the last ones lies over the new ones and goes while they come.
    const PARTS = {page: ['.full-title', '.full-artist', '.art-box', '.full-actions'], dock: ['.pb-open'], hero: ['.hero-t', '.hero-next', '.hero-art', '.hero-light']};
    const SHIFTS = ['.art-box', '.full-actions'], COVERS = ['.hero-art', '.hero-light'], lately = new Map();
    function keep() {
        for (const w of Object.values(PARTS).flat()) { const e = document.querySelector(w); if (e?.offsetWidth) lately.set(w, {copy: !SHIFTS.includes(w) && e.cloneNode(true), left: e.offsetLeft, top: e.offsetTop, width: e.offsetWidth, height: e.offsetHeight}); }
    }
    let keepTimer = 0;
    const keepLater = () => { clearTimeout(keepTimer); keepTimer = setTimeout(keep, 160); };
    function relay(where) {
        if (still() || (where === 'page') !== !!app()?.classList.contains('stage')) return;
        for (const w of PARTS[where]) pass(w);
    }
    function pass(what) {
        const el = document.querySelector(what), old = lately.get(what);
        if (!el?.offsetWidth || !old) return;
        // A longer name takes a second line: what stands above and below it makes room without a jump.
        if (!old.copy) { const by = old.top - el.offsetTop; if (Math.abs(by) > 1) el.animate([{translate: `0 ${by}px`}, {translate: '0 0'}], {duration: ms(620), easing: GLIDE}); return; }
        const ghost = old.copy.cloneNode(true), dock = what === '.pb-open', cover = COVERS.includes(what) ? ghost : dock && ghost.querySelector('.pb-cover');
        for (const e of [ghost, ...ghost.querySelectorAll('*')]) for (const n of ['data-dioxus-id', 'data-song', 'data-tip', 'title']) e.removeAttribute(n);
        ghost.style.cssText += `;position:absolute;left:${old.left}px;top:${old.top}px;width:${old.width + (cover === ghost ? 0 : 1)}px;max-width:none;margin:0;pointer-events:none;transition:none` + (cover === ghost ? `;height:${old.height}px` : '');
        ghost.setAttribute('inert', '');
        el.parentElement.appendChild(ghost);
        const words = dock ? ghost.querySelector('.row-text') : cover ? null : ghost, now = dock ? el.querySelector('.row-text') : cover ? null : el;
        words?.animate([{opacity: 1, translate: '0 0'}, {opacity: 0, translate: '0 -7px'}], {duration: ms(280), easing: SOFT, fill: 'forwards'});
        now?.animate([{opacity: 0, translate: '0 8px'}, {opacity: 1, translate: '0 0'}], {delay: ms(110), duration: ms(460), easing: SOFT, fill: 'backwards'});
        (cover || words).animate([{opacity: 1}, {opacity: 0}], {duration: ms(cover ? 520 : 280), easing: SOFT, fill: 'forwards'}).onfinish = () => ghost.remove();
        setTimeout(() => ghost.remove(), ms(520) + 200);
    }

    // ---------- a like ----------
    addEventListener('click', e => { const like = e.target.closest?.('.like'); if (like && !like.classList.contains('on')) sparks(like); }, true);

    // ---------- the page makes room ----------
    // The side panel comes or goes, the library folds. The page beside it keeps its width at first and then gives way (or spreads) in step
    // with the panel, really laid out in every frame. What a narrower page puts elsewhere glides there; what changes its column comes up softly.
    const GRID = '.list-grid, .tiles, .genre-tiles, .grid, .st-grid, .st-nums, .st-cols, .st-albums, .st-top, .list-bar, .shelf, .set-layout, .set-body';
    let stood = null, flows = 0;
    const own = (el, id) => { for (const x of el?.getAnimations() || []) if (x.id === id) x.cancel(); };
    // Movements that belong together set off together, once the frame that has to draw the news is over.
    let waiting = [];
    function together(...list) {
        if (!waiting.length) settled(() => { const all = waiting; waiting = []; for (const x of all) if (x.playState === 'paused') x.play(); });
        for (const x of list) { x.pause(); waiting.push(x); }
    }
    function stand(target) {
        const c = document.querySelector('.content'), s = document.querySelector('.sidebar'), b = document.querySelector('.playerbar'); if (!c) return null;
        const old = {time: performance.now(), from: c.offsetLeft, to: c.offsetLeft + c.offsetWidth, side: s?.offsetWidth, bar: b && [b.offsetLeft, b.offsetWidth]};
        if (s && target && s.contains(target)) {
            old.lib = library(s);
            if (target.closest('.yl-name') && !s.classList.contains('folded')) { old.copy = s.cloneNode(true); old.scroll = s.querySelector('.yl-list')?.scrollTop || 0; }
        }
        return old;
    }
    /** What stays in the library when it folds, and where. */
    function library(s) {
        const m = new Map(), box = s.getBoundingClientRect();
        for (const e of s.querySelectorAll('.side-tabs button .ms, .yl-name > .ms, .yl-cover, .yl-tile')) { const r = e.getBoundingClientRect(); if (r.width && r.bottom > 0 && r.top < innerHeight) m.set(e, [r.left - box.left, r.top - box.top, r.width]); }
        return m;
    }
    function makeRoom() {
        const old = stood, app0 = app(); stood = null;
        if (!old || still() || app0.classList.contains('stage') || performance.now() - old.time > 1200) return;
        const c = document.querySelector('.content'), s = document.querySelector('.sidebar'), b = document.querySelector('.playerbar'), top = document.querySelector('.topnav');
        for (const e of [c, s, b, top]) own(e, 'room');
        const time = {id: 'room', duration: ms(ROOM), easing: GLIDE}, from = c.offsetLeft, to = from + c.offsetWidth;
        const go = (e, frames) => e && together(e.animate(frames, time));
        if (Math.abs(old.from - from) + Math.abs(old.to - to) > 1) {
            const m = [{marginLeft: old.from - from + 'px', marginRight: to - old.to + 'px'}, {marginLeft: '0px', marginRight: '0px'}];
            go(c, m); go(top, m); flow(c);
        }
        if (s && Math.abs(old.side - s.offsetWidth) > 1) {
            // Its inside has its final width from the start and the edge goes over it like a curtain; covers and signs glide to their new places.
            const now = library(s), w1 = s.offsetWidth, kids = [...s.children].filter(k => getComputedStyle(k).position !== 'absolute').map(k => [k, k.offsetWidth]);
            for (const [k, w] of kids) go(k, [{width: w + 'px'}, {width: w + 'px'}]);
            for (const [e, [x, y, w]] of now) {
                const o = old.lib?.get(e);
                if (o && Math.abs(o[0] - x) + Math.abs(o[1] - y) > 1) go(e, [{translate: `${o[0] - x + (o[2] - w) / 2}px ${o[1] - y + (o[2] - w) / 2}px`, scale: o[2] / w}, {translate: '0 0', scale: 1}]);
                else if (!o) e.animate([{opacity: 0}, {opacity: 1}], {delay: ms(160), duration: ms(420), easing: SOFT, fill: 'backwards'});
            }
            if (w1 > old.side) for (const e of s.querySelectorAll('.yl-text, .yl-name span, .yl-actions, .yl-chips, .side-tabs button.on span')) e.animate([{opacity: 0}, {opacity: 1}], {delay: ms(200), duration: ms(420), easing: SOFT, fill: 'backwards'});
            else if (old.copy) {
                const g = old.copy;
                for (const e of [g, ...g.querySelectorAll('*')]) for (const n of ['data-dioxus-id', 'data-tip', 'title']) e.removeAttribute(n);
                for (const e of g.querySelectorAll('.side-tabs button .ms, .yl-name > .ms, .yl-cover, .yl-tile')) e.style.visibility = 'hidden';
                g.setAttribute('inert', ''); g.classList.add('parting');
                g.style.cssText = `left:${s.offsetLeft}px;top:${s.offsetTop}px;width:${old.side}px;height:${s.offsetHeight}px`;
                app0.append(g); const l = g.querySelector('.yl-list'); if (l) l.scrollTop = old.scroll;
                g.animate([{opacity: 1}, {opacity: 0}], {duration: ms(300), easing: SOFT, fill: 'forwards'}).onfinish = () => g.remove();
                setTimeout(() => g.remove(), ms(300) + 300);
            }
            go(s, [{width: old.side + 'px'}, {width: w1 + 'px'}]);
        }
        if (b && Math.abs(old.bar[0] - b.offsetLeft) + Math.abs(old.bar[1] - b.offsetWidth) > 1) go(b, [{left: old.bar[0] + 'px', width: old.bar[1] + 'px', margin: '0'}, {left: b.offsetLeft + 'px', width: b.offsetWidth + 'px', margin: '0'}]);
    }
    function flow(c) {
        const id = ++flows, page = c.querySelector(':scope > .page'), list = [], end = performance.now() + ms(ROOM) + 250; if (!page) return;
        // Where a piece lies in the piece around it, its own movement left aside. (By rectangles: asking a shelf for its offsets makes WebKit
        // lay out what the shelf keeps folded away while it is out of sight.)
        let rects = new Map();
        const rect = e => { let r = rects.get(e); if (!r) rects.set(e, r = e.getBoundingClientRect()); return r; };
        const spot = o => {
            const r = rect(o.e), q = rect(o.up ? o.up.e : page), t = o.going > performance.now() ? getComputedStyle(o.e).translate.split(' ') : [];
            return [r.left - q.left - (parseFloat(t[0]) || 0), r.top - q.top - (parseFloat(t[1]) || 0), r.width];
        };
        const add = (e, up) => {
            const r = rect(e); if (!r.width || r.top > innerHeight + 420 || r.bottom < -200 || list.length > 170) return;
            const o = {e, up}; [o.x, o.y, o.w] = spot(o); list.push(o);
            if (r.top < innerHeight + 60 && r.bottom > -60 && e.matches(GRID)) for (const k of e.children) add(k, o);
        };
        for (const e of page.children) add(e, null);
        const high = o => o.y + (o.up ? high(o.up) : 0);
        // The first whole thing in sight stays where it is, whatever becomes of the lines above it.
        const held = c.scrollTop > 30 ? list.find(o => rect(o.e).top >= c.getBoundingClientRect().top + 60) : null; let width = c.clientWidth;
        const step = () => {
            if (id !== flows || !page.isConnected) return;
            for (const e of page.querySelectorAll('.hero-box')) arrange(e);
            arrange(page);
            rects = new Map();
            // First all the reading, then all the setting off: in turns the page would be laid out anew for each of them.
            const now = performance.now(), grew = Math.abs(c.clientWidth - width), at = held && high(held), news = []; width = c.clientWidth;
            for (const o of list) {
                if (!o.e.isConnected) continue;
                const [x, y, w] = spot(o), wide = w && !(o.busy > now) && Math.abs(o.w - w) > 60 + grew * 1.3 ? o.w / w * 100 : 0;
                news.push([o, Math.abs(o.x - x) > 24 + grew * 1.3 ? o.x - x : 0, o.y - y, wide]);
                o.x = x; o.y = y; o.w = w;
            }
            let moved = 0;
            if (held) { const shift = high(held) - at, was = c.scrollTop; if (Math.abs(shift) >= 1) { c.scrollTop += shift; moved = c.scrollTop - was; } }
            for (let [o, bx, by, wide] of news) {
                if (!o.up) by += moved;
                const down = Math.abs(by) > 8;
                if (bx && down) o.e.animate([{opacity: 0}, {opacity: 1}], {delay: ms(110), duration: ms(420), easing: SOFT, fill: 'backwards'});
                else if (bx || down) { o.going = now + ms(520) + 60; o.e.animate([{translate: `${bx}px ${down ? by : 0}px`}, {translate: '0px 0px'}], {duration: ms(520), easing: GLIDE, composite: 'add'}); }
                if (wide) { o.busy = now + ms(520) + 60; o.e.animate([{width: wide + '%'}, {width: '100%'}], {duration: ms(520), easing: GLIDE}); }
            }
            if (now < end) requestAnimationFrame(step);
        };
        requestAnimationFrame(step);
    }
    // Two blocks are arranged by their own width. (Not by container rules: WebKit works out every style in them anew at each new width.)
    const arrange = e => {
        const hero = e.classList.contains('hero-box'); if (!e.clientWidth || !hero && !e.classList.contains('stats')) return;
        const css = getComputedStyle(e), w = e.clientWidth - parseFloat(css.paddingLeft) - parseFloat(css.paddingRight), v = hero ? (w <= 860 ? 's' : 'l') : w <= 720 ? 's' : w <= 1010 ? 'm' : 'l';
        if (e.dataset.w !== v) e.dataset.w = v;
    };
    const widths = new ResizeObserver(all => { for (const x of all) arrange(x.target); keepLater(); });
    function watchWidths() { for (const e of document.querySelectorAll('.stats:not([data-w]), .hero-box:not([data-w])')) { arrange(e); widths.observe(e); } }
    addEventListener('pointerdown', e => { if (e.target.closest?.('.playerbar, .sidebar, .sidepanel, .topnav') && !e.target.closest('.lib-resize')) stood = stand(e.target); }, {capture: true, passive: true});
    addEventListener('keydown', e => { if (!app()?.classList.contains('stage')) stood = stand(e.target.closest?.('.sidebar') && e.target); }, true);

    /** A list's sorting menu that would run out of the window opens upwards; with no room there either it scrolls. */
    function fit(menu) {
        const at = menu.parentElement.getBoundingClientRect(), need = menu.offsetHeight, below = innerHeight - at.bottom - 18, above = at.top - 18, room = Math.max(above, below);
        if (need <= below) return;
        if (above > below) { menu.style.top = 'auto'; menu.style.bottom = 'calc(100% + 6px)'; menu.style.transformOrigin = '90% 100%'; }
        if (need > room) { menu.style.maxHeight = room + 'px'; menu.style.overflowY = 'auto'; }
    }

    // ---------- statistics ----------
    // A number runs up to its value over the place its final value takes, once for every picture of the screen.
    const spaced = n => String(n).replace(/\B(?=(\d{3})+$)/g, '\u202f');
    function count(el, from) {
        const to = +el.dataset.count, time = ms(1000), t0 = performance.now();
        if (el.dataset.run) from = +el.dataset.run.replace(/\D/g, '');
        el.pmRun = t0;
        if (still() || from === to || !el.offsetWidth) return el.removeAttribute('data-run');
        el.dataset.run = spaced(from);
        requestAnimationFrame(function step(t) {
            if (el.pmRun !== t0) return;
            const k = Math.min(1, Math.max(0, t - t0) / time);
            if (k >= 1 || !el.isConnected) return el.removeAttribute('data-run');
            el.dataset.run = spaced(Math.round(from + (to - from) * (k < .5 ? 4 * k ** 3 : 1 - (2 - 2 * k) ** 3 / 2)));
            requestAnimationFrame(step);
        });
    }

    // ---------- the side panel ----------
    // With it the page beside it is laid out anew, which takes a moment. The panel moves only after that, or half its way would be
    // over before the first picture.
    const settled = then => requestAnimationFrame(() => requestAnimationFrame(then));
    const AWAY = 'translateX(calc(100% + 26px))', ROOM = 660;
    function panel(el, open) {
        const from = el.getAnimations().some(x => x.id === 'panel') ? getComputedStyle(el).transform : '';
        own(el, 'panel');
        if (still()) return;
        together(el.animate([{transform: from || (open ? AWAY : 'none')}, {transform: open ? 'none' : AWAY}], {id: 'panel', duration: ms(ROOM), easing: GLIDE, fill: open ? 'none' : 'forwards'}));
    }

    let freshTimer = 0;
    /** A page has just opened: its pieces may move in (style.css). The songs of an album that arrive a moment later still do. */
    function fresh(content) {
        content.dataset.fresh = '1'; clearTimeout(freshTimer);
        // (Not while a piece is still on its way: it would jump to its place.)
        const end = () => { if (content.getAnimations({subtree: true}).some(a => a.animationName === 'arrive')) freshTimer = setTimeout(end, 90); else delete content.dataset.fresh; };
        freshTimer = setTimeout(end, ms(760) + 60);
    }
    // While the player page is open, Tab must not wander into the panels behind it.
    document.addEventListener('focusin', e => { if (app()?.classList.contains('stage') && e.target.closest?.('.content, .sidebar, .topnav, .sidepanel')) e.target.blur(); });

    // ---------- what the page tells us ----------
    new MutationObserver(ms => {
        for (const m of ms) {
            if (m.type === 'attributes') {
                const t = m.target;
                if (m.attributeName === 'class') { if (t.classList.contains('app')) { const was = / stage\b/.test(m.oldValue || ''), is = t.classList.contains('stage'); if (was !== is) { stage(is); drifting(); } } else if (t.classList.contains('sidepanel')) { const was = /closing/.test(m.oldValue || ''), is = t.classList.contains('closing'); if (was !== is) { panel(t, !is); makeRoom(); } } else if (t.classList.contains('sidebar') && /\bfolded\b/.test(m.oldValue || '') !== t.classList.contains('folded')) makeRoom(); }
                else if (m.attributeName === 'data-count') count(t, +m.oldValue || 0);
                else if (t.dataset.song !== m.oldValue) { if (t.classList.contains('art-box')) { nextCover(t); relay('page'); } else if (t.classList.contains('hero')) relay('hero'); else if (t.classList.contains('pb-open')) { relay('dock'); note(); } queueMicrotask(keep); }
                continue;
            }
            for (const n of m.removedNodes) leave(n, m.target);
            if (m.target.closest?.('.playerbar')) noteSoon();
            if (!dockBar?.isConnected) watchDock();
            for (const n of m.addedNodes) if (n.nodeType === 1 && n.classList.contains('sidepanel')) { panel(n, true); makeRoom(); } else if (n.nodeType === 1 && n.classList.contains('sort-menu')) fit(n);
            watchWidths();
            if (m.target.closest?.('.stats') || m.target.classList?.contains('content')) for (const n of m.addedNodes) if (n.nodeType === 1) for (const el of n.querySelectorAll('.st-count')) count(el, 0);
            for (const n of m.addedNodes) if (n.nodeType === 1 && n.classList.contains('page') && m.target.classList.contains('content')) { fresh(m.target); scrolled(m.target); keepLater(); }
        }
    }).observe(document, {subtree: true, childList: true, attributes: true, attributeOldValue: true, attributeFilter: ['class', 'data-song', 'data-count']});

    // ---------- scrolling: glass behind the top row, the page's name in it, arrows of a row of cards ----------
    function scrolled(c) {
        const a = app(); if (!a) return;
        const set = (k, on) => { const v = on ? '1' : '0'; if (a.dataset[k] !== v) a.dataset[k] = v; };
        set('scrolled', c.scrollTop > 10);
        // The page's own light goes up with the page.
        for (const l of document.querySelectorAll('.page-light')) l.style.transform = c.scrollTop ? `translateY(${-Math.min(c.scrollTop, 620)}px)` : '';
        const head = c.querySelector('.collection-head, .artist-name-row');
        set('past', !!head && c.scrollTop > head.offsetTop + head.offsetHeight - 90);
    }
    function arrows(body) {
        const row = body.querySelector('.carousel'); if (!row) return;
        const [prev, next] = body.querySelectorAll('.shelf-nav');
        if (!prev) return;
        prev.hidden = row.scrollLeft < 8;
        next.hidden = row.scrollLeft > row.scrollWidth - row.clientWidth - 8;
        const art = row.querySelector('.card-art');
        if (art) prev.style.top = next.style.top = (art.offsetHeight / 2 - 18) + 'px';
    }
    document.addEventListener('scroll', e => {
        const t = e.target; if (!t.classList) return;
        if (t.classList.contains('content')) scrolled(t); else if (t.classList.contains('carousel')) arrows(t.parentElement);
    }, {capture: true, passive: true});
    document.addEventListener('pointerover', e => { const b = e.target.closest?.('.shelf-body'); if (b && !b.contains(e.relatedTarget)) arrows(b); }, {passive: true});
    document.addEventListener('click', e => {
        const b = e.target.closest?.('.shelf-nav'); if (!b) return;
        const row = b.parentElement.querySelector('.carousel');
        row.scrollBy({left: (b.classList.contains('next') ? 1 : -1) * Math.max(200, row.clientWidth - 190), behavior: still() ? 'auto' : 'smooth'});
    });

    // ---------- another section of the settings starts at its top ----------
    document.addEventListener('click', e => { if (e.target.closest?.('.set-nav button')) { const c = document.querySelector('.content'); if (c) c.scrollTop = 0; } });

    // ---------- the time under the pointer ----------
    const clock = s => { s = Math.max(0, Math.round(s)); const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = String(s % 60).padStart(2, '0'); return h ? `${h}:${String(m).padStart(2, '0')}:${x}` : `${m}:${x}`; };
    document.addEventListener('pointermove', e => {
        const bar = e.target.closest?.('.pb-prog .seek');
        if (!bar || bar.disabled) return;
        let tip = bar.parentElement.querySelector('.seek-tip');
        if (!tip) { tip = document.createElement('span'); tip.className = 'seek-tip'; bar.parentElement.appendChild(tip); bar.addEventListener('pointerleave', () => tip.classList.remove('on')); }
        const r = bar.getBoundingClientRect(), k = Math.max(0, Math.min(1, (e.clientX - r.left - 7) / (r.width - 14)));
        tip.textContent = clock(k * bar.max / 1000);
        tip.style.transform = `translateX(${7 + k * (r.width - 14) - tip.offsetWidth / 2}px)`;
        tip.classList.add('on');
    }, {passive: true});

    // ---------- while music plays: the bars at the song dance, the light behind the player page drifts ----------
    // By a timer, 25 steps a second: they move less than a pixel at a time. As endless animations these few pixels had the whole
    // window drawn at the screen's full rate for as long as the music played.
    let drift = 0, turn = 0, step = 0, bars = [];
    const inSight = b => { const r = b.getBoundingClientRect(); return r.width > 0 && r.right > 0 && r.left < innerWidth && r.bottom > 0 && r.top < innerHeight; };
    const dance = (i, t) => .6 + .24 * Math.sin(t * (6.1 + i * 1.3) + i * 2.1) + .16 * Math.sin(t * (10.7 - i * 1.7) + i * 4.4);
    function drifting() {
        const a = app(), on = a?.dataset.playing === '1' && !document.hidden && !still();
        if (on && !drift) drift = setInterval(() => {
            if (document.hidden) return;
            turn += .04; step++;
            const stage = app()?.classList.contains('stage');
            if (stage && step % 2) {
                const s = Math.sin(turn / 7.3), c = Math.sin(turn / 11 + 1);
                for (const l of document.querySelectorAll('.canvas:not(.over) .aura-l.on')) l.style.transform = `scale(${(1.08 + .04 * c).toFixed(4)}) rotate(${(4 * s).toFixed(3)}deg) translate(${(-2 * s).toFixed(3)}%, ${(1.7 * c).toFixed(3)}%)`;
            }
            // Which of them can be seen changes with pages and lists: looked at twice a second.
            if (step % 12 === 1) bars = [...document.getElementsByClassName('bars')].filter(b => !!b.closest('.full') === !!stage && inSight(b));
            for (const b of bars) for (let i = 0; i < b.children.length; i++) b.children[i].style.transform = `scaleY(${dance(i, turn).toFixed(3)})`;
        }, 40);
        else if (!on && drift) {
            clearInterval(drift); drift = step = 0; bars = [];
            for (const i of document.querySelectorAll('.bars i')) i.style.transform = '';
        }
    }
    new MutationObserver(drifting).observe(document, {subtree: true, attributes: true, attributeFilter: ['data-playing']});
    document.addEventListener('visibilitychange', drifting);

    // ---------- the big cover leans towards the pointer ----------
    let lean = 0;
    document.addEventListener('pointermove', e => {
        const box = e.target.closest?.('.art-box');
        if (!box || lean || still() || box.classList.contains('paused')) return;
        lean = requestAnimationFrame(() => {
            lean = 0;
            const r = box.getBoundingClientRect(), x = (e.clientX - r.left) / r.width - .5, y = (e.clientY - r.top) / r.height - .5;
            const s = box.style;
            s.setProperty('--ry', (x * 9).toFixed(2) + 'deg'); s.setProperty('--rx', (-y * 9).toFixed(2) + 'deg');
            s.setProperty('--gx', (x * 100 + 50).toFixed(0) + '%'); s.setProperty('--gy', (y * 100 + 50).toFixed(0) + '%'); s.setProperty('--shine', '1');
            // First it swings to the pointer, then it follows closely.
            if (!box.dataset.live) setTimeout(() => { if (box.matches(':hover')) box.dataset.live = '1'; }, 260);
        });
    }, {passive: true});
    document.addEventListener('pointerout', e => {
        const box = e.target.closest?.('.art-box');
        if (!box || box.contains(e.relatedTarget)) return;
        delete box.dataset.live;
        for (const v of ['--rx', '--ry', '--shine']) box.style.removeProperty(v);
    }, {passive: true});

    // ---------- a like ----------
    function sparks(button) {
        button.classList.remove('like-pop'); void button.offsetWidth; button.classList.add('like-pop');
        setTimeout(() => button.classList.remove('like-pop'), 700);
        if (still() || !app()) return;
        const r = button.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
        for (let i = 0; i < 9; i++) {
            const s = document.createElement('i'), a = i / 9 * Math.PI * 2 + .3, d = 24 + (i % 3) * 7;
            s.className = 'spark'; s.style.left = x + 'px'; s.style.top = y + 'px';
            app().appendChild(s);
            s.animate([{transform: 'scale(.4)', opacity: 1}, {transform: `translate(${Math.cos(a) * d}px, ${Math.sin(a) * d}px) scale(${1 - (i % 3) * .2})`, opacity: 1, offset: .6}, {transform: `translate(${Math.cos(a) * d * 1.25}px, ${Math.sin(a) * d * 1.25}px) scale(0)`, opacity: 0}],
                {duration: ms(620), easing: 'cubic-bezier(.2,.8,.3,1)'}).onfinish = () => s.remove();
        }
    }
})();

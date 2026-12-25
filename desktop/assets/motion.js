// Movement that CSS alone can't do: covers that fly between places, things that leave the way they came, the arrows of a
// row of cards, the time under the pointer, a cover that leans, sparks of a like. Everything is started by an event and
// ends by itself: nothing here runs while the window rests.
(() => {
    const calm = matchMedia('(prefers-reduced-motion: reduce)');
    const css = name => getComputedStyle(document.documentElement).getPropertyValue(name).trim() || 'ease-out';
    const app = () => document.querySelector('.app');
    // Every duration follows the chosen speed (Settings → Appearance; 0 = no movement at all).
    const ms = t => t * (window.pmPace ?? 1), still = () => calm.matches || window.pmPace === 0;
    const OPEN = 620, FLY = 480;   // out of the dock, and the way back; the page waits for that (.player-overlay)
    let GLIDE = 'cubic-bezier(.25,1.05,.4,1)', SPRING = 'cubic-bezier(.34,1.45,.55,1)';
    addEventListener('DOMContentLoaded', () => setTimeout(() => { GLIDE = css('--glide'); SPRING = css('--spring'); }, 0));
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
    // The dock's cover becomes the big one, and goes back when the page closes; the buttons glide to their new place. The dock's glass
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
    let dock = null, dockBar = null;
    const note = () => { if (!app()?.classList.contains('stage')) dock = dockNow(); };
    addEventListener('pointerdown', note, {capture: true, passive: true});
    addEventListener('keydown', note, true);
    let noting = 0;
    const noteSoon = () => { if (!noting) noting = requestAnimationFrame(() => { noting = 0; note(); }); };
    const dockSize = new ResizeObserver(note);
    function watchDock() { const bar = document.querySelector('.playerbar'); if (bar && bar !== dockBar) { dockBar = bar; dockSize.disconnect(); dockSize.observe(bar); } }
    function glideDock(was, now) {
        for (const [el, to] of now?.parts || []) {
            const from = was?.parts.find(p => p[0] === el)?.[1];
            if (!from || !to || Math.abs(from.left - to.left) + Math.abs(from.top - to.top) < 2) continue;
            el.animate([{transform: `translate(${from.left + from.width / 2 - to.left - to.width / 2}px, ${from.top - to.top}px)`}, {transform: 'none'}], {duration: ms(560), easing: GLIDE});
        }
    }
    /** `el` flies between `there` and its own place. Turned back halfway, it goes on from where it is. */
    function fly(el, there, open) {
        const live = el.getAnimations().some(a => a.id === 'fly' && a.playState === 'running') ? getComputedStyle(el).transform : '';
        for (const a of el.getAnimations()) if (a.id === 'fly') a.cancel();
        el.style.transformOrigin = '0 0'; el.style.transition = 'none';
        const far = {transform: live || there}, here = {transform: 'none'};
        const a = el.animate(open ? [far, here] : [live ? {...here, transform: live} : here, {transform: there}], {id: 'fly', duration: ms(open ? OPEN : FLY), easing: GLIDE, fill: open ? 'none' : 'forwards'});
        const done = () => { if (el.getAnimations().some(x => x.id === 'fly' && x !== a)) return; el.style.transition = el.style.transformOrigin = ''; window.pmLook?.(); };
        a.onfinish = a.oncancel = done;
        return a;
    }
    function stage(open) {
        const box = document.querySelector('.art-box'), page = box?.closest('.player-overlay'), bar = document.querySelector('.playerbar');
        const was = dock, now = dockNow();
        if (!open) dock = now;
        lastCover = artImage(box);
        if (!bar || !now) return;
        // The glass stays where it was.
        const b0 = was?.bar, b1 = now.bar;
        for (const [k, v] of Object.entries(open && b0 && b1 ? {'--gt': b0.top - b1.top, '--gl': b0.left - b1.left, '--gr': b1.left + b1.width - b0.left - b0.width, '--gb': b1.top + b1.height - b0.top - b0.height} : {'--gt': 0, '--gl': 0, '--gr': 0, '--gb': 0})) bar.style.setProperty(k, v + 'px');
        if (still()) return;
        glideDock(was, now);
        const small = open ? was : now, to = place(box);
        if (!page || !to || !small?.cover) {
            // No cover in the dock (a very narrow window): there is nowhere to fly, it just goes.
            if (!open && box) box.animate([{opacity: 1}, {opacity: 0}], {duration: ms(200), fill: 'forwards'});
            return;
        }
        page.style.zIndex = '21';
        // A paused cover is drawn smaller than its box; it is the cover that has to fit, not the box.
        const a = small.cover, art = box.querySelector('.full-art'), k = box.classList.contains('paused') ? .86 : 1, w = a.width / k, off = (w - a.width) / 2;
        box.style.zIndex = '5';
        const flight = fly(box, over({left: a.left - off, top: a.top - off, width: w, height: w}, to), open);
        // Its corners are the small cover's when it is small.
        const far = {borderRadius: getComputedStyle(art).borderRadius}, near = {borderRadius: `${parseFloat(getComputedStyle(bar.querySelector('.pb-cover .thumb')).borderRadius) * to.width / a.width}px`};
        art.animate(open ? [near, far] : [far, near], {duration: ms(open ? OPEN : FLY), easing: GLIDE, fill: open ? 'none' : 'forwards'});
        // The words. (In a narrow window the song's place in the dock is taken by its buttons.)
        const song = bar.querySelector('.pb-song'), words = song.querySelector('.row-text'), whole = getComputedStyle(song).opacity === '0' ? song : song.querySelector('.pb-open');
        if (open) {
            const p = was.song, q = now.song, stay = p && q ? `translate(${p.left - q.left}px, ${p.top - q.top}px)` : 'none';
            whole.animate([{opacity: 1, transform: stay}, {opacity: 0, transform: stay}], {duration: ms(150), easing: 'ease-out'});
            song.querySelector('.pb-cover').animate([{opacity: 0}, {opacity: 0}], {duration: ms(150)});
        } else {
            words?.animate([{opacity: 0}, {opacity: 0, offset: .45}, {opacity: 1}], {duration: ms(FLY)});
            for (const b of song.querySelectorAll(':scope > .icon-btn')) b.animate([{opacity: 0}, {opacity: 0, offset: .45}, {opacity: 1}], {duration: ms(FLY)});
            // The dock shows its own cover again when this one has landed on it.
            song.querySelector('.pb-cover').animate([{opacity: 0}, {opacity: 0}], {duration: ms(FLY)});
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
        ghost.animate([{transform: 'none', opacity: 1}, {transform: `translateX(${-way * 46}%) scale(.82) rotate(${-way * 5}deg)`, opacity: 0}], {duration: ms(380), easing: 'cubic-bezier(.4,0,.6,1)', fill: 'forwards'}).onfinish = () => ghost.remove();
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
    /** The dock: the new cover and title take their place softly. */
    function nextInDock(el) {
        if (still()) return;
        el.querySelector('.thumb')?.animate([{opacity: .1, scale: '.86'}, {opacity: 1, scale: '1'}], {duration: ms(520), easing: SPRING});
        el.querySelector('.row-text')?.animate([{opacity: 0, transform: 'translateY(9px)'}, {opacity: 1, transform: 'none'}], {duration: ms(460), easing: GLIDE});
    }

    // ---------- a like ----------
    addEventListener('click', e => { const like = e.target.closest?.('.like'); if (like && !like.classList.contains('on')) sparks(like); }, true);

    // ---------- the side panel ----------
    // With it the page beside it is laid out anew, which takes a moment. The panel moves only after that, or half its way would be
    // over before the first picture.
    const settled = then => requestAnimationFrame(() => requestAnimationFrame(then));
    const AWAY = 'translateX(calc(100% + 26px))';
    function panel(el, open) {
        const from = el.getAnimations().some(a => a.id === 'panel') ? getComputedStyle(el).transform : '';
        for (const a of el.getAnimations()) if (a.id === 'panel') a.cancel();
        if (still()) return;
        const go = (frames, time, easing) => el.animate(frames, {id: 'panel', duration: ms(time), easing, fill: open ? 'none' : 'forwards'});
        if (open) { const wait = el.animate([{transform: from || AWAY}, {transform: from || AWAY}], {id: 'panel', duration: 2000}); settled(() => { wait.cancel(); go([{transform: from || AWAY}, {transform: 'none'}], 560, GLIDE); }); }
        else settled(() => { if (el.classList.contains('closing')) go([{transform: from || 'none'}, {transform: AWAY}], 330, 'cubic-bezier(.45,.05,.75,.4)'); });
    }

    let freshTimer = 0;
    /** A page has just opened: its pieces may move in (style.css). The songs of an album that arrive a moment later still do. */
    function fresh(content) { content.dataset.fresh = '1'; clearTimeout(freshTimer); freshTimer = setTimeout(() => delete content.dataset.fresh, ms(760) + 60); }
    // While the player page is open, Tab must not wander into the panels behind it.
    document.addEventListener('focusin', e => { if (app()?.classList.contains('stage') && e.target.closest?.('.content, .sidebar, .topnav, .sidepanel')) e.target.blur(); });

    // ---------- what the page tells us ----------
    new MutationObserver(ms => {
        for (const m of ms) {
            if (m.type === 'attributes') {
                const t = m.target;
                if (m.attributeName === 'class') { if (t.classList.contains('app')) { const was = / stage\b/.test(m.oldValue || ''), is = t.classList.contains('stage'); if (was !== is) { stage(is); drifting(); } } else if (t.classList.contains('sidepanel')) { const was = /closing/.test(m.oldValue || ''), is = t.classList.contains('closing'); if (was !== is) panel(t, !is); } }
                else if (t.dataset.song !== m.oldValue) { if (t.classList.contains('art-box')) nextCover(t); else { nextInDock(t); note(); } }
                continue;
            }
            for (const n of m.removedNodes) leave(n, m.target);
            if (m.target.closest?.('.playerbar')) noteSoon();
            if (!dockBar?.isConnected) watchDock();
            for (const n of m.addedNodes) if (n.nodeType === 1 && n.classList.contains('sidepanel')) panel(n, true);
            for (const n of m.addedNodes) if (n.nodeType === 1 && n.classList.contains('page') && m.target.classList.contains('content')) { fresh(m.target); scrolled(m.target); }
        }
    }).observe(document, {subtree: true, childList: true, attributes: true, attributeOldValue: true, attributeFilter: ['class', 'data-song']});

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

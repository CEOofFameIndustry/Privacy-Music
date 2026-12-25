// Movement that CSS alone can't do: covers that fly between places, things that leave the way they came, the arrows of a
// row of cards, the time under the pointer, a cover that leans, sparks of a like. Everything is started by an event and
// ends by itself: nothing here runs while the window rests.
(() => {
    const calm = matchMedia('(prefers-reduced-motion: reduce)');
    const css = name => getComputedStyle(document.documentElement).getPropertyValue(name).trim() || 'ease-out';
    const app = () => document.querySelector('.app');
    const FLY = 480;   // the way back to the dock (ms); the page behind it waits for that (.player-overlay)
    let GLIDE = 'cubic-bezier(.25,1.05,.4,1)', SPRING = 'cubic-bezier(.34,1.45,.55,1)';
    addEventListener('DOMContentLoaded', () => setTimeout(() => { GLIDE = css('--glide'); SPRING = css('--spring'); }, 0));
    /** From box `a` to box `b`, as the transform that makes an element lying at `b` look as if it lay at `a`. */
    const over = (a, b) => `translate(${a.left - b.left}px, ${a.top - b.top}px) scale(${a.width / b.width}, ${a.height / b.height})`;

    // ---------- things that close ----------
    // Dioxus takes a closed menu or dialog out of the page at once. A copy of it stays for the fraction of a second it
    // needs to leave (.leaving in style.css); it can't be clicked and knows nothing of the app.
    const LEAVE = ['menu', 'dialog', 'scrim', 'toast', 'dev-pop', 'yl-pop', 'sort-menu', 'vol-pop', 'pb-error', 'sidepanel', 'wr-story'];
    function leave(node, parent) {
        if (node.nodeType !== 1 || node.classList.contains('leaving') || !LEAVE.some(c => node.classList.contains(c))) return;
        if (node.classList.contains('scrim') && !node.classList.contains('dim')) return;
        if (!parent.isConnected || calm.matches || node.getElementsByTagName('*').length > 2500) return;
        const ghost = node.cloneNode(true);
        for (const el of [ghost, ...ghost.querySelectorAll('[data-dioxus-id]')]) el.removeAttribute('data-dioxus-id');
        ghost.classList.add('leaving');
        ghost.setAttribute('inert', '');
        parent.appendChild(ghost);
        ghost.addEventListener('animationend', e => { if (e.target === ghost) ghost.remove(); });
        setTimeout(() => ghost.remove(), 420);
    }

    // ---------- the cover on the player page ----------
    let lastCover = '';
    const artImage = box => box?.querySelector('.full-art img')?.src || '';
    /** Where `el` will lie once `moving` have come to rest. They are on their way (a transition has just begun): looked at
     *  their end for a moment, they then go on as if nothing had been. */
    function rest(el, moving) {
        el.getBoundingClientRect();
        const run = moving.flatMap(m => m.getAnimations()).filter(a => a.playState !== 'finished' && a.effect), at = run.map(a => a.currentTime);
        for (const a of run) a.currentTime = a.effect.getComputedTiming().endTime;
        const r = el.getBoundingClientRect();
        run.forEach((a, n) => { a.currentTime = at[n]; });
        return r;
    }
    /** Opening: the dock's cover grows into the big one. Closing: it goes back, to where the dock will be (the dock itself
     *  is still on its way from the middle of the window). In flight it is in front of everything, the dock's glass too. */
    function stage(open) {
        const small = document.querySelector('.pb-cover .thumb'), box = document.querySelector('.art-box'), page = box?.closest('.player-overlay');
        lastCover = artImage(box);
        if (!box || !box.offsetParent || calm.matches) return;
        // Turned back halfway: it goes on from where it is.
        const midway = box.getAnimations().some(a => a.playState === 'running') ? getComputedStyle(box).transform : '';
        for (const a of box.getAnimations()) a.cancel();
        const a = !small ? null : open ? small.getBoundingClientRect() : rest(small, [document.querySelector('.playerbar'), small.closest('.pb-song'), small]), b = box.getBoundingClientRect();
        if (!a?.width || !b.width) {
            // No cover in the dock (a narrow window): there is nowhere to fly, it just goes.
            if (!open) box.animate([{opacity: 1}, {opacity: 0}], {duration: 200, fill: 'forwards'});
            return;
        }
        // A paused cover is drawn smaller than its box; it is the cover that has to fit, not the box.
        const art = box.querySelector('.full-art'), k = box.classList.contains('paused') ? .86 : 1, w = a.width / k, off = (w - a.width) / 2;
        box.style.transformOrigin = '0 0';
        box.style.zIndex = '5';
        page.style.zIndex = '21';
        const there = {transform: over({left: a.left - off, top: a.top - off, width: w, height: w}, b)}, here = {transform: 'none'};
        const time = {duration: open ? 640 : FLY, easing: GLIDE, fill: open ? 'none' : 'forwards'};
        const flight = box.animate(open ? [midway ? {transform: midway} : there, here] : [midway ? {transform: midway} : here, there], time);
        // Its corners are the small cover's when it is small.
        const far = {borderRadius: getComputedStyle(art).borderRadius}, near = {borderRadius: `${parseFloat(getComputedStyle(small).borderRadius) * b.width / a.width}px`};
        art.animate(open ? [near, far] : [far, near], time);
        // The dock shows its own cover when this one has landed on it.
        if (!open) small.animate([{opacity: 0}, {opacity: 0}], {duration: FLY});
        flight.onfinish = flight.oncancel = () => { box.style.zIndex = page.style.zIndex = ''; };
    }
    /** Another song while the page is open: its cover comes in from the side of the skip and the old one leaves the other way. */
    function nextCover(box) {
        const old = lastCover, now = artImage(box);
        lastCover = now;
        if (!old || old === now || calm.matches || !app()?.classList.contains('stage')) return;
        const way = +box.dataset.skip < 0 ? -1 : 1;
        const art = box.querySelector('.full-art'), r = art.getBoundingClientRect();
        const ghost = document.createElement('div');
        ghost.className = 'fly';
        ghost.style.cssText = `left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${r.height}px;border-radius:${getComputedStyle(art).borderRadius};background-image:url("${old}");transform-origin:50% 50%;z-index:14`;
        app().appendChild(ghost);
        ghost.animate([{transform: 'none', opacity: 1}, {transform: `translateX(${-way * 46}%) scale(.82) rotate(${-way * 5}deg)`, opacity: 0}], {duration: 380, easing: 'cubic-bezier(.4,0,.6,1)', fill: 'forwards'}).onfinish = () => ghost.remove();
        const img = art.querySelector('img');
        let shown = false;
        const show = () => {
            if (shown) return; shown = true;
            box.style.opacity = '';
            box.style.transformOrigin = '50% 50%';
            box.animate([{transform: `translateX(${way * 46}%) scale(.86) rotate(${way * 4}deg)`, opacity: 0}, {opacity: 1, offset: .3}, {transform: 'none', opacity: 1}], {duration: 680, easing: GLIDE});
        };
        box.style.opacity = '0';
        if (img?.complete) show(); else { img?.addEventListener('load', show, {once: true}); setTimeout(show, 450); }
    }
    /** The dock: the new cover and title take their place softly. */
    function nextInDock(el) {
        if (calm.matches) return;
        el.querySelector('.thumb')?.animate([{opacity: .1, scale: '.86'}, {opacity: 1, scale: '1'}], {duration: 520, easing: SPRING});
        el.querySelector('.row-text')?.animate([{opacity: 0, transform: 'translateY(9px)'}, {opacity: 1, transform: 'none'}], {duration: 460, easing: GLIDE});
    }

    // ---------- a card's cover becomes the cover of its page ----------
    let picked = null;
    addEventListener('click', e => {
        const from = e.target.closest?.('.card, .row, .yl-item');
        const art = from?.querySelector('.thumb'), img = art?.querySelector('img');
        picked = img && !e.target.closest('button') ? {rect: art.getBoundingClientRect(), look: art.cloneNode(true), radius: getComputedStyle(art).borderRadius, at: performance.now()} : null;
        const like = e.target.closest?.('.like');
        if (like && !like.classList.contains('on')) sparks(like);
    }, true);
    function arrive(page) {
        const p = picked, art = page.querySelector('.big-art > .thumb');
        picked = null;
        if (!p || !art || performance.now() - p.at > 900 || calm.matches) return;
        // Measured where it will rest, not where the header's own entrance has it now.
        const head = art.closest('.collection-head');
        head.style.animation = 'none';
        const to = art.getBoundingClientRect();
        head.style.animation = '';
        if (!to.width || p.rect.width < 8) return;
        // The very picture that was clicked flies (a playlist's four covers too).
        const fly = p.look, end = getComputedStyle(art).borderRadius;
        for (const el of [fly, ...fly.querySelectorAll('[data-dioxus-id]')]) el.removeAttribute('data-dioxus-id');
        fly.className = 'fly thumb' + (fly.classList.contains('mosaic') ? ' mosaic' : '');
        fly.style.cssText = `left:${to.left}px;top:${to.top}px;width:${to.width}px;height:${to.height}px;border-radius:${end}`;
        app().appendChild(fly);
        art.style.visibility = 'hidden';
        const done = () => { art.style.visibility = ''; fly.remove(); };
        const k = to.width / p.rect.width;
        fly.animate([{transform: over(p.rect, to), borderRadius: `calc(${p.radius} * ${k.toFixed(2)})`}, {transform: 'none', borderRadius: end}], {duration: 560, easing: GLIDE}).onfinish = done;
        setTimeout(done, 900);
    }

    let freshTimer = 0;
    /** A page has just opened: its pieces may move in (style.css). The songs of an album that arrive a moment later still do. */
    function fresh(content) { content.dataset.fresh = '1'; clearTimeout(freshTimer); freshTimer = setTimeout(() => delete content.dataset.fresh, 950); }
    // While the player page is open, Tab must not wander into the panels behind it.
    document.addEventListener('focusin', e => { if (app()?.classList.contains('stage') && e.target.closest?.('.content, .sidebar, .topnav, .sidepanel')) e.target.blur(); });

    // ---------- what the page tells us ----------
    new MutationObserver(ms => {
        for (const m of ms) {
            if (m.type === 'attributes') {
                const t = m.target;
                if (m.attributeName === 'class') { if (t.classList.contains('app')) { const was = / stage\b/.test(m.oldValue || ''), is = t.classList.contains('stage'); if (was !== is) stage(is); } }
                else if (t.dataset.song !== m.oldValue) t.classList.contains('art-box') ? nextCover(t) : nextInDock(t);
                continue;
            }
            for (const n of m.removedNodes) leave(n, m.target);
            for (const n of m.addedNodes) if (n.nodeType === 1 && n.classList.contains('page') && m.target.classList.contains('content')) { fresh(m.target); arrive(n); scrolled(m.target); }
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
        row.scrollBy({left: (b.classList.contains('next') ? 1 : -1) * Math.max(200, row.clientWidth - 190), behavior: calm.matches ? 'auto' : 'smooth'});
    });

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

    // ---------- the big cover leans towards the pointer ----------
    let lean = 0;
    document.addEventListener('pointermove', e => {
        const box = e.target.closest?.('.art-box');
        if (!box || lean || calm.matches || box.classList.contains('paused')) return;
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
        if (calm.matches || !app()) return;
        const r = button.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
        for (let i = 0; i < 9; i++) {
            const s = document.createElement('i'), a = i / 9 * Math.PI * 2 + .3, d = 24 + (i % 3) * 7;
            s.className = 'spark'; s.style.left = x + 'px'; s.style.top = y + 'px';
            app().appendChild(s);
            s.animate([{transform: 'scale(.4)', opacity: 1}, {transform: `translate(${Math.cos(a) * d}px, ${Math.sin(a) * d}px) scale(${1 - (i % 3) * .2})`, opacity: 1, offset: .6}, {transform: `translate(${Math.cos(a) * d * 1.25}px, ${Math.sin(a) * d * 1.25}px) scale(0)`, opacity: 0}],
                {duration: 620, easing: 'cubic-bezier(.2,.8,.3,1)'}).onfinish = () => s.remove();
        }
    }
})();

// Tells the app where the glass things lie (.glass-sink → src/ui/glass.rs, which bends the picture at their rims). Only what
// stands still is told: a thing that moves or fades has a plain rim until it has come to rest.
(() => {
    // From back to front. What scrolls with a page is not here: it would be a picture behind.
    const THINGS = ['.sidebar', '.tn-search', '.tn-left .tn-round', '.sidepanel:not(.closing)', '.playerbar', '.full > .close', '.full-tabs', '.full-actions > .act', '.toast', '.dev-pop', '.yl-pop', '.vol-pop', '.sort-menu', '.menu', '.dialog'];
    // Parts that reach into the rim of a thing and stay in front of it.
    const PROUD = {'.playerbar': ['.pb-cover .thumb', '.pb-controls .play']};
    const app = () => document.querySelector('.app');
    /** Is all of it there (nothing it lies in is fading, nor the sheet of the dock)? */
    function solid(el) {
        if (el.classList.contains('playerbar') && +getComputedStyle(el, '::before').opacity < .99) return false;
        for (let e = el; e && !e.classList.contains('app'); e = e.parentElement) if (+getComputedStyle(e).opacity < .99) return false;
        return true;
    }
    let sent = '', last = new Map(), timer = 0;
    // The library being drawn wider, a dialog that grows.
    const known = new WeakSet(), sizes = new ResizeObserver(() => soon());
    function now() {
        const a = app(), out = new Map();
        if (!a || document.hidden || a.querySelector('.drag-cover, .wr-story')) return out;
        const stage = a.classList.contains('stage'), dim = a.querySelector('.scrim.dim:not(.leaving)');
        // A cover on its way into the dock passes over the rims.
        const flying = a.querySelector('.art-box')?.getAnimations().some(x => x.id === 'fly' && x.playState === 'running');
        for (const what of dim ? ['.dialog'] : THINGS) for (const el of a.querySelectorAll(what)) {
            if (el.classList.contains('leaving')) continue;
            if ((flying || stage !== !!el.closest('.full')) && !el.closest('.toast, .dev-pop, .vol-pop, .sort-menu, .menu, .dialog')) continue;
            const r = el.getBoundingClientRect(), c = getComputedStyle(el);
            if (r.width < 24 || r.height < 24 || c.visibility === 'hidden' || r.right < 0 || r.left > innerWidth || r.bottom < 0 || r.top > innerHeight || !solid(el)) continue;
            const box = (r, round) => [r.left, r.top, r.width, r.height, round.endsWith('%') ? parseFloat(round) / 100 * r.width : parseFloat(round) || 0].map(v => +v.toFixed(1)).join(',');
            out.set(el, [box(r, c.borderTopLeftRadius), ...(PROUD[what] || []).flatMap(p => { const x = el.querySelector(p); return x?.offsetWidth ? ['!' + box(x.getBoundingClientRect(), getComputedStyle(x).borderTopLeftRadius)] : []; })].join(';'));
        }
        return out;
    }
    /** The hints that reach into a rim. */
    function hints(still) {
        const out = [];
        for (const el of document.querySelectorAll('.app .pm-tip.on, .app .seek-tip')) {
            const r = el.getBoundingClientRect(); if (r.width < 4 || +getComputedStyle(el).opacity < .03 && !el.classList.contains('on')) continue;
            const crosses = ([l, t, w, h]) => r.left < l + w && r.right > l && r.top < t + h && r.bottom > t && !(r.left > l + 14 && r.right < l + w - 14 && r.top > t + 14 && r.bottom < t + h - 14);
            if (still.some(([, at]) => crosses(at.split(';')[0].split(',').map(Number)))) out.push([r.left, r.top, r.width, r.height, parseFloat(getComputedStyle(el).borderTopLeftRadius) || 0].map(v => +v.toFixed(1)).join(','));
        }
        return out.join(';');
    }
    /** What lies where it lay at the last look is told; what has moved is taken off at once and looked at again. */
    function look() {
        clearTimeout(timer); timer = 0;
        const all = now(), still = [...all].filter(([el, at]) => last.get(el) === at);
        const moving = still.length !== all.size;
        last = all;
        for (const el of all.keys()) if (!known.has(el)) { known.add(el); sizes.observe(el); }
        const list = `${innerWidth},${innerHeight}|` + still.map(x => x[1]).join(';') + '|' + hints(still), sink = document.querySelector('.glass-sink');
        if (list !== sent && sink) {
            sent = list; sink.value = list; sink.dispatchEvent(new Event('input', {bubbles: true}));
            // The style sheet draws a plain rim on the others.
            const own = new Set(still.map(x => x[0]));
            for (const el of document.querySelectorAll('[data-lens]')) if (!own.has(el)) delete el.dataset.lens;
            for (const el of own) el.dataset.lens = '1';
        }
        if (moving) timer = setTimeout(look, 70);
    }
    const soon = () => { if (!timer) timer = setTimeout(look, 16); };
    window.pmGlass = () => { sent = ' '; look(); }; window.pmLook = soon;
    for (const t of ['click', 'keyup', 'pointerup', 'transitionend', 'animationend']) addEventListener(t, soon, {capture: true, passive: true});
    // The hint over the time line goes with the pointer.
    addEventListener('pointermove', e => { if (e.target.closest?.('.seek, .line')) soon(); }, {capture: true, passive: true});
    addEventListener('resize', () => { last = new Map(); look(); });
    // A menu or a page that came or went, the player page, the side panel.
    new MutationObserver(ms => { for (const m of ms) if (m.type === 'childList' ? m.target.classList?.contains('app') : /\b(app|sidepanel|sidebar|pm-tip)\b/.test(m.target.className)) return soon(); })
        .observe(document.documentElement, {subtree: true, childList: true, attributes: true, attributeFilter: ['class']});
    setInterval(() => { if (!document.hidden) soon(); }, 900);
})();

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
    function flip(c) {
        const old = snaps.get(c);
        if (!old || reduced.matches || c.children.length > 600) { snap(c); return; }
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
            for (const [ch] of moved) { ch.style.transition = 'transform 340ms cubic-bezier(.2,.8,.2,1)'; ch.style.transform = ''; }
            setTimeout(() => { for (const [ch] of moved) ch.style.transition = ''; }, 380);
        });
    }
    new MutationObserver(muts => {
        const lists = new Set();
        for (const m of muts) if (m.type === 'childList' && m.target.dataset && m.target.dataset.flip !== undefined) lists.add(m.target);
        for (const c of lists) flip(c);
        watchLists();
    }).observe(document.documentElement, {childList: true, subtree: true});

    // ---------- long lists ----------
    // A long list ([data-rows] = its length) has only the rows data-from…data-to in the page. When the visible part
    // comes near the end of those, the app is told which rows to draw next, through a hidden input.
    const AHEAD = 50, NEAR = 25;
    function checkRows(l) {
        const total = +l.dataset.rows, sink = l.querySelector(':scope > .rows-sink');
        if (!sink || total <= 120 || !l.offsetParent) return;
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
        const f = clamp(Math.min(first, total - 60) - AHEAD), t = clamp(Math.max(last, 60) + AHEAD);
        const v = f + ',' + t + ',' + Math.round(h * 1000) / 1000;
        if (sink.dataset.sent === v && !short) return;
        sink.dataset.sent = sink.value = v;
        sink.dispatchEvent(new Event('input', {bubbles: true}));
    }
    const sized = new WeakSet();
    const sizes = new ResizeObserver(es => { for (const e of es) if (e.target.isConnected) checkRows(e.target); });
    function watchLists() {
        for (const l of document.querySelectorAll('[data-rows]')) { if (!sized.has(l)) { sized.add(l); sizes.observe(l); } checkRows(l); }
    }
    document.addEventListener('scroll', e => { if (e.target.querySelectorAll) for (const l of e.target.querySelectorAll('[data-rows]')) checkRows(l); }, {capture: true, passive: true});
    window.addEventListener('resize', watchLists);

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

    // ---------- library panel width ----------
    // Dragging its right edge sets --lib-w on .app as the pointer moves (no round trip per move); the final width is
    // handed to the app once, on release, through a hidden input.
    document.addEventListener('pointerdown', e => {
        const h = e.target.closest && e.target.closest('.lib-resize');
        if (!h) return;
        e.preventDefault();
        const app = document.querySelector('.app'), side = h.closest('.sidebar');
        const left = side.getBoundingClientRect().left;
        let w = side.offsetWidth;
        app.dataset.resizing = '1';
        const move = ev => { w = Math.round(Math.min(640, Math.max(220, ev.clientX - left))); app.style.setProperty('--lib-w', w + 'px'); };
        const up = () => {
            removeEventListener('pointermove', move); removeEventListener('pointerup', up);
            delete app.dataset.resizing;
            const sink = side.querySelector('.lib-w-sink');
            if (sink) { sink.value = String(w); sink.dispatchEvent(new Event('input', {bubbles: true})); }
        };
        addEventListener('pointermove', move); addEventListener('pointerup', up);
    }, true);

    // Scroll the playing song of a queue to the top of its panel (instead of the list's start or end).
    window.pmShowCurrent = () => requestAnimationFrame(() => {
        for (const el of document.querySelectorAll('.drag-wrap.current')) {
            const sc = el.closest('.q-scroll');
            if (!sc) continue;
            // One played song stays in sight above it.
            const off = el.getBoundingClientRect().top - sc.getBoundingClientRect().top;
            sc.scrollTop = Math.max(0, sc.scrollTop + off - el.offsetHeight - 6);
        }
    });
})();

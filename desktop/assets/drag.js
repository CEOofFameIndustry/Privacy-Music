// Moving the rows of a list. The whole row is taken: it follows the pointer as a plate above everything, and the others make
// room for it. A list that can be reordered has data-reorder; its rows have data-i (their place) and data-key. Where a row
// was let go is told to the app once, through the list's .move-sink. Only transforms move, so nothing is laid out meanwhile.
(() => {
    const calm = matchMedia('(prefers-reduced-motion: reduce)');
    const ms = t => calm.matches ? 0 : t * (window.pmPace ?? 1);
    // A press becomes a drag after this many pixels; nearer than EDGE to the end of the list's window the list scrolls.
    const START = 5, EDGE = 76;
    const app = () => document.querySelector('.app');
    const num = el => el.dataset?.i === undefined ? -1 : +el.dataset.i;
    let d = null;

    addEventListener('pointerdown', e => {
        if (d || e.button || !e.isPrimary) return;
        const row = e.target.closest?.('[data-reorder] > [data-i]');
        // Taken anywhere, also by a name or a button on it: without moving, the press stays a press.
        if (!row || e.target.closest('input, select, textarea')) return;
        const x = e.clientX, y = e.clientY;
        // The press that takes a row is not the start of a selection through half the page.
        const no = ev => ev.preventDefault();
        for (const t of ['selectstart', 'dragstart']) addEventListener(t, no, true);
        const move = ev => {
            if (d) { d.x = ev.clientX; d.y = ev.clientY; }
            else if (Math.hypot(ev.clientX - x, ev.clientY - y) >= START && row.isConnected) take(row, x, y, ev);
        };
        const end = ev => {
            for (const t of ['pointermove', 'pointerup', 'pointercancel', 'blur']) removeEventListener(t, t === 'pointermove' ? move : end, true);
            for (const t of ['selectstart', 'dragstart']) removeEventListener(t, no, true);
            if (!d) return;
            // The release is not a click on what happens to lie there.
            const stop = c => { c.stopPropagation(); c.preventDefault(); };
            addEventListener('click', stop, {capture: true, once: true});
            setTimeout(() => removeEventListener('click', stop, true), 60);
            if (!d.landing) land(ev.type === 'pointerup' ? d.to : d.from);
        };
        addEventListener('pointermove', move, true);
        for (const t of ['pointerup', 'pointercancel', 'blur']) addEventListener(t, end, true);
    }, true);
    addEventListener('keydown', e => { if (d && !d.landing && e.key === 'Escape') { e.stopPropagation(); land(d.from); } }, true);

    function take(row, x, y, ev) {
        const list = row.parentElement, r = row.getBoundingClientRect(), from = num(row);
        const next = [row.nextElementSibling, row.previousElementSibling].find(n => n && num(n) >= 0);
        const h = next ? Math.abs(next.getBoundingClientRect().top - r.top) : r.height;
        const scroller = list.closest('.q-scroll, .sp-body, .full-body, .dialog-list, .content');
        const plate = row.cloneNode(true);
        for (const el of [plate, ...plate.querySelectorAll('[data-dioxus-id]')]) el.removeAttribute('data-dioxus-id');
        plate.classList.add('plate');
        plate.style.width = r.width + 'px'; plate.style.height = r.height + 'px';
        // It lies over the whole window: the pointer keeps its shape, and no row lights up under it.
        const cover = document.createElement('div');
        cover.className = 'drag-cover' + (row.closest('.list-grid, .sp-body, .full-body') ? ' tight' : '') + (list.classList.contains('compact') ? ' compact' : '');
        cover.appendChild(plate);
        cover.addEventListener('wheel', w => { scroller.scrollTop += w.deltaY; }, {passive: true});
        d = {list, row, key: row.dataset.key, from, to: from, h, n: +list.dataset.rows || list.querySelectorAll(':scope > [data-i]').length, plate, cover, scroller, box: scroller.getBoundingClientRect(),
            base: r.top - from * h, scrolled: scroller.scrollTop, left: r.left, height: r.height, gx: x - r.left, gy: y - r.top, x: ev.clientX, y: ev.clientY, px: ev.clientX, lean: 0, last: performance.now()};
        place();
        getSelection()?.removeAllRanges();
        app().appendChild(cover);
        row.style.visibility = 'hidden';
        plate.animate([{scale: '1'}, {scale: '1.035'}], {duration: ms(220), easing: 'cubic-bezier(.3,1.5,.5,1)', fill: 'forwards'});
        // Rows that are drawn anew while the list scrolls find their place too.
        d.watch = new MutationObserver(changed);
        d.watch.observe(list, {childList: true, subtree: true, attributes: true, attributeFilter: ['data-i']});
        requestAnimationFrame(frame);
    }
    const top0 = g => g.base - (g.scroller.scrollTop - g.scrolled);   // where the first row lies in the window
    function place() { d.plate.style.transform = `translate(${(d.x - d.gx).toFixed(1)}px, ${(d.y - d.gy).toFixed(1)}px) rotate(${d.lean.toFixed(2)}deg)`; }
    function frame(now) {
        if (!d || d.landing) return;
        const dt = Math.min(40, Math.max(1, now - d.last)); d.last = now;
        const over = d.y < d.box.top + EDGE ? d.y - d.box.top - EDGE : d.y > d.box.bottom - EDGE ? d.y - d.box.bottom + EDGE : 0;
        if (over) { const k = Math.min(1.5, Math.abs(over) / EDGE); d.scroller.scrollTop += Math.sign(over) * k * k * dt * 1.3; }
        // It leans a little with the hand.
        const v = (d.x - d.px) / dt * 7; d.px = d.x;
        d.lean += (Math.max(-3.5, Math.min(3.5, v)) - d.lean) * Math.min(1, dt / 90);
        place();
        const to = Math.max(0, Math.min(d.n - 1, Math.floor((d.y - d.gy + d.height / 2 - top0(d)) / d.h)));
        if (to !== d.to) { d.to = to; room(d, true); }
        requestAnimationFrame(frame);
    }
    /** Every drawn row stands where it will be once the plate is let go. */
    function room(g, glide) {
        for (const el of g.list.children) {
            const i = num(el); if (i < 0) continue;
            if (i === g.from) { if (el.style.visibility !== 'hidden') el.style.visibility = 'hidden'; continue; }
            const off = i > g.from && i <= g.to ? -g.h : i < g.from && i >= g.to ? g.h : 0;
            if ((el.pmOff || 0) === off) continue;
            el.pmOff = off;
            el.style.transition = glide ? `transform ${ms(280)}ms cubic-bezier(.2,.9,.25,1)` : 'none';
            el.style.transform = off ? `translateY(${off}px)` : '';
        }
    }
    function free(g, glide) {
        for (const el of g.list.children) if (el.pmOff) { el.pmOff = 0; el.style.transition = glide ? `transform ${ms(280)}ms cubic-bezier(.2,.9,.25,1)` : 'none'; el.style.transform = ''; }
    }
    function changed() {
        const g = d; if (!g) return;
        const mine = [...g.list.children].find(el => el.dataset?.key === g.key), at = mine ? num(mine) : -1;
        // The app has put the row in its new place: the others already stand where they now belong.
        if (g.sent && at === g.to) { g.sent = false; g.moved = true; free(g, false); if (g.landed) finish(g); else mine.style.visibility = 'hidden'; return; }
        // The list changed under the hand (a song ended, the queue was replaced): nothing to move any more.
        if (!g.landing && mine && at !== g.from) return land(g.from, true);
        if (!g.moved) room(g, false);
    }
    function land(to, broken) {
        const g = d; g.landing = true; g.to = to;
        if (broken) free(g, true); else room(g, true);
        if (to !== g.from) {
            const sink = g.list.querySelector(':scope > .move-sink');
            g.sent = !!sink; g.list.dataset.dropping = '1';
            if (sink) { sink.value = g.from + ',' + to; sink.dispatchEvent(new Event('input', {bubbles: true})); }
        }
        const goal = `translate(${g.left}px, ${(top0(g) + to * g.h).toFixed(1)}px) rotate(0deg)`;
        g.plate.animate([{scale: '1.035'}, {scale: '1'}], {duration: ms(240), easing: 'ease-out', fill: 'forwards'});
        const a = g.plate.animate([{transform: g.plate.style.transform}, {transform: goal}], {duration: Math.max(1, ms(260)), easing: 'cubic-bezier(.2,1,.3,1)', fill: 'forwards'});
        const landed = () => { if (g.landed) return; g.landed = true; if (!g.sent) finish(g); else setTimeout(() => finish(g), 700); };
        a.onfinish = landed; setTimeout(landed, ms(260) + 120);
    }
    function finish(g) {
        if (g.over) return; g.over = true;
        g.watch.disconnect();
        free(g, false);
        for (const el of g.list.children) if (el.style?.visibility) el.style.visibility = '';
        g.row.style.visibility = '';
        g.cover.remove();
        setTimeout(() => delete g.list.dataset.dropping, 80);
        if (d === g) d = null;
    }
})();

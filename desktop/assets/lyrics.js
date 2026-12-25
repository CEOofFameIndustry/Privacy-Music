// The audio thread supplies clock samples. All drawing and scrolling share the web view's frame clock.
(() => {
    let root, version, scroller, lines = [], active = -1, points = [], words = [];
    let base = 0, sampledAt = 0, playing = false, lastSample = null;
    let frameId = 0, glide, manualUntil = 0, centerPending = false, aimed = -1;
    // Timing (ms). A scroll starts GLIDE before its line so it lands as the line begins (never late).
    // A whole line lights LEAD_LINE early: its fade-in takes a moment, and the eye needs one to catch up — lit
    // exactly on the stamp it reads as late. In karaoke mode the line comes up LEAD_FLOW early and the words
    // fill on time (FILL_LEAD only covers the frame that draws them).
    const GLIDE = 420, LEAD_LINE = 260, LEAD_FLOW = 140, FILL_LEAD = 35;
    // While music plays the lines ride to their places one after another: the view jumps, every line in sight starts where
    // it was seen and glides home, each a little later than the one above it. The sung line goes first and is on time.
    const RIDE = 640, STEP = 34;
    let easing = 'cubic-bezier(.25,1.05,.4,1)', riding = [];
    const calm = matchMedia('(prefers-reduced-motion: reduce)'), still = () => calm.matches || window.pmPace === 0;

    function upperBound(items, time, timestamp) {
        let lo = 0, hi = items.length;
        while (lo < hi) {
            const mid = lo + Math.floor((hi - lo) / 2);
            if (timestamp(items[mid]) <= time) lo = mid + 1;
            else hi = mid;
        }
        return lo;
    }
    const lineTime = line => line.time;
    const pointTime = point => point[0];

    function requestFrame() {
        if (root && !frameId && !document.hidden) frameId = requestAnimationFrame(draw);
    }
    function bind(nextRoot) {
        // A quick close/reopen can reuse the same DOM during the exit transition.
        if (root?.isConnected) {
            for (const line of lines) line.el.classList.remove('active', 'past', 'near');
            clearWords();
        }
        root = nextRoot;
        scroller = root?.closest('.lyr-scroll, .full-body, .sp-body');
        lines = root ? Array.from(root.querySelectorAll('.lyr-line'), el => ({el, time: Number(el.dataset.time)})) : [];
        active = -1;
        words = [];
        points = [];
        manualUntil = 0;
        centerPending = true;
        aimed = -1;
        glide = null;
    }
    window.pmReleaseLyrics = () => requestAnimationFrame(() => {
        if (!root?.isConnected) bind(null);
    });
    window.pmSync = (sample, running, snap) => {
        const nextRoot = document.querySelector('.player-overlay.open .lyrics, .sidepanel .lyrics');
        // The same lines may get other times while they are on the screen: the words were heard in the sound.
        const v = nextRoot?.dataset.v, changed = nextRoot !== root || v !== version;
        if (changed) { version = v; bind(nextRoot); }
        const now = performance.now();
        const predicted = base + (playing ? now - sampledAt : 0);
        const moving = running && (sample !== lastSample || changed);
        base = !snap && !changed && moving && playing && Math.abs(sample - predicted) < 160
            ? predicted + (sample - predicted) * 0.15 : sample;
        sampledAt = now;
        playing = moving;
        lastSample = sample;
        if (snap) centerPending = true;
        requestFrame();
    };

    function userScroll(event) {
        if (!scroller || !scroller.contains(event.target)) return;
        manualUntil = performance.now() + 3500;
        glide = null;
        centerPending = true;
    }
    document.addEventListener('wheel', userScroll, {passive: true});
    document.addEventListener('touchmove', userScroll, {passive: true});
    document.addEventListener('pointerdown', event => {
        if (event.target === scroller) userScroll(event);
    }, {passive: true});
    window.addEventListener('resize', () => { centerPending = true; requestFrame(); });

    /** Scrolls so line `index` sits at 38 % height, arriving after `ms` (an ease-in-out glide). */
    function centerLine(index, now, ms) {
        aimed = index;
        const from = scroller.scrollTop;
        const offset = lines[index].el.getBoundingClientRect().top - scroller.getBoundingClientRect().top;
        const to = Math.max(0, Math.min(scroller.scrollHeight - scroller.clientHeight,
            from + offset - scroller.clientHeight * 0.38));
        glide = null;
        if (still() || Math.abs(to - from) < 2 || ms <= 0) { scroller.scrollTop = to; return; }
        // A long way (a seek) is one plain glide.
        if (Math.abs(to - from) > scroller.clientHeight * 0.7 || !scroller.animate) { glide = {from, to, start: now, ms}; return; }
        ride(index, from, to, ms);
    }
    function ride(index, from, to, ms) {
        const top = scroller.getBoundingClientRect().top, bottom = top + scroller.clientHeight, d = to - from;
        // Where each line is seen now, a ride under way included.
        const seen = [];
        for (let i = Math.max(0, index - 6); i < Math.min(lines.length, index + 14); i++) {
            const r = lines[i].el.getBoundingClientRect();
            if (r.bottom > top - Math.abs(d) - 40 && r.top < bottom + Math.abs(d) + 40) seen.push([i, r.top]);
        }
        for (const a of riding) a.cancel();
        scroller.scrollTop = to;
        easing = getComputedStyle(document.documentElement).getPropertyValue('--glide').trim() || easing;
        // All places first, then all movements: asked in turns, the window would be laid out again for every line.
        const tops = new Map(seen.map(([i]) => [i, lines[i].el.getBoundingClientRect().top]));
        riding = seen.map(([i, y]) => {
            const el = lines[i].el, shift = y - tops.get(i), late = Math.max(0, i - index);
            return el.animate([{translate: `0 ${shift}px`}, {translate: '0 0'}], {duration: Math.max(RIDE, ms), delay: late * STEP, easing, fill: 'backwards'});
        });
    }
    function clearWords() {
        for (const w of words) {
            w.el.classList.remove('sung', 'partial');
            w.el.style.removeProperty('--p');
        }
    }
    function activate(index) {
        if (active >= 0) {
            lines[active].el.classList.remove('active');
            clearWords();
        }
        for (let i = Math.max(0, Math.min(index, active)); i < Math.max(index, active); i++) {
            lines[i].el.classList.toggle('past', i < index);
        }
        lines[active + 1]?.el.classList.remove('near');
        lines[index + 1]?.el.classList.add('near');
        active = index;
        words = [];
        // Before the first line — also when the song has just begun again: back to the top, not left where it ended.
        if (index < 0) { aimed = -1; manualUntil = 0; centerPending = true; return; }
        const el = lines[index].el;
        el.classList.remove('past');
        el.classList.add('active');
        words = Array.from(el.querySelectorAll('.w'), el => ({el, start: +el.dataset.a, end: +el.dataset.b, p: null}));
        points = JSON.parse(el.dataset.points);
        // Going backwards (a seek) or jumping far ahead: recenter now instead of waiting for the early glide.
        if (index < aimed || index > aimed + 1) centerPending = true;
    }
    /** One word's fill, 0–1. Every word of the line is drawn with the same soft-edged gradient, so a word that
     *  completes never swaps its look (no flash) and the edge glides on into the next word. */
    function setWord(w, fraction) {
        const q = fraction <= 0 ? -1 : fraction >= 1 ? 2 : Math.round(fraction * 400) / 400;
        if (w.p === q) return;
        const was = w.p;
        w.p = q;
        w.el.style.setProperty('--p', (q < 0 ? -14 : q > 1 ? 114 : q * 100).toFixed(1) + '%');
        if ((was === 2) !== (q === 2)) w.el.classList.toggle('sung', q === 2);
        if ((was !== null && was >= 0 && was <= 1) !== (q >= 0 && q <= 1)) w.el.classList.toggle('partial', q >= 0 && q <= 1);
    }
    function fill(time) {
        const next = upperBound(points, time, pointTime);
        let chars = 0;
        if (next) {
            const [t, offset] = points[next - 1];
            chars = offset;
            if (next < points.length) {
                const [end, target] = points[next];
                chars += (target - offset) * (time - t) / Math.max(1, end - t);
            }
        }
        for (const w of words) setWord(w, (chars - w.start) / Math.max(0.5, w.end - w.start));
    }
    function draw(now) {
        frameId = 0;
        if (!root?.isConnected) { bind(null); return; }
        if (document.hidden) return;
        const time = base + (playing ? Math.max(0, now - sampledAt) : 0);
        const flow = root.classList.contains('flow');
        const shown = time + (flow ? LEAD_FLOW : LEAD_LINE);
        let index = active;
        if (shown < (lines[index]?.time ?? -Infinity) || shown >= (lines[index + 1]?.time ?? Infinity)) {
            index = upperBound(lines, shown, lineTime) - 1;
        }
        if (index !== active) activate(index);
        if (active >= 0 && flow) fill(time + FILL_LEAD);
        if (now >= manualUntil && lines.length) {
            if (centerPending) {
                // After a seek, a resize or the user's own scrolling: go straight to the current line.
                centerPending = false;
                centerLine(Math.max(0, active), now, playing ? 260 : 0);
            } else if (playing) {
                // Start moving early: aim at the line that will be current when a glide started now ends.
                const next = upperBound(lines, time + GLIDE, lineTime) - 1;
                if (next > aimed && next >= 0) centerLine(next, now, Math.max(180, Math.min(GLIDE, lines[next].time - time)));
            }
        }
        if (glide) {
            const k = Math.min(1, (now - glide.start) / glide.ms);
            const e = k < .5 ? 4 * k * k * k : 1 - (-2 * k + 2) ** 3 / 2; // ease-in-out: no jolt at either end
            scroller.scrollTop = glide.from + (glide.to - glide.from) * e;
            if (k >= 1) glide = null;
        }
        if (playing || glide) requestFrame();
    }
})();

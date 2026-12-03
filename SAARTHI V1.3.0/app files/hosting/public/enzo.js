/*!
 * Enzo — Saarthi's avatar, as a web component.
 *
 *   <script src="enzo.js"></script>
 *   <enzo-avatar mood="happy" size="200" follow-cursor></enzo-avatar>
 *
 * A port of the app's `lib/features/avatar/saarthi_avatar.dart`: the same
 * design geometry, moods, timings and colours. The head is a real 3D box
 * (CSS 3D faces in perspective, shaded as it turns); the screen's face and
 * the sparkles are drawn on canvases. No dependencies.
 *
 * See README.md for the full API.
 */
(() => {
  'use strict';
  if (typeof window === 'undefined' || customElements.get('enzo-avatar')) return;

  // ── Geometry, in the design's own units (the Canva group's coordinates) ──
  const HEAD_W = 672, HEAD_H = 485;
  // Room around the head for hops, sparkles and "z"s.
  const PAD_X = 40, PAD_TOP = 90, PAD_BOTTOM = 20;
  const BOX_W = HEAD_W + 2 * PAD_X, BOX_H = HEAD_H + PAD_TOP + PAD_BOTTOM;

  const R = (l, t, r, b) => ({ l, t, r, b, w: r - l, h: b - t, cx: (l + r) / 2, cy: (t + b) / 2 });
  const HEAD = R(36.59, 34.52, 635.41, 450.27);
  const FRAME_L = R(0.90, 34.52, 36.59, 450.32);
  const FRAME_R = R(635.41, 34.52, 671.10, 450.32);
  const FRAME_T = R(36.56, 0.42, 635.37, 34.54);
  const FRAME_B = R(36.56, 450.29, 635.37, 484.41);
  const SCREEN = R(82.32, 93.60, 579.51, 319.68);
  const EYE_L = R(153.54, 138.48, 216.11, 274.61);
  const EYE_R = R(445.55, 138.48, 508.12, 274.61);
  const EYE_W = 62.57, EYE_H = 136.13, EYE_CY = EYE_L.cy;

  /** 1 / viewing distance: from far enough that a turned box's side shows. */
  const PERSPECTIVE = 2400;
  /** How deep the head is, front to back: a slim box. */
  const DEPTH = 130;
  /** How far the screen sits behind the front face. */
  const RECESS = 18;
  /** Canvas margin around the screen, for the power-on line's glow. */
  const SCREEN_PAD = 24;
  /** Canvas margin around the box, for sparkles that fly past its edges. */
  const EXTRA_PAD = 60;

  const MOODS = [
    'idle', 'listening', 'thinking', 'talking', 'happy', 'joy', 'celebrate',
    'serious', 'surprised', 'sad', 'love', 'curious', 'concerned', 'sleepy',
    'starry', 'cheerful', 'wink', 'laughing', 'shy', 'content', 'dreamy',
  ];
  const EMOTES = ['check', 'exclaim', 'question', 'heart', 'sleep'];
  const POKES = ['wink', 'laughing', 'shy', 'cheerful', 'starry'];
  const BUSY = new Set(['listening', 'thinking', 'talking']);

  const DEFAULT_STYLE = {
    head: '#FF8032',
    frame: '#FEFEFE',
    screen: '#000000',
    eyes: '#5CE1E6',
    blush: '#FF7AA8',
  };

  // ── Pixel pictures ("X" = lit) ──
  const PX = {
    check: ['........XX', '.......XX.', 'XX....XX..', '.XX..XX...', '..XXXX....', '...XX.....'],
    exclaim: ['XX', 'XX', 'XX', 'XX', 'XX', '..', 'XX'],
    question: ['.XXXX.', 'XX..XX', '....XX', '...XX.', '..XX..', '......', '..XX..'],
    heart: ['.XX.XX.', 'XXXXXXX', 'XXXXXXX', '.XXXXX.', '..XXX..', '...X...'],
    sleep: ['XXXXX', '...X.', '..X..', '.X...', 'XXXXX'],
    star: [
      '......X......', '......X......', '......X......', '.....XXX.....',
      '....XXXXX....', '...XXXXXXX...', 'XXXXXXXXXXXXX', '...XXXXXXX...',
      '....XXXXX....', '.....XXX.....', '......X......', '......X......',
      '......X......',
    ],
    chevron: ['.....X.....', '....XXX....', '...XXXXX...', '..XXX.XXX..', '.XXX...XXX.', 'XXX.....XXX'],
    shutLeft: ['XXX.....', '.XXXX...', '...XXXX.', '.....XXX', '...XXXX.', '.XXXX...', 'XXX.....'],
    shutRight: ['.....XXX', '...XXXX.', '.XXXX...', 'XXX.....', '.XXXX...', '...XXXX.', '.....XXX'],
    arc: ['....XXXXX....', '..XXXXXXXXX..', '.XXXX...XXXX.', 'XXX.......XXX', 'XX.........XX'],
    arcDown: ['XX.........XX', 'XXX.......XXX', '.XXXX...XXXX.', '..XXXXXXXXX..', '....XXXXX....'],
    bubble: ['.XX.', 'X..X', 'X..X', '.XX.'],
  };

  // ── Easing: Flutter's curves, as cubic béziers ──
  const cubic = (a, b, c, d) => {
    const ev = (p1, p2, m) => 3 * p1 * (1 - m) * (1 - m) * m + 3 * p2 * (1 - m) * m * m + m * m * m;
    return (t) => {
      if (t <= 0) return 0;
      if (t >= 1) return 1;
      let lo = 0, hi = 1;
      for (let i = 0; i < 40; i++) {
        const mid = (lo + hi) / 2;
        const est = ev(a, c, mid);
        if (Math.abs(t - est) < 0.0005) return ev(b, d, mid);
        if (est < t) lo = mid; else hi = mid;
      }
      return ev(b, d, (lo + hi) / 2);
    };
  };
  const ease = {
    out: cubic(0, 0, 0.58, 1),
    inOut: cubic(0.42, 0, 0.58, 1),
    inOutCubic: cubic(0.645, 0.045, 0.355, 1),
    outCubic: cubic(0.215, 0.61, 0.355, 1),
    outBack: cubic(0.175, 0.885, 0.32, 1.275),
  };

  const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
  const lerp = (a, b, t) => a + (b - a) * t;

  // ── Colours as [r, g, b, a] ──
  const parseColor = (s, fallback) => {
    const m = /^#?([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$/i.exec(String(s || '').trim());
    if (!m) return parseColor(fallback);
    let h = m[1];
    if (h.length === 3) h = h.split('').map((c) => c + c).join('');
    const n = (i) => parseInt(h.slice(i, i + 2), 16);
    return [n(0), n(2), n(4), h.length === 8 ? n(6) / 255 : 1];
  };
  const mix = (a, b, t) => [lerp(a[0], b[0], t), lerp(a[1], b[1], t), lerp(a[2], b[2], t), lerp(a[3], b[3], t)];
  const alpha = (c, a) => [c[0], c[1], c[2], a];
  const css = (c) => `rgba(${Math.round(c[0])},${Math.round(c[1])},${Math.round(c[2])},${+c[3].toFixed(3)})`;
  const BLACK = [0, 0, 0, 1];
  const NIGHT = [0x0a, 0x18, 0x30, 1];
  const INK = [0x1b, 0x23, 0x33, 1];

  // A small seeded generator, for the glitch's static (the same within a step).
  const seeded = (seed) => () => {
    seed |= 0; seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };

  /** How lit a face with outward normal (nx, ny, nz) is once turned. */
  const lit = (nx, ny, nz, yaw, pitch) => {
    const cp = Math.cos(pitch), sp = Math.sin(pitch);
    const cy = Math.cos(yaw), sy = Math.sin(yaw);
    const y1 = ny * cp - nz * sp;
    const z1 = ny * sp + nz * cp;
    const x2 = nx * cy + z1 * sy;
    const z2 = -nx * sy + z1 * cy;
    return Math.max(0, x2 * -0.45 + y1 * -0.7 + z2 * -0.55);
  };
  const shade = (c, l) => mix(mix(c, INK, 0.62), c, clamp(0.28 + 0.8 * l, 0, 1));

  /** A hop that settles: [height] at the top, [repeats] times. */
  const bounce = (since, height, period = 0.42, repeats = 1) => {
    if (since < 0 || since > period * repeats) return 0;
    const k = (since % period) / period;
    const decay = 1 - (since / (period * repeats)) * 0.5;
    return Math.sin(Math.PI * k) * height * decay;
  };
  /** 1 at the start, easing to 0 by [over] seconds. */
  const fade = (since, over) => clamp(1 - since / over, 0, 1);

  const wiggleFor = (m, since) => {
    switch (m) {
      case 'happy': return Math.sin(since * 6) * 0.3 * fade(since, 1.2);
      case 'joy': return Math.sin(since * 8) * 0.32 * fade(since, 1.4);
      case 'celebrate': return Math.sin(since * 8) * 0.45 * fade(since, 1.8);
      case 'surprised': return Math.sin(since * 30) * 0.06 * fade(since, 0.3);
      case 'listening': return 0.12;
      case 'cheerful': return Math.sin(since * 6) * 0.26 * fade(since, 1.2);
      case 'starry': return Math.sin(since * 7) * 0.2 * fade(since, 1.0);
      case 'laughing': return Math.sin(since * 20) * 0.05;
      default: return 0;
    }
  };
  const rollFor = (m, t) => {
    switch (m) {
      case 'wink': return -0.09;
      case 'shy': return 0.07 + Math.sin(t * 1.4) * 0.02;
      case 'dreamy': return Math.sin(t * 0.9) * 0.05;
      case 'content': return Math.sin(t * 1.5) * 0.03;
      case 'laughing': return Math.sin(t * 13) * 0.02;
      default: return 0;
    }
  };

  const STYLE = `
    :host { display: inline-block; position: relative; width: 200px;
      aspect-ratio: ${BOX_W} / ${BOX_H}; vertical-align: middle;
      -webkit-tap-highlight-color: transparent; user-select: none; }
    :host([hidden]) { display: none; }
    :host(:not([no-poke])) { cursor: pointer; }
    .world { position: absolute; left: 0; top: 0; width: ${BOX_W}px; height: ${BOX_H}px;
      transform-origin: 0 0; pointer-events: none; }
    .origin { position: absolute; left: ${PAD_X}px; top: ${PAD_TOP}px;
      width: ${HEAD_W}px; height: ${HEAD_H}px; }
    .bob { position: absolute; inset: 0; transform-origin: ${HEAD_W / 2}px ${HEAD_H}px;
      perspective: ${PERSPECTIVE}px; perspective-origin: ${HEAD.cx}px ${HEAD.cy}px; }
    .shadow { position: absolute; left: 20px; top: 40px; width: ${HEAD_W - 40}px;
      height: ${HEAD_H + 14 - 40}px; background: rgba(0,0,0,0.18); filter: blur(22px); }
    .head { position: absolute; inset: 0; transform-style: preserve-3d;
      transform-origin: ${HEAD.cx}px ${HEAD.cy}px; }
    .head > * { position: absolute; box-sizing: border-box; transform-origin: 0 0; }
    canvas { display: block; }
    .extras { position: absolute; left: ${-EXTRA_PAD}px; top: ${-EXTRA_PAD}px;
      width: ${BOX_W + 2 * EXTRA_PAD}px; height: ${BOX_H + 2 * EXTRA_PAD}px; }
  `;

  class EnzoAvatar extends HTMLElement {
    static get observedAttributes() {
      return ['mood', 'size', 'still', 'follow-cursor', 'label',
        'head-color', 'frame-color', 'screen-color', 'eye-color', 'blush-color'];
    }

    /** Every mood, in the app's order. */
    static get moods() { return MOODS.slice(); }
    /** Every screen emote. */
    static get emotes() { return EMOTES.slice(); }

    constructor() {
      super();
      this._root = this.attachShadow({ mode: 'open' });
      this._build();

      // What the page asked for.
      this._mood = 'idle';
      this._reaction = 0;
      this._base = null;
      this._pokeCount = 0;
      this._gaze = null;
      this._cursorGaze = null;
      this._progress = null;
      this._level = null;

      // What is showing, and since when (seconds on the avatar's clock).
      this._shown = 'idle';
      this._previous = 'idle';
      this._changedAt = 0;
      this._blinkAt = -1;
      this._nextBlink = 2.5;
      this._lookTarget = [0, 0];
      this._randomLook = [0, 0];
      this._eyesFrom = [0, 0];
      this._headFrom = [0, 0];
      this._lookAt = 0;
      this._nextLook = 1.5;
      this._emote = null;
      this._emoteHold = 0;
      this._emoteAt = -1e9;
      this._gesture = null;
      this._gestureAt = -1e9;
      this._powerAt = -1e9;
      this._glitchAt = -1e9;
      this._glitchSeq = 0;

      this._t0 = performance.now();
      this._t = 0;
      this._raf = 0;
      this._visible = true;
      this._k = 200 / BOX_W;
      this._px = this._epx = this._k;
      this._colors = {};
      this._applyColors();

      this._onFrame = this._onFrame.bind(this);
      this._onPointer = this._onPointer.bind(this);
      this._onPointerOut = this._onPointerOut.bind(this);
      this._onClick = () => { if (!this.hasAttribute('no-poke')) this.poke(); };
      this._onVisibility = () => this._sync();
      this._reduce = window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null;
      this._onReduce = () => this._sync();
    }

    // ── Public API ──────────────────────────────────────────────────────

    get mood() { return this._mood; }
    /** Shows a mood until told otherwise. Cancels a pending react(). */
    set mood(m) {
      this._reaction++;
      this._base = null;
      this._setMood(m);
    }

    /** Shows [mood] for [holdMs], then returns to the mood from before. */
    react(mood, holdMs = 1800) {
      const before = this._base ?? this._mood;
      this._base = before;
      const id = ++this._reaction;
      this._setMood(mood);
      return new Promise((resolve) => {
        setTimeout(() => {
          if (id === this._reaction) {
            this._base = null;
            this._setMood(before);
          }
          resolve();
        }, holdMs);
      });
    }

    /** A tap: a playful look, a different one each time. Ignored while busy. */
    poke() {
      if (BUSY.has(this._mood)) return;
      this.react(POKES[this._pokeCount++ % POKES.length], 1600);
      this.dispatchEvent(new CustomEvent('enzo-poke', { bubbles: true, composed: true }));
    }

    /** Two quick nods: yes, got it. */
    nod() { this._doGesture('nod'); }
    /** A short shake: no, or that didn't work. */
    shake() { this._doGesture('shake'); }

    /** Shows a pixel picture on the screen for [holdMs]: check, exclaim, question, heart or sleep. */
    emote(name, holdMs = 1500) {
      if (!EMOTES.includes(name)) return;
      this._emote = name;
      this._emoteHold = holdMs / 1000;
      this._emoteAt = this._now();
      this._redrawIfStill();
    }

    /** An old TV switching on: a line of light that opens into the picture. */
    powerOn() { this._powerAt = this._now(); }
    /** A brief burst of static and a jittering picture, for an error. */
    glitch() { this._glitchAt = this._now(); this._glitchSeq++; }

    /** Where to look, each axis -1…1: {x, y} or [x, y]. Null lets Enzo look around. */
    get gaze() { return this._gaze ? { x: this._gaze[0], y: this._gaze[1] } : null; }
    set gaze(g) {
      if (g == null) this._gaze = null;
      else {
        const x = Array.isArray(g) ? g[0] : g.x, y = Array.isArray(g) ? g[1] : g.y;
        this._gaze = [clamp(+x || 0, -1, 1), clamp(+y || 0, -1, 1)];
      }
      this._redrawIfStill();
    }

    /** A pixel progress bar on the screen: 0–1, negative for "working on it", null hides it. */
    get progress() { return this._progress; }
    set progress(p) { this._progress = p == null ? null : +p; this._redrawIfStill(); }

    /** 0–1 voice level while listening or talking; null animates one on its own. */
    get level() { return this._level; }
    set level(v) { this._level = v == null ? null : clamp(+v, 0, 1); }

    // ── Element lifecycle ───────────────────────────────────────────────

    connectedCallback() {
      if (!this.hasAttribute('role')) this.setAttribute('role', 'img');
      this._applyLabel();
      this.addEventListener('click', this._onClick);
      document.addEventListener('visibilitychange', this._onVisibility);
      this._reduce?.addEventListener?.('change', this._onReduce);
      this._resize = new ResizeObserver(() => this._layout());
      this._resize.observe(this);
      if ('IntersectionObserver' in window) {
        this._io = new IntersectionObserver((entries) => {
          this._visible = entries.some((e) => e.isIntersecting);
          this._sync();
        });
        this._io.observe(this);
      }
      this._syncCursor();
      this._layout();
      this._sync();
    }

    disconnectedCallback() {
      this.removeEventListener('click', this._onClick);
      document.removeEventListener('visibilitychange', this._onVisibility);
      this._reduce?.removeEventListener?.('change', this._onReduce);
      this._resize?.disconnect();
      this._io?.disconnect();
      this._listenCursor(false);
      cancelAnimationFrame(this._raf);
      this._raf = 0;
    }

    attributeChangedCallback(name, _old, value) {
      switch (name) {
        case 'mood': this.mood = value || 'idle'; break;
        case 'size':
          if (value != null && value !== '' && !isNaN(+value)) this.style.width = `${+value}px`;
          break;
        case 'still': this._sync(); break;
        case 'follow-cursor': this._syncCursor(); break;
        case 'label': this._applyLabel(); break;
        default: this._applyColors(); this._redrawIfStill();
      }
    }

    // ── Internals ───────────────────────────────────────────────────────

    _build() {
      const el = (tag, cls, parent) => {
        const e = document.createElement(tag);
        if (cls) e.className = cls;
        parent.appendChild(e);
        return e;
      };
      const style = el('style', '', this._root);
      style.textContent = STYLE;
      this._world = el('div', 'world', this._root);
      const origin = el('div', 'origin', this._world);
      this._bob = el('div', 'bob', origin);
      this._shadowEl = el('div', 'shadow', this._bob);
      this._head = el('div', 'head', this._bob);

      const place = (e, l, t, w, h, transform) => {
        Object.assign(e.style, { left: `${l}px`, top: `${t}px`, width: `${w}px`, height: `${h}px` });
        if (transform) e.style.transform = transform;
        return e;
      };
      this._faces = [];
      // A face standing at x, running back from the front, facing left (-1) or right (1).
      const side = (x, top, bottom, n, kind, depth = DEPTH) => {
        const e = place(el('div', '', this._head), x, top, depth, bottom - top, 'rotateY(90deg)');
        this._faces.push({ e, side: true, n, kind, last: '' });
      };
      // A face lying at y, running back from the front, facing up (-1) or down (1).
      const cap = (y, left, right, n, kind, depth = DEPTH) => {
        const e = place(el('div', '', this._head), left, y, right - left, depth, 'rotateX(-90deg)');
        this._faces.push({ e, side: false, n, kind, last: '' });
      };

      // The shell. The frame's corners are notched, so each has two small faces.
      const l = FRAME_L, r = FRAME_R, t = FRAME_T, b = FRAME_B;
      side(t.l, t.t, l.t, -1, 'frame');
      cap(l.t, l.l, t.l, -1, 'frame');
      side(t.r, t.t, r.t, 1, 'frame');
      cap(r.t, t.r, r.r, -1, 'frame');
      side(b.l, l.b, b.b, -1, 'frame');
      cap(l.b, l.l, b.l, 1, 'frame');
      side(b.r, r.b, b.b, 1, 'frame');
      cap(r.b, b.r, r.r, 1, 'frame');
      side(l.l, l.t, l.b, -1, 'frame');
      side(r.r, r.t, r.b, 1, 'frame');
      cap(t.t, t.l, t.r, -1, 'frame');
      cap(b.b, b.l, b.r, 1, 'frame');

      // The screen, recessed behind the front face.
      this._screen = el('canvas', '', this._head);
      place(this._screen, SCREEN.l - SCREEN_PAD, SCREEN.t - SCREEN_PAD,
        SCREEN.w + 2 * SCREEN_PAD, SCREEN.h + 2 * SCREEN_PAD, `translateZ(${-RECESS}px)`);
      this._sctx = this._screen.getContext('2d');

      // The screen's well: short walls from the front back to the screen.
      const sc = SCREEN;
      cap(sc.t, sc.l, sc.r, 1, 'well', RECESS);
      cap(sc.b, sc.l, sc.r, -1, 'well', RECESS);
      side(sc.l, sc.t, sc.b, 1, 'well', RECESS);
      side(sc.r, sc.t, sc.b, -1, 'well', RECESS);

      // The front: orange around the screen's opening (one bordered box, so
      // no seams), then the white frame.
      this._front = place(el('div', '', this._head), HEAD.l, HEAD.t, HEAD.w, HEAD.h);
      Object.assign(this._front.style, {
        borderStyle: 'solid',
        borderTopWidth: `${SCREEN.t - HEAD.t}px`,
        borderRightWidth: `${HEAD.r - SCREEN.r}px`,
        borderBottomWidth: `${HEAD.b - SCREEN.b}px`,
        borderLeftWidth: `${SCREEN.l - HEAD.l}px`,
      });
      this._frameEls = [FRAME_L, FRAME_R, FRAME_T, FRAME_B].map((f) =>
        place(el('div', '', this._head), f.l, f.t, f.w, f.h));

      this._extras = el('canvas', 'extras', this._world);
      this._ectx = this._extras.getContext('2d');
    }

    _applyLabel() {
      this.setAttribute('aria-label', this.getAttribute('label') ?? 'Enzo');
    }

    _applyColors() {
      const a = (name, key) => parseColor(this.getAttribute(name), DEFAULT_STYLE[key]);
      this._colors = {
        head: a('head-color', 'head'),
        frame: a('frame-color', 'frame'),
        screen: a('screen-color', 'screen'),
        eyes: a('eye-color', 'eyes'),
        blush: a('blush-color', 'blush'),
      };
      if (!this._front) return;
      this._front.style.borderColor = css(this._colors.head);
      for (const f of this._frameEls) f.style.background = css(this._colors.frame);
      for (const f of this._faces) f.last = '';
    }

    _layout() {
      const w = this.clientWidth || 200;
      this._k = w / BOX_W;
      this._world.style.transform = `scale(${this._k})`;
      const dpr = Math.min(window.devicePixelRatio || 1, 3);
      // Canvases at the size they show, a little larger for the perspective.
      const px = this._k * dpr * 1.15;
      this._px = px;
      this._epx = this._k * dpr;
      const sw = SCREEN.w + 2 * SCREEN_PAD, sh = SCREEN.h + 2 * SCREEN_PAD;
      this._screen.width = Math.max(1, Math.round(sw * px));
      this._screen.height = Math.max(1, Math.round(sh * px));
      this._extras.width = Math.max(1, Math.round((BOX_W + 2 * EXTRA_PAD) * this._epx));
      this._extras.height = Math.max(1, Math.round((BOX_H + 2 * EXTRA_PAD) * this._epx));
      this._paint();
    }

    get _still() {
      return this.hasAttribute('still') || !!this._reduce?.matches;
    }

    /** Runs the clock only while it is worth it: shown, on screen, not still. */
    _sync() {
      const run = this.isConnected && this._visible && !document.hidden && !this._still;
      if (run && !this._raf) this._raf = requestAnimationFrame(this._onFrame);
      if (!run && this._raf) { cancelAnimationFrame(this._raf); this._raf = 0; }
      if (!run) this._paint();
    }

    _redrawIfStill() { if (!this._raf) this._paint(); }

    _now() { return (performance.now() - this._t0) / 1000; }

    _setMood(m) {
      const mood = MOODS.includes(m) ? m : 'idle';
      if (mood === this._mood) return;
      this._mood = mood;
      if (this._mood !== this._shown) this._show(this._mood, this._now());
      this._redrawIfStill();
    }

    _show(m, t) {
      this._previous = this._still ? m : this._shown;
      this._shown = m;
      this._changedAt = t;
    }

    _doGesture(g) {
      this._gesture = g;
      this._gestureAt = this._now();
    }

    // Following the pointer around the page.
    _syncCursor() {
      this._listenCursor(this.hasAttribute('follow-cursor'));
      if (!this.hasAttribute('follow-cursor')) this._cursorGaze = null;
    }
    _listenCursor(on) {
      if (on === !!this._cursorOn) return;
      this._cursorOn = on;
      const fn = on ? 'addEventListener' : 'removeEventListener';
      window[fn]('pointermove', this._onPointer, { passive: true });
      document.documentElement[fn]('pointerleave', this._onPointerOut);
      window[fn]('blur', this._onPointerOut);
    }
    _onPointer(e) {
      if (e.pointerType === 'touch') return;
      const r = this.getBoundingClientRect();
      const cx = r.left + r.width / 2, cy = r.top + r.height / 2;
      this._cursorGaze = [
        clamp((e.clientX - cx) / (window.innerWidth * 0.45), -1, 1),
        clamp((e.clientY - cy) / (window.innerHeight * 0.45), -1, 1),
      ];
      this._redrawIfStill();
    }
    _onPointerOut() { this._cursorGaze = null; }

    _onFrame() {
      this._raf = 0;
      const t = this._now();
      if (t >= this._nextBlink) {
        this._blinkAt = t;
        this._nextBlink = t + 2.4 + Math.random() * 3.6;
      }
      if (t >= this._nextLook) this._pickRandomLook(t);
      this._daydream(t);
      const want = this._desiredLook();
      if (want[0] !== this._lookTarget[0] || want[1] !== this._lookTarget[1]) this._retarget(want, t);
      this._t = t;
      this._paint();
      this._sync();
    }

    _pickRandomLook(t) {
      // Back to centre now and then; otherwise somewhere to one side, never
      // so close to the last look that the move is a twitch.
      const last = this._randomLook;
      if (Math.random() < 0.25 && (last[0] !== 0 || last[1] !== 0)) {
        this._randomLook = [0, 0];
      } else {
        const side = last[0] > 0 ? -1
          : last[0] < 0 ? (Math.random() < 0.7 ? 1 : -1)
            : (Math.random() < 0.5 ? 1 : -1);
        this._randomLook = [side * (0.35 + 0.65 * Math.random()), (Math.random() * 2 - 1) * 0.55];
      }
      this._nextLook = t + (this._shown === 'talking'
        ? 0.7 + Math.random() * 1.1
        : 1.6 + Math.random() * 3.4);
    }

    /** Left idle long enough, Enzo daydreams for a few seconds. */
    _daydream(t) {
      if (this._mood !== 'idle') return;
      const since = t - this._changedAt;
      if (this._shown === 'idle' && since > 45) this._show('dreamy', t);
      else if (this._shown === 'dreamy' && since > 8) this._show('idle', t);
    }

    _desiredLook() {
      const asked = this._gaze ?? this._cursorGaze;
      if (asked) return asked;
      switch (this._shown) {
        case 'dreamy': return [0.3, -0.55];
        case 'shy': return [-0.5, 0.45];
        case 'wink': case 'starry': case 'laughing': case 'serious': return [0, 0];
        case 'thinking': return [0.55, -0.8];
        case 'sad': return [-0.15, 0.65];
        case 'sleepy': return [0, 0.7];
        case 'surprised': return [0, -0.15];
        case 'listening': return [this._randomLook[0] * 0.3, -0.1];
        default: return this._randomLook;
      }
    }

    _retarget(to, t) {
      this._eyesFrom = this._eyesLook(t);
      this._headFrom = this._headLook(t);
      this._lookTarget = to.slice();
      this._lookAt = t;
    }

    /** The eyes: a quick dart to the target. */
    _eyesLook(t) {
      const k = ease.out(clamp((t - this._lookAt) / 0.18, 0, 1));
      return [lerp(this._eyesFrom[0], this._lookTarget[0], k), lerp(this._eyesFrom[1], this._lookTarget[1], k)];
    }

    /** The head: the same target, a beat after the eyes and smoother. */
    _headLook(t) {
      const k = ease.inOutCubic(clamp((t - this._lookAt - 0.08) / 0.7, 0, 1));
      return [lerp(this._headFrom[0], this._lookTarget[0], k), lerp(this._headFrom[1], this._lookTarget[1], k)];
    }

    // ── Painting ────────────────────────────────────────────────────────

    _paint() {
      if (!this._sctx) return;
      const still = this._still;
      const t = still ? 0 : this._t;
      const since = still ? 0 : t - this._changedAt;
      const mood = this._shown;

      let dy = 0, yaw = 0, pitch = 0, roll = 0, squash = 1;
      if (!still) {
        dy = Math.sin(t * 2.1) * 6; // bob
        squash = 1 + Math.sin(t * 2.1 + 1.2) * 0.008; // breathe
        switch (mood) {
          case 'happy': dy -= bounce(since, 22); break;
          case 'joy': dy -= bounce(since, 34, 0.36, 2); break;
          case 'celebrate': dy -= bounce(since, 70, 0.55, 3); break;
          case 'surprised': dy -= bounce(since, 26, 0.22); break;
          case 'serious': dy *= 0.3; break;
          case 'sleepy': dy = Math.sin(t * 1.1) * 4 + 8; break;
          case 'starry': dy -= bounce(since, 30, 0.34, 2); break;
          case 'cheerful': dy -= bounce(since, 24); break;
          case 'wink': dy -= bounce(since, 12, 0.3); break;
          case 'laughing': dy -= Math.abs(Math.sin(t * 13)) * 9; break;
          case 'dreamy': dy = Math.sin(t * 1.2) * 7; break;
          case 'content': dy = Math.sin(t * 1.5) * 5; break;
        }
        // Turned toward where it's looking; positive yaw faces left.
        const head = this._headLook(t);
        yaw = -head[0] * 0.4;
        pitch = head[1] * 0.26;
        const k = ease.inOut(clamp(since / 0.35, 0, 1));
        yaw += wiggleFor(this._previous, since) * (1 - k) + wiggleFor(mood, since) * k;
        roll = rollFor(this._previous, t) * (1 - k) + rollFor(mood, t) * k;
        const g = t - this._gestureAt;
        if (g >= 0 && g < 0.75) {
          const env = 1 - g / 0.75;
          if (this._gesture === 'nod') pitch += Math.sin(g / 0.75 * Math.PI * 4) * 0.2 * env;
          if (this._gesture === 'shake') yaw += Math.sin(g / 0.75 * Math.PI * 5) * 0.24 * env;
        }
      }

      this._bob.style.transform = `translateY(${dy.toFixed(2)}px) scale(${(1 / squash).toFixed(4)}, ${squash.toFixed(4)})`;
      this._shadowEl.style.transform = `translateX(${(-yaw * 25).toFixed(2)}px)`;
      // CSS's z points at the viewer, the app's away, so the turns flip sign.
      this._head.style.transform =
        `rotateY(${(-yaw).toFixed(4)}rad) rotateX(${(-pitch).toFixed(4)}rad) rotateZ(${roll.toFixed(4)}rad)`;
      this._shadeFaces(yaw, pitch);
      this._paintScreen(t, since, mood, still);
      this._paintExtras(t, since, mood, still);
    }

    _shadeFaces(yaw, pitch) {
      const frame = this._colors.frame;
      const well = mix(this._colors.head, BLACK, 0.25);
      for (const f of this._faces) {
        const base = f.kind === 'well' ? well : frame;
        const l = f.side ? lit(f.n, 0, 0, yaw, pitch) : lit(0, f.n, 0, yaw, pitch);
        const c = shade(base, l);
        const bg = `linear-gradient(${f.side ? 'to right' : 'to bottom'},${css(c)},${css(mix(c, BLACK, 0.18))})`;
        if (bg !== f.last) { f.e.style.background = bg; f.last = bg; }
      }
    }

    // ── The screen ──

    _paintScreen(t, since, mood, still) {
      const c = this._sctx, px = this._px, C = this._colors;
      c.setTransform(1, 0, 0, 1, 0, 0);
      c.clearRect(0, 0, this._screen.width, this._screen.height);
      c.setTransform(px, 0, 0, px, -(SCREEN.l - SCREEN_PAD) * px, -(SCREEN.t - SCREEN_PAD) * px);
      c.fillStyle = css(mood === 'sleepy' ? mix(C.screen, NIGHT, 0.6) : C.screen);
      c.fillRect(SCREEN.l, SCREEN.t, SCREEN.w, SCREEN.h);

      c.save();
      const clip = this._powerClip(t, still);
      c.beginPath();
      c.rect(clip[0], clip[1], clip[2], clip[3]);
      c.clip();
      this._screenGlow(c, t, mood);
      this._screenContent(c, t, since, mood, still);
      this._progressBar(c, t);
      this._glitchFx(c, t, still);
      c.restore();
      this._powerLine(c, t, still);
    }

    _powerClip(t, still) {
      const full = [SCREEN.l, SCREEN.t, SCREEN.w, SCREEN.h];
      const e = t - this._powerAt;
      if (still || e < 0 || e >= 0.18 + 0.3) return full;
      if (e < 0.18) return [0, 0, 0, 0];
      const k = ease.outCubic((e - 0.18) / 0.3);
      const h = Math.max(4, SCREEN.h * k);
      return [SCREEN.l, SCREEN.cy - h / 2, SCREEN.w, h];
    }

    _powerLine(c, t, still) {
      const e = t - this._powerAt;
      if (still || e < 0 || e >= 0.18 + 0.08) return;
      const k = ease.out(clamp(e / 0.18, 0, 1));
      const out = e > 0.18 ? 1 - (e - 0.18) / 0.08 : 1;
      const w = SCREEN.w * k;
      c.save();
      c.filter = `blur(${10 * this._px}px)`;
      c.fillStyle = css(alpha(this._colors.eyes, 0.35 * out));
      c.fillRect(SCREEN.cx - w / 2 - 10, SCREEN.cy - 4 - 10, w + 20, 28);
      c.restore();
      c.fillStyle = css([255, 255, 255, out]);
      c.fillRect(SCREEN.cx - w / 2, SCREEN.cy - 4, w, 8);
    }

    _screenGlow(c, t, mood) {
      if (mood !== 'listening') return;
      const pulse = 0.5 + 0.5 * Math.sin(t * 5);
      const r = 0.5 * Math.min(SCREEN.w, SCREEN.h);
      const g = c.createRadialGradient(SCREEN.cx, SCREEN.cy, 0, SCREEN.cx, SCREEN.cy, r);
      g.addColorStop(0, css(alpha(this._colors.eyes, 0.10 + 0.08 * pulse)));
      g.addColorStop(1, css(alpha(this._colors.eyes, 0)));
      c.fillStyle = g;
      c.fillRect(SCREEN.l, SCREEN.t, SCREEN.w, SCREEN.h);
    }

    _screenContent(c, t, since, mood, still) {
      const e = t - this._emoteAt;
      const emote = this._emote, hold = this._emoteHold;
      if (emote && e >= 0 && e < hold && !still) {
        // A channel switch: the face folds to a line, the picture pops in,
        // then folds away again at the end.
        const foldT = 0.1, out = 0.12;
        if (e < foldT) { this._face(c, t, since, mood, still, 1 - e / foldT); return; }
        const k = e < hold - out ? 1 : (hold - e) / out;
        const pop = e - foldT < 0.16 ? ease.outBack(clamp((e - foldT) / 0.16, 0, 1)) : 1;
        const heart = emote === 'heart';
        const beat = heart ? 1 + Math.sin(t * 9) * 0.05 : 1;
        drawPixels(c, PX[emote], SCREEN.cx, SCREEN.cy + (emote === 'check' ? 4 : 0),
          25 * pop * k * beat, heart ? this._colors.blush : this._colors.eyes);
        return;
      }
      const after = e - hold;
      const open = emote && after >= 0 && after < 0.1 ? after / 0.1 : 1;
      this._face(c, t, since, mood, still, open);
    }

    /** The eyes (and brows, mouth, blush) for the current mood. */
    _face(c, t, since, mood, still, open) {
      const C = this._colors, eyes = C.eyes;
      const look = still ? [0, 0] : this._eyesLook(t);
      const dx = look[0] * 34, dy = look[1] * 24;
      const cy = EYE_CY + dy;
      const xs = [EYE_L.cx + dx, EYE_R.cx + dx];
      const sinceBlink = t - this._blinkAt;
      const blinkOpen = !still && sinceBlink >= 0 && sinceBlink < 0.16
        ? 1 - Math.sin(Math.PI * sinceBlink / 0.16) * 0.92 : 1;
      const b = blinkOpen * open;
      const lvl = this._level ?? (0.5 + 0.5 * Math.sin(t * 7.3) * Math.sin(t * 3.1));
      const fill = (col) => { c.fillStyle = css(col); };
      const eye = (x, w = 1, h = 1, y = 0) => rectC(c, x, cy + y, EYE_W * w, EYE_H * h * b);
      fill(eyes);

      switch (mood) {
        case 'happy':
          for (const x of xs) smileEye(c, x, cy - 6, 1, open);
          break;
        case 'joy':
        case 'celebrate':
          for (const x of xs) smileEye(c, x, cy - 12, 1.3, open);
          this._blush(c, xs, cy + 52, 1);
          this._twinkles(c, t, still);
          break;
        case 'love': {
          const beat = 1 + Math.sin(t * 7) * 0.08;
          for (const x of xs) drawPixels(c, PX.heart, x, cy - 4, 13 * beat * open, C.blush);
          this._blush(c, xs, cy + 58, 1);
          break;
        }
        case 'serious':
          for (const x of xs) {
            eye(x, 1, 0.46, 18);
            rectC(c, x, cy - 34, EYE_W + 26, 16 * open); // a flat brow
          }
          break;
        case 'surprised':
          for (const x of xs) eye(x, 1.18, 1.12, -10);
          roundMouth(c, SCREEN.cx + dx, 292);
          break;
        case 'sad':
          xs.forEach((x, i) => droopEye(c, x, cy + 20, 0.9, 0.5 * b, i === 0));
          this._tear(c, xs[1] + 18, cy + 60, t, still);
          fill(eyes);
          frown(c, SCREEN.cx + dx, 296);
          break;
        case 'curious': {
          eye(xs[0], 1, 0.86, 8);
          eye(xs[1], 1.1, 1.18, -8);
          // One raised brow over the bigger eye.
          c.beginPath();
          c.moveTo(xs[1] - 44, cy - 92);
          c.lineTo(xs[1] + 44, cy - 104);
          c.lineTo(xs[1] + 44, cy - 88);
          c.lineTo(xs[1] - 44, cy - 76);
          c.closePath();
          c.fill();
          break;
        }
        case 'concerned':
          xs.forEach((x, i) => droopEye(c, x, cy + 10, 0.92, 0.62 * b, i === 0));
          break;
        case 'sleepy':
          for (const x of xs) rectC(c, x, cy + 38, EYE_W + 14, 16 * open);
          break;
        case 'thinking':
          for (const x of xs) eye(x, 1, 0.72);
          this._thinkingDots(c, t, dx);
          break;
        case 'listening': {
          const grow = 1.04 + 0.08 * lvl;
          for (const x of xs) eye(x, 1.08, grow);
          break;
        }
        case 'talking':
          for (const x of xs) eye(x, 1, 0.86, -14);
          this._mouth(c, t, dx);
          break;
        case 'starry':
          xs.forEach((x, i) => {
            const pulse = still ? 1 : 1 + 0.08 * Math.sin(t * 6 + i * Math.PI);
            drawPixels(c, PX.star, x, cy - 4, 11 * pulse * open, eyes, blinkOpen);
          });
          this._twinkles(c, t, still);
          break;
        case 'cheerful':
          for (const x of xs) drawPixels(c, PX.chevron, x, cy - 8, 13 * open, eyes);
          break;
        case 'wink':
          // The open eye stays open; the other shuts into a "<" a beat in.
          rectC(c, xs[0], cy, EYE_W, EYE_H * open);
          if (!still && since < 0.12) rectC(c, xs[1], cy, EYE_W, EYE_H * (1 - since / 0.12) * open);
          else drawPixels(c, PX.shutRight, xs[1], cy, 14 * open, eyes);
          break;
        case 'laughing': {
          const squeeze = still ? 1 : 1 - 0.14 * Math.abs(Math.sin(t * 13));
          drawPixels(c, PX.shutLeft, xs[0], cy, 14 * open, eyes, squeeze);
          drawPixels(c, PX.shutRight, xs[1], cy, 14 * open, eyes, squeeze);
          break;
        }
        case 'shy':
          for (const x of xs) drawPixels(c, PX.arc, x, cy + 2, 11 * open, eyes);
          this._blush(c, xs, cy + 56, 1.6);
          break;
        case 'content':
          for (const x of xs) drawPixels(c, PX.arc, x, cy - 4, 11 * open, eyes);
          break;
        case 'dreamy':
          for (const x of xs) drawPixels(c, PX.arcDown, x, cy + 14, 11 * open, eyes);
          this._bubbles(c, xs[1] + 40, cy - 20, t, still);
          break;
        default: {
          // idle: eyes re-open into place after another mood, a quick stretch.
          const settle = 1 + 0.08 * fade(since, 0.25) * (this._previous === mood ? 0 : 1);
          for (const x of xs) eye(x, 1, settle);
        }
      }
    }

    _blush(c, xs, y, size) {
      c.fillStyle = css(alpha(this._colors.blush, 0.85));
      for (const x of xs) {
        for (const o of [-26, 0, 26]) rectC(c, x + o * size, y, 16 * size, 10 * size);
      }
    }

    _twinkles(c, t, still) {
      if (still) return;
      [[120, 124], [540, 130], [330, 112]].forEach(([x, y], i) => {
        const on = Math.sin(t * 5 + i * 2.1);
        if (on < 0.2) return;
        c.fillStyle = css(alpha(this._colors.eyes, on));
        rectC(c, x, y, 8, 22);
        rectC(c, x, y, 22, 8);
      });
    }

    _bubbles(c, fx, fy, t, still) {
      for (let i = 0; i < 2; i++) {
        const k = still ? 0.15 + i * 0.5 : (t * 0.3 + i * 0.5) % 1;
        const f = k < 0.75 ? 1 : (1 - k) / 0.25;
        drawPixels(c, PX.bubble, fx + k * 24, fy - k * 80, 6 + 5 * k, alpha(this._colors.eyes, f));
      }
    }

    _tear(c, x, y0, t, still) {
      if (still) return;
      const k = (t * 0.45) % 1;
      if (k > 0.6) return;
      c.fillStyle = css(alpha(this._colors.eyes, 1 - k / 0.6));
      rectC(c, x, y0 + k / 0.6 * 70, 14, 20);
    }

    _mouth(c, t, dx) {
      const lvl = this._level ?? (0.35 + 0.65 * Math.abs(0.5 + 0.5 * Math.sin(t * 13) * Math.sin(t * 5.3)));
      const w = 70 + 70 * lvl, h = 10 + 28 * lvl;
      rectC(c, SCREEN.cx + dx, 285 - h / 2 + 12, w, h);
    }

    _thinkingDots(c, t, dx) {
      if (this._progress != null) return; // the progress bar says it instead
      const midX = SCREEN.cx + dx * 0.5;
      for (let i = 0; i < 3; i++) {
        const on = (Math.floor(t * 3) % 4) > i;
        c.fillStyle = css(alpha(this._colors.eyes, on ? 1 : 0.25));
        rectC(c, midX - 44 + i * 44, 292, 20, 20);
      }
    }

    _progressBar(c, t) {
      const p = this._progress;
      if (p == null) return;
      const blocks = 14, gap = 6, h = 16, y = 290;
      const left = SCREEN.l + 54, right = SCREEN.r - 54;
      const w = (right - left - gap * (blocks - 1)) / blocks;
      const litSet = new Set();
      if (p >= 0) {
        for (let i = 0; i < Math.round(clamp(p, 0, 1) * blocks); i++) litSet.add(i);
      } else {
        const pos = Math.round((Math.sin(t * 2.6) * 0.5 + 0.5) * (blocks - 4));
        for (let i = 0; i < 4; i++) litSet.add(pos + i);
      }
      for (let i = 0; i < blocks; i++) {
        c.fillStyle = css(alpha(this._colors.eyes, litSet.has(i) ? 1 : 0.2));
        c.fillRect(left + i * (w + gap), y - h / 2, w, h);
      }
    }

    _glitchFx(c, t, still) {
      const e = t - this._glitchAt;
      if (still || e < 0 || e >= 0.45) return;
      const r = seeded(Math.floor(e * 25) + this._glitchSeq * 97);
      for (let i = 0; i < 4; i++) {
        const y = SCREEN.t + r() * SCREEN.h;
        const h = 6 + r() * 18;
        const x = SCREEN.l + r() * SCREEN.w * 0.6;
        const w = 60 + r() * 200;
        c.fillStyle = css(alpha(r() < 0.5 ? this._colors.eyes : this._colors.head, 0.55));
        c.fillRect(x, y, w, h);
      }
      c.fillStyle = 'rgba(255,255,255,0.5)';
      for (let i = 0; i < 40; i++) {
        c.fillRect(SCREEN.l + r() * SCREEN.w, SCREEN.t + r() * SCREEN.h, 6, 6);
      }
    }

    // ── Outside the head: sparkles and "z"s ──

    _paintExtras(t, since, mood, still) {
      const c = this._ectx, px = this._epx;
      c.setTransform(1, 0, 0, 1, 0, 0);
      c.clearRect(0, 0, this._extras.width, this._extras.height);
      if (still) return;
      c.setTransform(px, 0, 0, px, (EXTRA_PAD + PAD_X) * px, (EXTRA_PAD + PAD_TOP) * px);
      if (mood === 'celebrate') {
        const f = fade(since, 2.2);
        if (f > 0) {
          [[-10, 60], [690, 40], [60, -60], [610, -50], [-20, 300], [700, 280], [336, -80]]
            .forEach(([x, y], i) => {
              const pop = Math.sin(t * 6 + i * 1.7) * 0.5 + 0.5;
              const sz = (10 + 14 * pop) * f;
              c.fillStyle = css(alpha(i % 2 === 0 ? this._colors.eyes : this._colors.head, f));
              rectC(c, x, y, sz, sz * 3);
              rectC(c, x, y, sz * 3, sz);
            });
        }
      }
      if (mood === 'sleepy') {
        for (let i = 0; i < 3; i++) {
          const phase = (t * 0.4 + i / 3) % 1;
          c.fillStyle = css(alpha(this._colors.eyes, 1 - phase));
          pixelZ(c, 560 + phase * 70 + i * 6, 10 - phase * 90, 14 + 10 * phase);
        }
      }
    }
  }

  // ── Drawing helpers (design units) ──

  function rectC(c, cx, cy, w, h) {
    c.fillRect(cx - w / 2, cy - h / 2, w, h);
  }

  /** Draws [rows] centred on (cx, cy), each cell [cell] units, squashed to [sy]. */
  function drawPixels(c, rows, cx, cy, cell, color, sy = 1) {
    const cellH = cell * sy;
    const w = rows[0].length * cell, h = rows.length * cellH;
    const left = cx - w / 2, top = cy - h / 2;
    c.fillStyle = css(color);
    // One path for the whole picture, so neighbouring cells leave no seams.
    c.beginPath();
    for (let y = 0; y < rows.length; y++) {
      for (let x = 0; x < rows[y].length; x++) {
        if (rows[y][x] === 'X') c.rect(left + x * cell, top + y * cellH, cell, cellH);
      }
    }
    c.fill();
  }

  /** "∩": a closed, smiling eye built from pixel bars. */
  function smileEye(c, x, y, size, open) {
    const w = (EYE_W + 44) * size, bar = 28 * size, leg = 60 * size, h = open;
    c.fillRect(x - w / 2 + bar, y - bar * h, w - 2 * bar, bar * h);
    c.fillRect(x - w / 2, y - bar / 2 * h, bar, leg * h);
    c.fillRect(x + w / 2 - bar, y - bar / 2 * h, bar, leg * h);
  }

  /** A shorter eye whose outer top corner droops, as when worried or sad. */
  function droopEye(c, x, y, w, h, outerIsLeft) {
    const ww = EYE_W * w, hh = EYE_H * h;
    const l = x - ww / 2, r = x + ww / 2, top = y - hh / 2, bottom = y + hh / 2;
    const drop = Math.min(30, hh * 0.4);
    c.beginPath();
    c.moveTo(l, outerIsLeft ? top + drop : top);
    c.lineTo(r, outerIsLeft ? top : top + drop);
    c.lineTo(r, bottom);
    c.lineTo(l, bottom);
    c.closePath();
    c.fill();
  }

  /** A small pixel "o". */
  function roundMouth(c, x, y) {
    const u = 17;
    c.fillRect(x - u, y - 2 * u, 2 * u, u);
    c.fillRect(x - u, y + u, 2 * u, u);
    c.fillRect(x - 2 * u, y - u, u, 2 * u);
    c.fillRect(x + u, y - u, u, 2 * u);
  }

  /** A small pixel frown: an upside-down "U". */
  function frown(c, x, y) {
    const w = 84, bar = 12, leg = 18;
    c.fillRect(x - w / 2 + bar, y - bar, w - 2 * bar, bar);
    c.fillRect(x - w / 2, y - bar / 2, bar, leg);
    c.fillRect(x + w / 2 - bar, y - bar / 2, bar, leg);
  }

  /** A "z" from three pixel bars. */
  function pixelZ(c, x, y, sz) {
    const b = sz * 0.28;
    c.fillRect(x, y, sz, b);
    c.fillRect(x, y + sz - b, sz, b);
    c.beginPath();
    c.moveTo(x + sz - b, y + b);
    c.lineTo(x + sz, y + b);
    c.lineTo(x + b, y + sz - b);
    c.lineTo(x, y + sz - b);
    c.closePath();
    c.fill();
  }

  customElements.define('enzo-avatar', EnzoAvatar);
})();

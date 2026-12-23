// Real recordings (marimba, harp, glockenspiel, wood, paper, water), played softly and tuned to one key.
// Nothing is downloaded or played until the first click, tap or key press.
(() => {
  const AC = window.AudioContext || window.webkitAudioContext, KEY = "site-sound";
  let ctx, dry, wet, wind, loading, unlocked = false, on = true;
  try { on = localStorage.getItem(KEY) !== "off"; } catch { /* private mode */ }

  // Each instrument note with the pitch it was measured at.
  const HARP = [["harp-g3", 195], ["harp-d4", 291.4], ["harp-a4", 437.2], ["harp-e5", 654.6], ["harp-b5", 983]];
  const MARIMBA = [["marimba-c", 524.5], ["marimba-g", 782.9], ["marimba-hi", 2093.6]];
  const GLOCK = [["glock", 2111.6]];
  const FOLEY = ["wood", "knock", "toggle", "cloth", "page", "open", "close", "plop", "plop-hi", "bubble"];
  const bank = {};
  const hz = (n) => 440 * 2 ** ((n - 69) / 12);
  // C major pentatonic from middle C: any two of these sound good together.
  const scale = (i) => 60 + 12 * Math.floor(i / 5) + [0, 2, 4, 7, 9][((i % 5) + 5) % 5];

  function build() {
    ctx = new AC();
    const out = ctx.createDynamicsCompressor(), send = ctx.createGain(), room = ctx.createConvolver(), warm = ctx.createBiquadFilter();
    out.threshold.value = -16; out.ratio.value = 3; out.connect(ctx.destination);
    dry = ctx.createGain(); dry.gain.value = 1.15; dry.connect(out);
    // A small, soft room, so the notes ring instead of stopping dead.
    const n = ctx.sampleRate * 1.8, ir = ctx.createBuffer(2, n, ctx.sampleRate);
    for (let c = 0; c < 2; c++) { const x = ir.getChannelData(c); let s = 0; for (let i = 0; i < n; i++) { const k = i / n; s += (Math.random() * 2 - 1 - s) * (.5 - .42 * k); x[i] = s * (1 - k) ** 3.2; } }
    room.buffer = ir; warm.type = "highpass"; warm.frequency.value = 220;
    wet = send; send.connect(warm).connect(room).connect(out);
    // The breeze you hear while scrolling: filtered noise that follows your speed.
    const m = ctx.sampleRate * 4, nb = ctx.createBuffer(1, m, ctx.sampleRate), y = nb.getChannelData(0); let b = 0;
    for (let i = 0; i < m; i++) { b = (b + .04 * (Math.random() * 2 - 1)) / 1.02; y[i] = b * 3; }
    for (let i = 0; i < 4000; i++) { const k = i / 4000; y[i] = y[i] * k + y[m - 4000 + i] * (1 - k); }
    const src = ctx.createBufferSource(), f = ctx.createBiquadFilter(), g = ctx.createGain();
    src.buffer = nb; src.loop = true; src.loopEnd = 4 - 4000 / ctx.sampleRate; f.type = "bandpass"; f.Q.value = .5; f.frequency.value = 300; g.gain.value = 0;
    src.connect(f).connect(g).connect(out); src.start();
    wind = { f, g };
  }
  const load = () => loading ??= Promise.all([...HARP, ...MARIMBA, ...GLOCK].map((x) => x[0]).concat(FOLEY).map(async (n) => {
    try { bank[n] = await ctx.decodeAudioData(await (await fetch(`sounds/${n}.mp3`)).arrayBuffer()); } catch { /* that one stays silent */ }
  }));

  const hit = (name, { t = 0, rate = 1, g = .5, pan = 0, room = .15, cut = 0 } = {}) => {
    const buf = bank[name]; if (!buf) return;
    const at = ctx.currentTime + .004 + t, s = ctx.createBufferSource(), v = ctx.createGain(), p = ctx.createStereoPanner();
    s.buffer = buf; s.playbackRate.value = rate; v.gain.value = g; p.pan.value = pan;
    let head = s.connect(v);
    if (cut) { const f = ctx.createBiquadFilter(); f.type = "lowpass"; f.frequency.value = cut; head = head.connect(f); }
    head.connect(p); p.connect(dry);
    const r = ctx.createGain(); r.gain.value = room; p.connect(r).connect(wet);
    s.start(at);
  };
  const note = (inst, n, o) => {
    const f = hz(n), best = inst.reduce((a, b) => Math.abs(Math.log(b[1] / f)) < Math.abs(Math.log(a[1] / f)) ? b : a);
    hit(best[0], { rate: f / best[1], room: .4, ...o });
  };
  const strum = (inst, notes, gap, o = {}) => notes.forEach((n, i) => note(inst, n, { t: i * gap, pan: (i / Math.max(1, notes.length - 1) - .5) * .5, ...o }));
  const vary = (d) => 1 + (Math.random() * 2 - 1) * d;

  // One chord per heading, so reading down the page plays a slow progression.
  const CHORDS = [[60, 67, 72, 76], [57, 64, 72, 76], [53, 65, 69, 76], [55, 67, 71, 74], [60, 67, 72, 79], [57, 69, 72, 79], [55, 67, 74, 79], [60, 67, 76, 84]];
  const TUNE = [5, 7, 8, 7, 9, 8, 7, 5, 6, 8, 10, 9, 8, 7, 5, 6, 7, 9, 10, 12, 10, 9, 8, 9, 7, 10];
  const voices = {
    tap: () => hit("wood", { rate: vary(.05) * 1.1, g: .55 }),
    hover: (p) => note(HARP, scale((p.i ?? 0) + 4), { g: .13, room: .5, cut: 2600 }),
    toggle: (p) => { hit("toggle", { g: .3, rate: p.v ? 1.05 : .85 }); if (p.v) strum(HARP, [67, 72, 76, 84], .07, { g: .3 }); },
    hear: () => strum(MARIMBA, [72, 79], .1, { g: .26 }),
    done: () => { strum(MARIMBA, [76, 84], .09, { g: .26 }); note(GLOCK, 96, { t: .1, g: .07, room: .7 }); },
    go: () => { hit("cloth", { g: .22, rate: 1.1, room: .3 }); strum(HARP, [60, 67, 72, 76, 79], .05, { g: .2 }); },
    heading: (p) => strum(HARP, CHORDS[(p.i ?? 0) % CHORDS.length], .085, { g: .2, room: .65 }),
    word: (p) => note(MARIMBA, scale(TUNE[(p.i ?? 0) % TUNE.length]), { g: .17, room: .5, pan: ((p.i ?? 0) % 5 - 2) * .15 }),
    bar: (p) => { note(MARIMBA, scale(5 + (p.i ?? 0)), { g: .3 }); hit("plop", { g: .16, rate: 1 + (p.i ?? 0) * .1 }); },
    page: (p) => { hit("page", { g: .34, rate: vary(.06), room: .2 }); note(HARP, scale(2 + (p.i ?? 0) * 2), { t: .05, g: .2 }); },
    step: (p) => { hit("cloth", { g: .14, rate: 1.25 }); strum(MARIMBA, [[67, 72], [69, 76], [72, 79]][p.i ?? 0], .09, { g: .24 }); },
    open: () => { hit("open", { g: .4 }); hit("cloth", { g: .1, rate: 1.4 }); },
    close: () => hit("close", { g: .26 }),
    check: (p) => { note(MARIMBA, scale(4 + (p.i ?? 0)), { g: .22 }); hit("knock", { t: .09, g: .1, rate: .8, pan: .4 }); },
    pal: (p) => { hit("plop", { g: .4, rate: vary(.08) }); hit("bubble", { t: .12, g: .3, rate: vary(.1) }); note(GLOCK, scale(15 + (p.i ?? 0) % 5), { t: .16, g: .09, room: .7 }); },
    download: () => { hit("wood", { g: .5 }); strum(HARP, [60, 64, 67, 72, 76, 79, 84], .055, { t: 0, g: .26 }); note(GLOCK, 96, { t: .42, g: .1, room: .8 }); note(GLOCK, 103, { t: .54, g: .07, room: .8 }); },
  };

  const ready = () => {
    if (!AC) return false;
    if (!ctx) build();
    if (ctx.state === "suspended") ctx.resume();
    load();
    return true;
  };
  const last = {};
  const play = (name, p = {}) => {
    if (!on || !unlocked || document.hidden || !voices[name]) return;
    const now = performance.now(); if (now - (last[name] ?? -1e9) < (name === "hover" ? 60 : 30)) return; last[name] = now;
    try { if (ready()) loading.then(() => { if (performance.now() - now < 1500) voices[name](p); }); } catch { /* no sound, no problem */ }
  };
  // speed: pixels per second
  const breeze = (speed) => {
    if (!wind) return;
    const k = on && !document.hidden ? Math.min(1, speed / 3200) : 0, t = ctx.currentTime;
    wind.g.gain.setTargetAtTime(k ** 1.3 * .11, t, k ? .12 : .35); wind.f.frequency.setTargetAtTime(260 + k * 620, t, .2);
  };
  const unlock = () => { unlocked = true; if (on) try { ready(); } catch { /* ignore */ } };
  for (const e of ["pointerdown", "keydown", "touchend"]) addEventListener(e, unlock, { capture: true, passive: true });
  window.Sound = { play, breeze, voices: Object.keys(voices), get on() { return on; }, get loaded() { return Object.keys(bank).length; }, set(v) { on = v; try { localStorage.setItem(KEY, v ? "on" : "off"); } catch { /* ignore */ } if (v) play("toggle", { v }); else breeze(0); } };
})();

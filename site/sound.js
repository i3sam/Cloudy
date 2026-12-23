// Small, soft sounds made in the browser, so there are no audio files to download.
// Browsers allow sound only after a click, tap or key press; until then the page is silent.
(() => {
  const AC = window.AudioContext || window.webkitAudioContext, KEY = "site-sound";
  let ctx, master, unlocked = false, on = true;
  try { on = localStorage.getItem(KEY) !== "off"; } catch { /* private mode */ }

  const env = (t, peak, a, d) => {
    const g = ctx.createGain();
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(peak, t + a);
    g.gain.exponentialRampToValueAtTime(0.0001, t + a + d);
    g.connect(master);
    return g;
  };
  const tone = (t, { f, to, type = "sine", peak = 0.06, a = 0.006, d = 0.12 }) => {
    const o = ctx.createOscillator();
    o.type = type;
    o.frequency.setValueAtTime(f, t);
    if (to) o.frequency.exponentialRampToValueAtTime(to, t + a + d * 0.8);
    o.connect(env(t, peak, a, d));
    o.start(t); o.stop(t + a + d + 0.03);
  };
  const air = (t, { from, to, peak = 0.03, d = 0.3 }) => {
    const n = Math.ceil(ctx.sampleRate * (d + 0.05)), buf = ctx.createBuffer(1, n, ctx.sampleRate), x = buf.getChannelData(0);
    for (let i = 0; i < n; i++) x[i] = Math.random() * 2 - 1;
    const s = ctx.createBufferSource(), band = ctx.createBiquadFilter();
    s.buffer = buf; band.type = "bandpass"; band.Q.value = 1.1;
    band.frequency.setValueAtTime(from, t);
    band.frequency.exponentialRampToValueAtTime(to, t + d);
    s.connect(band).connect(env(t, peak, d * 0.3, d * 0.7));
    s.start(t); s.stop(t + d + 0.05);
  };
  const note = (n) => 440 * 2 ** ((n - 69) / 12);
  const run = (t, notes, gap, o) => notes.forEach((n, i) => tone(t + i * gap, { f: note(n), ...o }));

  const voices = {
    tick: (t) => tone(t, { f: 1500, to: 1100, peak: 0.018, a: 0.003, d: 0.03 }),
    tap: (t) => tone(t, { f: 480, to: 300, peak: 0.07, a: 0.004, d: 0.07 }),
    click: (t) => { tone(t, { f: 900, to: 420, peak: 0.07, a: 0.002, d: 0.035 }); tone(t + 0.07, { f: 1300, to: 800, peak: 0.03, a: 0.002, d: 0.03 }); },
    key: (t) => tone(t, { f: 620 + Math.random() * 260, to: 400, peak: 0.022, a: 0.002, d: 0.03 }),
    hear: (t) => run(t, [72, 79], 0.07, { peak: 0.05, d: 0.16 }),
    ask: (t) => run(t, [76, 74], 0.11, { type: "triangle", peak: 0.05, d: 0.2 }),
    done: (t) => run(t, [79, 86], 0.09, { peak: 0.06, d: 0.45 }),
    no: (t) => run(t, [67, 62], 0.09, { type: "triangle", peak: 0.05, d: 0.2 }),
    glide: (t) => air(t, { from: 500, to: 1500, peak: 0.012, d: 0.35 }),
    open: (t) => { air(t, { from: 300, to: 2600, peak: 0.024, d: 0.42 }); run(t, [60, 67, 72], 0.07, { type: "triangle", peak: 0.045, d: 0.4 }); },
    step: (t, p) => run(t, [[67, 71, 74, 79][p.i ?? 0]], 0, { type: "triangle", peak: 0.05, d: 0.3 }),
    level: (t, p) => tone(t, { f: note(64 + (p.i ?? 0)), peak: 0.03, a: 0.003, d: 0.05 }),
    bloop: (t, p) => { const f = 520 * 2 ** ([0, 2, 4, 7, 9, 12][(p.i ?? 0) % 6] / 12); tone(t, { f, to: f * 1.5, peak: 0.09, a: 0.01, d: 0.2 }); },
    chord: (t) => run(t, [72, 76, 79, 84], 0.06, { type: "triangle", peak: 0.05, a: 0.01, d: 0.7 }),
    scroll: (t, p) => tone(t, { f: 210 + (p.n ?? 0) * 14, peak: 0.011 + Math.min(0.018, (p.v ?? 0) * 0.004), a: 0.002, d: 0.022 }),
  };

  const ready = () => {
    if (!AC) return false;
    if (!ctx) { ctx = new AC(); master = ctx.createGain(); master.gain.value = 0.9; master.connect(ctx.destination); }
    if (ctx.state === "suspended") ctx.resume();
    return true;
  };
  const play = (name, p = {}) => {
    if (!on || !unlocked || document.hidden) return;
    try { if (ready()) voices[name]?.(ctx.currentTime + 0.005, p); } catch { /* no sound, no problem */ }
  };
  const unlock = () => { unlocked = true; if (on) try { ready(); } catch { /* ignore */ } };
  for (const e of ["pointerdown", "keydown", "touchend"]) addEventListener(e, unlock, { capture: true, passive: true });
  window.Sound = { play, get on() { return on; }, set(v) { on = v; try { localStorage.setItem(KEY, v ? "on" : "off"); } catch { /* ignore */ } if (v) play("chord"); } };
})();

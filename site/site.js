{
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const clamp = (v, a = 0, b = 1) => Math.max(a, Math.min(b, v));
const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
const play = (n, p) => window.Sound?.play(n, p);

// Put the public code address here and the "Source on GitHub" link appears.
const GITHUB = "https://github.com/i3sam/Cloudy";
if (GITHUB) $$("[data-github]").forEach((a) => { a.href = GITHUB; a.hidden = false; });

// ---- Smooth scrolling
let lenis = null;
if (!still && window.Lenis) {
  lenis = new Lenis({ duration: 1.15, easing: (t) => 1 - (1 - t) ** 4, smoothWheel: true });
  const raf = (t) => { lenis.raf(t); requestAnimationFrame(raf); };
  requestAnimationFrame(raf);
}
$$('a[href^="#"]').forEach((a) => a.addEventListener("click", (e) => {
  const to = $(a.getAttribute("href"));
  if (!to || a.className === "skip") return;
  e.preventDefault();
  play("go");
  const y = a.getAttribute("href") === "#top" ? 0 : to.getBoundingClientRect().top + scrollY - 20;
  lenis ? lenis.scrollTo(y, { duration: 1.5 }) : scrollTo({ top: y });
}));

// ---- Sound switch
const sound = $("#sound");
const paintSound = () => sound.setAttribute("aria-pressed", String(!!window.Sound?.on));
sound.addEventListener("click", () => { window.Sound?.set(!window.Sound.on); paintSound(); });
paintSound();
$$("[data-download]").forEach((a) => a.addEventListener("click", () => play("download")));
$$("summary").forEach((s) => s.addEventListener("click", () => play(s.parentNode.open ? "close" : "open")));

// ---- Star buttons: they fill when you reach them and throw little stars when pressed
const sparks = (x, y, n, far) => {
  if (still) return;
  for (let i = 0; i < n; i++) {
    const s = $("[data-star] .st").cloneNode(true), turn = i / n * 2 * Math.PI + Math.random() * .5, d = far * (.55 + Math.random() * .6), size = .5 + Math.random() * .8;
    s.setAttribute("class", "spark"); document.body.append(s);
    const at = (k, drop, z, r) => `translate(${x + Math.cos(turn) * d * k}px, ${y + Math.sin(turn) * d * k + drop}px) scale(${z}) rotate(${r}deg)`;
    s.animate([{ transform: at(.1, 0, 0, 0), opacity: 1, easing: "cubic-bezier(.15,.7,.3,1)" }, { transform: at(.9, 0, size, 120), opacity: 1, offset: .5, easing: "ease-in" }, { transform: at(1, 60, size * .3, 230), opacity: 0 }], 950 + Math.random() * 450).onfinish = () => s.remove();
  }
};
$$("[data-star]").forEach((a) => {
  const big = a.className === "bigstar", mid = () => { const r = $(".st", a).getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; };
  a.addEventListener("pointerenter", (e) => { if (e.pointerType === "mouse") sparks(...mid(), big ? 9 : 5, big ? 190 : 44); });
  a.addEventListener("click", () => {
    a.classList.add("lit"); play("check", { i: 4 }); sparks(...mid(), big ? 26 : 16, big ? 300 : 110);
    clearTimeout(a.back);
    const t = $("span", a);
    if (t && !a.closest(".nav")) t.textContent = "Thank you!";
    a.back = setTimeout(() => { a.classList.remove("lit"); if (t && !a.closest(".nav")) t.textContent = "Star on GitHub"; }, 3000);
  });
});
// The big one leans towards the pointer.
const bigstar = $(".bigstar");
if (!still && matchMedia("(pointer: fine)").matches) $("#star").addEventListener("pointermove", (e) => {
  const r = $("#star").getBoundingClientRect(), x = (e.clientX - r.left) / r.width - .5, y = (e.clientY - r.top) / r.height - .5;
  bigstar.style.transform = `perspective(700px) rotateY(${x * 44}deg) rotateX(${-y * 34}deg) rotate(${x * 16}deg)`;
});

// ---- Real recordings. Each cue is [seconds, what was said] or [seconds] for "it's done".
const clip = $("#clip"), mac = $("#mac"), chips = $("#chips"), heard = $("#heard"), line = $("#line");
const clips = [
  ["tabs", "Switch tabs and scroll", [[.5, "Hey Cloudy, go to tab two"], [2.2], [5, "Scroll down slowly"], [7.1], [10.1, "Go to tab four"], [12.1], [14.2, "Scroll down"], [16.1]]],
  ["draw", "Draw on a whiteboard", [[.5, "Draw a big smiling cloud with a sun behind it on the whiteboard"], [17.4]]],
  ["write", "Write a note", [[.4, "Hey Cloudy, write a short thank you note to Sam for the birthday photos"], [8.2], [11.5, "Make it all bigger and put the first line in bold"], [23.2]]],
  ["ask", "Look something up", [[.5, "Show me the highest skydive ever made"], [8.6]]],
];
chips.innerHTML = clips.map(([, name], i) => `<button type="button" aria-pressed="${!i}">${name}</button>`).join("");
const tabsFor = $$("button", chips);
let current = 0, cue = -1, touched = false, inView = false;
const speak = (text) => { line.innerHTML = `“${text}”`.split(" ").map((w, i) => `<b style="animation-delay:${i * 90}ms">${w} </b>`).join(""); };
const roll = () => { const f = $("#trailer"); if (f && !f.paused) return; if (inView && !document.hidden && (!still || touched)) clip.play().catch(() => { clip.controls = true; }); };
function show(i) {
  current = i; cue = -1;
  const [file, name, cues] = clips[i];
  tabsFor.forEach((b, n) => { b.setAttribute("aria-pressed", String(n === i)); b.style.setProperty("--p", 0); });
  clip.poster = `clips/${file}.webp`; clip.src = `clips/${file}.mp4`; clip.setAttribute("aria-label", `Recording: ${name}`);
  speak(cues[0][1]);
  roll();
}
const follow = () => {
  const t = clip.currentTime, cues = clips[current][2];
  tabsFor[current].style.setProperty("--p", clip.duration ? t / clip.duration : 0);
  let n = -1; while (n + 1 < cues.length && cues[n + 1][0] <= t) n++;
  if (n === cue) return;
  cue = n; if (n < 0) return;
  const text = cues[n][1];
  heard.classList.toggle("on", !!text);
  if (text) { if (n) speak(text); play("hear"); } else play("done");
};
clip.controls = still;
// The trailer has its own sound: nothing else plays over it.
const film = $("#trailer");
film.addEventListener("play", () => clip.pause());
for (const e of ["pause", "ended"]) film.addEventListener(e, () => roll());
clip.addEventListener("timeupdate", follow);
clip.addEventListener("ended", () => { if (still) return; setTimeout(() => { if (clip.ended) show((current + 1) % clips.length); }, 900); });
clip.addEventListener("click", () => { if (still || clip.controls) return; clip.paused ? roll() : clip.pause(); });
tabsFor.forEach((b, i) => b.addEventListener("click", () => { touched = true; play("tap"); show(i); }));
new IntersectionObserver(([e]) => { inView = e.isIntersecting; inView ? roll() : clip.pause(); }, { threshold: .3 }).observe(mac);
document.addEventListener("visibilitychange", () => document.hidden ? clip.pause() : roll());

if (matchMedia("(pointer: fine)").matches) for (const group of [".nav nav a", "#chips button", ".row li", ".apps span", ".brain li", "footer nav a", ".btn", ".logo"]) $$(group).forEach((el, i) => el.addEventListener("pointerenter", () => play("hover", { i }))); // run along them and it strums

// ---- Real-time bars
const lanes = [["“Fit artboard” in Illustrator", .2, "#9fd3ff"], ["“Click explore” on Reddit", .2, "#9fd3ff"], ["“Shop” in Discord", .7, "#9fd3ff"], ["“Turn the volume up”", 1.2, "#9fd3ff"], ["A button the AI has to find by sight", 2.3, "#5cb6ff"]];
const race = $("#race");
race.innerHTML = lanes.map(([t, s, c]) => `<div class="lane" style="--c:${c}"><span>${t}</span><b>${s.toFixed(1)} s</b></div>`).join("");
let heat = 0;
function runRace() {
  if (still) return;
  const id = ++heat, t0 = performance.now(), els = $$(".lane", race), rung = new Set();
  const tick = (t) => {
    if (id !== heat) return;
    const s = Math.max(0, (t - t0) / 1000);
    lanes.forEach(([, d], i) => {
      const p = clamp(s / d);
      els[i].style.setProperty("--p", p); els[i].lastChild.textContent = `${Math.min(s, d).toFixed(1)} s`;
      if (p === 1 && !rung.has(i)) { rung.add(i); play("bar", { i }); }
    });
    if (rung.size < lanes.length) requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
}
$("#again").addEventListener("click", () => { play("tap"); runRace(); });
const watchRace = new IntersectionObserver(([e]) => { if (e.isIntersecting) { runRace(); watchRace.disconnect(); } }, { threshold: .6 });
watchRace.observe(race);

// ---- Head to head. Each answer is [text, "yes" | "mid" | "no"]; the first one is ours.
const rows = [
  ["Everyday commands", ["No limit", "yes"], ["5 to 25 hours a week", "no"]],
  ["To start talking", ["Just talk", "yes"], ["Open it or press a shortcut", "mid"]],
  ["AI you can use", ["ChatGPT, Anthropic, Gemini, local", "yes"], ["OpenAI only", "no"]],
  ["Asks before it sends", ["Yes", "yes"], ["Yes", "yes"]],
  ["Code", ["Open", "yes"], ["Closed", "no"]],
  ["Europe and the UK", ["Yes", "yes"], ["Not on Pro", "no"]],
  ["Works on", ["Mac", "mid"], ["Mac and Windows", "yes"]],
];
const icon = (k) => `<i class="tick ${k}" aria-hidden="true"><svg viewBox="0 0 20 20"><path pathLength="1" d="${k === "yes" ? "M4 10.5 8.200 14.500 16 6" : k === "no" ? "M5 5 15 15M15 5 5 15" : "M5 10H15"}"/></svg></i>`;
const cell = ([t, k]) => `${icon(k)}<span>${t}</span>`;
const duel = $("#duel");
duel.innerHTML = `<div class="side us" role="presentation"></div><div class="side them" role="presentation"></div>
  <div role="row" class="top" style="--n:1"><div class="a" role="columnheader"><span class="face"><img src="cloud-a.webp" alt="" width="1000" height="498">${$("#pal svg").outerHTML}</span>Cloudy</div><div class="m" role="cell"></div><div class="b" role="columnheader"><span>OpenAI Skydive</span></div></div>
  <div role="row" class="cost" style="--n:2"><div class="a" role="cell"><strong>$0</strong><span>free, with the AI you already have</span></div><div class="m" role="rowheader">Price</div><div class="b" role="cell"><strong>$100</strong><span>a month or more, inside ChatGPT Pro</span></div></div>
  ${rows.map(([h, us, them], i) => `<div role="row" class="line" style="--n:${i + 3}"><div class="a" role="cell">${cell(us)}</div><div class="m" role="rowheader">${h}</div><div class="b" role="cell">${cell(them)}</div></div>`).join("")}`;
// Each line ticks itself off as it comes into view.
if (!still) {
  duel.classList.add("wait");
  $$(".line", duel).forEach((r, i) => new IntersectionObserver(([e], me) => { if (e.isIntersecting) { r.classList.add("on"); play("check", { i }); me.disconnect(); } }, { rootMargin: "0px 0px -18% 0px" }).observe(r.firstChild));
}

// ---- Headings rise word by word, cards rise as you reach them
const split = (el, make) => { const t = el.textContent.trim(); el.innerHTML = `<span style="position:absolute;clip-path:inset(50%);width:1px;height:1px;overflow:hidden">${t}</span><span aria-hidden="true">${t.split(/\s+/).map(make).join(" ")}</span>`; };
const fill = $("[data-fill]");
if (!still) {
  $$("h1, h2").forEach((h) => { split(h, (w, i) => `<span class="w" style="--i:${i}"><span>${w}</span></span>`); h.classList.add("up"); });
  $$(".head p, .lane, .f, .duel, .shots img, .verdict, details, .how li, .land .btn").forEach((el) => { el.classList.add("rise"); el.style.setProperty("--i", [...el.parentNode.children].indexOf(el) % 5); });
  split(fill, (w) => `<span class="q">${w}</span>`);
  const titles = $$("h2");
  const seen = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); seen.unobserve(e.target); if (e.target.tagName === "H2") play("heading", { i: titles.indexOf(e.target) }); } }), { threshold: .12 });
  const start = () => $$(".up, .rise").forEach((el) => seen.observe(el));
  Promise.race([document.fonts?.ready, new Promise((r) => setTimeout(r, 900))]).then(start);
}
const words = $$(".q", fill);

// ---- Each step and each setup screen has its own sound as it arrives
if (!still) for (const [sel, name] of [[".g .t", "step"], [".shots img", "page"]]) $$(sel).forEach((el, i) => new IntersectionObserver(([e], me) => { if (e.isIntersecting) { play(name, { i }); me.disconnect(); } }, { threshold: .4 }).observe(el));

// ---- Your voice, as a wave
const wave = $("#wave");
wave.innerHTML = "<i></i>".repeat(28);
const bars = $$("i", wave);
if (!still) setInterval(() => { if (!document.hidden) { const t = performance.now() / 420; bars.forEach((b, i) => b.style.setProperty("--h", (.12 + .8 * Math.abs(Math.sin(i * .55 + t) * Math.sin(i * .21 - t * .6))).toFixed(2))); } }, 140);

// ---- Cloudy says hello
let pats = 0;
$("#pal").addEventListener("click", (e) => { play("pal", { i: pats++ }); e.currentTarget.querySelectorAll("img, svg").forEach((el) => el.animate?.([{ transform: "none" }, { transform: "translateY(-34px) scale(1.06,.96)" }, { transform: "scale(1.12,.86)" }, { transform: "none" }], { duration: 620, easing: "ease-out" })); });

// ---- Everything tied to the scroll position
const drift = $$("[data-drift]").map((el) => ({ el, k: el.dataset.drift.split(",").map(Number), box: el.closest("section") }));

const heroWords = $("#words"), hero = $("#top"), deck = $("#deck"), risers = $$("[data-rise]"), root = document.documentElement;
const trip = $("#trip"), trail = $(".trail g"), flies = $$(".fly"), steps = $$(".g"), slides = $$("[data-slide]"), gate = $("#compare"), leaves = $$("[data-part]"), duelTop = $(".duel .cost");
const ease = (t) => t * t * (3 - 2 * t);
let queued = false, lastY = scrollY, lastT = 0, lit = -1;
// A dotted trail runs from each step to the next, drawn from wherever the words land on this screen.
let hops = [];
const chart = () => {
  if (still || !trail.parentNode.getClientRects().length) { hops = []; return; }
  const o = trip.getBoundingClientRect(), at = steps.map((g) => { const t = g.lastElementChild.getBoundingClientRect(); return { x: t.left - o.left + Math.min(t.width, 330) / 2, top: t.top - o.top, end: t.bottom - o.top }; });
  const lines = at.slice(1).map((b, i) => { const s = at[i], y1 = s.end + 44, y2 = b.top - 62, m = (y2 - y1) * .72; return `M${s.x} ${y1}C${s.x} ${y1 + m} ${b.x} ${y2 - m} ${b.x} ${y2}`; });
  trail.innerHTML = lines.map((d, i) => `<mask id="hop${i}" maskUnits="userSpaceOnUse" x="-50" y="0" width="${o.width + 100}" height="${o.height}"><path pathLength="1" d="${d}"/></mask><path mask="url(#hop${i})" d="${d}"/>`).join("");
  hops = lines.map((_, i) => { const path = trail.querySelectorAll(":scope > path")[i], y = (p) => path.getPointAtLength(p).y, len = path.getTotalLength(); return { path, len, y1: y(0), y2: y(len), cover: trail.querySelector(`#hop${i} path`) }; });
};
function frame() {
  queued = false;
  if (still) return;
  const y = scrollY, h = innerHeight;
  if (y < hero.offsetHeight) {
    const k = clamp(y / (h * .62));
    heroWords.style.transform = `translate3d(0,${(k * 70).toFixed(1)}px,0) scale(${1 - k * .06})`;
    heroWords.style.opacity = (1 - k).toFixed(3);
    mac.style.transform = `rotateX(${(14 * (1 - k)).toFixed(2)}deg) scale(${(.93 + .07 * k).toFixed(3)})`;
  }
  for (const { el, k, box } of drift) {
    const r = box.getBoundingClientRect();
    if (r.bottom < 0 || r.top > h) continue;
    const d = box === hero ? y : h - r.bottom;
    el.style.transform = `translate3d(${(d * k[0]).toFixed(1)}px,${(d * k[1]).toFixed(1)}px,0)`;
  }
  // Each picture floats up and settles as it passes, and Cloudy flies the trail to the next step.
  const tr = trip.getBoundingClientRect();
  if (tr.top < h && tr.bottom > 0) {
    steps.forEach((g, i) => {
      const b = g.getBoundingClientRect(); if (b.top > h + 200 || b.bottom < -200) return;
      const come = 1 - (1 - clamp((h - b.top) / (h * .75))) ** 3, side = i % 2 ? 1 : -1;
      g.firstElementChild.style.transform = `translate3d(${(side * (1 - come) * 70).toFixed(1)}px,${((1 - come) * 90).toFixed(1)}px,0) rotate(${(side * (1 - come) * 5).toFixed(2)}deg) scale(${(.92 + come * .08).toFixed(3)})`;
    });
    const go = hops.map(({ y1, y2 }) => clamp((h * .62 - tr.top - y1) / (y2 - y1)));
    hops.forEach(({ path, len, cover }, i) => {
      const p = ease(go[i]), q = path.getPointAtLength(p * len), a = path.getPointAtLength(Math.min(len, p * len + 2)), lean = clamp((a.x - q.x) / 2, -1, 1);
      cover.style.strokeDashoffset = (1 - p).toFixed(4);
      flies[i].style.transform = `translate3d(${q.x.toFixed(1)}px,${q.y.toFixed(1)}px,0) rotate(${(lean * 12).toFixed(1)}deg)`;
      flies[i].style.opacity = Math.min(clamp(go[i] * 9), 1 - clamp((go[i + 1] ?? 0) * 9)).toFixed(2);
    });
  }
  // Two lines of things to say, sliding against each other.
  for (const el of slides) {
    const r = el.parentNode.getBoundingClientRect();
    if (r.bottom < 0 || r.top > h) continue;
    const p = clamp((h - r.top) / (h + r.height)), room = Math.max(0, el.scrollWidth - innerWidth), dir = +el.dataset.slide;
    el.style.transform = `translate3d(${(-room * (dir < 0 ? p : 1 - p)).toFixed(1)}px,0,0)`;
  }
  // Clouds close over the comparison, then part as you arrive.
  const c = gate.getBoundingClientRect();
  if (c.top < h && c.bottom > 0) {
    const k = ease(clamp((h * .92 - c.top) / (h * .8)));
    leaves.forEach((el) => { el.style.transform = `translate3d(${(+el.dataset.part * k * 74).toFixed(1)}vw,${(-k * 9).toFixed(1)}vh,0) scale(${(1 + k * .55).toFixed(3)})`; el.style.opacity = (1 - clamp((k - .72) / .28)).toFixed(3); });
    const q = duelTop.firstElementChild.getBoundingClientRect(), z = clamp((h - q.top) / (h * .55));
    duelTop.style.setProperty("--z", (.62 + .38 * ease(z)).toFixed(3));
  }
  // The big name sinks and the clouds rise in front of it, each at its own speed.
  const r = deck.getBoundingClientRect();
  if (r.top < h + 300) { const left = Math.max(0, root.scrollHeight - h - y); risers.forEach((el) => { el.style.transform = `translate3d(0,${(Math.min(left, 900) * el.dataset.rise).toFixed(1)}px,0)`; }); }
  // The sentence fills in, and every word plays its note. Scroll back and the tune runs backwards.
  const f = fill.getBoundingClientRect();
  if (f.top < h && f.bottom > 0) {
    const p = clamp((h * .86 - f.top) / (h * .5 + f.height * .5)) * (words.length + 3); words.forEach((w, i) => w.style.setProperty("--o", clamp((p - i) / 3).toFixed(2)));
    const n = Math.min(words.length - 1, Math.floor(p) - 1); if (n !== lit) { if (n >= 0) play("word", { i: n }); lit = n; }
  }
  const t = performance.now(), dt = Math.max(8, t - lastT);
  if (dt < 200) window.Sound?.breeze(Math.abs(y - lastY) / dt * 1000);
  lastY = y; lastT = t; clearTimeout(calm); calm = setTimeout(() => window.Sound?.breeze(0), 120);
}
let calm = 0;
const ask = () => { if (!queued) { queued = true; requestAnimationFrame(frame); } };
addEventListener("scroll", ask, { passive: true });
const lay = () => { chart(); ask(); };
addEventListener("resize", lay);
addEventListener("load", lay);
document.fonts?.ready.then(lay);
chart();
frame();

// ---- Buttons lean towards the pointer
if (!still && matchMedia("(pointer: fine)").matches) $$(".hero .words .btn, .land .btn").forEach((el) => {
  el.addEventListener("pointermove", (e) => { const r = el.getBoundingClientRect(); el.style.transform = `translate(${((e.clientX - r.left - r.width / 2) * .2).toFixed(1)}px,${((e.clientY - r.top - r.height / 2) * .3).toFixed(1)}px)`; });
  el.addEventListener("pointerleave", () => { el.style.transform = ""; });
});
}

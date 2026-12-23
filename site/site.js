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
const roll = () => { if (inView && !document.hidden && (!still || touched)) clip.play().catch(() => { clip.controls = true; }); };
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
  $$(".head p, .lane, .f, .duel, .verdict, details, .how li, .land .btn").forEach((el) => { el.classList.add("rise"); el.style.setProperty("--i", [...el.parentNode.children].indexOf(el) % 5); });
  split(fill, (w) => `<span class="q">${w}</span>`);
  const titles = $$("h2");
  const seen = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); seen.unobserve(e.target); if (e.target.tagName === "H2") play("heading", { i: titles.indexOf(e.target) }); } }), { threshold: .12 });
  const start = () => $$(".up, .rise").forEach((el) => seen.observe(el));
  Promise.race([document.fonts?.ready, new Promise((r) => setTimeout(r, 900))]).then(start);
}
const words = $$(".q", fill);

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
const how = $("#how"), track = $(".track"), steps = $$(".g"), slides = $$("[data-slide]"), sheets = $$(".sheet"), gate = $("#compare"), leaves = $$("[data-part]"), duelTop = $(".duel .cost"), wide = matchMedia("(min-width: 901px) and (min-height: 620px)");
const ease = (t) => t * t * (3 - 2 * t);
let queued = false, lastY = scrollY, lastT = 0, step = -1, lit = -1, sheet = -1;
const pin = () => { how.classList.toggle("pinned", !still && wide.matches); steps.forEach((g) => { g.firstChild.style.cssText = ""; }); ask(); };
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
  // The three steps stay put while each picture swings up over the last one.
  if (how.classList.contains("pinned")) {
    const r = track.getBoundingClientRect();
    if (r.top < h && r.bottom > 0) {
      const at = clamp(-r.top / (r.height - h)) * 2.6 - .1;
      steps.forEach((g, i) => {
        const come = i ? ease(clamp((at - i + .85) / .7)) : 1, gone = ease(clamp((at - i - .15) / .7));
        g.firstChild.style.transform = `translate3d(0,${((1 - come) * 118 - gone * 7).toFixed(2)}%,0) rotateX(${(-(1 - come) * 38 + gone * 5).toFixed(2)}deg) scale(${(1 - gone * .09).toFixed(3)})`;
        g.firstChild.style.filter = gone ? `brightness(${(1 - gone * .12).toFixed(3)})` : "";
      });
      const now = clamp(Math.round(at), 0, 2);
      if (now !== step) { steps.forEach((g, i) => g.classList.toggle("now", i === now)); if (step >= 0) play("step", { i: now }); step = now; }
    }
  }
  // Two lines of things to say, sliding against each other.
  for (const el of slides) {
    const r = el.parentNode.getBoundingClientRect();
    if (r.bottom < 0 || r.top > h) continue;
    const p = clamp((h - r.top) / (h + r.height)), room = Math.max(0, el.scrollWidth - innerWidth), dir = +el.dataset.slide;
    el.style.transform = `translate3d(${(-room * (dir < 0 ? p : 1 - p)).toFixed(1)}px,0,0)`;
  }
  // Setup screens pile up like cards; the ones underneath shrink back.
  let top = -1;
  sheets.forEach((el, i) => {
    const next = sheets[i + 1], stick = parseFloat(getComputedStyle(el).top) || 0;
    if (el.getBoundingClientRect().top <= stick + 2) top = i;
    if (!next) return;
    const k = clamp(1 - (next.getBoundingClientRect().top - stick) / el.offsetHeight);
    el.firstChild.style.transform = `scale(${(1 - k * .07).toFixed(4)})`; el.firstChild.style.filter = k ? `brightness(${(1 - k * .08).toFixed(3)})` : "";
  });
  if (top !== sheet) { if (top > sheet) play("page", { i: top }); sheet = top; }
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
addEventListener("resize", ask);
document.fonts?.ready.then(ask);
wide.addEventListener("change", pin);
pin();
frame();

// ---- Buttons lean towards the pointer
if (!still && matchMedia("(pointer: fine)").matches) $$(".hero .words .btn, .land .btn").forEach((el) => {
  el.addEventListener("pointermove", (e) => { const r = el.getBoundingClientRect(); el.style.transform = `translate(${((e.clientX - r.left - r.width / 2) * .2).toFixed(1)}px,${((e.clientY - r.top - r.height / 2) * .3).toFixed(1)}px)`; });
  el.addEventListener("pointerleave", () => { el.style.transform = ""; });
});
}

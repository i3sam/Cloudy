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
  play("open");
  const y = a.getAttribute("href") === "#top" ? 0 : to.getBoundingClientRect().top + scrollY - 20;
  lenis ? lenis.scrollTo(y, { duration: 1.5 }) : scrollTo({ top: y });
}));

// ---- Sound switch
const sound = $("#sound");
const paintSound = () => sound.setAttribute("aria-pressed", String(!!window.Sound?.on));
sound.addEventListener("click", () => { window.Sound?.set(!window.Sound.on); paintSound(); });
paintSound();
if (matchMedia("(pointer: fine)").matches) $$("a, button, summary, .apps span, .brain li").forEach((el) => el.addEventListener("pointerenter", () => play("tick")));
$$("[data-download]").forEach((a) => a.addEventListener("click", () => play("done")));
$$("summary").forEach((s) => s.addEventListener("click", () => play("tap")));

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

// ---- The three steps chime as you point at them
if (matchMedia("(pointer: fine)").matches) $$(".g").forEach((el, i) => el.addEventListener("pointerenter", () => play(["hear", "click", "done"][i])));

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
      if (p === 1 && !rung.has(i)) { rung.add(i); play("bloop", { i }); }
    });
    if (rung.size < lanes.length) requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
}
$("#again").addEventListener("click", runRace);
const watchRace = new IntersectionObserver(([e]) => { if (e.isIntersecting) { runRace(); watchRace.disconnect(); } }, { threshold: .6 });
watchRace.observe(race);

// ---- Head to head. Each answer is [text, "yes" | "mid" | "no"]; the first one is ours.
const rivals = ["OpenAI Skydive", "Freefall", "Opensky"];
const costs = [["$100", "a month or more, inside ChatGPT Pro"], ["$0", "free, with the AI you already have"], ["$0", "free, with the AI you already have"]];
const verdicts = ["Same idea, without paying $1,200 a year or counting your hours.", "Both are free. With Cloudy there’s no key to hold, you just start talking.", "Both are free. Opensky also runs on Windows and Linux. Cloudy is made only for the Mac."];
const rows = [
  ["Everyday commands", ["No limit", "yes"], ["5 to 25 hours a week", "no"], ["Your AI’s limit", "mid"], ["Your AI’s limit", "mid"]],
  ["To start talking", ["Just talk", "yes"], ["Open it first", "mid"], ["Hold two keys", "mid"], ["Start a live chat", "mid"]],
  ["AI you can use", ["ChatGPT, Anthropic, Gemini, local", "yes"], ["OpenAI only", "no"], ["ChatGPT, Anthropic, Gemini, local", "yes"], ["ChatGPT, Gemini, local", "yes"]],
  ["Code", ["Open", "yes"], ["Closed", "no"], ["Open", "yes"], ["Open", "yes"]],
  ["Europe and the UK", ["Yes", "yes"], ["Not on Pro", "no"], ["Yes", "yes"], ["Yes", "yes"]],
  ["Works on", ["Mac", "mid"], ["Mac and Windows", "yes"], ["Mac", "mid"], ["Mac, Windows, Linux", "yes"]],
];
const icon = (k) => `<i class="tick ${k}" aria-hidden="true"><svg viewBox="0 0 20 20"><path pathLength="1" d="${k === "yes" ? "M4 10.5 8.200 14.500 16 6" : k === "no" ? "M5 5 15 15M15 5 5 15" : "M5 10H15"}"/></svg></i>`;
const answer2 = ([t, k]) => `${icon(k)}<span>${t}</span>`;
const duel = $("#duel"), vs = $("#vs"), verdict = $("#verdict");
duel.innerHTML = `<div class="side us" role="presentation"></div><div class="side them" role="presentation"></div>
  <div role="row" class="top" style="--n:1"><div class="a" role="columnheader"><span class="face"><img src="cloud-a.webp" alt="" width="1000" height="498">${$("#pal svg").outerHTML}</span>Cloudy</div><div class="m" role="cell"></div><div class="b" role="columnheader"></div></div>
  <div role="row" class="cost" style="--n:2"><div class="a" role="cell"><strong>$0</strong><span>free, with the AI you already have</span></div><div class="m" role="rowheader">Price</div><div class="b" role="cell"></div></div>
  ${rows.map(([h, us], i) => `<div role="row" style="--n:${i + 3}"><div class="a" role="cell">${answer2(us)}</div><div class="m" role="rowheader">${h}</div><div class="b" role="cell"></div></div>`).join("")}`;
const theirs = $$(".b", duel);
theirs.forEach((el, i) => el.style.setProperty("--r", i));
const fillRival = (i) => {
  theirs[0].innerHTML = `<span>${rivals[i]}</span>`;
  theirs[1].innerHTML = `<strong>${costs[i][0]}</strong><span>${costs[i][1]}</span>`;
  rows.forEach((r, n) => { theirs[n + 2].innerHTML = answer2(r[i + 2]); });
  verdict.textContent = verdicts[i];
};
fillRival(0);
let swapping = 0;
$$("button", vs).forEach((b, i) => b.addEventListener("click", () => {
  $$("button", vs).forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
  vs.style.setProperty("--at", i); play("open"); clearTimeout(swapping); duel.classList.add("swap");
  swapping = setTimeout(() => { fillRival(i); duel.offsetWidth; duel.classList.remove("swap"); rows.forEach((_, n) => setTimeout(() => play("level", { i: n * 2 }), 120 + n * 60)); }, still ? 0 : 330);
}));

// ---- Headings rise word by word, cards rise as you reach them
const split = (el, make) => { const t = el.textContent.trim(); el.innerHTML = `<span style="position:absolute;clip-path:inset(50%);width:1px;height:1px;overflow:hidden">${t}</span><span aria-hidden="true">${t.split(/\s+/).map(make).join(" ")}</span>`; };
const fill = $("[data-fill]");
if (!still) {
  $$("h1, h2").forEach((h) => { split(h, (w, i) => `<span class="w" style="--i:${i}"><span>${w}</span></span>`); h.classList.add("up"); });
  $$(".head p, .lane, .f, .g, .shots img, .vs, .duel, .verdict, details, .how li, .land .btn").forEach((el) => { el.classList.add("rise"); el.style.setProperty("--i", [...el.parentNode.children].indexOf(el) % 5); });
  split(fill, (w) => `<span class="q">${w}</span>`);
  const seen = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); seen.unobserve(e.target); } }), { threshold: .12 });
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
$("#pal").addEventListener("click", (e) => { play("bloop", { i: pats++ }); e.currentTarget.querySelectorAll("img, svg").forEach((el) => el.animate?.([{ transform: "none" }, { transform: "translateY(-34px) scale(1.06,.96)" }, { transform: "scale(1.12,.86)" }, { transform: "none" }], { duration: 620, easing: "ease-out" })); });

// ---- Everything tied to the scroll position
const drift = $$("[data-drift]").map((el) => ({ el, k: el.dataset.drift.split(",").map(Number), box: el.closest("section") }));

const heroWords = $("#words"), hero = $("#top"), deck = $("#deck"), risers = $$("[data-rise]"), root = document.documentElement;
let queued = false, lastY = scrollY, moved = 0, lastTick = 0, ticks = 0;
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
  // The big name sinks and the clouds rise in front of it, each at its own speed.
  const r = deck.getBoundingClientRect();
  if (r.top < h + 300) { const left = Math.max(0, root.scrollHeight - h - y); risers.forEach((el) => { el.style.transform = `translate3d(0,${(Math.min(left, 900) * el.dataset.rise).toFixed(1)}px,0)`; }); }
  const f = fill.getBoundingClientRect();
  if (f.top < h && f.bottom > 0) { const p = clamp((h * .86 - f.top) / (h * .5 + f.height * .5)) * (words.length + 3); words.forEach((w, i) => w.style.setProperty("--o", clamp((p - i) / 3).toFixed(2))); }
  const now = performance.now(), dy = Math.abs(y - lastY);
  moved += dy; lastY = y;
  if (moved >= 150 && now - lastTick > 70) { play("scroll", { v: dy, n: ticks++ % 5 }); moved = 0; lastTick = now; }
}
const ask = () => { if (!queued) { queued = true; requestAnimationFrame(frame); } };
addEventListener("scroll", ask, { passive: true });
addEventListener("resize", ask);
document.fonts?.ready.then(ask);
frame();

// ---- Buttons lean towards the pointer
if (!still && matchMedia("(pointer: fine)").matches) $$(".hero .words .btn, .land .btn").forEach((el) => {
  el.addEventListener("pointermove", (e) => { const r = el.getBoundingClientRect(); el.style.transform = `translate(${((e.clientX - r.left - r.width / 2) * .2).toFixed(1)}px,${((e.clientY - r.top - r.height / 2) * .3).toFixed(1)}px)`; });
  el.addEventListener("pointerleave", () => { el.style.transform = ""; });
});
}

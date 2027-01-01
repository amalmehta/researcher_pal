/* Shared player for researcher-pal animations.
   Each animation page defines CONFIG, PARAMS and draw(), then loads this file with <script defer>.
   This builds the page skeleton, then owns the timeline, controls, keyboard handling and KaTeX.
   Editing it changes every animation of this paper at once. */
document.body.insertAdjacentHTML("afterbegin", `
<main>
  <header>
    <h1 id="title"></h1>
    <p id="source"></p>
  </header>
  <div class="card" style="margin-top:14px"><div class="equation" id="equation"></div></div>
  <div class="layout">
    <section>
      <div class="player">
        <div class="stage-wrap">
          <svg id="stage" viewBox="0 0 800 450" role="img"></svg>
          <div class="predict" id="predict" role="group" aria-label="Predict before you watch" hidden>
            <p class="predict-kicker">Predict first</p>
            <p class="predict-question" id="predict-question"></p>
            <div class="predict-options" id="predict-options"></div>
            <div class="predict-feedback" id="predict-feedback" aria-live="polite"></div>
            <button type="button" class="predict-continue" id="predict-continue" hidden>Continue ▶</button>
          </div>
        </div>
        <div class="caption" id="caption" aria-live="polite"></div>
        <div class="controls">
          <button id="prev" title="Previous step (←)" aria-label="Previous step">⏮</button>
          <button id="play" title="Play / pause (space)" aria-label="Play or pause">▶</button>
          <button id="next" title="Play next step (→)" aria-label="Next step">⏭</button>
          <input id="scrub" type="range" min="0" max="1000" value="0" aria-label="Timeline">
          <span class="counter" id="counter"></span>
          <label class="skip" id="skip-wrap" hidden><input type="checkbox" id="skip"> Skip questions</label>
        </div>
      </div>
      <p class="keys" id="keys">Space: play/pause · ← →: step · drag the timeline to scrub</p>
    </section>
    <aside>
      <div class="card"><h2>Parameters</h2><div id="params"></div></div>
      <div class="card"><h2>What to notice</h2><ul class="notes" id="notes"></ul></div>
    </aside>
  </div>
</main>
`);




// ---------------------------------------------------------------- palette & math utils
const C = { bg: "#000000", ink: "#ece8df", dim: "#9aa1a9", line: "#2a2f37", blue: "#58c4dd",
  yellow: "#f4d35e", green: "#83c167", red: "#fc6255", purple: "#c59bd8", orange: "#ff9f43", teal: "#5cd0b3" };
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const lerp = (a, b, t) => a + (b - a) * t;
const smooth = t => { t = clamp(t); return t * t * (3 - 2 * t); };
// Progress of a sub-animation occupying fraction [a, b] of a step, e.g. during(p, 0.5, 1).
const during = (p, a, b) => clamp((p - a) / (b - a));
const fmt = (x, d = 2) => !Number.isFinite(x) ? "∞"
  : (Math.abs(x) >= 1e4 || (x !== 0 && Math.abs(x) < 1e-3)) ? x.toExponential(1) : x.toFixed(d);
function mix(a, b, t) {
  const pa = [1, 3, 5].map(i => parseInt(a.slice(i, i + 2), 16));
  const pb = [1, 3, 5].map(i => parseInt(b.slice(i, i + 2), 16));
  return "#" + pa.map((v, i) => Math.round(lerp(v, pb[i], clamp(t))).toString(16).padStart(2, "0")).join("");
}

// ---------------------------------------------------------------- drawing helpers
// Every helper takes an options object; pass { parent: S.group(...) } to nest.
const NS = "http://www.w3.org/2000/svg";
const svg = document.getElementById("stage");
function el(tag, attrs, parent) {
  const node = document.createElementNS(NS, tag);
  for (const k in attrs) if (attrs[k] !== null && attrs[k] !== undefined) node.setAttribute(k, attrs[k]);
  (parent || svg).appendChild(node);
  return node;
}
const texCache = new Map();
function texHTML(src, display) {
  if (!window.katex) return src.replace(/[&<>]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" }[c]));
  const key = (display ? "D" : "I") + src;
  if (!texCache.has(key)) texCache.set(key, katex.renderToString(src, { displayMode: display, throwOnError: false }));
  return texCache.get(key);
}
const S = {
  group: (o = {}) => el("g", { transform: o.transform, opacity: o.opacity }, o.parent),
  line: (x1, y1, x2, y2, o = {}) => el("line", { x1, y1, x2, y2, stroke: o.stroke || C.ink, "stroke-width": o.width || 2,
    opacity: o.opacity, "stroke-dasharray": o.dash, "stroke-linecap": "round" }, o.parent),
  rect: (x, y, w, h, o = {}) => el("rect", { x, y, width: Math.max(0, w), height: Math.max(0, h), rx: o.rx, fill: o.fill || "none",
    stroke: o.stroke, "stroke-width": o.width, opacity: o.opacity }, o.parent),
  circle: (cx, cy, r, o = {}) => el("circle", { cx, cy, r: Math.max(0, r), fill: o.fill || "none", stroke: o.stroke,
    "stroke-width": o.width, opacity: o.opacity }, o.parent),
  path: (d, o = {}) => el("path", { d, fill: o.fill || "none", stroke: o.stroke || C.ink, "stroke-width": o.width || 2,
    opacity: o.opacity, "stroke-dasharray": o.dash, "stroke-linejoin": "round", "stroke-linecap": "round" }, o.parent),
  // Polyline through [[x, y], …], handy for plotting real functions.
  polyline: (pts, o = {}) => S.path(pts.map((q, i) => (i ? "L" : "M") + q[0].toFixed(1) + "," + q[1].toFixed(1)).join(""), o),
  text: (x, y, str, o = {}) => {
    const t = el("text", { x, y, fill: o.fill || C.ink, "font-size": o.size || 18, "text-anchor": o.anchor || "start",
      "font-weight": o.weight, opacity: o.opacity }, o.parent);
    t.textContent = str;
    return t;
  },
  arrow: (x1, y1, x2, y2, o = {}) => {
    const c = o.stroke || C.ink, hl = o.head || 10, a = Math.atan2(y2 - y1, x2 - x1);
    const bx = x2 - hl * Math.cos(a), by = y2 - hl * Math.sin(a), s = hl * 0.5;
    S.line(x1, y1, bx, by, Object.assign({}, o, { stroke: c }));
    return el("path", { d: `M${x2},${y2}L${bx + s * Math.sin(a)},${by - s * Math.cos(a)}L${bx - s * Math.sin(a)},${by + s * Math.cos(a)}Z`,
      fill: c, opacity: o.opacity }, o.parent);
  },
  // KaTeX inside the SVG. anchor: "start" | "middle" | "end"; y is the vertical center.
  tex: (x, y, src, o = {}) => {
    const size = o.size || 20, w = o.width || 360, h = size * 2.6;
    const left = o.anchor === "middle" ? x - w / 2 : o.anchor === "end" ? x - w : x;
    const fo = el("foreignObject", { x: left, y: y - h / 2, width: w, height: h, opacity: o.opacity }, o.parent);
    const div = document.createElement("div");
    div.style.cssText = `height:${h}px;display:flex;align-items:center;white-space:nowrap;color:${o.fill || C.ink};font-size:${size}px;` +
      `justify-content:${o.anchor === "middle" ? "center" : o.anchor === "end" ? "flex-end" : "flex-start"}`;
    div.innerHTML = texHTML(src, false);
    fo.appendChild(div);
    return fo;
  },
  // Matrix as a heatmap: M is an array of rows. Cell opacity ∝ (value - lo) / (hi - lo).
  matrix: (x, y, M, o = {}) => {
    const cell = o.cell || 32, flat = M.flat();
    const lo = o.lo ?? Math.min(...flat), hi = o.hi ?? Math.max(...flat);
    M.forEach((row, r) => row.forEach((v, c) => {
      S.rect(x + c * cell, y + r * cell, cell - 2, cell - 2, { fill: o.color || C.blue, rx: 3,
        opacity: 0.08 + 0.92 * clamp((v - lo) / ((hi - lo) || 1)), parent: o.parent });
      if (o.values) S.text(x + c * cell + cell / 2 - 1, y + r * cell + cell / 2 + 4, fmt(v, o.digits ?? 2),
        { size: o.fontSize || 11, anchor: "middle", fill: C.ink, parent: o.parent });
    }));
    (o.rowLabels || []).forEach((s, r) => S.text(x - 8, y + r * cell + cell / 2 + 5, s, { size: 13, anchor: "end", fill: C.dim, parent: o.parent }));
    (o.colLabels || []).forEach((s, c) => S.text(x + c * cell + cell / 2, y - 8, s, { size: 13, anchor: "middle", fill: C.dim, parent: o.parent }));
  },
};

// ---------------------------------------------------------------- player
const $ = id => document.getElementById(id);
const starts = [];
let total = 0;
for (const s of STEPS) { starts.push(total); total += s.duration; }
const params = {};
let t = 0, playing = false, last = null, stopAt = null, shownStep = -1;

// A step may carry predict: { question, options: [2-4 strings], answer: index, explain }. Just before that step
// plays, the player pauses and asks. Committing to a guess first is what makes the step that follows stick.
// A step without predict plays exactly as before.
const hasPredict = k => { const q = STEPS[k] && STEPS[k].predict; return !!(q && Array.isArray(q.options) && q.options.length >= 2); };
const answered = new Set();   // step indices already asked and answered: never asked twice
let asking = null;            // step index whose question is on screen, or null
let picked = false;           // the question on screen has been answered and is waiting for Continue
let resumeStop = null;        // where playback was going to stop before the question interrupted it
let skipQuestions = false;

function locate(time) {
  for (let k = 0; k < STEPS.length; k++) {
    if (time <= starts[k] + STEPS[k].duration + 1e-9) return { i: k, raw: clamp((time - starts[k]) / STEPS[k].duration) };
  }
  return { i: STEPS.length - 1, raw: 1 };
}

function setRichText(node, text) {
  node.innerHTML = text.split("$").map((part, k) => k % 2 ? texHTML(part, false)
    : part.replace(/[&<>]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" }[c]))).join("");
}

function render() {
  const { i, raw } = locate(t);
  while (svg.firstChild) svg.removeChild(svg.firstChild);
  el("rect", { x: 0, y: 0, width: 800, height: 450, fill: C.bg });
  try {
    draw({ S, C, step: i, p: smooth(raw), raw, params, lerp, clamp, smooth, during, fmt, mix });
  } catch (err) {
    console.error(err);
    playing = false;
    S.text(400, 225, "draw() error: " + err.message, { fill: C.red, anchor: "middle", size: 16 });
  }
  if (i !== shownStep) { setRichText($("caption"), STEPS[i].caption); shownStep = i; }
  $("scrub").value = String(Math.round((t / total) * 1000));
  $("counter").textContent = `Step ${i + 1} / ${STEPS.length}`;
  $("play").textContent = playing ? "⏸" : "▶";
}

// The first step at or after `from` whose start playback is about to cross and whose question is still open.
function questionBetween(from, to) {
  if (skipQuestions) return null;
  for (let k = 0; k < STEPS.length; k++) {
    if (hasPredict(k) && !answered.has(k) && from <= starts[k] + 1e-9 && to > starts[k]) return k;
  }
  return null;
}

function ask(k) {
  const q = STEPS[k].predict;
  asking = k; picked = false; resumeStop = stopAt;
  t = starts[k]; playing = false; stopAt = null; last = null;
  setRichText($("predict-question"), String(q.question || ""));
  const options = $("predict-options");
  while (options.firstChild) options.removeChild(options.firstChild);
  q.options.forEach((text, n) => {
    const b = document.createElement("button");
    b.type = "button";
    b.className = "predict-option";
    setRichText(b, (n + 1) + ". " + text);
    b.addEventListener("click", () => pick(n));
    options.appendChild(b);
  });
  $("predict-feedback").textContent = "";
  $("predict-continue").hidden = true;
  $("predict").hidden = false;
  if (options.firstChild) options.firstChild.focus();
}

function pick(n) {
  if (asking === null || picked) return;
  const q = STEPS[asking].predict, buttons = $("predict-options").children;
  if (!(n >= 0 && n < q.options.length)) return;
  picked = true;
  for (let k = 0; k < buttons.length; k++) {
    buttons[k].disabled = true;
    buttons[k].className = "predict-option" + (k === q.answer ? " right" : k === n ? " wrong" : "");
  }
  setRichText($("predict-feedback"), (n === q.answer ? "Right. " : "Not quite. ") + String(q.explain || ""));
  $("predict-continue").hidden = false;
  $("predict-continue").focus();
}

// Close the question. resume = true (Continue, or "Skip questions") plays on from where it interrupted.
function closeQuestion(resume) {
  if (asking === null) return;
  if (picked) answered.add(asking);
  asking = null; picked = false;
  $("predict").hidden = true;
  if (resume) { playing = true; stopAt = resumeStop; last = null; }
  resumeStop = null;
  render();
}

function tick(now) {
  if (playing) {
    let next = t;
    if (last !== null) next = Math.min(total, t + (now - last) / 1000);
    last = now;
    const limit = stopAt === null ? total : stopAt;
    const question = questionBetween(t, Math.min(next, limit));
    if (question !== null) { ask(question); render(); requestAnimationFrame(tick); return; }
    t = next;
    if (t >= limit) { t = limit; playing = false; stopAt = null; last = null; }
    render();
  }
  requestAnimationFrame(tick);
}

function togglePlay() {
  if (asking !== null) { if (picked) closeQuestion(true); return; }
  if (!playing && t >= total - 1e-6) t = 0;
  playing = !playing; stopAt = null; last = null;
  render();
}
// Next: play the rest of the current step (or the whole next one) and pause at its end.
function nextStep() {
  if (asking !== null) { if (picked) closeQuestion(true); return; }
  const { i, raw } = locate(t);
  const end = starts[i] + STEPS[i].duration;
  if (raw < 0.999) stopAt = end;
  else if (i + 1 < STEPS.length) stopAt = end + STEPS[i + 1].duration;
  else return;
  playing = true; last = null;
  render();
}
// Prev: jump back to the finished state of the previous step.
function prevStep() {
  closeQuestion(false);
  const { i, raw } = locate(t);
  t = raw > 0.001 ? starts[i] : (i > 0 ? starts[i - 1] : 0);
  playing = false; stopAt = null; last = null;
  render();
}

function init() {
  document.title = CONFIG.title + " · researcher-pal";
  $("title").textContent = CONFIG.title;
  $("source").textContent = CONFIG.source;
  if (window.katex) katex.render(CONFIG.equation, $("equation"), { displayMode: true, throwOnError: false });
  else $("equation").textContent = CONFIG.equation;
  CONFIG.notes.forEach(n => { const li = document.createElement("li"); setRichText(li, n); $("notes").appendChild(li); });

  PARAMS.forEach(pm => {
    params[pm.id] = pm.value;
    const wrap = document.createElement("div");
    wrap.className = "param";
    wrap.innerHTML = `<label for="p-${pm.id}"><span></span><output id="o-${pm.id}"></output></label>` +
      `<input id="p-${pm.id}" type="range" min="${pm.min}" max="${pm.max}" step="${pm.step}" value="${pm.value}"><small></small>`;
    setRichText(wrap.querySelector("span"), pm.label);
    wrap.querySelector("small").textContent = pm.help || "";
    const input = wrap.querySelector("input"), out = wrap.querySelector("output");
    const update = v => { params[pm.id] = Number(v); out.textContent = String(v); render(); };
    input.addEventListener("input", () => update(input.value));
    if (pm.paperValue !== undefined && pm.paperValue !== null) {
      const reset = document.createElement("button");
      reset.type = "button";
      reset.textContent = `reset to paper value (${pm.paperValue})`;
      reset.addEventListener("click", () => { input.value = pm.paperValue; update(pm.paperValue); });
      wrap.appendChild(reset);
    }
    out.textContent = String(pm.value);
    $("params").appendChild(wrap);
  });
  if (!PARAMS.length) $("params").closest(".card").hidden = true;

  const onClick = (id, fn) => $(id).addEventListener("click", e => { fn(); e.currentTarget.blur(); });
  onClick("play", togglePlay);
  onClick("next", nextStep);
  onClick("prev", prevStep);
  $("scrub").addEventListener("input", () => {
    closeQuestion(false);
    t = (Number($("scrub").value) / 1000) * total; playing = false; stopAt = null; last = null; render();
  });
  if (STEPS.some((s, k) => hasPredict(k))) {
    $("skip-wrap").hidden = false;
    $("keys").textContent += " · 1–4: answer a question";
    $("skip").addEventListener("change", e => {
      skipQuestions = $("skip").checked;
      if (skipQuestions) closeQuestion(true);
      e.currentTarget.blur();
    });
    $("predict-continue").addEventListener("click", () => closeQuestion(true));
  }
  document.addEventListener("keydown", e => {
    if (e.target instanceof HTMLInputElement) return;
    if (asking !== null) {
      // Enter and Space on a focused option or on Continue are ordinary button presses: leave them alone.
      if ((e.code === "Space" || e.key === "Enter") && e.target instanceof HTMLButtonElement) return;
      if (/^[1-4]$/.test(e.key)) { e.preventDefault(); pick(Number(e.key) - 1); return; }
      if (e.code === "Space" || e.key === "Enter" || e.key === "ArrowRight") { e.preventDefault(); if (picked) closeQuestion(true); return; }
    }
    if (e.code === "Space") { e.preventDefault(); togglePlay(); }
    else if (e.key === "ArrowRight") { e.preventDefault(); nextStep(); }
    else if (e.key === "ArrowLeft") { e.preventDefault(); prevStep(); }
  });

  render();
  requestAnimationFrame(tick);
}
// Deferred KaTeX has executed by DOMContentLoaded; if it failed to load, TeX shows as source.
document.addEventListener("DOMContentLoaded", init);

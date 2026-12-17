// SynthEngine Studio — browser front end (no build step; talks to gui/server.jl).
'use strict';

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------
const S = {
  presets: [], presetByKey: {}, schema: {}, buses: [], tunings: [], defaultMixer: null, models: [], fxTemplates: {},
  project: null, name: 'untitled',
  view: 'arrange',
  selTrack: null, rollSection: null, rollTrack: null, selNotes: new Set(), clipboard: [],
  arrSel: null,
  undo: [], redo: [],
  audio: { ctx: null, src: null, playing: false, t0: 0, startSec: 0, buffer: null, raf: 0 },
  auditionCache: new Map(),
  des: { def: null, id: null, profile: 'default' },
};
const $ = (id) => document.getElementById(id);
const NOTE_NAMES = ['C', 'C♯', 'D', 'E♭', 'E', 'F', 'F♯', 'G', 'A♭', 'A', 'B♭', 'B'];
const noteName = (m) => NOTE_NAMES[((Math.round(m) % 12) + 12) % 12] + (Math.floor(Math.round(m) / 12) - 1);
const clone = (x) => JSON.parse(JSON.stringify(x));
const css = (name) => getComputedStyle(document.documentElement).getPropertyValue(name).trim();

function setProgress(f, label = '') {
  const p = $('progress'); if (f === null) { p.hidden = true; return; }
  p.hidden = false; p.classList.toggle('indeterminate', f < 0);
  $('progress-label').textContent = label; $('progress-bar').style.width = f < 0 ? '' : Math.round(100 * f) + '%';
}
function toast(msg, ms = 2500) {
  const t = $('toast'); t.textContent = msg; t.classList.add('show');
  clearTimeout(t._h); t._h = setTimeout(() => t.classList.remove('show'), ms);
}

async function api(path, opts = {}) {
  const r = await fetch(path, opts);
  if (!r.ok) {
    let msg = r.statusText;
    try { msg = (await r.json()).error || msg; } catch (e) { /* not JSON */ }
    throw new Error(msg);
  }
  return r;
}
const getJSON = async (p) => (await api(p)).json();
const postJSON = async (p, body) => (await api(p, { method: 'POST', body: JSON.stringify(body), headers: { 'Content-Type': 'application/json' } })).json();

// ---------------------------------------------------------------------------
// Project helpers & undo
// ---------------------------------------------------------------------------
function mutate(fn, { render = true } = {}) {
  S.undo.push(JSON.stringify(S.project));
  if (S.undo.length > 200) S.undo.shift();
  S.redo = [];
  fn(S.project);
  saveDraft();
  if (render) renderAll();
}
function undo() { if (!S.undo.length) return; S.redo.push(JSON.stringify(S.project)); S.project = JSON.parse(S.undo.pop()); renderAll(); }
function redo() { if (!S.redo.length) return; S.undo.push(JSON.stringify(S.project)); S.project = JSON.parse(S.redo.pop()); renderAll(); }
function saveDraft() { try { localStorage.setItem('synthengine-draft', JSON.stringify({ name: S.name, project: S.project })); } catch (e) { /* storage unavailable */ } }

const P = () => S.project;
const sectionById = (id) => P().sections.find((s) => s.id === id);
const trackById = (id) => P().tracks.find((t) => t.id === id);
function newId(prefix, list) { let i = list.length + 1; while (list.some((e) => e.id === prefix + i)) i++; return prefix + i; }
function instOfTrack(t) { const def = P().instruments[t.instrument]; return def ? (S.presetByKey[def.preset] || null) : null; }
function isDrumTrack(t) { const p = instOfTrack(t); return !!(p && p.percussion); }
function clipFor(sectionId, trackId, create = false) {
  const s = sectionById(sectionId); if (!s) return null;
  let c = s.clips.find((c) => c.track === trackId);
  if (!c && create) { c = { track: trackId, start: 0, notes: [], switches: [] }; s.clips.push(c); }
  return c;
}
function arrangementEnd() {
  let e = 0;
  for (const a of P().arrangement) { const s = sectionById(a.section); if (s) e = Math.max(e, a.start + s.length); }
  return e;
}

// --- tempo / meter (mirrors src/timing.jl) ---
function tempoChanges() {
  const c = [...P().tempo].sort((a, b) => a.beat - b.beat);
  if (!c.length || c[0].beat > 0) c.unshift({ beat: 0, bpm: 120, ramp: false });
  return c;
}
function segSeconds(a, k, d) { return Math.abs(k) < 1e-12 ? 60 * d / a : 60 / k * Math.log((a + k * d) / a); }
function beatToSec(beat) {
  const c = tempoChanges(); let s = 0;
  for (let i = 0; i < c.length; i++) {
    const b0 = c[i].beat; if (b0 >= beat) break;
    const b1 = i + 1 < c.length ? c[i + 1].beat : Infinity;
    const k = i + 1 < c.length && c[i + 1].ramp ? (c[i + 1].bpm - c[i].bpm) / (b1 - b0) : 0;
    s += segSeconds(c[i].bpm, k, Math.min(beat, b1) - b0);
  }
  return s;
}
function secToBeat(t) {
  const c = tempoChanges(); let acc = 0;
  for (let i = 0; i < c.length; i++) {
    const b0 = c[i].beat, b1 = i + 1 < c.length ? c[i + 1].beat : Infinity;
    const k = i + 1 < c.length && c[i + 1].ramp ? (c[i + 1].bpm - c[i].bpm) / (b1 - b0) : 0;
    const seg = isFinite(b1) ? segSeconds(c[i].bpm, k, b1 - b0) : Infinity;
    if (acc + seg >= t) { const tau = t - acc, a = c[i].bpm; return Math.abs(k) < 1e-12 ? b0 + tau * a / 60 : b0 + a / k * (Math.exp(k * tau / 60) - 1); }
    acc += seg;
  }
  return c[c.length - 1].beat;
}
function meterAt(bar) { const m = [...P().meter].sort((a, b) => a.bar - b.bar); let cur = { bar: 1, num: 4, den: 4 }; for (const x of m) if (x.bar <= bar) cur = x; return cur; }
function barStarts(maxBeat) {
  const out = []; let pos = 0, bar = 1;
  while (pos <= maxBeat + 1e-9 && bar < 10000) { const m = meterAt(bar); out.push({ bar, pos, len: m.num * 4 / m.den, m }); pos += m.num * 4 / m.den; bar++; }
  return out;
}
function barBeatOf(beat) {
  let pos = 0, bar = 1;
  while (true) { const m = meterAt(bar), len = m.num * 4 / m.den; if (beat < pos + len - 1e-9 || bar > 9999) return [bar, 1 + (beat - pos) * m.den / 4]; pos += len; bar++; }
}

// ---------------------------------------------------------------------------
// Rendering all panels
// ---------------------------------------------------------------------------
function renderAll() {
  if (!P()) return;
  renderTracks(); renderSections(); renderTempoMeter(); renderSong(); drawArrange(); renderArrInspector();
  renderRollSelectors(); drawRoll(); renderNoteInspector(); renderClipInspector();
  renderMixer(); if (S.view === 'json') $('json-text').value = JSON.stringify(P(), null, 2);
  renderDesignerSources();
  $('project-name').value = S.name;
}

function renderTracks() {
  const list = $('track-list'); list.innerHTML = '';
  for (const t of P().tracks) {
    const d = document.createElement('div');
    d.className = 'track' + (S.selTrack === t.id ? ' sel' : '');
    const inst = P().instruments[t.instrument] || {};
    const presetOpts = S.presets.map((p) => `<option value="${p.key}" ${p.key === inst.preset ? 'selected' : ''}>${p.name}</option>`).join('');
    d.innerHTML = `<input class="name" value="${t.name}">
      <div class="ctl">
        <select class="inst" title="Instrument">${presetOpts}</select>
        <button class="mute ${t.mute ? 'on' : ''}" title="Mute">M</button>
        <button class="solo ${t.solo ? 'on' : ''}" title="Solo">S</button>
        <button class="del" title="Delete track">✕</button>
      </div>
      <div class="ctl">
        <span title="Volume">vol</span><input type="range" class="vol" min="0" max="2" step="0.01" value="${t.volume ?? 1}">
        <span title="Pan">pan</span><input type="range" class="pan" min="-1" max="1" step="0.05" value="${t.pan ?? 0}">
      </div>
      <div class="ctl"><span>bus</span><select class="bus"><option value="">(instrument default)</option>${S.buses.map((b) => `<option ${t.bus === b ? 'selected' : ''}>${b}</option>`).join('')}</select></div>`;
    d.addEventListener('click', (e) => { if (e.target.tagName === 'DIV' || e.target === d) { S.selTrack = t.id; S.rollTrack = t.id; renderAll(); } });
    d.querySelector('.name').onchange = (e) => mutate((p) => { trackById(t.id).name = e.target.value; });
    d.querySelector('.inst').onchange = (e) => mutate((p) => {
      const key = e.target.value; let id = key;
      if (!p.instruments[id]) p.instruments[id] = { preset: key, volume: 1.0 };
      trackById(t.id).instrument = id;
    });
    d.querySelector('.mute').onclick = () => mutate(() => { const x = trackById(t.id); x.mute = !x.mute; });
    d.querySelector('.solo').onclick = () => mutate(() => { const x = trackById(t.id); x.solo = !x.solo; });
    d.querySelector('.del').onclick = () => { if (confirm(`Delete track "${t.name}" and its clips?`)) mutate((p) => { p.tracks = p.tracks.filter((x) => x.id !== t.id); for (const s of p.sections) s.clips = s.clips.filter((c) => c.track !== t.id); }); };
    d.querySelector('.vol').onchange = (e) => mutate(() => { trackById(t.id).volume = +e.target.value; }, { render: false });
    d.querySelector('.pan').onchange = (e) => mutate(() => { trackById(t.id).pan = +e.target.value; }, { render: false });
    d.querySelector('.bus').onchange = (e) => mutate(() => { trackById(t.id).bus = e.target.value || null; }, { render: false });
    list.appendChild(d);
  }
}

function renderSections() {
  const list = $('section-list'); list.innerHTML = '';
  const colors = ['#e2552d', '#2f6fdf', '#2bb673', '#b04fd8', '#e0a019', '#14a3b8', '#d8467a'];
  P().sections.forEach((s, i) => {
    s.color = s.color || colors[i % colors.length];
    const d = document.createElement('div'); d.className = 'section-item';
    d.innerHTML = `<span class="swatch" style="background:${s.color}" title="Add to the end of the arrangement"></span>
      <input class="sname" value="${s.name}"> <input class="slen" type="number" min="1" step="1" value="${s.length}" title="Length in beats">
      <button class="edit" title="Open in piano roll">✎</button><button class="dup" title="Duplicate">⧉</button><button class="del" title="Delete">✕</button>`;
    d.querySelector('.swatch').onclick = () => mutate((p) => { p.arrangement.push({ section: s.id, start: arrangementEnd(), transpose: 0, volume: 1 }); });
    d.querySelector('.sname').onchange = (e) => mutate(() => { sectionById(s.id).name = e.target.value; });
    d.querySelector('.slen').onchange = (e) => mutate(() => { sectionById(s.id).length = Math.max(1, +e.target.value); });
    d.querySelector('.edit').onclick = () => { S.rollSection = s.id; switchView('roll'); };
    d.querySelector('.dup').onclick = () => mutate((p) => { const c = clone(s); c.id = newId('s', p.sections); c.name = s.name + ' copy'; c.color = null; p.sections.push(c); });
    d.querySelector('.del').onclick = () => { if (confirm(`Delete section "${s.name}"?`)) mutate((p) => { p.sections = p.sections.filter((x) => x.id !== s.id); p.arrangement = p.arrangement.filter((a) => a.section !== s.id); }); };
    list.appendChild(d);
  });
}

function renderTempoMeter() {
  const tt = $('tempo-table');
  tt.innerHTML = '<tr><th>beat</th><th>BPM</th><th>ramp</th><th></th></tr>' + P().tempo.map((t, i) =>
    `<tr><td><input type="number" step="1" data-i="${i}" data-k="beat" value="${t.beat}"></td><td><input type="number" step="1" data-i="${i}" data-k="bpm" value="${t.bpm}"></td>
     <td><input type="checkbox" data-i="${i}" data-k="ramp" ${t.ramp ? 'checked' : ''} title="Glide to this tempo from the previous change"></td><td><button data-i="${i}" class="del">✕</button></td></tr>`).join('');
  tt.querySelectorAll('input').forEach((el) => el.onchange = () => mutate((p) => { const t = p.tempo[+el.dataset.i]; t[el.dataset.k] = el.type === 'checkbox' ? el.checked : +el.value; }));
  tt.querySelectorAll('button.del').forEach((el) => el.onclick = () => mutate((p) => { if (p.tempo.length > 1) p.tempo.splice(+el.dataset.i, 1); }));
  const mt = $('meter-table');
  mt.innerHTML = '<tr><th>bar</th><th>num</th><th>den</th><th></th></tr>' + P().meter.map((m, i) =>
    `<tr><td><input type="number" min="1" data-i="${i}" data-k="bar" value="${m.bar}"></td><td><input type="number" min="1" data-i="${i}" data-k="num" value="${m.num}"></td>
     <td><select data-i="${i}" data-k="den">${[2, 4, 8, 16].map((d) => `<option ${d === m.den ? 'selected' : ''}>${d}</option>`).join('')}</select></td><td><button data-i="${i}" class="del">✕</button></td></tr>`).join('');
  mt.querySelectorAll('input,select').forEach((el) => el.onchange = () => mutate((p) => { p.meter[+el.dataset.i][el.dataset.k] = +el.value; }));
  mt.querySelectorAll('button.del').forEach((el) => el.onclick = () => mutate((p) => { if (p.meter.length > 1) p.meter.splice(+el.dataset.i, 1); }));
}

function renderSong() {
  const tun = P().tuning || { system: 'equal', a4: 440, root: 0 };
  $('tuning-system').innerHTML = S.tunings.map((t) => `<option ${t === tun.system ? 'selected' : ''}>${t}</option>`).join('');
  $('tuning-a4').value = tun.a4 ?? 440; $('tuning-root').value = tun.root ?? 0;
  $('sample-rate').value = P().sample_rate; $('seed').value = P().seed;
}

// ---------------------------------------------------------------------------
// Arranger canvas
// ---------------------------------------------------------------------------
const ARR = { pxPerBeat: 8, laneH: 18, top: 28, drag: null };
function fitCanvas(c) { const r = c.getBoundingClientRect(), d = window.devicePixelRatio || 1; c.width = Math.max(10, r.width * d); c.height = Math.max(10, r.height * d); const g = c.getContext('2d'); g.setTransform(d, 0, 0, d, 0, 0); return [g, r.width, r.height]; }

function drawArrange() {
  const c = $('arrange-canvas'); if (!c.offsetParent) return;
  const end = Math.max(arrangementEnd() + 16, 64);
  const box = $('arrange-scroll');
  if (ARR.zoom == null) ARR.zoom = 8;                       // pixels per beat; the view scrolls sideways when wider than the window
  ARR.pxPerBeat = ARR.zoom;
  c.style.width = Math.max(box.clientWidth, Math.ceil(20 + end * ARR.pxPerBeat)) + 'px';
  const [g, W, H] = fitCanvas(c);
  const px = (b) => 10 + b * ARR.pxPerBeat;
  g.clearRect(0, 0, W, H);
  g.font = '11px system-ui'; g.fillStyle = css('--muted');
  for (const bs of barStarts(end)) {
    g.strokeStyle = css('--grid-bar'); g.beginPath(); g.moveTo(px(bs.pos), 18); g.lineTo(px(bs.pos), H); g.stroke();
    if (bs.bar === 1 || bs.m.bar === bs.bar || ARR.pxPerBeat * bs.len > 30) g.fillText(bs.bar + (bs.m.bar === bs.bar ? ` (${bs.m.num}/${bs.m.den})` : ''), px(bs.pos) + 2, 12);
  }
  // tempo lane
  g.fillStyle = css('--muted');
  for (const t of tempoChanges()) g.fillText(`♩=${Math.round(t.bpm)}${t.ramp ? '↗' : ''}`, px(t.beat) + 2, 24);
  const tracks = P().tracks; const lanes = Math.max(1, tracks.length);
  const bh = Math.max(40, lanes * 8 + 20);
  P().arrangement.forEach((a, i) => {
    const s = sectionById(a.section); if (!s) return;
    const x = px(a.start), w = s.length * ARR.pxPerBeat, y = ARR.top + 10;
    g.fillStyle = s.color || '#888'; g.globalAlpha = S.arrSel === i ? 1 : 0.8;
    g.fillRect(x, y, w - 1, bh); g.globalAlpha = 1;
    g.fillStyle = '#fff'; g.fillText(s.name + (a.transpose ? ` (${a.transpose > 0 ? '+' : ''}${a.transpose})` : ''), x + 3, y + 12);
    // mini notes per track
    tracks.forEach((t, ti) => {
      const cl = s.clips.find((c) => c.track === t.id); if (!cl) return;
      const ly = y + 16 + ti * ((bh - 20) / lanes);
      g.fillStyle = 'rgba(255,255,255,0.85)';
      for (const n of cl.notes) g.fillRect(x + (cl.start + n.t) * ARR.pxPerBeat, ly, Math.max(1, n.d * ARR.pxPerBeat), Math.max(2, (bh - 24) / lanes - 1));
    });
    if (S.arrSel === i) { g.strokeStyle = css('--sel'); g.lineWidth = 2; g.strokeRect(x, y, w - 1, bh); g.lineWidth = 1; }
  });
  drawPlayheadArr(g, H, px);
}
function drawPlayheadArr(g, H, px) {
  if (!S.audio.playing) return;
  const b = currentBeat(); g.strokeStyle = css('--sel'); g.beginPath(); g.moveTo(px(b), 0); g.lineTo(px(b), H); g.stroke();
  const box = $('arrange-scroll'), x = px(b);       // keep the playhead in view while playing
  if (x < box.scrollLeft || x > box.scrollLeft + box.clientWidth - 40) box.scrollLeft = Math.max(0, x - 60);
}
function arrHit(x, y) {
  const b = (x - 10) / ARR.pxPerBeat;
  for (let i = P().arrangement.length - 1; i >= 0; i--) { const a = P().arrangement[i], s = sectionById(a.section); if (s && b >= a.start && b < a.start + s.length && y > ARR.top) return i; }
  return -1;
}
function snapToBar(beat) { let best = 0, bd = Infinity; for (const bs of barStarts(beat + 64)) { const d = Math.abs(bs.pos - beat); if (d < bd) { bd = d; best = bs.pos; } } return best; }
function setupArrange() {
  const c = $('arrange-canvas');
  const zoom = (f) => { const box = $('arrange-scroll'), mid = (box.scrollLeft + box.clientWidth / 2 - 10) / ARR.pxPerBeat; ARR.zoom = Math.max(1, Math.min(64, ARR.zoom * f)); drawArrange(); box.scrollLeft = Math.max(0, 10 + mid * ARR.zoom - box.clientWidth / 2); };
  $('arr-zoom-in').onclick = () => zoom(1.5); $('arr-zoom-out').onclick = () => zoom(1 / 1.5);
  $('arr-fit').onclick = () => { ARR.zoom = Math.max(1, ($('arrange-scroll').clientWidth - 20) / Math.max(arrangementEnd() + 16, 64)); drawArrange(); };
  c.addEventListener('mousedown', (e) => {
    const r = c.getBoundingClientRect(), x = e.clientX - r.left, y = e.clientY - r.top, i = arrHit(x, y);
    S.arrSel = i >= 0 ? i : null; renderArrInspector(); drawArrange();
    if (i >= 0 && e.button === 0) ARR.drag = { i, x0: x, start0: P().arrangement[i].start, snapshot: JSON.stringify(P()) };
  });
  c.addEventListener('mousemove', (e) => {
    if (!ARR.drag) return; const r = c.getBoundingClientRect(), x = e.clientX - r.left;
    const nb = snapToBar(Math.max(0, ARR.drag.start0 + (x - ARR.drag.x0) / ARR.pxPerBeat));
    P().arrangement[ARR.drag.i].start = nb; drawArrange();
  });
  window.addEventListener('mouseup', () => { if (ARR.drag) { if (ARR.drag.snapshot !== JSON.stringify(P())) { S.undo.push(ARR.drag.snapshot); S.redo = []; saveDraft(); } ARR.drag = null; renderArrInspector(); } });
  c.addEventListener('contextmenu', (e) => { e.preventDefault(); const r = c.getBoundingClientRect(), i = arrHit(e.clientX - r.left, e.clientY - r.top); if (i >= 0) mutate((p) => { p.arrangement.splice(i, 1); S.arrSel = null; }); });
  c.addEventListener('dblclick', (e) => { const r = c.getBoundingClientRect(), i = arrHit(e.clientX - r.left, e.clientY - r.top); if (i >= 0) { S.rollSection = P().arrangement[i].section; switchView('roll'); } });
}
function renderArrInspector() {
  const d = $('arr-inspector'); d.innerHTML = '';
  if (S.arrSel == null || !P().arrangement[S.arrSel]) return;
  const a = P().arrangement[S.arrSel], s = sectionById(a.section);
  const [bar, bt] = barBeatOf(a.start);
  d.innerHTML = `<h3>${s ? s.name : a.section} at bar ${bar}${bt > 1.001 ? ':' + bt.toFixed(2) : ''}</h3>
    <label>Start (beats) <input type="number" id="ai-start" value="${a.start}" step="1"></label>
    <label>Transpose (semitones) <input type="number" id="ai-tr" value="${a.transpose || 0}" step="1"></label>
    <label>Volume <input type="number" id="ai-vol" value="${a.volume ?? 1}" step="0.05" min="0"></label>`;
  $('ai-start').onchange = (e) => mutate(() => { a.start = Math.max(0, +e.target.value); });
  $('ai-tr').onchange = (e) => mutate(() => { a.transpose = +e.target.value; });
  $('ai-vol').onchange = (e) => mutate(() => { a.volume = +e.target.value; });
}

// ---------------------------------------------------------------------------
// Piano roll
// ---------------------------------------------------------------------------
const ROLL = { keyW: 46, rowH: 12, lo: 24, hi: 96, scrollY: 0, scrollX: 0, drag: null };
function renderRollSelectors() {
  if (!S.rollSection && P().sections.length) S.rollSection = P().sections[0].id;
  if (!S.rollTrack && P().tracks.length) S.rollTrack = P().tracks[0].id;
  $('roll-section').innerHTML = P().sections.map((s) => `<option value="${s.id}" ${s.id === S.rollSection ? 'selected' : ''}>${s.name}</option>`).join('');
  $('roll-track').innerHTML = P().tracks.map((t) => `<option value="${t.id}" ${t.id === S.rollTrack ? 'selected' : ''}>${t.name}</option>`).join('');
}
const pxPerBeat = () => +$('roll-zoom').value;
const snapVal = () => +$('roll-snap').value;
const snap = (b) => { const s = snapVal(); return s > 0 ? Math.round(b / s) * s : b; };
function rollClip(create = false) { return S.rollSection && S.rollTrack ? clipFor(S.rollSection, S.rollTrack, create) : null; }

function drawRoll() {
  const c = $('roll-canvas'); if (!c.offsetParent) return;
  const [g, W, H] = fitCanvas(c);
  const s = sectionById(S.rollSection), t = trackById(S.rollTrack);
  g.clearRect(0, 0, W, H);
  if (!s || !t) { g.fillStyle = css('--muted'); g.fillText('Add a track and a section to start writing notes.', 20, 30); return; }
  const drums = isDrumTrack(t);
  const ppb = pxPerBeat(), rh = drums ? 40 : ROLL.rowH;
  const rows = drums ? 1 : ROLL.hi - ROLL.lo + 1;
  const yOf = (m) => drums ? 20 : (ROLL.hi - m) * rh - ROLL.scrollY;
  const xOf = (b) => ROLL.keyW + b * ppb - ROLL.scrollX;
  // rows
  for (let i = 0; i < rows; i++) {
    const m = ROLL.hi - i, y = drums ? 20 : i * rh - ROLL.scrollY;
    if (y < -rh || y > H) continue;
    const black = [1, 3, 6, 8, 10].includes(((m % 12) + 12) % 12);
    g.fillStyle = black && !drums ? css('--black-key') : css('--panel'); g.fillRect(ROLL.keyW, y, W, rh);
    g.strokeStyle = css('--grid'); g.beginPath(); g.moveTo(ROLL.keyW, y + rh); g.lineTo(W, y + rh); g.stroke();
    g.fillStyle = css('--muted'); g.font = '10px system-ui';
    if (drums) g.fillText('hits', 6, y + 24); else if (m % 12 === 0 || rh >= 14) g.fillText(noteName(m), 4, y + rh - 2);
  }
  // beat grid
  const sn = snapVal() || 0.25;
  for (let b = 0; b <= s.length + 1e-9; b += sn) {
    const x = xOf(b); if (x < ROLL.keyW || x > W) continue;
    const isBeat = Math.abs(b - Math.round(b)) < 1e-6;
    g.strokeStyle = isBeat ? css('--grid-bar') : css('--grid'); g.beginPath(); g.moveTo(x, 0); g.lineTo(x, H); g.stroke();
  }
  g.fillStyle = 'rgba(0,0,0,0.12)'; g.fillRect(xOf(s.length), 0, W, H);
  // notes
  const cl = rollClip(); if (cl) {
    cl.notes.forEach((n, i) => {
      const x = xOf(cl.start + n.t), y = yOf(drums ? 0 : n.p), w = Math.max(3, n.d * ppb);
      const sel = S.selNotes.has(i);
      g.globalAlpha = 0.35 + 0.65 * (n.v ?? 0.8);
      g.fillStyle = sel ? css('--note-sel') : css('--note'); g.fillRect(x, y + 1, w, rh - 2); g.globalAlpha = 1;
      g.strokeStyle = sel ? css('--note-sel') : 'rgba(0,0,0,0.35)'; g.strokeRect(x + 0.5, y + 1.5, w - 1, rh - 3);
      g.fillStyle = '#fff'; g.font = '9px system-ui';
      const marks = (n.profile ? n.profile + ' ' : '') + (n.legato ? '⌒' : '') + (n.bend ? '↗' : '') + (n.vibrato ? '〰' : '');
      if (w > 18 && rh >= 10) g.fillText(drums ? (n.profile || '') : (n.lyric ? '“' + n.lyric + '” ' : '') + noteName(n.p) + ' ' + marks, x + 2, y + rh - 3);
    });
  }
  // playhead
  if (S.audio.playing) {
    const b = currentBeat() - sectionStartForPlayback(); if (b >= 0 && b <= s.length) { g.strokeStyle = css('--sel'); g.beginPath(); g.moveTo(xOf(b), 0); g.lineTo(xOf(b), H); g.stroke(); }
  }
  drawVel();
}

function drawVel() {
  const c = $('vel-canvas'); if (!c.offsetParent) return;
  const [g, W, H] = fitCanvas(c); g.clearRect(0, 0, W, H);
  const cl = rollClip(); if (!cl) return; const ppb = pxPerBeat();
  g.fillStyle = css('--muted'); g.font = '10px system-ui'; g.fillText('velocity', 4, 12);
  cl.notes.forEach((n, i) => {
    const x = ROLL.keyW + (cl.start + n.t) * ppb - ROLL.scrollX, h = (n.v ?? 0.8) * (H - 6);
    g.fillStyle = S.selNotes.has(i) ? css('--note-sel') : css('--note'); g.fillRect(x, H - h, 4, h);
  });
}

function rollHit(x, y) {
  const cl = rollClip(); if (!cl) return { i: -1 };
  const t = trackById(S.rollTrack), drums = isDrumTrack(t), ppb = pxPerBeat(), rh = drums ? 40 : ROLL.rowH;
  for (let i = cl.notes.length - 1; i >= 0; i--) {
    const n = cl.notes[i], nx = ROLL.keyW + (cl.start + n.t) * ppb - ROLL.scrollX, ny = drums ? 20 : (ROLL.hi - n.p) * rh - ROLL.scrollY, w = Math.max(3, n.d * ppb);
    if (x >= nx && x <= nx + w && y >= ny && y <= ny + rh) return { i, edge: x > nx + w - 6 };
  }
  return { i: -1 };
}
function posToNote(x, y) {
  const t = trackById(S.rollTrack), drums = isDrumTrack(t), cl = rollClip();
  const beat = (x - ROLL.keyW + ROLL.scrollX) / pxPerBeat() - (cl ? cl.start : 0);
  const p = drums ? (instOfTrack(t)?.ref_midi ?? 36) : ROLL.hi - Math.floor((y + ROLL.scrollY) / ROLL.rowH);
  return { beat, p };
}

function setupRoll() {
  const c = $('roll-canvas');
  c.addEventListener('mousedown', (e) => {
    c.focus();
    const r = c.getBoundingClientRect(), x = e.clientX - r.left, y = e.clientY - r.top;
    if (x < ROLL.keyW) { const { p } = posToNote(x, y); audition(trackById(S.rollTrack), p, 0.8); return; }
    const hit = rollHit(x, y), snapshot = JSON.stringify(P());
    if (hit.i >= 0) {
      if (e.shiftKey) { S.selNotes.has(hit.i) ? S.selNotes.delete(hit.i) : S.selNotes.add(hit.i); }
      else if (!S.selNotes.has(hit.i)) S.selNotes = new Set([hit.i]);
      const cl = rollClip();
      ROLL.drag = { mode: hit.edge ? 'resize' : 'move', x0: x, y0: y, snapshot, orig: [...S.selNotes].map((i) => ({ i, ...cl.notes[i] })) };
    } else {
      const { beat, p } = posToNote(x, y); const s = sectionById(S.rollSection);
      if (beat < 0 || beat >= s.length) { S.selNotes.clear(); drawRoll(); renderNoteInspector(); return; }
      const cl = rollClip(true);
      const dur = snapVal() > 0 ? snapVal() : 0.25;
      cl.notes.push({ t: Math.max(0, snap(Math.floor(beat / (snapVal() || 0.25)) * (snapVal() || 0.25))), p, d: dur, v: 0.8 });
      S.selNotes = new Set([cl.notes.length - 1]);
      ROLL.drag = { mode: 'resize', x0: x, y0: y, snapshot, orig: [{ i: cl.notes.length - 1, ...cl.notes[cl.notes.length - 1] }], created: true };
      audition(trackById(S.rollTrack), p, 0.8);
    }
    drawRoll(); renderNoteInspector();
  });
  c.addEventListener('mousemove', (e) => {
    const r = c.getBoundingClientRect(), x = e.clientX - r.left, y = e.clientY - r.top;
    if (!ROLL.drag) { const h = rollHit(x, y); c.style.cursor = h.i >= 0 ? (h.edge ? 'ew-resize' : 'move') : 'crosshair'; return; }
    const cl = rollClip(), dB = (x - ROLL.drag.x0) / pxPerBeat(), drums = isDrumTrack(trackById(S.rollTrack));
    const dP = drums ? 0 : -Math.round((y - ROLL.drag.y0) / ROLL.rowH);
    for (const o of ROLL.drag.orig) {
      const n = cl.notes[o.i];
      if (ROLL.drag.mode === 'move') { n.t = Math.max(0, snap(o.t + dB)); n.p = Math.min(127, Math.max(0, o.p + dP)); }
      else { const s = snapVal(); n.d = Math.max(s > 0 ? s : 0.05, snap(o.t + o.d + dB) - o.t); }
    }
    drawRoll();
  });
  window.addEventListener('mouseup', () => {
    if (!ROLL.drag) return;
    const d = ROLL.drag; ROLL.drag = null;
    if (d.snapshot !== JSON.stringify(P())) { S.undo.push(d.snapshot); S.redo = []; saveDraft(); }
    const cl = rollClip(); if (cl && d.mode === 'move' && d.orig.length === 1) { const n = cl.notes[d.orig[0].i]; if (n.p !== d.orig[0].p) audition(trackById(S.rollTrack), n.p, n.v ?? 0.8); }
    renderNoteInspector(); drawArrange();
  });
  c.addEventListener('wheel', (e) => {
    e.preventDefault();
    if (e.shiftKey || Math.abs(e.deltaX) > Math.abs(e.deltaY)) ROLL.scrollX = Math.max(0, ROLL.scrollX + (e.deltaX || e.deltaY));
    else ROLL.scrollY = Math.max(0, Math.min((ROLL.hi - ROLL.lo + 1) * ROLL.rowH - c.clientHeight, ROLL.scrollY + e.deltaY));
    drawRoll();
  }, { passive: false });
  c.addEventListener('keydown', (e) => {
    const cl = rollClip(); if (!cl) return;
    if (e.key === 'Delete' || e.key === 'Backspace') { e.preventDefault(); mutate(() => { cl.notes = cl.notes.filter((_, i) => !S.selNotes.has(i)); S.selNotes.clear(); }); }
    else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') { e.preventDefault(); const d = (e.key === 'ArrowUp' ? 1 : -1) * (e.shiftKey ? 12 : 1); mutate(() => { for (const i of S.selNotes) cl.notes[i].p += d; }); }
    else if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') { e.preventDefault(); const d = (e.key === 'ArrowRight' ? 1 : -1) * (snapVal() || 0.25); mutate(() => { for (const i of S.selNotes) cl.notes[i].t = Math.max(0, cl.notes[i].t + d); }); }
    else if ((e.ctrlKey || e.metaKey) && e.key === 'a') { e.preventDefault(); S.selNotes = new Set(cl.notes.map((_, i) => i)); drawRoll(); renderNoteInspector(); }
    else if ((e.ctrlKey || e.metaKey) && e.key === 'c') { S.clipboard = [...S.selNotes].map((i) => clone(cl.notes[i])); toast(`Copied ${S.clipboard.length} note(s)`); }
    else if ((e.ctrlKey || e.metaKey) && e.key === 'v' && S.clipboard.length) {
      e.preventDefault(); const t0 = Math.min(...S.clipboard.map((n) => n.t)), endSel = cl.notes.length ? Math.max(...[...S.selNotes].map((i) => cl.notes[i].t + cl.notes[i].d), 0) : 0;
      mutate(() => { const base = cl.notes.length; for (const n of S.clipboard) cl.notes.push({ ...clone(n), t: n.t - t0 + endSel }); S.selNotes = new Set(S.clipboard.map((_, k) => base + k)); });
    }
  });
  // velocity lane
  const vc = $('vel-canvas'); let vdrag = null;
  const setVel = (e) => {
    const cl = rollClip(); if (!cl) return; const r = vc.getBoundingClientRect(), x = e.clientX - r.left, v = Math.max(0.02, Math.min(1, 1 - (e.clientY - r.top) / r.height));
    const ppb = pxPerBeat(); let best = -1, bd = 8;
    cl.notes.forEach((n, i) => { const nx = ROLL.keyW + (cl.start + n.t) * ppb - ROLL.scrollX, d = Math.abs(x - nx); if (d < bd && (!S.selNotes.size || S.selNotes.has(i) || true)) { bd = d; best = i; } });
    if (best >= 0) { cl.notes[best].v = Math.round(v * 100) / 100; drawRoll(); }
  };
  vc.addEventListener('mousedown', (e) => { vdrag = JSON.stringify(P()); setVel(e); });
  vc.addEventListener('mousemove', (e) => { if (vdrag) setVel(e); });
  window.addEventListener('mouseup', () => { if (vdrag) { if (vdrag !== JSON.stringify(P())) { S.undo.push(vdrag); saveDraft(); } vdrag = null; renderNoteInspector(); } });
  $('roll-section').onchange = (e) => { S.rollSection = e.target.value; S.selNotes.clear(); renderAll(); };
  $('roll-track').onchange = (e) => { S.rollTrack = e.target.value; S.selTrack = e.target.value; S.selNotes.clear(); renderAll(); };
  $('roll-zoom').oninput = drawRoll; $('roll-snap').onchange = drawRoll;
  $('btn-roll-play-clip').onclick = () => playSection(true);
  // initial vertical scroll around C3–C5
  ROLL.scrollY = (ROLL.hi - 76) * ROLL.rowH;
}

const parsePairs = (s) => s.trim() ? s.split(',').map((x) => x.trim().split(/[:\s]+/)).map(([a, b]) => [+a, isNaN(+b) ? b : +b]) : null;
const fmtPairs = (v) => v ? v.map(([a, b]) => `${a}:${b}`).join(', ') : '';

function renderNoteInspector() {
  const d = $('note-inspector'), cl = rollClip(), t = trackById(S.rollTrack);
  if (!cl || !S.selNotes.size) { d.innerHTML = '<h3>Note</h3><p class="hint">Select notes to edit their articulation, vibrato, bends and glides.</p>'; return; }
  const idx = [...S.selNotes], n = cl.notes[idx[0]], inst = instOfTrack(t);
  const profs = ['(inherit)'].concat(inst ? inst.profiles.filter((p) => p !== 'default').concat(['default']) : []);
  const vib = n.vibrato || null;
  d.innerHTML = `<h3>${idx.length > 1 ? idx.length + ' notes' : noteName(n.p) + ' @ beat ' + n.t}</h3>
    <label>Pitch (MIDI, fractional ok) <input type="number" id="ni-p" step="0.25" value="${n.p}"></label>
    <label>Start / length (beats) <span><input type="number" id="ni-t" step="0.25" value="${n.t}"> <input type="number" id="ni-d" step="0.25" value="${n.d}"></span></label>
    <label>Velocity <input type="number" id="ni-v" min="0" max="1" step="0.05" value="${n.v ?? 0.8}"></label>
    <label>Profile <select id="ni-prof">${profs.map((p) => `<option ${p === (n.profile || '(inherit)') ? 'selected' : ''}>${p}</option>`).join('')}</select></label>
    <label>Legato (no re-attack) <input type="checkbox" id="ni-leg" ${n.legato ? 'checked' : ''}></label>
    <label>Glide (beats) <input type="number" id="ni-glide" min="0" step="0.05" value="${n.glide || 0}"></label>
    <label title="beat:cents pairs, e.g. 0:0, 0.25:200">Bend <input type="text" id="ni-bend" value="${fmtPairs(n.bend)}" placeholder="0:0, 0.25:200"></label>
    <label title="beat:profile pairs, e.g. 0:A, 1.5:I">Morph <input type="text" id="ni-morph" value="${fmtPairs(n.morph)}" placeholder="0:A, 1.5:I"></label>
    <label title="Sung syllable (voices): e.g. glo, ri, a — '_' continues the previous syllable; [s t r I ng s] gives phonemes">Lyric <input type="text" id="ni-lyric" value="${n.lyric ?? ''}" placeholder="la"></label>
    <label title="Lyric text for the whole clip, assigned to its notes in time order: hyphens split syllables, _ = melisma">Clip lyrics <span><input type="text" id="ni-cliplyrics" placeholder="Glo-ri-a in ex-cel-sis"> <button id="ni-cliplyrics-set">Set</button></span></label>
    <label>Vibrato <select id="ni-vibmode"><option value="inherit">inherit</option><option value="off">off</option><option value="on">custom</option></select></label>
    <div id="ni-vib" style="display:none">
      <label>rate (Hz) <input type="number" id="nv-rate" step="0.1" value="${vib?.rate ?? 5.5}"></label>
      <label>depth (¢) <input type="number" id="nv-depth" step="1" value="${vib?.depth ?? 25}"></label>
      <label>volume depth (dB) <input type="number" id="nv-ad" step="0.5" value="${vib?.amp_depth ?? 0}"></label>
      <label>delay / fade (beats) <span><input type="number" id="nv-delay" step="0.05" value="${vib?.delay ?? 0.25}"> <input type="number" id="nv-fade" step="0.05" value="${vib?.fade ?? 0.35}"></span></label>
      <label>drift (0–1) <input type="number" id="nv-drift" min="0" max="1" step="0.05" value="${vib?.drift ?? 0}"></label>
      <label>tempo sync (cycles/beat, 0=off) <input type="number" id="nv-sync" min="0" step="0.5" value="${vib?.sync ?? 0}"></label>
    </div>
    <button id="ni-audition">▶ Audition</button>`;
  const mode = !vib ? 'inherit' : (vib.depth === 0 && (vib.amp_depth ?? 0) === 0 ? 'off' : 'on');
  $('ni-vibmode').value = mode; $('ni-vib').style.display = mode === 'on' ? 'block' : 'none';
  const all = (fn) => mutate(() => { for (const i of idx) fn(cl.notes[i]); });
  $('ni-p').onchange = (e) => all((x) => { x.p = +e.target.value; });
  $('ni-t').onchange = (e) => all((x) => { x.t = Math.max(0, +e.target.value); });
  $('ni-d').onchange = (e) => all((x) => { x.d = Math.max(0.01, +e.target.value); });
  $('ni-v').onchange = (e) => all((x) => { x.v = +e.target.value; });
  $('ni-prof').onchange = (e) => all((x) => { if (e.target.value === '(inherit)') delete x.profile; else x.profile = e.target.value; });
  $('ni-leg').onchange = (e) => all((x) => { if (e.target.checked) x.legato = true; else delete x.legato; });
  $('ni-glide').onchange = (e) => all((x) => { if (+e.target.value > 0) x.glide = +e.target.value; else delete x.glide; });
  $('ni-bend').onchange = (e) => all((x) => { const v = parsePairs(e.target.value); if (v) x.bend = v; else delete x.bend; });
  $('ni-morph').onchange = (e) => all((x) => { const v = parsePairs(e.target.value); if (v) x.morph = v; else delete x.morph; });
  $('ni-lyric').onchange = (e) => all((x) => { const v = e.target.value.trim(); if (v) x.lyric = v; else delete x.lyric; });
  $('ni-cliplyrics-set').onclick = () => mutate(() => {
    // same rules as SynthEngine.with_lyrics: words by spaces, syllables by '-', '_' = melisma (legato)
    const syl = $('ni-cliplyrics').value.split(/\s+/).flatMap((w) => w.split('-')).map((s) => s.replace(/[^\p{L}_\[\] ]/gu, '')).filter((s) => s);
    const order = cl.notes.map((n, i) => i).sort((a, b) => cl.notes[a].t - cl.notes[b].t);
    order.forEach((i, k) => { if (k < syl.length) { cl.notes[i].lyric = syl[k]; if (syl[k] === '_') cl.notes[i].legato = true; } });
  });
  const setVib = () => all((x) => {
    const m = $('ni-vibmode').value;
    if (m === 'inherit') delete x.vibrato;
    else if (m === 'off') x.vibrato = { type: 'Vibrato', rate: 5, depth: 0, amp_rate: 5, amp_depth: 0, delay: 0, fade: 0, drift: 0, sync: 0 };
    else x.vibrato = { type: 'Vibrato', rate: +$('nv-rate').value, depth: +$('nv-depth').value, amp_rate: +$('nv-rate').value, amp_depth: +$('nv-ad').value, delay: +$('nv-delay').value, fade: +$('nv-fade').value, drift: +$('nv-drift').value, sync: +$('nv-sync').value };
  });
  $('ni-vibmode').onchange = setVib; d.querySelectorAll('#ni-vib input').forEach((el) => el.onchange = setVib);
  $('ni-audition').onclick = () => audition(t, n.p, n.v ?? 0.8, { profile: n.profile, duration: Math.min(4, beatToSec(n.d)), vibrato: n.vibrato, lyric: n.lyric, force: true });
}

function renderClipInspector() {
  const d = $('clip-inspector'), t = trackById(S.rollTrack), s = sectionById(S.rollSection);
  if (!t || !s) { d.innerHTML = ''; return; }
  const cl = rollClip(), inst = instOfTrack(t);
  d.innerHTML = `<h3>Clip: ${t.name} in ${s.name}</h3>
    <label title="beat:profile pairs — notes without their own profile use the latest keyswitch">Keyswitches <input type="text" id="ci-sw" value="${cl ? fmtPairs(cl.switches) : ''}" placeholder="0:palm_mute, 8:default"></label>
    <p class="hint">Profiles for ${inst ? inst.name : '?'}: ${inst ? inst.profiles.join(', ') : ''}</p>
    <label>Track vibrato <select id="ci-vib"><option value="inherit">instrument default</option><option value="off">off</option></select></label>
    <label>Mono (cut overlapping notes) <select id="ci-mono"><option value="">instrument default</option><option value="true">yes</option><option value="false">no</option></select></label>
    <button id="ci-clear">Clear clip</button>`;
  $('ci-vib').value = t.vibrato && t.vibrato.depth === 0 ? 'off' : 'inherit';
  $('ci-mono').value = t.mono == null ? '' : String(t.mono);
  $('ci-sw').onchange = (e) => mutate(() => { const c = rollClip(true); c.switches = parsePairs(e.target.value) || []; });
  $('ci-vib').onchange = (e) => mutate(() => { t.vibrato = e.target.value === 'off' ? { type: 'Vibrato', rate: 5, depth: 0, amp_rate: 5, amp_depth: 0, delay: 0, fade: 0, drift: 0, sync: 0 } : null; });
  $('ci-mono').onchange = (e) => mutate(() => { t.mono = e.target.value === '' ? null : e.target.value === 'true'; });
  $('ci-clear').onclick = () => { if (cl && confirm('Remove all notes in this clip?')) mutate(() => { cl.notes = []; S.selNotes.clear(); }); };
}

// ---------------------------------------------------------------------------
// Audio: audition & playback
// ---------------------------------------------------------------------------
function actx() { if (!S.audio.ctx) S.audio.ctx = new (window.AudioContext || window.webkitAudioContext)(); return S.audio.ctx; }
function b64ToBuf(b64) { const s = atob(b64), a = new Uint8Array(s.length); for (let i = 0; i < s.length; i++) a[i] = s.charCodeAt(i); return a.buffer; }
async function playBuffer(arrBuf) { const ctx = actx(); const buf = await ctx.decodeAudioData(arrBuf); const src = ctx.createBufferSource(); src.buffer = buf; src.connect(ctx.destination); src.start(); return src; }

async function audition(track, pitch, velocity, extra = {}) {
  if (!track || !$('roll-audition').checked && !extra.force) return;
  const def = P().instruments[track.instrument]; if (!def) return;
  const body = { instrument: def, pitch, velocity, duration: extra.duration ?? 0.6, profile: extra.profile ?? null, vibrato: extra.vibrato ?? null, lyric: extra.lyric ?? null, analyse: false };
  const key = JSON.stringify(body);
  try {
    let b64 = S.auditionCache.get(key);
    if (!b64) { const r = await postJSON('/api/audition', body); b64 = r.wav; S.auditionCache.set(key, b64); if (S.auditionCache.size > 300) S.auditionCache.delete(S.auditionCache.keys().next().value); }
    await playBuffer(b64ToBuf(b64));
  } catch (e) { toast('Audition failed: ' + e.message); }
}

function sectionStartForPlayback() { return S.audio.rangeFrom || 0; }
function currentBeat() { if (!S.audio.playing) return 0; const t = S.audio.ctx.currentTime - S.audio.t0; const len = S.audio.buffer ? S.audio.buffer.duration : 0; const tt = S.audio.loop && len ? t % len : t; return secToBeat(S.audio.startSec + tt); }

function stop() {
  S.audio.token = null;
  for (const src of (S.audio.srcs || []).concat(S.audio.src ? [S.audio.src] : [])) { try { src.stop(); } catch (e) { /* already stopped */ } }
  setProgress(null); S.audio.playing = false; S.audio.src = null; S.audio.srcs = []; cancelAnimationFrame(S.audio.raf); $('btn-play').textContent = '▶ Play';
  drawRoll(); drawArrange();
}
function startTicker() {
  const tick = () => { if (!S.audio.playing) return; const b = currentBeat(); const [bar, bt] = barBeatOf(b); $('position').textContent = `${bar}:${bt.toFixed(1)}`; drawRoll(); drawArrange(); S.audio.raf = requestAnimationFrame(tick); };
  tick();
}

// Whole-song playback streams: render a window, start playing it, and keep rendering the
// following windows a few seconds ahead. Each window is cut on exact sample boundaries
// with a pre-roll (so release/reverb tails and compressor state carry over) and a fixed gain.
async function playProgressive() {
  const WINDOW = 16, PREROLL = 4, AHEAD = 8;
  const ctx = actx(), token = {}, end = arrangementEnd();
  if (end <= 0) { toast('Nothing arranged yet — click a section to place it.'); return; }
  S.audio.token = token; S.audio.srcs = [];
  $('btn-play').textContent = '… rendering'; setProgress(0, 'Rendering song');
  let from = 0, gain = null, when = 0, first = true;
  const t0 = performance.now();
  try {
    while (S.audio.token === token) {
      const last = from + WINDOW >= end;
      const url = `/api/render?from=${from}` + (last ? '' : `&to=${from + WINDOW}`) + `&preroll=${from > 0 ? PREROLL : 0}` + (gain != null ? `&gain=${gain}` : '');
      const r = await api(url, { method: 'POST', body: JSON.stringify(P()) });
      if (S.audio.token !== token) return;
      gain = +r.headers.get('X-Gain'); const ended = r.headers.get('X-End') === '1';
      setProgress(Math.min(1, (from + WINDOW) / end), 'Rendering song');
      const ab = await ctx.decodeAudioData(await r.arrayBuffer());
      if (S.audio.token !== token) return;
      const src = ctx.createBufferSource(); src.buffer = ab; src.connect(ctx.destination);
      if (first) {
        when = ctx.currentTime + 0.05;
        Object.assign(S.audio, { playing: true, t0: when, startSec: 0, loop: false, buffer: null });
        $('btn-play').textContent = '■ Stop';
        $('render-info').textContent = `playing after ${(performance.now() - t0).toFixed(0)} ms (streaming)`;
        startTicker(); first = false;
      }
      src.start(when); S.audio.srcs.push(src); when += ab.duration;
      if (ended || last) { setProgress(null); src.onended = () => { if (S.audio.token === token) stop(); }; break; }
      from += WINDOW;
      while (S.audio.token === token && when - ctx.currentTime > AHEAD) await new Promise((res) => setTimeout(res, 200));
    }
  } catch (e) { setProgress(null); stop(); toast('Render failed: ' + e.message, 5000); }
}

async function renderRange(from, to, projectOverride) {
  const proj = projectOverride || P();
  const t0 = performance.now();
  const r = await api(`/api/render?from=${from}&to=${to}`, { method: 'POST', body: JSON.stringify(proj) });
  const buf = await r.arrayBuffer();
  $('render-info').textContent = `rendered in ${(performance.now() - t0).toFixed(0)} ms (engine ${(+r.headers.get('X-Render-Seconds') * 1000).toFixed(0)} ms)`;
  return { buf, startSec: +r.headers.get('X-Start-Seconds') };
}

async function playSection(clipOnly = false) {
  if (S.audio.playing || S.audio.token) { stop(); return; }
  if (!clipOnly && !$('play-section').checked) return playProgressive();
  try {
    const s = sectionById(S.rollSection); if (!s) return;
    const proj = clone(P()); proj.arrangement = [{ section: s.id, start: 0, transpose: 0, volume: 1 }];
    if (clipOnly) proj.tracks.forEach((t) => { t.solo = t.id === S.rollTrack; });
    $('btn-play').textContent = '… rendering';
    const { buf, startSec } = await renderRange(0, s.length, proj);
    const ctx = actx(); const ab = await ctx.decodeAudioData(buf);
    const src = ctx.createBufferSource(); src.buffer = ab; src.loop = $('play-loop').checked; src.connect(ctx.destination);
    src.onended = () => { if (S.audio.src === src) stop(); };
    Object.assign(S.audio, { src, srcs: [], buffer: ab, playing: true, t0: ctx.currentTime, startSec, loop: src.loop, rangeFrom: 0, token: {} });
    src.start(); $('btn-play').textContent = '■ Stop';
    startTicker();
  } catch (e) { stop(); toast('Render failed: ' + e.message, 5000); }
}

// ---------------------------------------------------------------------------
// Instrument designer
// ---------------------------------------------------------------------------
function renderDesignerSources() {
  const sel = $('des-source'), cur = sel.value;
  const projInst = Object.keys(P().instruments).map((id) => `<option value="proj:${id}">Project: ${id}</option>`).join('');
  const presets = S.presets.map((p) => `<option value="preset:${p.key}">Preset: ${p.name}</option>`).join('');
  sel.innerHTML = projInst + presets;
  if (cur && [...sel.options].some((o) => o.value === cur)) sel.value = cur;
  if (!S.des.def) loadDesigner(sel.value);
}
function loadDesigner(src) {
  if (!src) return;
  const [kind, id] = src.split(':');
  if (kind === 'proj') { S.des.def = clone(P().instruments[id]); S.des.id = id; }
  else { S.des.def = { preset: id, volume: 1.0 }; S.des.id = null; }
  S.des.profile = 'default';
  const p = S.presetByKey[S.des.def.preset];
  $('des-profile').innerHTML = (p ? p.profiles : ['default']).map((x) => `<option>${x}</option>`).join('');
  renderDesignerParams(); renderDesignerTables(); renderDesignerEffects(); buildKeyboard();
}
function getPath(obj, path) { let x = obj; for (const k of path.split('/')) { if (x == null) return undefined; x = Array.isArray(x) ? x[+k - 1] : x[k]; } return x; }
function setPath(obj, path, v) {
  const ks = path.split('/'); let x = obj;
  for (let i = 0; i < ks.length - 1; i++) { const k = Array.isArray(x) ? +ks[i] - 1 : ks[i]; if (x[k] == null) x[k] = /^\d+$/.test(ks[i + 1]) ? [] : {}; x = x[k]; }
  const last = ks[ks.length - 1]; if (Array.isArray(x)) x[+last - 1] = v; else x[last] = v;
}
function effectiveParams() {
  const p = S.presetByKey[S.des.def.preset]; const base = clone(p ? p.params : {});
  deepMerge(base, S.des.def.params || {});
  const prof = S.des.profile;
  if (prof !== 'default') {
    const pp = p && p.profile_params ? p.profile_params[prof] : null; if (pp) deepMerge(base, pp);
    const ov = (S.des.def.profiles || {})[prof]; if (ov) deepMerge(base, ov);
  }
  return base;
}
const modelOf = (eff, preset) => (typeof eff.model === 'string' ? eff.model.replace(/^:/, '') : (preset ? preset.model : 'additive'));
function designerTarget() {
  return S.des.profile === 'default' ? (S.des.def.params = S.des.def.params || {}) :
    ((S.des.def.profiles = S.des.def.profiles || {})[S.des.profile] = (S.des.def.profiles[S.des.profile] || {}));
}
function deepMerge(a, b) { for (const k in b) { if (b[k] && typeof b[k] === 'object' && !Array.isArray(b[k]) && a[k] && typeof a[k] === 'object' && !Array.isArray(a[k])) deepMerge(a[k], b[k]); else a[k] = clone(b[k]); } return a; }

function renderDesignerParams() {
  const box = $('des-params'); box.innerHTML = '';
  const p = S.presetByKey[S.des.def.preset]; if (!p) return;
  const eff = effectiveParams(), model = modelOf(eff, p);
  $('des-model').innerHTML = S.models.map((m) => `<option ${m === model ? 'selected' : ''}>${m}</option>`).join('');
  const schema = (S.schema[model] || []);
  for (const s of schema) {
    let v = getPath(eff, s.path); const present = typeof v === 'number';
    const toU = (x) => s.scale === 'log' ? Math.log(Math.max(x, s.min) / s.min) / Math.log(s.max / s.min) : (x - s.min) / (s.max - s.min);
    const fromU = (u) => s.scale === 'log' ? s.min * Math.pow(s.max / s.min, u) : s.min + u * (s.max - s.min);
    const row = document.createElement('div'); row.className = 'param'; row.title = s.help || '';
    row.innerHTML = `<span class="lbl">${s.label}</span><input type="range" min="0" max="1" step="0.001" value="${present ? toU(v) : 0.5}"><span class="val">${present ? (+v).toPrecision(3) : 'default'}</span>`;
    const r = row.querySelector('input');
    r.oninput = () => { row.querySelector('.val').textContent = fromU(+r.value).toPrecision(3); };
    r.onchange = () => {
      const nv = +fromU(+r.value).toPrecision(5), target = designerTarget(), top = s.path.split('/')[0];
      // copy the full top-level value (dicts/arrays) before setting a nested element
      if (s.path.includes('/') && target[top] == null) target[top] = clone(getPath(eff, top) ?? (/^\d+$/.test(s.path.split('/')[1]) ? [] : {}));
      setPath(target, s.path, nv);
      designerAudition(S.lastKey || (p.ref_midi || 60));
    };
    box.appendChild(row);
  }
}

// --- partial / mode / formant tables -------------------------------------------------
const TABLES = [
  { key: 'partials', title: 'Partials', cols: ['ratio', 'level dB', 'T60 ×'] },
  { key: 'modes', title: 'Modes', cols: ['ratio', 'level dB', 'T60 s'] },
  { key: 'formants', title: 'Formants', cols: ['Hz', 'bandwidth Hz', 'gain dB'] },
  { key: 'body', title: 'Body resonances', cols: ['Hz', 'bandwidth Hz', 'gain dB'] },
];
function renderDesignerTables() {
  const box = $('des-tables'); box.innerHTML = '';
  const eff = effectiveParams();
  for (const t of TABLES) {
    const rows = eff[t.key]; if (!Array.isArray(rows)) continue;
    const wrap = document.createElement('div');
    wrap.innerHTML = `<h3>${t.title}</h3><table><tr>${t.cols.map((c) => `<th>${c}</th>`).join('')}<th></th></tr>` +
      rows.map((r, i) => `<tr>${t.cols.map((_, j) => `<td><input type="number" step="any" data-i="${i}" data-j="${j}" value="${r[j] ?? ''}"></td>`).join('')}<td><button data-del="${i}">✕</button></td></tr>`).join('') +
      `</table><button class="add">+ row</button>`;
    const commit = (fn) => { const cur = clone(effectiveParams()[t.key]); fn(cur); designerTarget()[t.key] = cur; renderDesignerTables(); designerAudition(S.lastKey || 60); };
    wrap.querySelectorAll('input').forEach((el) => el.onchange = () => commit((cur) => { cur[+el.dataset.i][+el.dataset.j] = el.value === '' ? null : +el.value; }));
    wrap.querySelectorAll('button[data-del]').forEach((el) => el.onclick = () => commit((cur) => cur.splice(+el.dataset.del, 1)));
    wrap.querySelector('.add').onclick = () => commit((cur) => cur.push(clone(cur[cur.length - 1] || t.cols.map(() => 0))));
    box.appendChild(wrap);
  }
  if (!box.children.length) box.innerHTML = '<h3>Partials / modes</h3><p class="hint">This model has no editable partial table — use the sliders.</p>';
}

// --- effects chain ------------------------------------------------------------------
function currentEffects() { const p = S.presetByKey[S.des.def.preset]; return clone(S.des.def.effects || (p ? p.effects : []) || []); }
function renderDesignerEffects() {
  const box = $('des-effects'); box.innerHTML = '';
  $('des-fx-add').innerHTML = Object.keys(S.fxTemplates).sort().map((k) => `<option>${k}</option>`).join('');
  const fx = currentEffects();
  fx.forEach((e, i) => {
    const d = document.createElement('div'); d.className = 'fx';
    const fields = Object.entries(e).filter(([k]) => k !== 'type');
    d.innerHTML = `<div class="head"><span>${i + 1}. ${e.type}</span><span><button data-up>↑</button><button data-del>✕</button></span></div><div class="fields">` +
      fields.map(([k, v]) => `<label>${k} <input data-k="${k}" value='${typeof v === 'object' ? JSON.stringify(v) : v}'></label>`).join('') + '</div>';
    const save = (list) => { S.des.def.effects = list; renderDesignerEffects(); designerAudition(S.lastKey || 60); };
    d.querySelectorAll('input').forEach((el) => el.onchange = () => {
      const list = currentEffects(); const k = el.dataset.k; let v = el.value;
      try { v = JSON.parse(v); } catch (err) { /* keep as string, e.g. ":closed_4x12" */ }
      list[i][k] = v; save(list);
    });
    d.querySelector('[data-del]').onclick = () => { const list = currentEffects(); list.splice(i, 1); save(list); };
    d.querySelector('[data-up]').onclick = () => { if (!i) return; const list = currentEffects(); [list[i - 1], list[i]] = [list[i], list[i - 1]]; save(list); };
    box.appendChild(d);
  });
  if (!fx.length) box.innerHTML = '<p class="hint">No insert effects.</p>';
}

function buildKeyboard() {
  const kb = $('keyboard'); kb.innerHTML = '';
  const p = S.presetByKey[S.des.def.preset]; const ref = Math.round(p ? p.ref_midi : 60);
  const lo = p && p.percussion ? ref : ref - 12, hi = p && p.percussion ? ref : ref + 12;
  for (let m = lo; m <= hi; m++) {
    const k = document.createElement('div'); const black = [1, 3, 6, 8, 10].includes(m % 12);
    k.className = 'key' + (black ? ' black' : ''); k.textContent = black ? '' : noteName(m);
    k.onmousedown = () => { k.classList.add('down'); S.lastKey = m; designerAudition(m); };
    k.onmouseup = k.onmouseleave = () => k.classList.remove('down');
    kb.appendChild(k);
  }
}

async function designerAudition(m) {
  try {
    const body = { instrument: S.des.def, pitch: m, velocity: +$('des-vel').value, duration: +$('des-dur').value,
                   profile: S.des.profile === 'default' ? null : S.des.profile, analyse: true };
    const r = await postJSON('/api/audition', body);
    $('des-info').textContent = `${noteName(m)} · render ${r.render_ms} ms · centroid ${Math.round(r.centroid)} Hz`;
    playBuffer(b64ToBuf(r.wav));
    drawSpectrum(r.spectrum); drawEnvelope(r.envelope); drawSpectrogram(r.spectrogram);
  } catch (e) { toast('Audition failed: ' + e.message); }
}

function plotAxes(g, W, H) { g.clearRect(0, 0, W, H); g.strokeStyle = css('--grid'); g.fillStyle = css('--muted'); g.font = '10px system-ui'; }
function drawSpectrum(sp) {
  const [g, W, H] = fitCanvas($('spec-canvas')); plotAxes(g, W, H);
  const lx = (f) => 30 + (Math.log10(f) - Math.log10(20)) / (Math.log10(20000) - Math.log10(20)) * (W - 40);
  const ly = (db) => 8 + (-db / 80) * (H - 24);
  for (const f of [50, 100, 200, 500, 1000, 2000, 5000, 10000]) { g.beginPath(); g.moveTo(lx(f), 0); g.lineTo(lx(f), H - 14); g.stroke(); g.fillText(f >= 1000 ? f / 1000 + 'k' : f, lx(f) - 8, H - 2); }
  for (const db of [0, -20, -40, -60]) { g.beginPath(); g.moveTo(30, ly(db)); g.lineTo(W, ly(db)); g.stroke(); g.fillText(db, 4, ly(db) + 3); }
  g.strokeStyle = css('--accent'); g.lineWidth = 1.5; g.beginPath();
  sp.f.forEach((f, i) => { const x = lx(f), y = ly(Math.max(-80, sp.db[i])); i ? g.lineTo(x, y) : g.moveTo(x, y); }); g.stroke(); g.lineWidth = 1;
}
function drawSpectrogram(sg) {
  if (!sg) return;
  const [g, W, H] = fitCanvas($('sgram-canvas')); g.clearRect(0, 0, W, H);
  const nf = sg.db.length, nb = sg.f_edges.length - 1, cw = (W - 34) / Math.max(nf, 1), ch = (H - 16) / nb;
  const col = (v) => { const x = Math.max(0, Math.min(1, (v + 80) / 80)); return `rgb(${Math.round(255 * Math.min(1, x * 1.6))},${Math.round(255 * Math.max(0, x * 1.5 - 0.5))},${Math.round(90 * (1 - x) + 40 * x)})`; };
  for (let j = 0; j < nf; j++) for (let b = 0; b < nb; b++) { g.fillStyle = col(sg.db[j][b]); g.fillRect(34 + j * cw, H - 16 - (b + 1) * ch, Math.ceil(cw), Math.ceil(ch)); }
  g.fillStyle = css('--muted'); g.font = '10px system-ui';
  for (const f of [100, 1000, 10000]) { const b = Math.log(f / sg.f_edges[0]) / Math.log(sg.f_edges[nb] / sg.f_edges[0]) * nb; g.fillText(f >= 1000 ? f / 1000 + 'k' : f, 2, H - 16 - b * ch + 3); }
  g.fillText((nf * sg.dt).toFixed(2) + ' s', W - 40, H - 2);
}
function drawEnvelope(env) {
  const [g, W, H] = fitCanvas($('env-canvas')); plotAxes(g, W, H);
  const n = env.db.length, T = n * env.dt;
  const lx = (t) => 30 + t / T * (W - 40), ly = (db) => 8 + (-db / 80) * (H - 24);
  for (const db of [0, -20, -40, -60]) { g.beginPath(); g.moveTo(30, ly(db)); g.lineTo(W, ly(db)); g.stroke(); g.fillText(db, 4, ly(db) + 3); }
  g.fillText(T.toFixed(2) + ' s', W - 40, H - 2);
  g.strokeStyle = css('--accent'); g.lineWidth = 1.5; g.beginPath();
  env.db.forEach((d, i) => { const x = lx(i * env.dt), y = ly(d); i ? g.lineTo(x, y) : g.moveTo(x, y); }); g.stroke(); g.lineWidth = 1;
}

function setupDesigner() {
  $('des-source').onchange = (e) => loadDesigner(e.target.value);
  $('des-profile').onchange = (e) => { S.des.profile = e.target.value; renderDesignerParams(); renderDesignerTables(); };
  $('des-model').onchange = (e) => {
    const p = S.presetByKey[S.des.def.preset], t = designerTarget();
    if (p && e.target.value === p.model && S.des.profile === 'default') delete t.model; else t.model = ':' + e.target.value;
    renderDesignerParams(); renderDesignerTables(); designerAudition(S.lastKey || (p ? p.ref_midi : 60));
  };
  $('btn-des-fx-add').onclick = () => { const list = currentEffects(); list.push(clone(S.fxTemplates[$('des-fx-add').value])); S.des.def.effects = list; renderDesignerEffects(); designerAudition(S.lastKey || 60); };
  $('btn-des-reset').onclick = () => { S.des.def = { preset: S.des.def.preset, volume: S.des.def.volume ?? 1 }; renderDesignerParams(); renderDesignerTables(); renderDesignerEffects(); };
  $('btn-des-apply').onclick = () => {
    let id = S.des.id || prompt('Name for this instrument in the project:', S.des.def.preset + '_custom'); if (!id) return;
    mutate((p) => { p.instruments[id] = clone(S.des.def); });
    S.des.id = id; $('des-source').value = 'proj:' + id; toast(`Saved instrument "${id}" — choose it for a track in the track list.`);
  };
}

// ---------------------------------------------------------------------------
// Mixer & master
// ---------------------------------------------------------------------------
function renderMixer() {
  const mx = P().mixer, box = $('bus-table');
  if (!mx) { box.innerHTML = '<p class="hint">Using the default mixer (family buses → shared room reverb). Press “Customize mixer” to edit it.</p>'; }
  else {
    box.innerHTML = '<table><tr><th>bus</th><th>gain dB</th><th>pan</th><th>sends</th><th>effects (JSON)</th><th>output</th></tr>' +
      mx.buses.map((b, i) => `<tr><td>${b.name}</td><td><input type="number" step="0.5" data-i="${i}" data-k="gain_db" value="${b.gain_db}"></td>
        <td><input type="number" step="0.1" min="-1" max="1" data-i="${i}" data-k="pan" value="${b.pan}"></td>
        <td><input type="text" data-i="${i}" data-k="sends" value="${Object.entries(b.sends || {}).map(([k, v]) => k + ':' + v).join(', ')}"></td>
        <td><textarea data-i="${i}" data-k="effects">${JSON.stringify(b.effects)}</textarea></td><td><input type="text" data-i="${i}" data-k="output" value="${b.output}"></td></tr>`).join('') + '</table>';
    box.querySelectorAll('[data-k]').forEach((el) => el.onchange = () => {
      try {
        mutate((p) => {
          const b = p.mixer.buses[+el.dataset.i], k = el.dataset.k;
          if (k === 'effects') b.effects = JSON.parse(el.value);
          else if (k === 'sends') b.sends = Object.fromEntries((parsePairs(el.value) || []).map(([a, v]) => [a, +v]));
          else if (k === 'output') b.output = el.value; else b[k] = +el.value;
        });
      } catch (e) { toast('Invalid value: ' + e.message); }
    });
  }
  const m = P().master || {};
  $('m-lufs').value = m.target_lufs ?? -14; $('m-ceiling').value = m.ceiling_dbtp ?? -1; $('m-bits').value = m.bits ?? 24;
}

// ---------------------------------------------------------------------------
// Views, files, wiring
// ---------------------------------------------------------------------------
function switchView(v) {
  S.view = v;
  document.querySelectorAll('#tabs button').forEach((b) => b.classList.toggle('active', b.dataset.view === v));
  document.querySelectorAll('.view').forEach((el) => el.classList.toggle('active', el.id === 'view-' + v));
  renderAll();
}

async function refreshProjectList() {
  const r = await getJSON('/api/projects');
  $('project-list').innerHTML = '<option value="">Open…</option>' + r.projects.map((p) => `<option>${p}</option>`).join('');
}

function setProject(doc, name) { S.project = doc; S.name = name; S.undo = []; S.redo = []; S.selNotes.clear(); S.rollSection = null; S.rollTrack = null; S.arrSel = null; S.des.def = null; renderAll(); saveDraft(); }

async function newProject() {
  const doc = await getJSON('/api/new?name=Untitled');
  // a friendly starting point: one section, one piano track
  doc.sections.push({ id: 's1', name: 'Verse', length: 16, color: null, clips: [] });
  doc.instruments.piano = { preset: 'piano', volume: 1.0 };
  doc.tracks.push({ id: 't1', name: 'Piano', instrument: 'piano', bus: null, pan: null, volume: 1.0, mute: false, solo: false, mono: null, vibrato: null });
  doc.arrangement.push({ section: 's1', start: 0, transpose: 0, volume: 1 });
  setProject(doc, 'untitled');
}

function wire() {
  document.querySelectorAll('#tabs button').forEach((b) => b.onclick = () => switchView(b.dataset.view));
  $('btn-new').onclick = () => { if (confirm('Start a new project? Unsaved changes are kept only in the browser draft.')) newProject(); };
  $('project-list').onchange = async (e) => { if (!e.target.value) return; try { setProject(await getJSON('/api/project?name=' + encodeURIComponent(e.target.value)), e.target.value); toast('Opened ' + e.target.value); } catch (err) { toast(err.message); } };
  $('project-name').onchange = (e) => { S.name = e.target.value.trim() || 'untitled'; saveDraft(); };
  $('btn-save').onclick = save;
  $('btn-play').onclick = () => playSection(false);
  $('btn-undo').onclick = undo; $('btn-redo').onclick = redo;
  $('btn-add-track').onclick = () => mutate((p) => {
    const key = $('add-track-preset').value, pr = S.presetByKey[key];
    if (!p.instruments[key]) p.instruments[key] = { preset: key, volume: 1.0 };
    const id = newId('t', p.tracks); p.tracks.push({ id, name: pr.name, instrument: key, bus: null, pan: null, volume: 1.0, mute: false, solo: false, mono: null, vibrato: null });
    S.selTrack = id; S.rollTrack = id;
  });
  $('btn-add-section').onclick = () => mutate((p) => { const id = newId('s', p.sections); p.sections.push({ id, name: 'Section ' + id.slice(1), length: 16, color: null, clips: [] }); });
  $('btn-add-tempo').onclick = () => mutate((p) => { const last = p.tempo[p.tempo.length - 1]; p.tempo.push({ beat: (last?.beat || 0) + 16, bpm: last?.bpm || 120, ramp: false }); });
  $('btn-add-meter').onclick = () => mutate((p) => { const last = p.meter[p.meter.length - 1]; p.meter.push({ bar: (last?.bar || 1) + 4, num: 4, den: 4 }); });
  $('tuning-system').onchange = $('tuning-a4').onchange = $('tuning-root').onchange = () => mutate((p) => { p.tuning = { system: $('tuning-system').value, a4: +$('tuning-a4').value, root: +$('tuning-root').value }; });
  $('sample-rate').onchange = (e) => mutate((p) => { p.sample_rate = +e.target.value; });
  $('seed').onchange = (e) => mutate((p) => { p.seed = +e.target.value; });
  $('m-lufs').onchange = $('m-ceiling').onchange = $('m-bits').onchange = () => mutate((p) => { p.master = { ...(p.master || {}), target_lufs: +$('m-lufs').value, ceiling_dbtp: +$('m-ceiling').value, bits: +$('m-bits').value }; });
  $('btn-mixer-custom').onclick = () => mutate((p) => { if (!p.mixer) p.mixer = clone(S.defaultMixer); });
  $('btn-mixer-default').onclick = () => mutate((p) => { p.mixer = null; });
  $('btn-json-apply').onclick = () => { try { const doc = JSON.parse($('json-text').value); mutate((p) => { Object.keys(p).forEach((k) => delete p[k]); Object.assign(p, doc); }); $('json-msg').textContent = 'Applied.'; } catch (e) { $('json-msg').textContent = 'Invalid JSON: ' + e.message; } };
  $('midi-file').onchange = async (e) => {
    const f = e.target.files[0]; if (!f) return;
    try { const r = await api('/api/import/midi?name=' + encodeURIComponent(f.name.replace(/\.midi?$/i, '')), { method: 'POST', body: await f.arrayBuffer() }); setProject(await r.json(), f.name.replace(/\.midi?$/i, '')); toast('Imported ' + f.name); }
    catch (err) { toast('MIDI import failed: ' + err.message, 5000); }
    e.target.value = '';
  };
  $('btn-export-midi').onclick = () => download('/api/export/midi', S.name + '.mid');
  $('btn-export-wav').onclick = exportWav;
  document.addEventListener('keydown', (e) => {
    if (e.target.tagName === 'INPUT' || e.target.tagName === 'TEXTAREA' || e.target.tagName === 'SELECT') return;
    if (e.code === 'Space') { e.preventDefault(); playSection(false); }
    else if ((e.ctrlKey || e.metaKey) && e.key === 's') { e.preventDefault(); save(); }
    else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'z') { e.preventDefault(); e.shiftKey ? redo() : undo(); }
  });
  window.addEventListener('resize', () => { drawArrange(); drawRoll(); });
  setupArrange(); setupRoll(); setupDesigner();
}

async function save() {
  try { await api('/api/project?name=' + encodeURIComponent(S.name), { method: 'POST', body: JSON.stringify(P()) }); toast('Saved gui/projects/' + S.name + '.json'); refreshProjectList(); }
  catch (e) { toast('Save failed: ' + e.message, 5000); }
}
async function exportWav() {
  const btn = $('btn-export-wav'); btn.disabled = true; setProgress(0, 'Exporting');
  try {
    const { job } = await (await api('/api/export/start', { method: 'POST', body: JSON.stringify(P()) })).json();
    for (;;) {
      await new Promise((res) => setTimeout(res, 400));
      const s = await getJSON('/api/export/status?job=' + job);
      if (s.state === 'error') throw new Error(s.message);
      setProgress(s.fraction, s.fraction >= 0.9 ? 'Mastering' : 'Rendering ' + Math.round(100 * s.fraction) + '%');
      if (s.state === 'done') break;
    }
    setProgress(1, 'Downloading');
    const blob = await (await api('/api/export/result?job=' + job)).blob();
    const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = (S.name || 'song') + '.wav';
    document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 10000);
    toast('Exported ' + a.download, 4000);
  } catch (e) { toast('Export failed: ' + e.message, 5000); }
  finally { setProgress(null); btn.disabled = false; }
}

async function download(path, filename) {
  try { const r = await api(path, { method: 'POST', body: JSON.stringify(P()) }); const blob = await r.blob(); const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = filename; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 5000); }
  catch (e) { toast('Export failed: ' + e.message, 5000); }
}

async function init() {
  const info = await getJSON('/api/presets');
  S.presets = info.presets; S.schema = info.schema; S.buses = info.buses; S.tunings = info.tunings; S.defaultMixer = info.default_mixer;
  S.models = info.models; S.fxTemplates = info.effect_templates;
  for (const p of S.presets) S.presetByKey[p.key] = p;
  $('add-track-preset').innerHTML = S.presets.map((p) => `<option value="${p.key}">${p.name}</option>`).join('');
  wire();
  await refreshProjectList();
  let draft = null; try { draft = JSON.parse(localStorage.getItem('synthengine-draft') || 'null'); } catch (e) { /* no draft */ }
  if (draft && draft.project) setProject(draft.project, draft.name); else await newProject();
  $('hint').textContent = 'Space: play · Ctrl+S: save · Ctrl+Z: undo';
}
init().catch((e) => toast('Could not reach the SynthEngine server: ' + e.message, 10000));

// Song Studio — Create workspace (vanilla JS, no build step).
'use strict';
const $ = (id) => document.getElementById(id);
const el = (tag, props = {}, ...kids) => {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (k === 'class') e.className = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'text') e.textContent = v;
    else e[k] = v;
  }
  for (const c of kids) if (c != null) e.append(c);
  return e;
};

const S = {
  kinds: [], presets: [], settings: {}, folder: null, library: [],
  kind: 'rhythm', contexts: [],      // [{id, name, kind, role}]
  job: null, poll: null, candidates: [], chosen: new Set(), seq: 0,
};

async function api(path, body, opts = {}) {
  const init = body === undefined ? {} : { method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: typeof body === 'string' ? body : JSON.stringify(body) };
  const r = await fetch(path, init);
  let j = null;
  try { j = await r.json(); } catch (e) { /* not json */ }
  if (!r.ok && !opts.allowError) throw Object.assign(new Error((j && j.error) || r.statusText), { status: r.status, body: j });
  return j;
}

// ---------------------------------------------------------------- startup
async function init() {
  initKeyPickers();
  const st = await api('/api/ss/state');
  S.kinds = st.kinds; S.presets = st.presets; S.settings = st.settings; S.folder = st.folder;
  buildKinds();
  for (const p of S.presets.filter((p) => !p.percussion)) $('o-inst').append(el('option', { value: p.key, text: p.name }));
  $('n-out').value = S.settings.n_outputs || 3;
  if (st.mock) banner('Mock AI provider is on (SONGSTUDIO_MOCK=1): results are canned examples.');
  if (S.folder) await afterFolder(); else openFolderModal();
  wire();
}

function banner(msg) { const b = $('banner'); b.textContent = msg; b.hidden = !msg; }

function wire() {
  $('btn-folder').onclick = openFolderModal;
  $('btn-settings').onclick = openSettings;
  $('btn-quit').onclick = async () => { if (confirm('Stop the Song Studio server?')) { try { await api('/api/quit', {}); } catch (e) {} document.body.innerHTML = '<p style="padding:2em">Song Studio has stopped. You can close this tab.</p>'; } };
  $('ctx-add').onchange = (e) => { const it = S.library.find((x) => x.id === e.target.value); if (it) addContext(it); e.target.value = ''; };
  $('ctx-file').onchange = uploadContexts;
  $('btn-generate').onclick = generate;
  $('btn-cancel').onclick = cancelJob;
  $('btn-save-selected').onclick = saveSelected;
  $('lib-filter').oninput = renderLibrary;
  $('n-out').onchange = () => { const n = Math.min(5, Math.max(2, +$('n-out').value || 3)); $('n-out').value = n; api('/api/ss/settings', { n_outputs: n }); };
  $('s-close').onclick = closeModals;
  $('s-save').onclick = saveSettings;
  $('s-test').onclick = testLLM;
  $('folder-cancel').onclick = () => { if (S.folder) closeModals(); };
  $('folder-open').onclick = () => chooseFolder(false);
  $('folder-create').onclick = () => chooseFolder(true);
  window.addEventListener('beforeunload', (e) => { if (S.candidates.some((c) => !c.saved) ) { e.preventDefault(); e.returnValue = ''; } });
}

// ---------------------------------------------------------------- kinds
function buildKinds() {
  const box = $('kinds'); box.innerHTML = '';
  for (const k of S.kinds) {
    const short = k.description.split(/[(:]/)[0].replace(/^an? /, '');
    box.append(el('button', { class: 'kind' + (k.kind === S.kind ? ' sel' : ''), title: k.description, onclick: () => { S.kind = k.kind; buildKinds(); updateKindUi(); } },
      el('b', { text: k.kind }), el('small', { text: short })));
  }
  updateKindUi();
}

function updateKindUi() {
  const hints = {
    rhythm: 'e.g. “tight 7/4 groove, ghost snares, open hat on the and of 4”',
    phrase: 'e.g. “a brooding bass line in E aeolian that locks with the kick”',
    harmony: 'e.g. “slow minor progression that lifts at the end”',
    variation: 'e.g. “same contour, but syncopated and an octave higher” (needs a context element)',
    connective: 'e.g. “two-bar snare fill building into the chorus”',
    chorus: 'e.g. “big and open, layer the groove and the riff, add a pad”',
    verse: 'e.g. “restrained; just the groove and bass, chords enter in bar 3”',
    song: 'e.g. “verse, verse, fill, chorus; repeat; end on the chorus” (add verses/choruses as context)',
  };
  $('style').placeholder = hints[S.kind] || '';
  $('o-inst').disabled = S.kind !== 'phrase' && S.kind !== 'harmony';
}

// ---------------------------------------------------------------- folder
async function openFolderModal() {
  $('modal-bg').hidden = false; $('folder-modal').hidden = false; $('settings-modal').hidden = true;
  $('folder-err').textContent = '';
  const rec = $('recent'); rec.innerHTML = '';
  for (const p of (S.settings.recent || [])) rec.append(el('button', { class: 'chip', text: p, onclick: () => { $('folder-path').value = p; browse(p); } }));
  const start = $('folder-path').value || (S.folder && S.folder.root) || S.settings.last_folder || '';
  $('folder-path').value = start;
  browse(start);
  $('folder-cancel').hidden = !S.folder;
}

async function browse(path) {
  try {
    const d = await api('/api/ss/browse?path=' + encodeURIComponent(path || ''));
    const b = $('browser'); b.innerHTML = '';
    b.append(el('div', { class: 'cur', text: d.path + (d.is_project ? '  (project)' : '') }));
    if (d.parent !== d.path) b.append(el('div', { text: '↑ ..', onclick: () => { $('folder-path').value = d.parent; browse(d.parent); } }));
    for (const n of d.dirs) b.append(el('div', { text: '📁 ' + n, onclick: () => { const p = d.path.replace(/\/$/, '') + '/' + n; $('folder-path').value = p; browse(p); } }));
    $('folder-path').value = d.path;
  } catch (e) { $('browser').textContent = e.message; }
}

async function chooseFolder(create) {
  $('folder-err').textContent = '';
  try {
    const r = await api('/api/ss/folder/open', { path: $('folder-path').value, create });
    S.folder = r.folder; S.library = r.library;
    S.settings = (await api('/api/ss/state')).settings;
    closeModals(); await afterFolder();
  } catch (e) {
    $('folder-err').textContent = e.message + (create ? '' : '  — use “Create project here” to start a new project in this folder.');
  }
}

async function afterFolder() {
  $('folder-name').textContent = S.folder.name; $('folder-name').title = S.folder.root;
  const r = await api('/api/ss/library'); S.library = r.library;
  S.contexts = S.contexts.filter((c) => S.library.some((x) => x.id === c.id));
  S.candidates = []; S.chosen.clear(); renderResults(); renderContexts(); renderLibrary(); refreshSettingsBanner();
}

function closeModals() { $('modal-bg').hidden = true; }

// ---------------------------------------------------------------- settings
function openSettings() {
  $('modal-bg').hidden = false; $('folder-modal').hidden = true; $('settings-modal').hidden = false;
  const s = S.settings;
  $('s-provider').value = s.provider; $('s-model').value = String(s.model || 'haiku').toLowerCase(); $('s-effort').value = s.effort || 'low'; $('s-url').value = s.base_url; $('s-local-model').value = s.local_model || '';
  $('s-result').textContent = '';
}
function settingsBody() { return { provider: $('s-provider').value, model: $('s-model').value, effort: $('s-effort').value, base_url: $('s-url').value, local_model: $('s-local-model').value }; }
async function saveSettings() { S.settings = await api('/api/ss/settings', settingsBody()); closeModals(); refreshSettingsBanner(); }
async function testLLM() {
  $('s-result').textContent = 'Testing…';
  try { const r = await api('/api/ss/test_llm', settingsBody()); $('s-result').textContent = (r.ok ? '✓ ' : '✗ ') + r.message; }
  catch (e) { $('s-result').textContent = '✗ ' + e.message; }
}
async function refreshSettingsBanner() {
  if (S.settings.provider !== 'local_llm') return;   // the CLI check would cost a model call; use Settings → Test
  try {
    const r = await api('/api/ss/test_llm', {});
    if (!r.ok) banner('The local LLM is not reachable: ' + r.message + ' — open Settings.');
  } catch (e) { /* ignore */ }
}

// ---------------------------------------------------------------- context
function addContext(it) {
  if (S.contexts.some((c) => c.id === it.id)) return;
  S.contexts.push({ id: it.id, name: it.name, kind: it.kind, role: '' }); renderContexts();
}
function renderContexts() {
  const box = $('ctx-chips'); box.innerHTML = '';
  for (const c of S.contexts) {
    box.append(el('span', { class: 'chip' }, el('span', { class: 'k', text: c.kind }), el('span', { text: c.name }),
      el('input', { value: c.role, placeholder: 'role (optional)', title: 'How should this context be used?', oninput: (e) => { c.role = e.target.value; } }),
      el('button', { text: '✕', title: 'Remove', onclick: () => { S.contexts = S.contexts.filter((x) => x !== c); renderContexts(); } })));
  }
  const sel = $('ctx-add'); sel.length = 1;
  for (const it of S.library) sel.append(el('option', { value: it.id, text: `${it.kind} · ${it.name}` }));
}
async function uploadContexts(ev) {
  const msgs = [];
  for (const f of ev.target.files) {
    try {
      const r = await api('/api/ss/context/upload', await f.text());
      S.library = r.library; addContext({ id: r.id, name: r.name, kind: r.kind });
    } catch (e) { msgs.push(`${f.name}: ${e.message}`); }
  }
  ev.target.value = ''; renderLibrary(); renderContexts();
  if (msgs.length) setStatus(msgs.join(' | '), true);
}

// ---------------------------------------------------------------- generate
const KEY_ROOTS = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];
const KEY_MODES = ['major', 'minor', 'ionian', 'dorian', 'phrygian', 'lydian', 'mixolydian', 'aeolian', 'locrian', 'harmonic_minor', 'melodic_minor', 'major_pentatonic', 'minor_pentatonic', 'blues'];
function initKeyPickers() {
  for (const r of KEY_ROOTS) $('o-key').append(new Option(r, r));
  for (const m of KEY_MODES) $('o-mode').append(new Option(m.replace(/_/g, ' '), m));
  const play = (what) => {
    const root = $('o-key').value, mode = $('o-mode').value;
    if (!root || !mode) return setStatus('Choose a key letter and a type first, then press play.', true);
    if (S.keyAudio) S.keyAudio.pause();
    S.keyAudio = new Audio(`/api/key_audition?root=${encodeURIComponent(root)}&mode=${mode}&what=${what}`);
    S.keyAudio.play().catch((e) => setStatus('Could not play: ' + e.message, true));
  };
  $('o-play-chord').onclick = () => play('chord'); $('o-play-scale').onclick = () => play('scale');
}

function setProgress(f) {
  const p = $('progress'); if (f === null) { p.hidden = true; return; }
  p.hidden = false; p.classList.toggle('indeterminate', f < 0); $('progress-bar').style.width = f < 0 ? '' : Math.round(100 * f) + '%';
}
function setStatus(msg, isErr = false) { const s = $('status'); s.textContent = msg; s.classList.toggle('err', !!isErr); }

function numOrNull(id) { const v = $(id).value; return v === '' ? null : +v; }

async function generate() {
  if (!S.folder) return openFolderModal();
  const style = $('style').value.trim();
  if (!style) return setStatus('Write a style prompt first.', true);
  if (S.candidates.some((c) => !c.saved) && !confirm('Discard the unsaved options below and generate new ones?')) return;
  const options = { bpm: numOrNull('o-bpm'), meter_num: numOrNull('o-num'), meter_den: numOrNull('o-den'), key: $('o-key').value.trim(),
                    mode: $('o-mode').value.trim(), bars: numOrNull('o-bars'), instrument_hints: $('o-inst').value ? [$('o-inst').value] : [] };
  const roles = {}; for (const c of S.contexts) if (c.role.trim()) roles[c.id] = c.role.trim();
  try {
    const r = await api('/api/ss/generate', { kind: S.kind, n: +$('n-out').value, style, context_ids: S.contexts.map((c) => c.id), roles, options });
    S.job = r.job; S.candidates = []; S.chosen.clear(); renderResults();
    $('btn-generate').disabled = true; $('btn-cancel').hidden = false; setStatus('Starting…'); setProgress(-1);
    S.poll = setInterval(pollJob, 500);
  } catch (e) { setStatus(e.message, true); }
}

async function pollJob() {
  try {
    const j = await api('/api/ss/generate/status?job=' + S.job);
    const cost = j.usage && j.usage.cost_usd ? `  ·  ≈ $${j.usage.cost_usd.toFixed(4)}` : '';
    setStatus((j.message || j.state) + (j.fraction >= 0 && j.state !== 'done' ? ` (${Math.round(100 * j.fraction)}%)` : '') + cost, j.state === 'error');
    setProgress(['done', 'error', 'cancelled'].includes(j.state) ? null : (j.fraction ?? -1));
    for (const c of j.candidates) if (!S.candidates.some((x) => x.id === c.id)) { S.candidates.push({ ...c, saved: false }); renderResults(); }
    if (['done', 'error', 'cancelled'].includes(j.state)) {
      clearInterval(S.poll); $('btn-generate').disabled = false; $('btn-cancel').hidden = true;
      if (j.dropped && j.dropped.length) setStatus((j.message || '') + '  (' + [...new Set(j.dropped)].join('; ') + ')' + cost, j.state === 'error');
    }
  } catch (e) { clearInterval(S.poll); setProgress(null); setStatus(e.message, true); $('btn-generate').disabled = false; $('btn-cancel').hidden = true; }
}

async function cancelJob() { if (S.job) await api('/api/ss/generate/cancel', { job: S.job }); }

// ---------------------------------------------------------------- results
function fmtDur(s) { return s == null ? '' : `${s.toFixed(1)} s`; }

function renderResults() {
  const box = $('results'); box.innerHTML = '';
  $('results-empty').hidden = S.candidates.length > 0;
  S.candidates.forEach((c, i) => {
    const sum = c.summary || {};
    const tempo = sum.timing && sum.timing.tempo ? Math.round(sum.timing.tempo[0].bpm) + ' BPM' : '';
    const meter = sum.timing && sum.timing.meter ? sum.timing.meter[0].num + '/' + sum.timing.meter[0].den : '';
    const insts = [...new Set((sum.parts || []).map((p) => p.instrument).filter(Boolean))].join(', ');
    const audio = el('audio', { controls: true, preload: 'auto', src: c.audio });
    audio.addEventListener('play', () => document.querySelectorAll('audio').forEach((a) => { if (a !== audio) a.pause(); }));
    const nameIn = el('input', { type: 'text', value: c.name || '', placeholder: 'Name', oninput: (e) => { c.name = e.target.value; } });
    const chk = el('input', { type: 'checkbox', checked: S.chosen.has(c.id), disabled: c.saved, onchange: (e) => { e.target.checked ? S.chosen.add(c.id) : S.chosen.delete(c.id); updateSaveBtn(); card.classList.toggle('chosen', e.target.checked); } });
    const json = el('pre', { hidden: true, text: '' });
    const card = el('div', { class: 'cand' + (S.chosen.has(c.id) ? ' chosen' : '') },
      el('header', {}, el('b', { text: `#${i + 1}` }), nameIn, el('label', { title: 'Mark to save' }, chk, c.saved ? 'saved' : 'keep')),
      el('div', { class: 'meta', text: [S.kind, tempo, meter, insts, `${c.note_count} notes`, fmtDur(c.duration_s) + (c.truncated ? ' (preview is cut short)' : '')].filter(Boolean).join(' · ') }),
      audio,
      ...(c.warnings || []).map((w) => el('div', { class: 'warn', text: '⚠ ' + w })),
      el('div', { class: 'acts' },
        ...(c.truncated ? [el('button', { text: 'Render full length', title: 'Re-render this option without the preview cut-off', onclick: async (e) => {
          e.target.disabled = true; setStatus('Rendering the full length…'); setProgress(-1);
          try { const r = await api('/api/ss/render_full', { job: S.job, candidate_id: c.id }); Object.assign(c, r); setStatus('Full length ready.'); renderResults(); }
          catch (err) { setStatus(err.message, true); e.target.disabled = false; } finally { setProgress(null); } } })] : []),
        el('button', { text: 'Save…', disabled: c.saved, onclick: () => saveOne(c) }),
        el('button', { text: 'Use as context', title: 'Save it, then add it as context for the next generation', onclick: async () => { const it = await saveOne(c); it && addContext(it); } }),
        el('button', { text: 'View JSON', onclick: async () => { json.hidden = !json.hidden; if (!json.textContent) json.textContent = JSON.stringify(c.element, null, 1); } })),
      json);
    box.append(card);
  });
  updateSaveBtn();
}

function updateSaveBtn() { $('btn-save-selected').hidden = S.chosen.size === 0; $('btn-save-selected').textContent = `Save selected (${S.chosen.size})`; }

async function saveCandidate(c) {
  const name = (c.name || '').trim();
  if (!name) throw new Error('Give each option you save a name.');
  const r = await api('/api/ss/save', { job: S.job, candidate_id: c.id, name, render_audio: false });
  c.saved = true; S.chosen.delete(c.id); S.library = r.library; return r;
}
async function saveOne(c) {
  if (c.saved) return c.savedItem;
  try {
    const r = await saveCandidate(c); c.savedItem = r.saved;
    $('save-msg').textContent = `Saved “${c.name}”.`; renderResults(); renderLibrary(); renderContexts();
    return r.saved;
  } catch (e) { $('save-msg').textContent = e.message; return null; }
}
async function saveSelected() {
  const msgs = [];
  for (const c of S.candidates.filter((c) => S.chosen.has(c.id))) {
    try { await saveCandidate(c); msgs.push(`“${c.name}”`); } catch (e) { $('save-msg').textContent = e.message; renderResults(); return; }
  }
  $('save-msg').textContent = 'Saved ' + msgs.join(', ');
  renderResults(); renderLibrary(); renderContexts();
}

// ---------------------------------------------------------------- library
const libAudio = new Audio();
function playLibrary(it, btn) {
  if (!libAudio.paused && libAudio.dataset.id === it.id) { libAudio.pause(); btn.textContent = '▶'; return; }
  document.querySelectorAll('#library button.play').forEach((b) => { b.textContent = '▶'; });
  libAudio.src = '/api/ss/element/audio?id=' + encodeURIComponent(it.id); libAudio.dataset.id = it.id;
  btn.textContent = '…'; libAudio.oncanplay = () => { btn.textContent = '■'; };
  libAudio.onended = () => { btn.textContent = '▶'; };
  libAudio.play().catch(() => { btn.textContent = '▶'; });
}

function renderLibrary() {
  const q = $('lib-filter').value.toLowerCase();
  const box = $('library'); box.innerHTML = '';
  if (!S.library.length) { box.append(el('p', { class: 'muted', text: 'Nothing saved yet.' })); return; }
  for (const kind of S.kinds.map((k) => k.kind)) {
    const items = S.library.filter((x) => x.kind === kind && x.name.toLowerCase().includes(q));
    if (!items.length) continue;
    const g = el('div', { class: 'lib-group' }, el('h4', { text: kind }));
    for (const it of items) {
      const play = el('button', { class: 'play', text: '▶', title: 'Play', onclick: () => playLibrary(it, play) });
      g.append(el('div', { class: 'lib-item' }, play,
        el('span', { class: 'nm', title: `${it.id}\n${it.path}`, text: it.name, onclick: () => addContext(it) }),
        it.imported ? el('span', { class: 'tag', text: 'imported' }) : null,
        el('button', { text: '⋯', title: 'Rename / open in studio / delete', onclick: () => itemMenu(it) })));
    }
    box.append(g);
  }
}

async function itemMenu(it) {
  const act = prompt(`${it.name}\n\nType: rename, studio, or delete`, 'rename');
  if (!act) return;
  try {
    if (act === 'rename') {
      const n = prompt('New name', it.name); if (!n) return;
      S.library = (await api('/api/ss/element/rename', { id: it.id, name: n })).library;
    } else if (act === 'studio') {
      const r = await api('/api/ss/element/to_studio', { id: it.id });
      if (confirm(`Saved as studio project “${r.project}”. Open the studio now?`)) location.href = 'index.html';
    } else if (act === 'delete') {
      if (!confirm(`Delete “${it.name}”?`)) return;
      let r = await api('/api/ss/element/delete', { id: it.id }, { allowError: true });
      if (r && r.needs_force) { if (!confirm(r.error + '\nDelete anyway? Elements using it will stop rendering.')) return; r = await api('/api/ss/element/delete', { id: it.id, force: true }); }
      S.library = r.library; S.contexts = S.contexts.filter((c) => c.id !== it.id);
    }
    renderLibrary(); renderContexts();
  } catch (e) { alert(e.message); }
}

init().catch((e) => { document.body.prepend(el('div', { class: 'banner', text: 'Could not start: ' + e.message })); });

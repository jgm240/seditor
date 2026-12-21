(function () {
  'use strict';
  const $ = id => document.getElementById(id);
  const C = window.Convert;
  const key = new URLSearchParams(location.search).get('key') || '';
  const students = new Map();
  let locked = false, questions = [], grading = null, presets = [], langs = [], results = [], resultsMax = 100;
  let ws, watchId = null, watchAll = false, openId = null, stickBottom = true;

  // Student HTML is untrusted: rebuild it from a whitelist, with no attributes at all.
  const ALLOWED = new Set(['P', 'DIV', 'H1', 'H2', 'H3', 'UL', 'OL', 'LI', 'BLOCKQUOTE', 'HR', 'STRONG', 'B', 'EM', 'I', 'U', 'S', 'STRIKE', 'DEL', 'CODE', 'BR', 'SPAN']);
  function sanitize(html) {
    const src = new DOMParser().parseFromString('<body>' + html + '</body>', 'text/html').body;
    const out = document.createElement('div');
    (function copy(from, to) {
      for (const n of from.childNodes) {
        if (n.nodeType === 3) to.appendChild(document.createTextNode(n.nodeValue));
        else if (n.nodeType === 1) {
          if (ALLOWED.has(n.tagName)) {
            const el = document.createElement(n.tagName.toLowerCase());
            if (n.tagName === 'OL' && /^\d{1,4}$/.test(n.getAttribute('start') || '')) el.setAttribute('start', n.getAttribute('start'));
            to.appendChild(el); copy(n, el);
          } else if (!/^(SCRIPT|STYLE|IFRAME|OBJECT|EMBED|TEMPLATE|NOSCRIPT)$/.test(n.tagName)) copy(n, to);
        }
      }
    })(src, out);
    return out.innerHTML;
  }

  function connect() {
    ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws?role=teacher&key=${encodeURIComponent(key)}`);
    ws.onmessage = ev => onMsg(JSON.parse(ev.data));
    ws.onclose = () => { $('meta').textContent = 'Disconnected – retrying…'; setTimeout(connect, 1500); };
  }
  const send = m => ws && ws.readyState === 1 && ws.send(JSON.stringify(m));

  function onMsg(m) {
    switch (m.t) {
      case 'error': $('meta').innerHTML = '<b style="color:var(--bad)">' + m.msg + '. Use the teacher link printed in the terminal.</b>'; break;
      case 'state':
        $('code').textContent = m.code; $('defMin').value = m.defaultMin;
        watchAll = m.watchAll; watchId = m.watchId; $('watchAll').checked = watchAll; $('allowOpen').checked = m.allowOpen;
        locked = !!m.locked; renderLock();
        grading = m.grading; langs = m.langs || []; presets = m.presets || [];
        questions = m.questions || []; $('qBtn').textContent = `📝 Questions (${questions.length})`;
        if (document.activeElement !== $('tName')) $('tName').value = m.teacher === 'Teacher' ? '' : m.teacher;
        students.clear(); m.students.forEach(s => students.set(s.id, s));
        renderGrid(); loadInfo();
        if (watchId) openViewer(watchId, true);
        break;
      case 'student': students.set(m.s.id, m.s); renderCard(m.s); if (openId === m.s.id) updateViewerHead(); break;
      case 'watchState': watchAll = m.watchAll; watchId = m.watchId; $('watchAll').checked = watchAll; students.forEach(renderCard); break;
      case 'doc': if (m.id === openId) showDoc(m.html); break;
      case 'results': results = m.list; resultsMax = m.max; if (!$('rOverlay').classList.contains('hidden')) renderResults(); break;
      case 'drumroll': runDrumroll(m.entries, m.max); break;
    }
  }

  async function loadInfo() {
    try {
      const r = await fetch('/api/info?key=' + encodeURIComponent(key)); const j = await r.json();
      const urls = j.urls.length ? j.urls : [location.origin];
      $('meta').innerHTML = 'Students open: ' + urls.map(u => `<b>${u}</b>`).join(' or ') + '<br>Work is saved to <b>submissions/</b> as it is typed';
    } catch (e) { $('meta').textContent = ''; }
  }

  // ---------- grid ----------
  const esc = s => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  function cardHtml(s) {
    const pct = s.min ? Math.min(100, Math.round(s.words / s.min * 100)) : 100;
    const met = !s.min || s.words >= s.min;
    return `<div class="head"><span class="on"></span><span class="name">${esc(s.name)}</span>` +
      (s.submitted ? '<span class="chip ok">Submitted</span>' : '') +
      (s.away ? '<span class="chip bad" title="Student is outside the editor right now">away</span>' : '') + (s.awayCount ? `<span class="chip warn" title="Times the student left the editor window">left ×${s.awayCount}</span>` : '') +
      (s.watched ? '<span class="chip watch" title="Student can see you are watching"><span class="dot"></span>watching</span>' : '') + '</div>' +
      `<div class="bar ${met ? 'met' : ''}"><i style="width:${pct}%"></i></div>` +
      `<div class="count"><span><b>${s.words}</b> ${s.min ? '/ ' + s.min : ''} words${s.override ? ' (custom)' : ''}</span><span>${s.online ? 'online' : 'offline'}</span></div>` +
      `<div class="snippet"><span>${esc(s.snippet.replace(/\u200b/g, '')) || '<i style="color:#9aa1ad">nothing yet</i>'}</span></div>` +
      '<div class="row"><button class="btn small" data-act="watch">👁 Watch live</button><button class="btn small danger" data-act="kick" title="Remove from session">Remove</button></div>';
  }
  function renderCard(s) {
    const grid = $('grid');
    const empty = grid.querySelector('.empty'); if (empty) empty.remove();
    let el = grid.querySelector(`[data-id="${s.id}"]`);
    if (!el) {
      el = document.createElement('div'); el.className = 'scard'; el.dataset.id = s.id; grid.appendChild(el);
      // keep cards sorted by name
      [...grid.children].sort((a, b) => a.querySelector('.name')?.textContent.localeCompare(b.querySelector('.name')?.textContent || '') || 0)
        .forEach(c => grid.appendChild(c));
    }
    el.className = 'scard' + (s.online ? '' : ' offline') + (s.watched ? ' watched' : '');
    el.innerHTML = cardHtml(s);
    const nm = el.querySelector('.name'); if (nm) nm.title = s.name;
    [...grid.children].sort((a, b) => a.querySelector('.name').textContent.localeCompare(b.querySelector('.name').textContent)).forEach(c => grid.appendChild(c));
  }
  function renderGrid() {
    $('grid').innerHTML = '';
    if (!students.size) $('grid').innerHTML = '<div class="empty">Waiting for students to join…</div>';
    students.forEach(renderCard);
  }
  $('grid').addEventListener('click', e => {
    const b = e.target.closest('button'); if (!b) return;
    const id = b.closest('.scard').dataset.id;
    if (b.dataset.act === 'watch') openViewer(id);
    if (b.dataset.act === 'kick' && confirm(`Remove ${students.get(id).name} from the session?`)) send({ t: 'kick', id });
  });

  // ---------- live viewer ----------
  function openViewer(id, fromServer) {
    openId = id; stickBottom = true;
    $('overlay').classList.remove('hidden');
    $('doc').innerHTML = '';
    updateViewerHead();
    if (!fromServer) send({ t: 'watch', id });
  }
  function closeViewer() {
    openId = null; $('overlay').classList.add('hidden');
    send({ t: 'watch', id: null });
  }
  function updateViewerHead() {
    const s = students.get(openId); if (!s) return;
    $('vName').textContent = s.name;
    $('vLive').style.display = s.online ? '' : 'none';
    $('vCount').textContent = `${s.words}${s.min ? ' / ' + s.min : ''} words`;
    $('vCount').className = 'chip ' + (s.min ? (s.words >= s.min ? 'ok' : 'warn') : '');
    if (document.activeElement !== $('vMin')) $('vMin').value = s.min;
  }
  function showDoc(html) {
    const wrap = $('docWrap');
    stickBottom = wrap.scrollHeight - wrap.scrollTop - wrap.clientHeight < 80;
    $('doc').innerHTML = sanitize(html);
    if (stickBottom) wrap.scrollTop = wrap.scrollHeight;
  }
  $('vClose').onclick = closeViewer;
  $('overlay').addEventListener('mousedown', e => { if (e.target === $('overlay')) closeViewer(); });
  document.addEventListener('keydown', e => { if (e.key === 'Escape' && openId) closeViewer(); });
  $('vMin').onchange = () => send({ t: 'setMin', id: openId, min: $('vMin').value });
  $('vReset').onclick = () => { send({ t: 'setMin', id: openId, reset: true }); setTimeout(() => $('vMin').blur(), 0); };

  // ---------- questions ----------
  const rid = () => Math.random().toString(36).slice(2, 10);
  function qRow(q, i) {
    const d = document.createElement('div'); d.className = 'qrow'; d.dataset.id = q.id || rid();
    d.innerHTML = `<span class="n">${i + 1}.</span><textarea class="field" placeholder="Type the question…" spellcheck="false"></textarea><button class="btn small" data-up title="Move up">↑</button><button class="btn small danger" data-del title="Delete">✕</button>`;
    d.querySelector('textarea').value = q.text || '';
    return d;
  }
  function renumber() { [...$('qRows').children].forEach((r, i) => { r.querySelector('.n').textContent = (i + 1) + '.'; }); }
  function openQ() {
    $('qRows').innerHTML = ''; (questions.length ? questions : [{}]).forEach((q, i) => $('qRows').appendChild(qRow(q, i)));
    $('qOverlay').classList.remove('hidden');
  }
  $('qBtn').onclick = openQ;
  $('qClose').onclick = () => $('qOverlay').classList.add('hidden');
  $('qAdd').onclick = () => { const r = qRow({}, $('qRows').children.length); $('qRows').appendChild(r); r.querySelector('textarea').focus(); };
  $('qRows').onclick = e => {
    const row = e.target.closest('.qrow'); if (!row) return;
    if (e.target.closest('[data-del]')) { row.remove(); renumber(); }
    if (e.target.closest('[data-up]') && row.previousElementSibling) { row.parentNode.insertBefore(row, row.previousElementSibling); renumber(); }
  };
  $('qSave').onclick = () => {
    const list = [...$('qRows').children].map(r => ({ id: r.dataset.id, text: r.querySelector('textarea').value.trim() })).filter(q => q.text);
    if (students.size && !confirm(`Send ${list.length} question(s) to ${students.size} student(s) now?`)) return;
    send({ t: 'setQuestions', questions: list });
    $('qOverlay').classList.add('hidden');
  };
  $('tName').onchange = () => send({ t: 'setTeacher', name: $('tName').value });

  // ---------- lock screens ----------
  function renderLock() {
    $('lockBtn').textContent = locked ? '🔒 Screens locked – unlock' : '🔓 Lock screens';
    $('lockBtn').classList.toggle('primary', locked);
  }
  $('lockBtn').onclick = () => {
    if (!locked && !confirm('Lock every student screen?\n\nNative Mac/Windows apps go full screen and block other windows. Students in a browser are asked to stay in full screen and you are told when they leave.\nUnlock any time.')) return;
    send({ t: 'lock', on: !locked });
  };

  // ---------- grading setup ----------
  const draftGrades = () => [...document.querySelectorAll('#gRanges input')].map((i, n) => ({ label: grading.grades[n] ? grading.grades[n].label : '', min: Number(i.value) || 0 }));
  function fillRanges(grades, max) {
    $('gRanges').innerHTML = '<tr><td></td><td class="muted">from points</td><td class="muted">up to</td></tr>' + grades.map((g, i) =>
      `<tr><td class="lbl">${C.esc(g.label)}</td><td><input class="field" type="number" min="0" max="${max}" step="0.1" value="${g.min}" ${i === grades.length - 1 ? 'disabled' : ''}></td><td class="muted up">${i === 0 ? max : ''}</td></tr>`).join('');
    refreshUpTo();
  }
  function refreshUpTo() {
    const rows = [...document.querySelectorAll('#gRanges tr')].slice(1);
    rows.forEach((tr, i) => {
      if (i === 0) { tr.querySelector('.up').textContent = $('gMax').value; return; }
      const prevMin = Number(rows[i - 1].querySelector('input').value);
      tr.querySelector('.up').textContent = '< ' + prevMin;
    });
  }
  const GENERIC = { '1-5': 5, '1-6': 6, 'A-F': 15 };
  const AF = ['A+', 'A', 'A-', 'B+', 'B', 'B-', 'C+', 'C', 'C-', 'D+', 'D', 'D-', 'F+', 'F', 'F-'];
  const presetOf = id => presets.find(p => p.id === id);
  const evenGrades = (kind, high, max) => {
    const p = presetOf(kind);
    if (p) return p.labels.map((label, j) => ({ label, min: Math.round(max * p.percents[j]) / 100 }));
    const labels = kind === 'A-F' ? AF : (() => { const a = Array.from({ length: GENERIC[kind] }, (_, i) => String(i + 1)); return high ? a.reverse() : a; })();
    return labels.map((label, j) => ({ label, min: Math.round(max * (labels.length - 1 - j) / labels.length * 10) / 10 }));
  };
  function fillKinds() {
    $('gKind').innerHTML = '<optgroup label="Generic scales"><option value="1-5">1 – 5</option><option value="1-6">1 – 6</option><option value="A-F">A+ to F-</option></optgroup>' +
      '<optgroup label="By country (default ranges, editable)">' + presets.map(p => `<option value="${p.id}">${C.esc(p.name)}</option>`).join('') + '</optgroup>';
  }
  const isGenericNumeric = k => k === '1-5' || k === '1-6';
  function openGrading() {
    fillKinds();
    $('gKind').value = grading.kind; $('gHigh').checked = grading.highBest; $('gMax').value = grading.max; $('gDed').value = grading.deduction;
    $('gLang').innerHTML = langs.map(l => `<option value="${l.id}">${l.label}</option>`).join(''); $('gLang').value = grading.lang;
    $('gHighWrap').style.display = isGenericNumeric(grading.kind) ? '' : 'none';
    fillRanges(grading.grades, grading.max);
    $('gOverlay').classList.remove('hidden');
  }
  function regen() {
    const kind = $('gKind').value, high = $('gHigh').checked, max = Number($('gMax').value) || 100;
    $('gHighWrap').style.display = isGenericNumeric(kind) ? '' : 'none';
    const g = evenGrades(kind, high, max);
    grading = Object.assign({}, grading, { kind, highBest: high, max, grades: g }); fillRanges(g, max);
  }
  $('gBtn').onclick = openGrading;
  $('gClose').onclick = () => $('gOverlay').classList.add('hidden');
  $('gKind').onchange = $('gHigh').onchange = $('gReset').onclick = regen;
  $('gMax').onchange = regen;
  $('gRanges').oninput = refreshUpTo;
  $('gSave').onclick = () => {
    send({ t: 'setGrading', grading: { kind: $('gKind').value, highBest: $('gHigh').checked, max: Number($('gMax').value), deduction: Number($('gDed').value), lang: $('gLang').value, grades: draftGrades() } });
    $('gOverlay').classList.add('hidden');
  };

  // ---------- results ----------
  function renderResults() {
    const gl = grading.grades.map(g => g.label);
    $('rTable').innerHTML = '<tr><th>Student</th><th>Words</th><th>Spelling errors</th><th>Auto points</th><th>Points / ' + resultsMax + '</th><th>Grade</th><th>Leaderboard</th><th></th></tr>' +
      results.slice().sort((a, b) => a.name.localeCompare(b.name)).map(e => `<tr data-id="${e.id}" class="${e.manual ? 'manual' : ''}">
        <td><b>${C.esc(e.name)}</b>${e.submitted ? ' <span class="chip ok">submitted</span>' : ''}</td>
        <td>${e.words}${e.min ? ' / ' + e.min : ''}</td>
        <td>${e.errors ? `<span class="bad" data-words="${C.escAttr(e.misspelled.map(m => m.word + (m.count > 1 ? '×' + m.count : '')).join(', '))}">${e.errors}</span>` : '0'}</td>
        <td>${e.autoPoints}</td>
        <td><input class="field" type="number" min="0" max="${resultsMax}" step="0.5" data-f="points" value="${e.manualPoints != null ? e.manualPoints : ''}" placeholder="${e.autoPoints}"></td>
        <td><select data-f="grade"><option value="">${e.manualGrade ? 'auto' : e.grade + ' (auto)'}</option>${gl.map(g => `<option ${e.manualGrade === g ? 'selected' : ''}>${g}</option>`).join('')}</select> <span class="grade">${C.esc(e.grade)}</span></td>
        <td>${e.participate ? '✅' : '—'}</td>
        <td>${e.manual ? '<button class="btn small" data-reset>Reset</button>' : ''}</td></tr>`).join('');
  }
  function openResults() { send({ t: 'results' }); renderResults(); $('rOverlay').classList.remove('hidden'); }
  $('rBtn').onclick = openResults;
  $('rRefresh').onclick = () => send({ t: 'results' });
  $('rClose').onclick = () => $('rOverlay').classList.add('hidden');
  $('rRelease').onclick = () => { if (confirm('Send every student their own grade now?')) send({ t: 'releaseGrades' }); };
  $('rTable').onchange = e => {
    const tr = e.target.closest('tr[data-id]'); if (!tr) return;
    const f = e.target.dataset.f;
    if (f === 'points') send({ t: 'grade', id: tr.dataset.id, points: e.target.value === '' ? null : Number(e.target.value) });
    if (f === 'grade') send({ t: 'grade', id: tr.dataset.id, grade: e.target.value || null });
  };
  $('rTable').onclick = e => {
    const tr = e.target.closest('tr[data-id]');
    if (e.target.closest('[data-reset]')) send({ t: 'grade', id: tr.dataset.id, reset: true });
    const w = e.target.closest('[data-words]'); if (w) alert('Misspelled words:\n\n' + w.dataset.words);
  };

  // ---------- drumroll ----------
  let audio = null, drumTimers = [];
  const ac = () => audio || (audio = new (window.AudioContext || window.webkitAudioContext)());
  function noise(t0, dur, gain, freq) {
    const a = ac(), buf = a.createBuffer(1, Math.max(1, a.sampleRate * dur | 0), a.sampleRate), d = buf.getChannelData(0);
    for (let i = 0; i < d.length; i++) d[i] = (Math.random() * 2 - 1) * (1 - i / d.length);
    const src = a.createBufferSource(); src.buffer = buf;
    const f = a.createBiquadFilter(); f.type = 'bandpass'; f.frequency.value = freq; f.Q.value = 0.8;
    const g = a.createGain(); g.gain.value = gain; src.connect(f); f.connect(g); g.connect(a.destination); src.start(t0);
  }
  function roll(seconds) {                      // snare roll that speeds up and gets louder
    const a = ac(), t0 = a.currentTime + 0.05; let t = 0, step = 0.11;
    while (t < seconds) { noise(t0 + t, 0.09, 0.15 + 0.5 * (t / seconds), 1800 + 1200 * Math.random()); t += step; step = Math.max(0.028, step * 0.955); }
    return t0 + seconds;
  }
  function boom(t0, big) {
    const a = ac(), o = a.createOscillator(), g = a.createGain();
    o.type = 'sine'; o.frequency.setValueAtTime(big ? 140 : 190, t0); o.frequency.exponentialRampToValueAtTime(45, t0 + 0.4);
    g.gain.setValueAtTime(big ? 0.9 : 0.6, t0); g.gain.exponentialRampToValueAtTime(0.001, t0 + 0.55);
    o.connect(g); g.connect(a.destination); o.start(t0); o.stop(t0 + 0.6); noise(t0, big ? 0.9 : 0.35, big ? 0.5 : 0.25, big ? 4000 : 2500);
  }
  function fanfare() {
    const a = ac(); [523, 659, 784, 1047].forEach((fq, i) => {
      const o = a.createOscillator(), g = a.createGain(), t = a.currentTime + i * 0.13; o.type = 'triangle'; o.frequency.value = fq;
      g.gain.setValueAtTime(0.35, t); g.gain.exponentialRampToValueAtTime(0.001, t + 0.7); o.connect(g); g.connect(a.destination); o.start(t); o.stop(t + 0.75);
    });
  }
  function confetti() {
    const cols = ['#f7c948', '#5c54f7', '#29c78c', '#ff6b6b', '#4cc9f0', '#fff'];
    for (let i = 0; i < 120; i++) {
      const d = document.createElement('i'); d.className = 'confetti'; d.style.left = Math.random() * 100 + 'vw';
      d.style.background = cols[i % cols.length]; d.style.animationDuration = 2.5 + Math.random() * 2.5 + 's'; d.style.animationDelay = Math.random() * 0.8 + 's';
      document.body.appendChild(d); setTimeout(() => d.remove(), 6500);
    }
  }
  const later = (ms, fn) => drumTimers.push(setTimeout(fn, ms));
  function stopDrum() { drumTimers.forEach(clearTimeout); drumTimers = []; $('drum').classList.add('hidden'); }
  function runDrumroll(entries, max) {
    stopDrum(); $('drum').classList.remove('hidden'); $('drumList').innerHTML = '';
    const title = $('drumTitle');
    if (!entries.length) { title.textContent = 'Nobody joined the leaderboard'; return; }
    title.textContent = '🥁 Drumroll…'; title.classList.add('roll');
    try { ac().resume(); roll(4.2); } catch (e) { /* no audio */ }
    const order = entries.slice().reverse();          // last place first
    later(4300, () => { title.classList.remove('roll'); title.textContent = 'The results are…'; });
    let t = 5200;
    order.forEach((e, i) => {
      const remaining = order.length - 1 - i;           // how many are still to come
      later(t, () => {
        const row = document.createElement('div'); row.className = 'drow' + (e.rank <= 3 ? ' r' + e.rank : '');
        row.innerHTML = `<span class="rk">#${e.rank}</span><span class="nm">${C.esc(e.name)}</span><span class="pt">${e.points} / ${max}</span><span class="gr">${C.esc(e.grade)}</span>`;
        $('drumList').prepend(row); row.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
        try { boom(ac().currentTime, e.rank === 1); } catch (er) { /* */ }
        if (e.rank === 1) { title.textContent = '🏆 Winner!'; fanfare(); confetti(); }
      });
      const next = remaining <= 2 && remaining > 0 ? 3200 : 1300;   // build tension before the podium
      if (remaining === 2) later(t + 1000, () => { try { roll(2.1); } catch (er) { /* */ } });
      if (remaining === 1) later(t + 1000, () => { try { roll(2.1); } catch (er) { /* */ } });
      t += next;
    });
  }
  $('dBtn').onclick = $('rDrum').onclick = () => { if (confirm('Start the drumroll? This also sends every student their own grade, and shows the leaderboard to students on it.')) send({ t: 'drumroll' }); };
  $('drumClose').onclick = stopDrum;

  $('xBtn').onclick = () => {
    const a = document.createElement('a'); a.href = '/api/export?key=' + encodeURIComponent(key); a.download = ''; document.body.appendChild(a); a.click(); a.remove();
  };

  // ---------- global controls ----------
  $('defMin').onchange = () => send({ t: 'setMin', id: null, min: $('defMin').value });
  $('allowOpen').onchange = e => send({ t: 'allowOpen', on: e.target.checked });
  $('watchAll').onchange = e => send({ t: 'watchAll', on: e.target.checked });

  connect();
})();

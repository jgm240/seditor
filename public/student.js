(function () {
  'use strict';
  const $ = id => document.getElementById(id);
  const C = window.Convert;

  const state = { locked: false, away: false, questions: [], answers: {}, cur: null, loading: false, allowOpen: true, ws: null, id: localStorage.getItem('seditor.id') || '', code: '', name: '', min: 0, joined: false, hasJoinedOnce: false, retry: null };

  // ---------- editor ----------
  let sendTimer = null;
  const editor = createEditor($('paper'), { onChange });
  const fmtSel = $('format');
  Object.entries(C.FORMATS).forEach(([k, v]) => fmtSel.add(new Option(v.label, k)));
  fmtSel.value = 'docx';

  const hasQ = () => state.questions.length > 0;
  // total words across all answers (the current answer comes live from the editor)
  function words() {
    if (!hasQ()) return C.countWords(editor.getText());
    let n = 0;
    for (const q of state.questions) {
      n += C.countWords(q.id === state.cur ? editor.getText() : ((state.answers[q.id] || {}).text || ''));
    }
    return n;
  }

  function updateCounter() {
    const w = words(), min = state.min;
    const chip = $('wc');
    chip.textContent = min ? `${w} / ${min} words` : `${w} word${w === 1 ? '' : 's'}`;
    chip.className = 'chip' + (min ? (w >= min ? ' ok' : ' warn') : '');
    $('submitBtn').disabled = w < min || !state.joined;
    $('submitBtn').title = w < min ? `You need at least ${min} words to submit` : '';
  }

  function onChange() {
    if (state.loading) return;
    if (hasQ() && state.cur) state.answers[state.cur] = { html: editor.getHTML(), text: editor.getText(), skipped: false };
    updateCounter(); renderQuestions();
    $('subChip').classList.add('hidden');
    clearTimeout(sendTimer);
    sendTimer = setTimeout(sendDoc, 120);
    try { localStorage.setItem('seditor.draft.' + state.code, editor.getHTML()); } catch (e) { /* quota */ }
    updateToolbar();
  }
  function sendDoc() {
    if (state.ws && state.ws.readyState === 1 && state.joined) {
      state.ws.send(JSON.stringify({ t: 'doc', q: hasQ() ? state.cur : undefined, html: editor.getHTML(), text: editor.getText() }));
    }
  }

  // ---------- questions ----------
  const qState = q => {
    const a = state.answers[q.id] || {};
    return (a.text || '').trim() ? 'done' : (a.skipped ? 'skipped' : 'open');
  };
  function renderQuestions() {
    const on = hasQ();
    $('qside').classList.toggle('hidden', !on); $('qcard').classList.toggle('hidden', !on);
    if (!on) return;
    const idx = state.questions.findIndex(q => q.id === state.cur);
    const cur = state.questions[idx];
    $('qnum').textContent = `Question ${idx + 1} of ${state.questions.length}`;
    $('qtext').textContent = cur ? cur.text : '';
    const empty = editor.isEmpty();
    $('skipBtn').disabled = !empty;
    $('skipBtn').title = empty ? 'Come back to this question later' : 'Clear your answer first if you want to skip';
    $('qlist').innerHTML = state.questions.map((q, i) => {
      const st = qState(q);
      const label = st === 'done' ? 'Answered' : st === 'skipped' ? 'Skipped – come back' : 'Not answered';
      return `<li data-id="${q.id}" class="${st} ${q.id === state.cur ? 'cur' : ''}"><span class="badge">${st === 'done' ? '✓' : st === 'skipped' ? '⏭' : i + 1}</span><span>${C.esc(q.text.length > 60 ? q.text.slice(0, 58) + '…' : q.text)}<span class="qs">${label}</span></span></li>`;
    }).join('');
  }
  function switchTo(id) {
    if (id === state.cur) return;
    if (state.cur) state.answers[state.cur] = { html: editor.getHTML(), text: editor.getText(), skipped: (state.answers[state.cur] || {}).skipped && editor.isEmpty() };
    state.cur = id;
    state.loading = true; editor.setHTML((state.answers[id] || {}).html || ''); state.loading = false;
    renderQuestions(); updateCounter(); editor.focus();
  }
  // next question to work on: unanswered ones first (in order, after the current), skipped ones last
  function nextPending() {
    const qs = state.questions, n = qs.length, start = qs.findIndex(q => q.id === state.cur);
    const order = Array.from({ length: n - 1 }, (_, k) => qs[(start + 1 + k) % n]);
    return order.find(q => qState(q) === 'open') || order.find(q => qState(q) === 'skipped') || null;
  }
  $('skipBtn').onclick = () => {
    if (!editor.isEmpty()) return;
    state.answers[state.cur] = { html: '', text: '', skipped: true };
    if (state.ws) state.ws.send(JSON.stringify({ t: 'skip', q: state.cur, on: true }));
    const nx = nextPending();
    if (nx) { switchTo(nx.id); banner('Skipped – it is saved in the list on the left'); } else { renderQuestions(); banner('No other questions left'); }
  };
  $('nextBtn').onclick = () => { const nx = nextPending(); if (nx) switchTo(nx.id); else banner('That was the last open question'); };
  $('qlist').onclick = e => { const li = e.target.closest('li'); if (li) switchTo(li.dataset.id); };
  function setQuestions(list, answers) {
    state.questions = list || [];
    if (answers) state.answers = Object.assign({}, answers, hasQ() && state.cur ? { [state.cur]: state.answers[state.cur] } : {});
    if (!hasQ()) { state.cur = null; renderQuestions(); return; }
    if (!state.questions.some(q => q.id === state.cur)) {
      const first = state.questions.find(q => qState(q) === 'open') || state.questions[0];
      state.cur = null; switchTo(first.id);
    } else renderQuestions();
    updateCounter();
  }

  // ---------- toolbar ----------
  const toolbar = $('toolbar');
  toolbar.addEventListener('mousedown', e => { if (e.target.closest('.tb')) e.preventDefault(); });
  toolbar.addEventListener('click', e => {
    const b = e.target.closest('.tb'); if (!b) return;
    if (b.dataset.cmd) editor.command(b.dataset.cmd);
    else if (b.dataset.block) {
      const t = b.dataset.block;
      const cur = editor.blockType();
      if (t === 'quote') editor.command('formatBlock', cur === 'quote' ? 'P' : 'BLOCKQUOTE');
      else editor.command('formatBlock', t === 'p' || cur === t ? 'P' : t.toUpperCase());
    }
    updateToolbar();
  });
  function updateToolbar() {
    toolbar.querySelectorAll('.tb[data-cmd]').forEach(b => {
      const c = b.dataset.cmd;
      if (['bold', 'italic', 'underline', 'strikeThrough', 'insertUnorderedList', 'insertOrderedList'].includes(c)) b.classList.toggle('on', editor.state(c));
    });
    const bt = editor.blockType();
    toolbar.querySelectorAll('.tb[data-block]').forEach(b => b.classList.toggle('on', b.dataset.block === bt && bt !== 'p'));
  }
  document.addEventListener('selectionchange', () => { if (document.activeElement === $('paper')) updateToolbar(); });

  // ---------- files ----------
  function banner(msg, ms) {
    const b = $('banner'); b.textContent = msg; b.classList.remove('hidden');
    clearTimeout(banner.t); banner.t = setTimeout(() => b.classList.add('hidden'), ms || 3000);
  }
  function setAllowOpen(on) {
    state.allowOpen = on; $('openBtn').disabled = !on;
    $('openBtn').title = on ? '' : 'Opening files is disabled for this test';
    $('openBtn').classList.toggle('hidden', !on);
  }
  $('openBtn').onclick = () => { if (state.allowOpen) $('fileInput').click(); };
  $('fileInput').onchange = async e => {
    const f = e.target.files[0]; e.target.value = '';
    if (!f || !state.allowOpen) return;
    if (!editor.isEmpty() && !confirm('Replace what you have written with this file?')) return;
    try {
      const r = await C.importFile(f);
      editor.setHTML(r.html);
      $('fileName').value = r.name || 'Untitled';
      fmtSel.value = r.format in C.FORMATS ? r.format : 'txt';
      banner(`Opened ${f.name}`);
    } catch (err) { banner('Could not open file: ' + err.message, 5000); }
  };
  async function save() {
    const fmt = fmtSel.value;
    const base = ($('fileName').value.trim() || 'Untitled').replace(/[\\/:*?"<>|]+/g, '_').replace(/\.(txt|md|rtf|docx|odt)$/i, '');
    try {
      const blob = await C.exportHtml(editor.getHTML(), fmt);
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob); a.download = `${base}.${C.FORMATS[fmt].ext}`;
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 4000);
      banner(`Saved ${a.download}`);
    } catch (err) { banner('Save failed: ' + err.message, 5000); }
  }
  $('saveBtn').onclick = save;
  document.addEventListener('keydown', e => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 's') { e.preventDefault(); if (state.joined) save(); }
  });
  window.addEventListener('beforeunload', e => { if (state.joined && !editor.isEmpty()) { e.preventDefault(); e.returnValue = ''; } });

  // ---------- lock screen (browser: full screen + report when the student leaves) ----------
  // A web page cannot block other windows – that needs the native apps. Here we make leaving visible and report it.
  const isFull = () => !!document.fullscreenElement;
  function reportAway(away) {
    if (!state.locked || state.away === away) return;
    state.away = away; if (state.ws && state.ws.readyState === 1) state.ws.send(JSON.stringify({ t: 'focus', away }));
  }
  const onTeacherPc = ['localhost', '127.0.0.1', '[::1]'].includes(location.hostname);   // a teacher testing on the server computer is never locked
  function updateLock() {
    if (onTeacherPc) { $('lockOverlay').classList.add('hidden'); return; }
    const need = state.locked && !isFull();
    $('lockOverlay').classList.toggle('hidden', !need);
    reportAway(state.locked && (!isFull() || document.hidden || !document.hasFocus()));
  }
  function setLocked(on) {
    state.locked = on;
    if (!on) { state.away = false; if (isFull()) document.exitFullscreen().catch(() => {}); }
    updateLock();
    if (on) banner('🔒 Your teacher locked the test', 3500); else if (state.ws) { banner('🔓 Test unlocked'); }
  }
  $('lockGo').onclick = () => { (document.documentElement.requestFullscreen ? document.documentElement.requestFullscreen() : Promise.reject()).catch(() => {}).finally(updateLock); };
  document.addEventListener('fullscreenchange', updateLock);
  document.addEventListener('visibilitychange', updateLock);
  window.addEventListener('blur', updateLock); window.addEventListener('focus', updateLock);

  // ---------- leaderboard / grade ----------
  $('partBox').checked = false;
  $('partBox').onchange = e => { if (state.ws) state.ws.send(JSON.stringify({ t: 'participate', on: e.target.checked })); banner(e.target.checked ? 'You will appear on the leaderboard' : 'You will not appear on the leaderboard'); };
  $('gradeClose').onclick = () => $('gradeOverlay').classList.add('hidden');
  $('lbClose').onclick = () => $('lbOverlay').classList.add('hidden');
  function showGrade(m) {
    $('gradeBig').textContent = m.grade; $('gradePts').textContent = `${m.points} / ${m.max} points`;
    $('gradeInfo').textContent = m.manual ? 'Adjusted by your teacher.' : (m.errors ? `${m.errors} spelling mistake${m.errors === 1 ? '' : 's'}: ${(m.misspelled || []).map(x => x.word).join(', ')}` : 'No spelling mistakes found.');
    $('gradeOverlay').classList.remove('hidden');
  }
  function showLeaderboard(m) {
    $('lbList').innerHTML = m.entries.map(e => `<div class="drow ${e.rank <= 3 ? 'r' + e.rank : ''}" style="${e.name === m.you ? 'outline:3px solid #5c54f7' : ''}"><span class="rk">#${e.rank}</span><span class="nm">${C.esc(e.name)}</span><span class="pt">${e.points}</span><span class="gr">${C.esc(e.grade)}</span></div>`).join('') || '<div class="muted" style="color:#fff">Nobody is on the leaderboard.</div>';
    $('gradeOverlay').classList.add('hidden'); $('lbOverlay').classList.remove('hidden');
  }

  // ---------- submit ----------
  $('submitBtn').onclick = () => {
    if (!confirm('Submit your work? You can keep editing afterwards, but your teacher will be told you are finished.')) return;
    sendDoc();
    state.ws.send(JSON.stringify({ t: 'submit' }));
  };

  // ---------- connection ----------
  function setConn(ok) { $('conn').classList.toggle('off', !ok); $('conn').title = ok ? 'Connected' : 'Reconnecting…'; }

  function connect() {
    clearTimeout(state.retry);
    const ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws?role=student`);
    state.ws = ws;
    ws.onopen = () => ws.send(JSON.stringify({ t: 'join', code: state.code, name: state.name, id: state.id }));
    ws.onmessage = ev => onMsg(JSON.parse(ev.data));
    ws.onclose = () => {
      if (state.ws !== ws) return;
      setConn(false);
      if (state.joined) state.retry = setTimeout(connect, 1500);
      else if ($('joinScreen').classList.contains('hidden') === false) { $('joinErr').textContent = $('joinErr').textContent || 'Cannot reach the server.'; }
    };
  }

  function onMsg(m) {
    switch (m.t) {
      case 'joinError':
        state.joined = false; $('joinErr').textContent = m.msg;
        if (state.ws) { const w = state.ws; state.ws = null; w.close(); }
        // when auto-rejoining fails, show the join form again
        $('app').classList.add('hidden'); $('joinScreen').classList.remove('hidden');
        break;
      case 'joined': {
        state.id = m.id; localStorage.setItem('seditor.id', m.id);
        state.min = m.min; state.joined = true; setConn(true);
        sessionStorage.setItem('seditor.session', JSON.stringify({ code: state.code, name: state.name }));
        $('joinScreen').classList.add('hidden'); $('app').classList.remove('hidden');
        $('who').textContent = state.name;
        if (!state.hasJoinedOnce) {
          if (m.questions && m.questions.length) { state.answers = m.answers || {}; setQuestions(m.questions); }
          else if (m.html && m.html.replace(/<[^>]*>/g, '').trim()) editor.setHTML(m.html);
          else {
            const d = localStorage.getItem('seditor.draft.' + state.code);
            if (d && d.replace(/<[^>]*>/g, '').trim()) editor.setHTML(d);
          }
          state.hasJoinedOnce = true;
        }
        if (state.hasJoinedOnce && (m.questions || []).length !== state.questions.length) setQuestions(m.questions || [], m.answers);
        $('partBox').checked = !!m.participate; setLocked(!!m.locked);
        setWatching(m.watching); setAllowOpen(m.allowOpen !== false);
        if (m.submitted) $('subChip').classList.remove('hidden');
        updateCounter(); sendDoc(); editor.focus();
        break;
      }
      case 'min': state.min = m.min; updateCounter(); banner(m.min ? `Minimum word count is now ${m.min}` : 'No minimum word count'); break;
      case 'questions': setQuestions(m.questions || []); banner(m.questions && m.questions.length ? 'Your teacher updated the questions' : 'Questions removed'); break;
      case 'watching': setWatching(m.on); break;
      case 'lock': setLocked(!!m.on); break;
      case 'grade': showGrade(m); break;
      case 'leaderboard': showLeaderboard(m); break;
      case 'allowOpen': setAllowOpen(m.on); banner(m.on ? 'Opening files is now allowed' : 'Opening files is now disabled'); break;
      case 'submitted': $('subChip').classList.remove('hidden'); banner('Submitted ✓'); break;
      case 'submitError': banner(m.msg, 4000); break;
      case 'kicked':
        state.joined = false; sessionStorage.removeItem('seditor.session');
        alert('You were removed from the session by your teacher.'); location.reload(); break;
    }
  }
  let wasWatching = false;
  function setWatching(on) {
    $('watchChip').classList.toggle('hidden', !on);
    if (on && !wasWatching) banner('👁 Your teacher is now watching your screen', 3500);
    wasWatching = on;
  }

  // ---------- join form ----------
  $('joinForm').onsubmit = e => {
    e.preventDefault();
    state.code = $('code').value.trim().toUpperCase();
    state.name = $('name').value.trim();
    $('joinErr').textContent = '';
    localStorage.setItem('seditor.name', state.name);
    connect();
  };
  $('name').value = localStorage.getItem('seditor.name') || '';
  // resume after a page refresh
  try {
    const prev = JSON.parse(sessionStorage.getItem('seditor.session') || 'null');
    if (prev) { $('code').value = prev.code; $('name').value = prev.name; state.code = prev.code; state.name = prev.name; connect(); }
  } catch (e) { /* ignore */ }
  updateCounter();
})();

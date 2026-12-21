#!/usr/bin/env node
'use strict';
// SEditor – classroom test editor server.
// Usage: node server.js [--port 3000] [--min 250] [--code ABC123] [--no-open]

const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { spawn } = require('child_process');
const { WebSocketServer } = require('ws');
const JSZip = require('jszip');
const SED = require('./testresults');
const G = require('./grading');

// ---------- options ----------
const argv = process.argv.slice(2);
const opt = (name, def) => {
  const i = argv.indexOf('--' + name);
  return i >= 0 && argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : def;
};
const PORT = parseInt(opt('port', process.env.PORT || '3000'), 10);
const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // no look-alikes (0/O, 1/I/L)
const genCode = () => Array.from(crypto.randomBytes(6), b => ALPHABET[b % ALPHABET.length]).join('');
const session = {
  code: (opt('code', '') || genCode()).toUpperCase(),
  teacherKey: opt('key', '') || crypto.randomBytes(12).toString('hex'),
  defaultMin: Math.max(0, parseInt(opt('min', '0'), 10) || 0),
  watchAll: false,
  teacherName: opt('teacher', 'Teacher'),
  questions: [], // [{ id, text }]
  grading: G.defaultGrading(),
  locked: false, // 'Lock screen' – native apps enter kiosk mode, the browser asks for full screen
  released: false, // grades have been sent to the students
  allowOpen: !argv.includes('--block-open'),
  watchId: null,
  students: new Map(), // id -> student
  startedAt: new Date(),
};

const stamp = session.startedAt.toISOString().slice(0, 16).replace(/[:T]/g, '-');
const OUT_DIR = path.join(opt('data', path.join(__dirname, 'submissions')), `${stamp}-${session.code}`);

// ---------- static files ----------
const PUBLIC = path.join(__dirname, 'public');
const MIME = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.ico': 'image/x-icon',
};
const lanIps = () => Object.values(os.networkInterfaces()).flat()
  .filter(i => i && i.family === 'IPv4' && !i.internal).map(i => i.address);
const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://x');
  if (url.pathname === '/api/info') {
    if (url.searchParams.get('key') !== session.teacherKey) { res.writeHead(403).end('Forbidden'); return; }
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ code: session.code, urls: lanIps().map(ip => `http://${ip}:${PORT}`), outDir: OUT_DIR }));
    return;
  }
  if (url.pathname === '/api/export') {
    if (url.searchParams.get('key') !== session.teacherKey) { res.writeHead(403).end('Forbidden'); return; }
    exportZip().then(buf => {
      res.writeHead(200, { 'Content-Type': 'application/zip', 'Content-Disposition': `attachment; filename="results-${session.code}.zip"`, 'Content-Length': buf.length });
      res.end(buf);
    }).catch(e => { res.writeHead(500).end('Export failed: ' + e.message); });
    return;
  }
  let p = decodeURIComponent(url.pathname);
  if (p === '/') p = '/student.html';
  if (p === '/teacher') p = '/teacher.html';
  const file = path.normalize(path.join(PUBLIC, p));
  if (!file.startsWith(PUBLIC + path.sep)) { res.writeHead(403).end('Forbidden'); return; }
  fs.readFile(file, (err, data) => {
    if (err) { res.writeHead(404).end('Not found'); return; }
    res.writeHead(200, {
      'Content-Type': MIME[path.extname(file)] || 'application/octet-stream',
      'Cache-Control': 'no-store',
    });
    res.end(data);
  });
});

// ---------- helpers ----------
const send = (ws, msg) => { if (ws && ws.readyState === 1) ws.send(JSON.stringify(msg)); };
let teacherWs = null;
const toTeacher = msg => send(teacherWs, msg);
const minFor = s => (s.minOverride != null ? s.minOverride : session.defaultMin);
const isWatched = s => session.watchAll || session.watchId === s.id;
const publicInfo = s => ({
  id: s.id, name: s.name, online: !!s.ws, words: s.words, min: minFor(s), override: s.minOverride != null,
  participate: s.participate, away: s.away, awayCount: s.awayCount, snippet: s.text.slice(-240), skipped: qStats(s).skipped, answered: qStats(s).answered, total: session.questions.length, submitted: s.submitted, lastActive: s.lastActive, watched: isWatched(s),
});
const WORD_RE = /[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*/gu;
const countWords = t => (t.match(WORD_RE) || []).length;
const QKEY = '_'; // answer slot used when the test has no questions
const slotsOf = () => (session.questions.length ? session.questions.map(q => q.id) : [QKEY]);
function qStats(s) {
  let answered = 0, skipped = 0;
  for (const q of session.questions) {
    const a = s.answers[q.id];
    if (a && a.text.trim()) answered++; else if (a && a.skipped) skipped++;
  }
  return { answered, skipped };
}
const escH = t => t.replace(/[&<>]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c]));
// Re-derive the combined document/word-count from the per-question answers.
function recompute(s) {
  if (!session.questions.length) {
    const a = s.answers[QKEY] || { html: '', text: '' };
    s.html = a.html; s.text = a.text;
  } else {
    s.html = session.questions.map((q, i) => {
      const a = s.answers[q.id] || { html: '', text: '', skipped: false };
      const state = a.text.trim() ? '' : (a.skipped ? '<p><em>[skipped – saved for later]</em></p>' : '<p><em>[not answered yet]</em></p>');
      return `<h3>${i + 1}. ${escH(q.text)}</h3>${a.text.trim() ? a.html : state}`;
    }).join('');
    s.text = session.questions.map((q, i) => `${i + 1}. ${q.text}\n${(s.answers[q.id] || { text: '' }).text}`).join('\n\n');
  }
  s.words = slotsOf().reduce((n, k) => n + countWords((s.answers[k] || { text: '' }).text), 0);
}
const spellCache = new Map(); // student id -> { key, res }
const answersText = s => slotsOf().map(k => (s.answers[k] || { text: '' }).text).join('\n');
/** Spell check + automatic points + final grade (teacher overrides win). */
function evaluate(s) {
  const text = answersText(s), key = session.grading.lang + '|' + text;
  let c = spellCache.get(s.id);
  if (!c || c.key !== key) { c = { key, res: G.spellCheck(text, session.grading.lang) }; spellCache.set(s.id, c); }
  const auto = G.autoPoints({ words: s.words, errors: c.res.errors }, minFor(s), session.grading);
  const points = s.manualPoints != null ? s.manualPoints : auto;
  const grade = s.manualGrade || G.gradeFor(points, session.grading);
  return {
    id: s.id, name: s.name, words: s.words, errors: c.res.errors, misspelled: c.res.misspelled, autoPoints: auto,
    manualPoints: s.manualPoints, manualGrade: s.manualGrade, points, grade, manual: s.manualPoints != null || !!s.manualGrade,
    participate: s.participate, submitted: s.submitted, min: minFor(s), max: session.grading.max,
  };
}
const sendResults = () => toTeacher({ t: 'results', max: session.grading.max, list: [...session.students.values()].map(evaluate) });
function sendGrade(s) {
  if (!session.released || !s.ws) return;
  const e = evaluate(s);
  send(s.ws, { t: 'grade', grade: e.grade, points: e.points, max: e.max, errors: e.errors, misspelled: e.misspelled.slice(0, 15), manual: e.manual });
}
function leaderboardEntries() {
  const rows = [...session.students.values()].filter(s => s.participate).map(evaluate)
    .map(e => ({ name: e.name, points: e.points, grade: e.grade }));
  return G.leaderboard(rows);
}
function resultsOf(s) {
  const base = {
    session: session.code, savedAt: new Date().toISOString(), submitted: s.submitted, leftEditorCount: s.awayCount, totalWords: s.words, minWords: minFor(s),
    grading: (() => { const e = evaluate(s); return { grade: e.grade, points: e.points, maxPoints: e.max, spellingErrors: e.errors, misspelledWords: e.misspelled.map(m => m.word), manualOverride: e.manual }; })(),
  };
  if (!session.questions.length) return Object.assign(base, { document: (s.answers[QKEY] || { text: '' }).text });
  return Object.assign(base, {
    questions: session.questions.map((q, i) => {
      const a = s.answers[q.id] || { text: '', skipped: false };
      const status = a.text.trim() ? 'answered' : (a.skipped ? 'skipped' : 'unanswered');
      return { number: i + 1, id: q.id, prompt: q.text, status, words: countWords(a.text), answer: a.text };
    }),
  });
}
const safeName = n => n.replace(/[^\p{L}\p{N} _.-]/gu, '_').trim().slice(0, 60) || 'student';

function notifyWatching(s) { send(s.ws, { t: 'watching', on: isWatched(s) }); }
function notifyAllWatching() { for (const s of session.students.values()) notifyWatching(s); }

function teacherState() {
  return {
    t: 'state', locked: session.locked, grading: session.grading, presets: G.PRESETS.map(p => ({ id: p.id, name: p.name, labels: p.labels, percents: p.percents })), langs: Object.entries(G.LANGS).map(([id, v]) => ({ id, label: v[0] })), released: session.released, teacher: session.teacherName, questions: session.questions, code: session.code, defaultMin: session.defaultMin, allowOpen: session.allowOpen, watchAll: session.watchAll,
    watchId: session.watchId, students: [...session.students.values()].map(publicInfo),
  };
}

const saveTimers = new Map();
function scheduleSave(s) {
  clearTimeout(saveTimers.get(s.id));
  saveTimers.set(s.id, setTimeout(() => {
    try {
      fs.mkdirSync(OUT_DIR, { recursive: true });
      const base = path.join(OUT_DIR, safeName(s.name));
      fs.writeFileSync(base + '.txt', s.text);
      fs.writeFileSync(base + '.html', s.html);
      fs.writeFileSync(base + '.testresults', SED.write(session.teacherName, s.name, resultsOf(s)));
    } catch (e) { console.error('save failed:', e.message); }
  }, 1500));
}

// One zip with every student's .testresults, .txt and .html (built from live state, not from the autosaved files) + summary.csv
async function exportZip() {
  const zip = new JSZip();
  const csv = cell => `"${String(cell).replace(/"/g, '""')}"`;
  const rows = [['Student', 'Words', 'Min words', 'Spelling errors', 'Auto points', 'Final points', 'Max points', 'Grade', 'Teacher adjusted', 'Submitted', 'On leaderboard'].map(csv).join(',')];
  for (const s of [...session.students.values()].sort((a, b) => a.name.localeCompare(b.name))) {
    const base = safeName(s.name), e = evaluate(s);
    zip.file(base + '.testresults', SED.write(session.teacherName, s.name, resultsOf(s)));
    zip.file(base + '.txt', s.text); zip.file(base + '.html', s.html);
    rows.push([s.name, e.words, e.min, e.errors, e.autoPoints, e.points, e.max, e.grade, e.manual ? 'yes' : 'no', s.submitted ? 'yes' : 'no', s.participate ? 'yes' : 'no'].map(csv).join(','));
  }
  zip.file('summary.csv', '\ufeff' + rows.join('\r\n') + '\r\n');
  return zip.generateAsync({ type: 'nodebuffer', compression: 'DEFLATE' });
}

// ---------- websocket ----------
const wss = new WebSocketServer({ noServer: true, maxPayload: 8 * 1024 * 1024 });
server.on('upgrade', (req, sock, head) => {
  const u = new URL(req.url, 'http://x');
  if (u.pathname !== '/ws') { sock.destroy(); return; }
  wss.handleUpgrade(req, sock, head, ws => {
    ws.role = u.searchParams.get('role');
    ws.teacherKeyOk = ws.role === 'teacher' &&
      u.searchParams.get('key') === session.teacherKey;
    wss.emit('connection', ws);
  });
});

wss.on('connection', ws => {
  ws.isAlive = true;
  ws.on('pong', () => { ws.isAlive = true; });
  ws.on('error', () => {});

  if (ws.role === 'teacher') {
    if (!ws.teacherKeyOk) { send(ws, { t: 'error', msg: 'Bad teacher key' }); ws.close(); return; }
    if (teacherWs && teacherWs.readyState === 1) teacherWs.close();
    teacherWs = ws;
    send(ws, teacherState());
    ws.on('message', raw => onTeacher(ws, raw));
    ws.on('close', () => {
      if (teacherWs === ws) {
        teacherWs = null; session.watchAll = false; session.watchId = null; notifyAllWatching();
      }
    });
  } else {
    ws.on('message', raw => onStudent(ws, raw));
    ws.on('close', () => {
      const s = ws.student;
      if (s && s.ws === ws) { s.ws = null; toTeacher({ t: 'student', s: publicInfo(s) }); }
    });
  }
});

function onTeacher(ws, raw) {
  let m; try { m = JSON.parse(raw); } catch { return; }
  switch (m.t) {
    case 'setMin': {
      const n = Math.max(0, Math.min(100000, parseInt(m.min, 10) || 0));
      if (m.id) {
        const s = session.students.get(m.id); if (!s) return;
        s.minOverride = m.reset ? null : n;
        send(s.ws, { t: 'min', min: minFor(s) });
        toTeacher({ t: 'student', s: publicInfo(s) });
      } else {
        session.defaultMin = n;
        for (const s of session.students.values()) {
          send(s.ws, { t: 'min', min: minFor(s) });
        }
        toTeacher(teacherState());
      }
      break;
    }
    case 'watch': { // open/close one student's live view
      session.watchId = m.id && session.students.has(m.id) ? m.id : null;
      notifyAllWatching();
      toTeacher({ t: 'watchState', watchAll: session.watchAll, watchId: session.watchId });
      const s = session.students.get(session.watchId);
      if (s) toTeacher({ t: 'doc', id: s.id, html: s.html });
      break;
    }
    case 'watchAll':
      session.watchAll = !!m.on; notifyAllWatching();
      toTeacher({ t: 'watchState', watchAll: session.watchAll, watchId: session.watchId });
      break;
    case 'setGrading':
      session.grading = G.sanitizeGrading(m.grading || {}, session.grading);
      spellCache.clear();
      for (const s of session.students.values()) { scheduleSave(s); sendGrade(s); }
      toTeacher(teacherState()); sendResults();
      break;
    case 'results': sendResults(); break;
    case 'grade': {
      const s = session.students.get(m.id); if (!s) break;
      if (m.reset) { s.manualPoints = null; s.manualGrade = null; }
      else {
        if ('points' in m) s.manualPoints = m.points === null || m.points === '' ? null : Math.max(0, Math.min(session.grading.max, Number(m.points) || 0));
        if ('grade' in m) s.manualGrade = session.grading.grades.some(g => g.label === m.grade) ? m.grade : null;
      }
      scheduleSave(s); sendGrade(s); sendResults();
      break;
    }
    case 'releaseGrades':
      session.released = true;
      for (const s of session.students.values()) sendGrade(s);
      toTeacher(teacherState());
      break;
    case 'drumroll': {
      session.released = true;
      for (const s of session.students.values()) sendGrade(s);
      const entries = leaderboardEntries();
      toTeacher({ t: 'drumroll', entries, max: session.grading.max, total: session.students.size });
      for (const s of session.students.values()) if (s.participate) send(s.ws, { t: 'leaderboard', entries, you: s.name });
      toTeacher(teacherState());
      break;
    }
    case 'lock':
      session.locked = !!m.on;
      for (const s of session.students.values()) send(s.ws, { t: 'lock', on: session.locked });
      toTeacher(teacherState());
      break;
    case 'setTeacher':
      session.teacherName = String(m.name || '').replace(/[\r\n]+/g, ' ').trim().slice(0, 80) || 'Teacher';
      for (const s of session.students.values()) scheduleSave(s);
      break;
    case 'setQuestions': {
      const list = Array.isArray(m.questions) ? m.questions : [];
      session.questions = list.slice(0, 100).map(q => ({
        id: /^[a-z0-9]{4,24}$/i.test(q && q.id) ? q.id : crypto.randomBytes(4).toString('hex'),
        text: String((q && q.text) || '').slice(0, 4000).trim(),
      })).filter(q => q.text);
      for (const s of session.students.values()) {
        recompute(s); send(s.ws, { t: 'questions', questions: session.questions }); scheduleSave(s);
      }
      toTeacher(teacherState());
      break;
    }
    case 'allowOpen':
      session.allowOpen = !!m.on;
      for (const s of session.students.values()) send(s.ws, { t: 'allowOpen', on: session.allowOpen });
      break;
    case 'kick': {
      const s = session.students.get(m.id);
      if (s) { send(s.ws, { t: 'kicked' }); if (s.ws) s.ws.close(); session.students.delete(s.id); toTeacher(teacherState()); }
      break;
    }
  }
}

function onStudent(ws, raw) {
  let m; try { m = JSON.parse(raw); } catch { return; }
  if (m.t === 'join') {
    if (String(m.code || '').trim().toUpperCase() !== session.code) {
      send(ws, { t: 'joinError', msg: 'Wrong join code.' }); return;
    }
    const name = String(m.name || '').trim().slice(0, 60);
    if (!name) { send(ws, { t: 'joinError', msg: 'Please enter your name.' }); return; }
    const id = /^[a-f0-9]{16,32}$/.test(m.id || '') ? m.id : crypto.randomBytes(8).toString('hex');
    let s = session.students.get(id);
    if (!s) {
      for (const o of session.students.values()) {
        if (o.name.toLowerCase() === name.toLowerCase()) {
          send(ws, { t: 'joinError', msg: 'That name is already taken in this session.' }); return;
        }
      }
      s = { id, name, html: '', text: '', answers: {}, manualPoints: null, manualGrade: null, participate: false, away: false, awayCount: 0, words: 0, minOverride: null, submitted: false, ws: null, lastActive: Date.now() };
      session.students.set(id, s);
    }
    if (s.ws && s.ws !== ws) { s.ws.student = null; s.ws.close(); }
    s.ws = ws; ws.student = s; s.name = name;
    send(ws, { t: 'joined', id, min: minFor(s), allowOpen: session.allowOpen, participate: s.participate, locked: session.locked, questions: session.questions, answers: s.answers, html: s.html, watching: isWatched(s), submitted: s.submitted });
    toTeacher({ t: 'student', s: publicInfo(s) });
    sendGrade(s);
    return;
  }
  const s = ws.student; if (!s) return;
  if (m.t === 'focus') { // the student left / came back to the editor window
    const away = !!m.away;
    if (away && !s.away) s.awayCount++;
    s.away = away; scheduleSave(s); toTeacher({ t: 'student', s: publicInfo(s) });
    return;
  }
  if (m.t === 'participate') { s.participate = !!m.on; toTeacher({ t: 'student', s: publicInfo(s) }); return; }
  if (m.t === 'doc') {
    if (typeof m.html !== 'string' || typeof m.text !== 'string') return;
    const key = session.questions.length ? m.q : QKEY;
    if (!slotsOf().includes(key)) return;
    const prev = s.answers[key] || {};
    s.answers[key] = { html: m.html.slice(0, 1_000_000), text: m.text.slice(0, 500_000), skipped: m.text.trim() ? false : !!prev.skipped };
    s.lastActive = Date.now(); s.submitted = false;
    recompute(s);
    toTeacher({ t: 'student', s: publicInfo(s) });
    if (isWatched(s)) toTeacher({ t: 'doc', id: s.id, html: s.html });
    scheduleSave(s);
  } else if (m.t === 'skip') {
    if (!session.questions.some(q => q.id === m.q)) return;
    const a = s.answers[m.q] || { html: '', text: '' };
    a.skipped = !!m.on && !a.text.trim(); s.answers[m.q] = a;
    recompute(s); toTeacher({ t: 'student', s: publicInfo(s) });
    if (isWatched(s)) toTeacher({ t: 'doc', id: s.id, html: s.html });
    scheduleSave(s);
  } else if (m.t === 'submit') {
    if (s.words < minFor(s)) { send(ws, { t: 'submitError', msg: `Minimum is ${minFor(s)} words.` }); return; }
    s.submitted = true; scheduleSave(s); sendResults();
    send(ws, { t: 'submitted' });
    toTeacher({ t: 'student', s: publicInfo(s) });
  }
}

// keep-alive
setInterval(() => {
  for (const ws of wss.clients) {
    if (!ws.isAlive) { ws.terminate(); continue; }
    ws.isAlive = false; ws.ping();
  }
}, 15000);

// ---------- start ----------
server.on('error', e => {
  if (e.code === 'EADDRINUSE') console.error(`\n  Port ${PORT} is already in use. Try:  node server.js --port ${PORT + 1}\n`);
  else console.error(e);
  process.exit(1);
});
server.listen(PORT, '0.0.0.0', () => {
  const lan = lanIps();
  const teacherUrl = `http://localhost:${PORT}/teacher?key=${session.teacherKey}`;
  console.log('\n  SEditor test server running\n');
  console.log(`  JOIN CODE:   ${session.code}`);
  console.log('  Students open:');
  (lan.length ? lan : ['localhost']).forEach(ip => console.log(`     http://${ip}:${PORT}`));
  console.log(`\n  Teacher dashboard (keep private):\n     ${teacherUrl}`);
  console.log(`\n  Student work is saved to: ${OUT_DIR}\n`);
  if (!argv.includes('--no-open') && process.platform === 'darwin') {
    spawn('open', [teacherUrl], { stdio: 'ignore', detached: true }).unref();
  }
});

'use strict';
// Grading: spell-check based automatic points, grade scales and the leaderboard.
const fs = require('fs');
const path = require('path');
const nspell = require('nspell');

const ALL_LANGS = {
  'en': ['English (US)', 'dictionary-en'], 'en-gb': ['English (UK)', 'dictionary-en-gb'],
  'de': ['Deutsch', 'dictionary-de'], 'sv': ['Svenska', 'dictionary-sv'],
  'fr': ['Français', 'dictionary-fr'], 'es': ['Español', 'dictionary-es'], 'nl': ['Nederlands', 'dictionary-nl'],
};
// Only languages whose dictionary package is installed are offered (all but English are optionalDependencies).
const LANGS = Object.fromEntries(Object.entries(ALL_LANGS).filter(([, v]) => fs.existsSync(path.join(__dirname, 'node_modules', v[1], 'index.dic'))));
const spellers = new Map();
function speller(lang) {
  if (!LANGS[lang]) lang = 'en';
  if (!spellers.has(lang)) {
    const dir = path.join(__dirname, 'node_modules', LANGS[lang][1]);
    spellers.set(lang, nspell({ aff: fs.readFileSync(path.join(dir, 'index.aff')), dic: fs.readFileSync(path.join(dir, 'index.dic')) }));
  }
  return spellers.get(lang);
}

const WORD_RE = /[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*/gu;
const countWords = t => (t.match(WORD_RE) || []).length;

/** Returns { words, errors, misspelled: [{ word, count }] } – every occurrence of an unknown word is one error. */
function spellCheck(text, lang) {
  const sp = speller(lang);
  const seen = new Map();
  let words = 0, errors = 0;
  for (const raw of text.match(WORD_RE) || []) {
    words++;
    const w = raw.replace(/’/g, "'");
    if (/\d/.test(w) || w.length < 2) continue;
    const parts = w.split('-').filter(Boolean);
    const bad = parts.some(p => p.length > 1 && !sp.correct(p) && !sp.correct(p.toLowerCase()));
    if (bad) { errors++; seen.set(w, (seen.get(w) || 0) + 1); }
  }
  const misspelled = [...seen].map(([word, count]) => ({ word, count })).sort((a, b) => b.count - a.count || a.word.localeCompare(b.word));
  return { words, errors, misspelled: misspelled.slice(0, 60) };
}

// ---------- scales ----------
const AF = ['A+', 'A', 'A-', 'B+', 'B', 'B-', 'C+', 'C', 'C-', 'D+', 'D', 'D-', 'F+', 'F', 'F-'];
const KINDS = { '1-5': 5, '1-6': 6, 'A-F': AF.length };

/** Labels best → worst. */
function labelsFor(kind, highBest) {
  if (kind === 'A-F') return AF.slice();
  const n = KINDS[kind] || 5;
  const asc = Array.from({ length: n }, (_, i) => String(i + 1));
  return highBest ? asc.reverse() : asc;
}

/** Evenly spread default ranges: grade j (best first) starts at max*(k-1-j)/k points. */
function defaultGrades(kind, highBest, max) {
  const labels = labelsFor(kind, highBest), k = labels.length;
  return labels.map((label, j) => ({ label, min: Math.round(max * (k - 1 - j) / k * 10) / 10 }));
}

function defaultGrading() {
  return { kind: '1-5', highBest: true, max: 100, deduction: 1, lang: 'en', grades: defaultGrades('1-5', true, 100) };
}

function sanitizeGrading(g, old) {
  const kind = KINDS[g && g.kind] ? g.kind : old.kind;
  const highBest = g && 'highBest' in g ? !!g.highBest : old.highBest;
  const max = Math.min(100000, Math.max(1, Number(g && g.max) || old.max));
  const deduction = Math.min(1000, Math.max(0, Number(g && g.deduction) >= 0 ? Number(g.deduction) : old.deduction));
  const lang = LANGS[g && g.lang] ? g.lang : old.lang;
  const labels = labelsFor(kind, highBest);
  let grades;
  if (Array.isArray(g && g.grades) && g.grades.length === labels.length && !(g.regenerate)) {
    let last = Infinity;
    grades = labels.map((label, i) => {
      let min = Number(g.grades[i] && g.grades[i].min); if (!isFinite(min)) min = 0;
      min = Math.max(0, Math.min(max, min)); min = Math.min(min, last); last = min; // keep non-increasing
      return { label, min: i === labels.length - 1 ? 0 : min };
    });
  } else grades = defaultGrades(kind, highBest, max);
  return { kind, highBest, max, deduction, lang, grades };
}

function gradeFor(points, grading) {
  for (const g of grading.grades) if (points >= g.min) return g.label;
  return grading.grades[grading.grades.length - 1].label;
}

const round1 = n => Math.round(n * 10) / 10;
/** Automatic points: full marks, scaled down if under the word minimum, minus a deduction per spelling error. */
function autoPoints({ words, errors }, minWords, grading) {
  if (!words) return 0;
  const lengthFactor = minWords > 0 ? Math.min(1, words / minWords) : 1;
  return round1(Math.max(0, Math.min(grading.max, grading.max * lengthFactor - errors * grading.deduction)));
}

/** Ranks by points (ties share a rank). entries: [{ name, points, grade }] */
function leaderboard(entries) {
  const sorted = entries.slice().sort((a, b) => b.points - a.points || a.name.localeCompare(b.name));
  let rank = 0, prev = null;
  return sorted.map((e, i) => { if (e.points !== prev) { rank = i + 1; prev = e.points; } return Object.assign({ rank }, e); });
}

module.exports = { LANGS, spellCheck, countWords, KINDS, labelsFor, defaultGrades, defaultGrading, sanitizeGrading, gradeFor, autoPoints, leaderboard };

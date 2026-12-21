'use strict';
// The .testresults file format (SEditor test result):
//
//   <0x89 'S' 'E' 'D'>.seditor          <- magic bytes, then the format name
//   Owner: <teacher> st <student>
//   Verify: <SHA1(teacher)> st <SHA1(student)>
//   <blank line>
//   <test results, JSON>
//   <blank line>
//   [end file]
//
// The Verify line lets a reader check that the Owner names were not edited by hand.
// (SHA-1 of a name is a consistency check, not a security signature.)
const crypto = require('crypto');
const MAGIC = Buffer.from([0x89, 0x53, 0x45, 0x44]);
const NAME = '.seditor';
const SEP = ' st ';
const END = '[end file]';
const sha1 = s => crypto.createHash('sha1').update(s, 'utf8').digest('hex');
const clean = s => String(s).replace(/[\r\n]+/g, ' ').trim();

function write(teacher, student, results) {
  teacher = clean(teacher); student = clean(student);
  const body = [
    `Owner: ${teacher}${SEP}${student}`,
    `Verify: ${sha1(teacher)}${SEP}${sha1(student)}`,
    '',
    JSON.stringify(results, null, 2),
    '',
    END,
    '',
  ].join('\n');
  return Buffer.concat([MAGIC, Buffer.from(NAME + '\n' + body, 'utf8')]);
}

function parse(buf) {
  if (!buf.subarray(0, 4).equals(MAGIC)) throw new Error('Not a .testresults file (bad magic bytes)');
  const lines = buf.subarray(4).toString('utf8').replace(/\r\n/g, '\n').split('\n');
  if (lines[0] !== NAME) throw new Error('Not a .testresults file (bad header)');
  const owner = /^Owner: (.*)$/.exec(lines[1] || '');
  const verify = /^Verify: ([0-9a-f]{40}) st ([0-9a-f]{40})$/.exec(lines[2] || '');
  if (!owner || !verify) throw new Error('Corrupt .testresults file (Owner/Verify lines)');
  const endAt = lines.lastIndexOf(END);
  if (endAt < 0) throw new Error('Truncated .testresults file (missing [end file])');
  let teacher = '', student = '', verified = false;
  for (let i = owner[1].indexOf(SEP); i >= 0; i = owner[1].indexOf(SEP, i + 1)) {
    const t = owner[1].slice(0, i), s = owner[1].slice(i + SEP.length);
    if (sha1(t) === verify[1] && sha1(s) === verify[2]) { teacher = t; student = s; verified = true; break; }
  }
  if (!verified) { const i = owner[1].lastIndexOf(SEP); teacher = owner[1].slice(0, i); student = owner[1].slice(i + SEP.length); }
  const json = lines.slice(4, endAt).join('\n').trim();
  return { teacher, student, verified, results: json ? JSON.parse(json) : null };
}

module.exports = { write, parse, sha1 };

if (require.main === module) { // node testresults.js file.testresults
  const f = process.argv[2];
  if (!f) { console.error('usage: node testresults.js <file.testresults>'); process.exit(1); }
  try {
    const r = parse(require('fs').readFileSync(f));
    console.log(`Teacher:  ${r.teacher}\nStudent:  ${r.student}\nVerified: ${r.verified ? 'yes' : 'NO – names do not match their hashes'}\n`);
    console.log(JSON.stringify(r.results, null, 2));
  } catch (e) { console.error(e.message); process.exit(1); }
}

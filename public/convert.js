/* SEditor – document converters.
 * Everything goes through one small block model:
 *   block = { type: 'p'|'h1'|'h2'|'h3'|'quote'|'ul'|'ol'|'hr', runs: [{t, b, i, u, s, c}], n }
 *   (c = inline code, n = ordinal for numbered items)
 * Exposes window.Convert.
 */
(function () {
  'use strict';
  const ZW = /[\u200b\ufeff]/g;
  const esc = s => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const escAttr = s => esc(s).replace(/"/g, '&quot;');
  const WORD_RE = /[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*/gu;
  const countWords = t => (t.match(WORD_RE) || []).length;

  // ---------------------------------------------------------------- HTML <-> blocks
  function htmlToBlocks(html) {
    const doc = new DOMParser().parseFromString('<body>' + html + '</body>', 'text/html');
    const blocks = [];
    const BLOCK = { P: 'p', DIV: 'p', H1: 'h1', H2: 'h2', H3: 'h3', H4: 'h3', H5: 'h3', H6: 'h3', BLOCKQUOTE: 'quote', PRE: 'p' };

    function inline(node, st, runs) {
      if (node.nodeType === 3) {
        const t = node.nodeValue.replace(ZW, '').replace(/\u00a0/g, ' ');
        if (t) runs.push(Object.assign({ t }, st));
        return;
      }
      if (node.nodeType !== 1) return;
      const tag = node.tagName;
      if (tag === 'BR') { runs.push(Object.assign({ t: '\n' }, st)); return; }
      const ns = Object.assign({}, st);
      if (tag === 'B' || tag === 'STRONG') ns.b = true;
      if (tag === 'I' || tag === 'EM') ns.i = true;
      if (tag === 'U') ns.u = true;
      if (tag === 'S' || tag === 'STRIKE' || tag === 'DEL') ns.s = true;
      if (tag === 'CODE') ns.c = true;
      for (const ch of node.childNodes) inline(ch, ns, runs);
    }
    function trimTrailingBr(runs) {
      while (runs.length && runs[runs.length - 1].t === '\n') runs.pop();
      return runs;
    }
    function walk(parent, listKind, depthCounter) {
      let loose = []; // loose inline content directly inside a container
      const flush = () => {
        if (loose.length) { blocks.push({ type: 'p', runs: trimTrailingBr(loose) }); loose = []; }
      };
      for (const node of parent.childNodes) {
        if (node.nodeType === 1) {
          const tag = node.tagName;
          if (tag === 'UL' || tag === 'OL') {
            flush();
            const kind = tag === 'OL' ? 'ol' : 'ul';
            let n = parseInt(node.getAttribute('start') || '1', 10) || 1;
            for (const li of node.children) {
              if (li.tagName !== 'LI') continue;
              const runs = [];
              const nested = [];
              for (const ch of li.childNodes) {
                if (ch.nodeType === 1 && (ch.tagName === 'UL' || ch.tagName === 'OL')) nested.push(ch);
                else if (ch.nodeType === 1 && (ch.tagName === 'P' || ch.tagName === 'DIV')) {
                  if (runs.length) runs.push({ t: '\n' });
                  inline(ch, {}, runs);
                } else inline(ch, {}, runs);
              }
              blocks.push({ type: kind, runs: trimTrailingBr(runs), n: n++ });
              nested.forEach(nl => walk({ childNodes: [nl] }, kind));
            }
          } else if (tag === 'HR') {
            flush(); blocks.push({ type: 'hr', runs: [] });
          } else if (BLOCK[tag]) {
            flush();
            const hasBlockKids = [...node.children].some(c => /^(P|DIV|UL|OL|H[1-6]|BLOCKQUOTE)$/.test(c.tagName));
            if (hasBlockKids) {
              const before = blocks.length;
              walk(node, listKind);
              if (BLOCK[tag] === 'quote') for (let k = before; k < blocks.length; k++) if (blocks[k].type === 'p') blocks[k].type = 'quote';
            } else {
              const runs = []; inline(node, {}, runs);
              blocks.push({ type: BLOCK[tag], runs: trimTrailingBr(runs) });
            }
          } else {
            inline(node, {}, loose);
          }
        } else inline(node, {}, loose);
      }
      flush();
    }
    walk(doc.body);
    return blocks;
  }

  function blocksToHtml(blocks) {
    let out = '', open = null;
    const closeList = () => { if (open) { out += `</${open}>`; open = null; } };
    const runsHtml = runs => runs.map(r => {
      let h = esc(r.t).replace(/\n/g, '<br>');
      if (r.c) h = `<code>${h}</code>`;
      if (r.s) h = `<s>${h}</s>`;
      if (r.u) h = `<u>${h}</u>`;
      if (r.i) h = `<em>${h}</em>`;
      if (r.b) h = `<strong>${h}</strong>`;
      return h;
    }).join('') || '<br>';
    for (const b of blocks) {
      if (b.type === 'ul' || b.type === 'ol') {
        if (open !== b.type) { closeList(); out += b.type === 'ol' && b.n > 1 ? `<ol start="${b.n}">` : `<${b.type}>`; open = b.type; }
        out += `<li>${runsHtml(b.runs)}</li>`;
        continue;
      }
      closeList();
      if (b.type === 'hr') out += '<hr>';
      else if (b.type === 'quote') out += `<blockquote>${runsHtml(b.runs)}</blockquote>`;
      else out += `<${b.type}>${runsHtml(b.runs)}</${b.type}>`;
    }
    closeList();
    return out || '<p><br></p>';
  }

  const mergeRuns = runs => {
    const out = [];
    for (const r of runs) {
      const p = out[out.length - 1];
      if (p && !!p.b === !!r.b && !!p.i === !!r.i && !!p.u === !!r.u && !!p.s === !!r.s && !!p.c === !!r.c) p.t += r.t;
      else out.push(Object.assign({}, r));
    }
    return out;
  };
  const plain = b => b.runs.map(r => r.t).join('');

  // ---------------------------------------------------------------- TXT
  function blocksToTxt(blocks) {
    return blocks.map(b => {
      const t = plain(b);
      if (b.type === 'ul') return '- ' + t;
      if (b.type === 'ol') return (b.n || 1) + '. ' + t;
      if (b.type === 'quote') return '> ' + t;
      if (b.type === 'hr') return '----------';
      return t;
    }).join('\n');
  }
  function txtToBlocks(text) {
    const lines = text.replace(/\r\n?/g, '\n').split('\n');
    if (lines.length > 1 && lines[lines.length - 1] === '') lines.pop();
    return lines.map(l => ({ type: 'p', runs: l ? [{ t: l }] : [] }));
  }

  // ---------------------------------------------------------------- Markdown
  function blocksToMd(blocks) {
    const runMd = r => {
      let t = r.t;
      if (!t.trim()) return t;
      const lead = t.match(/^\s*/)[0], trail = t.match(/\s*$/)[0];
      t = t.trim().replace(/\n/g, '  \n');
      if (r.c) t = '`' + t + '`';
      if (r.s) t = '~~' + t + '~~';
      if (r.i) t = '*' + t + '*';
      if (r.b) t = '**' + t + '**';
      if (r.u) t = '<u>' + t + '</u>';
      return lead + t + trail;
    };
    const lines = [];
    let prevList = false;
    for (const b of blocks) {
      const t = mergeRuns(b.runs).map(runMd).join('');
      const isList = b.type === 'ul' || b.type === 'ol';
      if (lines.length && !(isList && prevList)) lines.push('');
      prevList = isList;
      if (b.type === 'h1') lines.push('# ' + t);
      else if (b.type === 'h2') lines.push('## ' + t);
      else if (b.type === 'h3') lines.push('### ' + t);
      else if (b.type === 'quote') lines.push('> ' + t);
      else if (b.type === 'ul') lines.push('- ' + t);
      else if (b.type === 'ol') lines.push((b.n || 1) + '. ' + t);
      else if (b.type === 'hr') lines.push('---');
      else lines.push(t);
    }
    return lines.join('\n').replace(/\n{3,}/g, '\n\n') + '\n';
  }

  function mdInline(src) {
    const pats = [
      { re: /`([^`]+)`/, f: { c: true }, raw: true },
      { re: /\*\*(.+?)\*\*/, f: { b: true } },
      { re: /__(.+?)__/, f: { b: true } },
      { re: /~~(.+?)~~/, f: { s: true } },
      { re: /<u>(.+?)<\/u>/i, f: { u: true } },
      { re: /\*(?!\s)(.+?)\*/, f: { i: true } },
      { re: /(^|[^\w])_(?!\s)(.+?)_(?![\w])/, f: { i: true }, g: 2 },
    ];
    const out = [];
    (function rec(s, st) {
      while (s) {
        let best = null;
        for (const p of pats) {
          const m = p.re.exec(s);
          if (m && (!best || m.index < best.m.index)) best = { p, m };
        }
        if (!best) { out.push(Object.assign({ t: s }, st)); return; }
        const { p, m } = best;
        const lead = p.g ? m[1] : '';
        const start = m.index + lead.length;
        if (start > 0) out.push(Object.assign({ t: s.slice(0, start) }, st));
        const inner = m[p.g || 1];
        if (p.raw) out.push(Object.assign({ t: inner }, st, p.f));
        else rec(inner, Object.assign({}, st, p.f));
        s = s.slice(m.index + m[0].length);
      }
    })(src.replace(/ {2}\n/g, '\n'), {});
    return mergeRuns(out);
  }
  function mdToBlocks(md) {
    const blocks = [];
    const src = [];
    for (const l of md.replace(/\r\n?/g, '\n').split('\n')) {
      if (src.length && / {2}$/.test(src[src.length - 1]) && l.trim() && !/^\s*(#|>|[-*+]\s|\d+[.)]\s)/.test(l)) src[src.length - 1] += '\n' + l;
      else src.push(l);
    }
    for (const line of src) {
      if (!line.trim()) continue;
      let m;
      if ((m = /^(#{1,6})\s+(.*)$/.exec(line))) blocks.push({ type: 'h' + Math.min(3, m[1].length), runs: mdInline(m[2]) });
      else if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(line)) blocks.push({ type: 'hr', runs: [] });
      else if ((m = /^\s*[-*+]\s+(.*)$/.exec(line))) blocks.push({ type: 'ul', runs: mdInline(m[1]) });
      else if ((m = /^\s*(\d+)[.)]\s+(.*)$/.exec(line))) blocks.push({ type: 'ol', runs: mdInline(m[2]), n: parseInt(m[1], 10) });
      else if ((m = /^\s*>\s?(.*)$/.exec(line))) blocks.push({ type: 'quote', runs: mdInline(m[1]) });
      else blocks.push({ type: 'p', runs: mdInline(line.replace(/ {2}\n/g, '\n')) });
    }
    // renumber ordered runs
    let n = 0, prev = null;
    for (const b of blocks) {
      if (b.type === 'ol') { n = prev === 'ol' ? n + 1 : b.n; b.n = n; } else n = 0;
      prev = b.type;
    }
    return blocks;
  }

  // ---------------------------------------------------------------- RTF
  function rtfEscape(t) {
    let o = '';
    for (const ch of t) {
      const c = ch.codePointAt(0);
      if (ch === '\\' || ch === '{' || ch === '}') o += '\\' + ch;
      else if (ch === '\n') o += '\\line ';
      else if (ch === '\t') o += '\\tab ';
      else if (c > 126) {
        if (c > 0xffff) { const v = c - 0x10000; o += `\\u${((0xd800 + (v >> 10)) << 16 >> 16)}?\\u${((0xdc00 + (v & 1023)) << 16 >> 16)}?`; }
        else o += `\\u${c << 16 >> 16}?`;
      } else o += ch;
    }
    return o;
  }
  const HSIZE = { h1: 44, h2: 36, h3: 30 };
  function blocksToRtf(blocks) {
    let o = '{\\rtf1\\ansi\\ansicpg1252\\deff0\\uc1{\\fonttbl{\\f0\\fswiss Helvetica;}{\\f1\\fmodern Courier New;}}\\viewkind4\\f0\\fs24\n';
    for (const b of blocks) {
      if (b.type === 'hr') { o += '\\pard\\brdrb\\brdrs\\brdrw10\\brsp20\\par\n'; continue; }
      let pre = '\\pard\\sa120', body = '';
      let prefix = '';
      if (b.type === 'ul') { pre += '\\li720\\fi-360'; prefix = '\\bullet\\tab '; }
      if (b.type === 'ol') { pre += '\\li720\\fi-360'; prefix = (b.n || 1) + '.\\tab '; }
      if (b.type === 'quote') pre += '\\li720';
      const hs = HSIZE[b.type];
      for (const r of mergeRuns(b.runs)) {
        let c = '';
        if (r.b || hs) c += '\\b';
        if (r.i || b.type === 'quote') c += '\\i';
        if (r.u) c += '\\ul';
        if (r.s) c += '\\strike';
        if (r.c) c += '\\f1';
        if (hs) c += `\\fs${hs}`;
        const off = (r.b || hs ? '\\b0' : '') + (r.i ? '\\i0' : '') + (r.u ? '\\ulnone' : '') + (r.s ? '\\strike0' : '') + (r.c ? '\\f0' : '') + (hs ? '\\fs24' : '');
        body += c ? `{${c} ${rtfEscape(r.t)}}` : rtfEscape(r.t);
        void off;
      }
      o += `${pre} ${prefix}${body}\\par\n`;
    }
    return o + '}';
  }

  function rtfToBlocks(rtf) {
    const blocks = [];
    let runs = [], curSize = 0, maxSize = 0;
    let st = { b: 0, i: 0, u: 0, s: 0, f: 0, fs: 24, ignore: 0, uc: 1, quote: 0 };
    const stack = [];
    let skip = 0; // chars to skip after \u
    let pPrefix = null;
    let buf = '';
    const dec = new TextDecoder('windows-1252');
    const pushText = t => {
      if (!t || st.ignore) return;
      runs.push({ t, b: !!st.b || undefined, i: !!st.i || undefined, u: !!st.u || undefined, s: !!st.s || undefined, c: st.f === 1 || undefined });
      maxSize = Math.max(maxSize, st.fs);
    };
    const flushBuf = () => { if (buf) { pushText(buf); buf = ''; } };
    const endPara = () => {
      flushBuf();
      let type = 'p';
      let rs = runs.filter(r => r.t !== '');
      let first = rs.length ? rs[0].t : '';
      if (maxSize >= 40) type = 'h1'; else if (maxSize >= 34) type = 'h2'; else if (maxSize >= 28) type = 'h3';
      let n;
      const bm = /^[•\u2022\u00b7\-*]\s*\t?\s*/.exec(first), nm = /^(\d+)[.)]\s*\t?\s*/.exec(first);
      if (type === 'p' && bm && rs.length) { type = 'ul'; rs[0] = Object.assign({}, rs[0], { t: first.slice(bm[0].length) }); }
      else if (type === 'p' && nm && rs.length) { type = 'ol'; n = parseInt(nm[1], 10); rs[0] = Object.assign({}, rs[0], { t: first.slice(nm[0].length) }); }
      if (type === 'p' && st.quote) type = 'quote';
      if (type[0] === 'h') rs = rs.map(r => Object.assign({}, r, { b: undefined }));
      if (type === 'quote') rs = rs.map(r => Object.assign({}, r, { i: undefined }));
      if (!rs.length && st.hr) { blocks.push({ type: 'hr', runs: [] }); runs = []; maxSize = 0; return; }
      blocks.push({ type, runs: mergeRuns(rs.filter(r => r.t !== '')), n });
      runs = []; maxSize = 0;
    };
    const DEST_IGNORE = new Set(['fonttbl', 'colortbl', 'stylesheet', 'info', 'pict', 'header', 'footer', 'footnote', 'listtable', 'listoverridetable', 'rsidtbl', 'generator', 'themedata', 'colorschememapping', 'latentstyles', 'datastore', 'fldinst', 'listtext', 'pgdsctbl', 'revtbl', 'xmlnstbl', 'mmathPr', 'object']);
    let i = 0; const n = rtf.length;
    let lastDest = false; // saw \* just before
    let sawParaContent = false;
    while (i < n) {
      const ch = rtf[i];
      if (ch === '{') { flushBuf(); stack.push(Object.assign({}, st)); i++; lastDest = false; continue; }
      if (ch === '}') { flushBuf(); st = stack.pop() || st; i++; continue; }
      if (ch === '\\') {
        i++;
        const c = rtf[i];
        if (c === '\\' || c === '{' || c === '}') { if (skip) skip--; else buf += c; i++; sawParaContent = true; continue; }
        if (c === '*') { lastDest = true; i++; continue; }
        if (c === "'") {
          const hex = rtf.substr(i + 1, 2); i += 3;
          if (skip) skip--; else buf += dec.decode(new Uint8Array([parseInt(hex, 16)]));
          sawParaContent = true; continue;
        }
        if (c === '~') { buf += '\u00a0'; i++; continue; }
        if (c === '-' || c === '_') { if (c === '_') buf += '-'; i++; continue; }
        if (c === '\n' || c === '\r') { flushBuf(); endPara(); i++; continue; }
        const m = /^([a-zA-Z]+)(-?\d+)? ?/.exec(rtf.slice(i, i + 40));
        if (!m) { i++; continue; }
        i += m[0].length;
        const w = m[1], num = m[2] !== undefined ? parseInt(m[2], 10) : null;
        if (lastDest) { st.ignore = 1; lastDest = false; continue; }
        if (DEST_IGNORE.has(w)) { flushBuf(); st.ignore = 1; continue; }
        switch (w) {
          case 'par': endPara(); sawParaContent = false; break;
          case 'sect': case 'page': break;
          case 'line': buf += '\n'; break;
          case 'tab': buf += '\t'; break;
          case 'emdash': buf += '—'; break; case 'endash': buf += '–'; break;
          case 'bullet': buf += '•'; break;
          case 'lquote': buf += '‘'; break; case 'rquote': buf += '’'; break;
          case 'ldblquote': buf += '“'; break; case 'rdblquote': buf += '”'; break;
          case 'b': flushBuf(); st.b = num === 0 ? 0 : 1; break;
          case 'i': flushBuf(); st.i = num === 0 ? 0 : 1; break;
          case 'ul': case 'uldb': case 'ulw': flushBuf(); st.u = 1; break;
          case 'ulnone': flushBuf(); st.u = 0; break;
          case 'strike': case 'striked': flushBuf(); st.s = num === 0 ? 0 : 1; break;
          case 'f': flushBuf(); st.f = num; break;
          case 'fs': flushBuf(); st.fs = num || 24; break;
          case 'pard': st.quote = 0; st.hr = 0; break;
          case 'brdrb': st.hr = 1; break;
          case 'li': if (num >= 700) st.quote = 1; break;
          case 'uc': st.uc = num; break;
          case 'u': {
            let code = num < 0 ? num + 65536 : num;
            if (skip) { skip--; } else { buf += String.fromCharCode(code); }
            skip = st.uc; break;
          }
          default: break;
        }
        if (w === 'u') { /* skip set above */ }
        continue;
      }
      if (ch === '\r' || ch === '\n') { i++; continue; }
      if (st.ignore) { i++; continue; }
      if (skip) { skip--; i++; continue; }
      buf += ch; i++; sawParaContent = true;
    }
    flushBuf();
    if (runs.length) endPara();
    void sawParaContent;
    // squash empties at end
    while (blocks.length > 1 && !blocks[blocks.length - 1].runs.length && blocks[blocks.length - 1].type === 'p') blocks.pop();
    return blocks;
  }

  // ---------------------------------------------------------------- DOCX
  const W_NS = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  const xmlEsc = s => s.replace(/[<>&"]/g, c => ({ '<': '&lt;', '>': '&gt;', '&': '&amp;', '"': '&quot;' }[c]));
  const XML_HEAD = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

  function docxRuns(runs) {
    return mergeRuns(runs).map(r => {
      let pr = '<w:noProof/>';
      if (r.b) pr += '<w:b/>';
      if (r.i) pr += '<w:i/>';
      if (r.s) pr += '<w:strike/>';
      if (r.u) pr += '<w:u w:val="single"/>';
      if (r.c) pr = '<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:cs="Courier New"/>' + pr;
      const parts = r.t.split(/(\n|\t)/).map(p => p === '\n' ? '<w:br/>' : p === '\t' ? '<w:tab/>' : p ? `<w:t xml:space="preserve">${xmlEsc(p)}</w:t>` : '').join('');
      return `<w:r><w:rPr>${pr}</w:rPr>${parts}</w:r>`;
    }).join('');
  }
  async function blocksToDocx(blocks) {
    let body = '', numId = 100; const ordNums = [];
    let prev = null;
    for (const b of blocks) {
      let ppr = '', style = null;
      if (b.type === 'h1' || b.type === 'h2' || b.type === 'h3') style = 'Heading' + b.type[1];
      else if (b.type === 'quote') style = 'Quote';
      if (b.type === 'ul') ppr = '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr>';
      if (b.type === 'ol') {
        if (prev !== 'ol') { numId++; ordNums.push(numId); }
        ppr = `<w:numPr><w:ilvl w:val="0"/><w:numId w:val="${numId}"/></w:numPr>`;
      }
      if (b.type === 'ul' || b.type === 'ol') style = 'ListParagraph';
      if (b.type === 'hr') ppr = '<w:pBdr><w:bottom w:val="single" w:sz="6" w:space="1" w:color="808080"/></w:pBdr>';
      body += `<w:p><w:pPr>${style ? `<w:pStyle w:val="${style}"/>` : ''}${ppr}</w:pPr>${docxRuns(b.runs)}</w:p>`;
      prev = b.type;
    }
    if (!body) body = '<w:p/>';
    const doc = `${XML_HEAD}<w:document xmlns:w="${W_NS}"><w:body>${body}<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr></w:body></w:document>`;
    const hStyle = (n, sz) => `<w:style w:type="paragraph" w:styleId="Heading${n}"><w:name w:val="heading ${n}"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before="240" w:after="80"/><w:outlineLvl w:val="${n - 1}"/></w:pPr><w:rPr><w:b/><w:sz w:val="${sz}"/></w:rPr></w:style>`;
    const styles = `${XML_HEAD}<w:styles xmlns:w="${W_NS}"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/><w:sz w:val="24"/><w:lang w:val="en-US"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>${hStyle(1, 44)}${hStyle(2, 36)}${hStyle(3, 30)}<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:ind w:left="720"/></w:pPr><w:rPr><w:i/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:ind w:left="720"/><w:contextualSpacing/></w:pPr></w:style></w:styles>`;
    const absBullet = `<w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="hybridMultilevel"/><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>`;
    const absDec = `<w:abstractNum w:abstractNumId="2"><w:multiLevelType w:val="hybridMultilevel"/><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>`;
    const nums = `<w:num w:numId="1"><w:abstractNumId w:val="1"/></w:num>` + ordNums.map(id => `<w:num w:numId="${id}"><w:abstractNumId w:val="2"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>`).join('');
    const numbering = `${XML_HEAD}<w:numbering xmlns:w="${W_NS}">${absBullet}${absDec}${nums}</w:numbering>`;
    const settings = `${XML_HEAD}<w:settings xmlns:w="${W_NS}"><w:hideSpellingErrors/><w:hideGrammaticalErrors/><w:defaultTabStop w:val="720"/></w:settings>`;
    const zip = new JSZip();
    zip.file('[Content_Types].xml', `${XML_HEAD}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/></Types>`);
    zip.file('_rels/.rels', `${XML_HEAD}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>`);
    zip.file('word/_rels/document.xml.rels', `${XML_HEAD}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/></Relationships>`);
    zip.file('word/document.xml', doc);
    zip.file('word/styles.xml', styles);
    zip.file('word/numbering.xml', numbering);
    zip.file('word/settings.xml', settings);
    return zip.generateAsync({ type: 'blob', mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' });
  }

  const parseXml = s => new DOMParser().parseFromString(s, 'application/xml');
  const wAttr = (el, name) => el && (el.getAttribute('w:' + name) ?? el.getAttributeNS(W_NS, name));
  const wOn = el => { if (!el) return false; const v = wAttr(el, 'val'); return !(v === '0' || v === 'false' || v === 'off'); };
  const wFirst = (el, tag) => { const l = el.getElementsByTagName(tag); return l.length ? l[0] : null; };

  async function docxToBlocks(buf) {
    const zip = await JSZip.loadAsync(buf);
    const docFile = zip.file('word/document.xml');
    if (!docFile) throw new Error('Not a valid .docx file');
    const doc = parseXml(await docFile.async('string'));
    const stylesF = zip.file('word/styles.xml'), numF = zip.file('word/numbering.xml');
    const styleNames = {}, styleBold = {};
    if (stylesF) {
      const sx = parseXml(await stylesF.async('string'));
      for (const s of sx.getElementsByTagName('w:style')) {
        const id = wAttr(s, 'styleId'), nm = wFirst(s, 'w:name');
        styleNames[id] = (wAttr(nm, 'val') || '').toLowerCase();
        const rpr = wFirst(s, 'w:rPr'); if (rpr && wFirst(rpr, 'w:b')) styleBold[id] = true;
      }
    }
    const numFmt = {}; // numId -> 'bullet'|'decimal'
    if (numF) {
      const nx = parseXml(await numF.async('string'));
      const abs = {};
      for (const a of nx.getElementsByTagName('w:abstractNum')) {
        const lvl = wFirst(a, 'w:lvl'); abs[wAttr(a, 'abstractNumId')] = lvl ? wAttr(wFirst(lvl, 'w:numFmt'), 'val') : 'bullet';
      }
      for (const nEl of nx.getElementsByTagName('w:num')) {
        numFmt[wAttr(nEl, 'numId')] = abs[wAttr(wFirst(nEl, 'w:abstractNumId'), 'val')] || 'bullet';
      }
    }
    const blocks = []; let ordN = 0, lastNum = null;
    const body = doc.getElementsByTagName('w:body')[0];
    for (const p of body.getElementsByTagName('w:p')) {
      const ppr = [...p.children].find(c => c.tagName === 'w:pPr');
      const sid = ppr && wFirst(ppr, 'w:pStyle') ? wAttr(wFirst(ppr, 'w:pStyle'), 'val') : null;
      const sname = sid ? (styleNames[sid] || sid.toLowerCase()) : '';
      let type = 'p';
      let m;
      if ((m = /^heading\s*(\d)/.exec(sname))) type = 'h' + Math.min(3, +m[1]);
      else if (/^title|^subtitle/.test(sname)) type = 'h1';
      else if (/quote/.test(sname)) type = 'quote';
      let num = null;
      if (ppr) {
        const np = wFirst(ppr, 'w:numPr');
        if (np && wFirst(np, 'w:numId') && wAttr(wFirst(np, 'w:numId'), 'val') !== '0') num = wAttr(wFirst(np, 'w:numId'), 'val');
      }
      let n;
      if (num) {
        type = numFmt[num] === 'bullet' || numFmt[num] === 'none' ? 'ul' : 'ol';
        if (type === 'ol') { ordN = lastNum === num ? ordN + 1 : 1; n = ordN; }
      }
      lastNum = num;
      if (ppr && wFirst(ppr, 'w:pBdr') && !p.getElementsByTagName('w:t').length) { blocks.push({ type: 'hr', runs: [] }); continue; }
      const runs = [];
      for (const r of p.getElementsByTagName('w:r')) {
        const rpr = [...r.children].find(c => c.tagName === 'w:rPr');
        const rs = {};
        const bold = rpr && wFirst(rpr, 'w:b') ? wOn(wFirst(rpr, 'w:b')) : !!(sid && styleBold[sid] && type === 'p');
        if (bold) rs.b = true;
        if (rpr && wFirst(rpr, 'w:i') && wOn(wFirst(rpr, 'w:i'))) rs.i = true;
        if (rpr && wFirst(rpr, 'w:u') && wAttr(wFirst(rpr, 'w:u'), 'val') !== 'none') rs.u = true;
        if (rpr && (wFirst(rpr, 'w:strike') && wOn(wFirst(rpr, 'w:strike')))) rs.s = true;
        if (rpr && wFirst(rpr, 'w:rFonts') && /courier|consolas|mono/i.test(wAttr(wFirst(rpr, 'w:rFonts'), 'ascii') || '')) rs.c = true;
        for (const c of r.children) {
          if (c.tagName === 'w:t') runs.push(Object.assign({ t: c.textContent }, rs));
          else if (c.tagName === 'w:tab') runs.push(Object.assign({ t: '\t' }, rs));
          else if (c.tagName === 'w:br' && wAttr(c, 'type') !== 'page') runs.push(Object.assign({ t: '\n' }, rs));
        }
      }
      if (type.startsWith('h')) runs.forEach(r => { delete r.b; });
      blocks.push({ type, runs: mergeRuns(runs), n });
    }
    return blocks;
  }

  // ---------------------------------------------------------------- ODT
  const ODT_NS = 'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0"';
  function odtText(t) {
    return t.split(/(\n|\t| {2,})/).map(p => {
      if (p === '\n') return '<text:line-break/>';
      if (p === '\t') return '<text:tab/>';
      if (/^ {2,}$/.test(p)) return `<text:s text:c="${p.length}"/>`;
      return xmlEsc(p);
    }).join('');
  }
  async function blocksToOdt(blocks) {
    const styles = new Map(); // key -> name
    const spanStyle = r => {
      const key = (r.b ? 'b' : '') + (r.i ? 'i' : '') + (r.u ? 'u' : '') + (r.s ? 's' : '') + (r.c ? 'c' : '');
      if (!key) return null;
      if (!styles.has(key)) styles.set(key, 'T' + (styles.size + 1));
      return styles.get(key);
    };
    const runs = rs => mergeRuns(rs).map(r => {
      const sn = spanStyle(r);
      return sn ? `<text:span text:style-name="${sn}">${odtText(r.t)}</text:span>` : odtText(r.t);
    }).join('');
    let body = '', open = null;
    const closeList = () => { if (open) { body += '</text:list>'; open = null; } };
    for (const b of blocks) {
      if (b.type === 'ul' || b.type === 'ol') {
        if (open !== b.type) { closeList(); body += `<text:list text:style-name="${b.type === 'ul' ? 'LBullet' : 'LNumber'}">`; open = b.type; }
        body += `<text:list-item><text:p text:style-name="Standard">${runs(b.runs)}</text:p></text:list-item>`;
        continue;
      }
      closeList();
      if (b.type === 'hr') body += '<text:p text:style-name="HR"/>';
      else if (/^h[123]$/.test(b.type)) body += `<text:h text:style-name="Heading_20_${b.type[1]}" text:outline-level="${b.type[1]}">${runs(b.runs)}</text:h>`;
      else if (b.type === 'quote') body += `<text:p text:style-name="Quotations">${runs(b.runs)}</text:p>`;
      else body += `<text:p text:style-name="Standard">${runs(b.runs)}</text:p>`;
    }
    closeList();
    const spanDefs = [...styles].map(([key, name]) => {
      let a = '';
      if (key.includes('b')) a += ' fo:font-weight="bold" style:font-weight-asian="bold" style:font-weight-complex="bold"';
      if (key.includes('i')) a += ' fo:font-style="italic" style:font-style-asian="italic" style:font-style-complex="italic"';
      if (key.includes('u')) a += ' style:text-underline-style="solid" style:text-underline-width="auto" style:text-underline-color="font-color"';
      if (key.includes('s')) a += ' style:text-line-through-style="solid"';
      if (key.includes('c')) a += ' style:font-name="Courier New" fo:font-family="\'Courier New\'"';
      return `<style:style style:name="${name}" style:family="text"><style:text-properties${a}/></style:style>`;
    }).join('');
    const listStyles = `<text:list-style style:name="LBullet"><text:list-level-style-bullet text:level="1" text:bullet-char="•"><style:list-level-properties text:list-level-position-and-space-mode="label-alignment"><style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="1.27cm" fo:text-indent="-0.635cm" fo:margin-left="1.27cm"/></style:list-level-properties></text:list-level-style-bullet></text:list-style><text:list-style style:name="LNumber"><text:list-level-style-number text:level="1" style:num-suffix="." style:num-format="1"><style:list-level-properties text:list-level-position-and-space-mode="label-alignment"><style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="1.27cm" fo:text-indent="-0.635cm" fo:margin-left="1.27cm"/></style:list-level-properties></text:list-level-style-number></text:list-style>`;
    const content = `${XML_HEAD}<office:document-content ${ODT_NS} office:version="1.2"><office:automatic-styles>${spanDefs}${listStyles}</office:automatic-styles><office:body><office:text>${body || '<text:p text:style-name="Standard"/>'}</office:text></office:body></office:document-content>`;
    const hs = (n, sz) => `<style:style style:name="Heading_20_${n}" style:display-name="Heading ${n}" style:family="paragraph" style:parent-style-name="Standard" style:next-style-name="Standard" style:default-outline-level="${n}"><style:paragraph-properties fo:margin-top="0.4cm" fo:margin-bottom="0.15cm" fo:keep-with-next="always"/><style:text-properties fo:font-size="${sz}pt" fo:font-weight="bold"/></style:style>`;
    const stylesXml = `${XML_HEAD}<office:document-styles ${ODT_NS} office:version="1.2"><office:styles><style:default-style style:family="paragraph"><style:text-properties style:font-name="Calibri" fo:font-size="12pt" fo:language="en" fo:country="US" fo:hyphenate="false" fo:no-hyphenation="true"/></style:default-style><style:style style:name="Standard" style:family="paragraph" style:class="text"><style:paragraph-properties fo:margin-bottom="0.21cm"/></style:style>${hs(1, 22)}${hs(2, 18)}${hs(3, 15)}<style:style style:name="Quotations" style:family="paragraph" style:parent-style-name="Standard"><style:paragraph-properties fo:margin-left="1.27cm"/><style:text-properties fo:font-style="italic"/></style:style><style:style style:name="HR" style:family="paragraph" style:parent-style-name="Standard"><style:paragraph-properties fo:border-bottom="0.5pt solid #808080" fo:padding="0cm"/></style:style></office:styles><office:automatic-styles><style:page-layout style:name="pm1"><style:page-layout-properties fo:page-width="21cm" fo:page-height="29.7cm" fo:margin-top="2.5cm" fo:margin-bottom="2.5cm" fo:margin-left="2.5cm" fo:margin-right="2.5cm"/></style:page-layout></office:automatic-styles><office:master-styles><style:master-page style:name="Standard" style:page-layout-name="pm1"/></office:master-styles></office:document-styles>`;
    const manifest = `${XML_HEAD}<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2"><manifest:file-entry manifest:full-path="/" manifest:version="1.2" manifest:media-type="application/vnd.oasis.opendocument.text"/><manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/><manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/></manifest:manifest>`;
    const zip = new JSZip();
    zip.file('mimetype', 'application/vnd.oasis.opendocument.text', { compression: 'STORE' });
    zip.file('META-INF/manifest.xml', manifest);
    zip.file('content.xml', content);
    zip.file('styles.xml', stylesXml);
    return zip.generateAsync({ type: 'blob', mimeType: 'application/vnd.oasis.opendocument.text' });
  }

  async function odtToBlocks(buf) {
    const zip = await JSZip.loadAsync(buf);
    const cf = zip.file('content.xml');
    if (!cf) throw new Error('Not a valid .odt file');
    const cx = parseXml(await cf.async('string'));
    const sf = zip.file('styles.xml');
    const sx = sf ? parseXml(await sf.async('string')) : null;
    const spanProps = {}, paraProps = {}, listKinds = {}, paraParent = {};
    const readStyles = x => {
      if (!x) return;
      for (const s of x.getElementsByTagName('style:style')) {
        const name = s.getAttribute('style:name'), fam = s.getAttribute('style:family');
        const tp = s.getElementsByTagName('style:text-properties')[0];
        const o = {};
        if (tp) {
          if (/bold|^[6-9]00$/.test(tp.getAttribute('fo:font-weight') || '')) o.b = true;
          if ((tp.getAttribute('fo:font-style') || '') === 'italic') o.i = true;
          const us = tp.getAttribute('style:text-underline-style'); if (us && us !== 'none') o.u = true;
          const ls = tp.getAttribute('style:text-line-through-style'); if (ls && ls !== 'none') o.s = true;
          if (/courier|mono|consolas/i.test((tp.getAttribute('style:font-name') || '') + (tp.getAttribute('fo:font-family') || ''))) o.c = true;
        }
        if (fam === 'text') spanProps[name] = o;
        if (fam === 'paragraph') { paraProps[name] = o; paraParent[name] = s.getAttribute('style:parent-style-name'); }
      }
      for (const l of x.getElementsByTagName('text:list-style')) {
        const first = [...l.children][0];
        listKinds[l.getAttribute('style:name')] = first && /number/.test(first.tagName) ? 'ol' : 'ul';
      }
    };
    readStyles(sx); readStyles(cx);
    const isQuote = name => { let n = name, g = 0; while (n && g++ < 6) { if (/^Quot/i.test(n)) return true; n = paraParent[n]; } return false; };

    const blocks = [];
    const ordCounters = new Map();
    function inline(el, st, out) {
      for (const node of el.childNodes) {
        if (node.nodeType === 3) { if (node.nodeValue) out.push(Object.assign({ t: node.nodeValue }, st)); continue; }
        if (node.nodeType !== 1) continue;
        const tag = node.tagName;
        if (tag === 'text:span') {
          inline(node, Object.assign({}, st, spanProps[node.getAttribute('text:style-name')] || {}), out);
        } else if (tag === 'text:s') out.push(Object.assign({ t: ' '.repeat(parseInt(node.getAttribute('text:c') || '1', 10)) }, st));
        else if (tag === 'text:tab') out.push(Object.assign({ t: '\t' }, st));
        else if (tag === 'text:line-break') out.push(Object.assign({ t: '\n' }, st));
        else if (tag === 'text:note' || tag === 'text:soft-page-break' || tag === 'text:bookmark') continue;
        else inline(node, st, out);
      }
    }
    function walk(el, listCtx) {
      for (const node of el.children) {
        const tag = node.tagName;
        if (tag === 'text:h' || tag === 'text:p') {
          const pname = node.getAttribute('text:style-name');
          const base = Object.assign({}, paraProps[pname] || {});
          const runs = []; inline(node, base, runs);
          let type = 'p', n;
          if (tag === 'text:h') type = 'h' + Math.min(3, parseInt(node.getAttribute('text:outline-level') || '1', 10));
          else if (listCtx) { type = listCtx.kind; if (type === 'ol') { n = (ordCounters.get(listCtx.el) || 0) + 1; ordCounters.set(listCtx.el, n); } }
          else if (isQuote(pname)) type = 'quote';
          if (type[0] === 'h') runs.forEach(r => { if (paraProps[pname] && paraProps[pname].b) delete r.b; });
          if (type === 'quote') runs.forEach(r => { delete r.i; });
          if (/^HR/i.test(pname || '') && !runs.length) { blocks.push({ type: 'hr', runs: [] }); continue; }
          blocks.push({ type, runs: mergeRuns(runs), n });
        } else if (tag === 'text:list') {
          const kind = listKinds[node.getAttribute('text:style-name')] || (listCtx && listCtx.kind) || 'ul';
          walk(node, { kind, el: node });
        } else walk(node, listCtx);
      }
    }
    walk(cx.getElementsByTagName('office:text')[0], null);
    return blocks;
  }

  // ---------------------------------------------------------------- public API
  const FORMATS = {
    txt: { label: 'Plain text (.txt)', ext: 'txt' },
    md: { label: 'Markdown (.md)', ext: 'md' },
    rtf: { label: 'Rich Text (.rtf)', ext: 'rtf' },
    docx: { label: 'Word (.docx)', ext: 'docx' },
    odt: { label: 'OpenDocument (.odt)', ext: 'odt' },
  };
  const textBlob = (s, type) => new Blob([s], { type: type + ';charset=utf-8' });

  async function exportHtml(html, fmt) {
    const blocks = htmlToBlocks(html);
    switch (fmt) {
      case 'txt': return textBlob(blocksToTxt(blocks) + '\n', 'text/plain');
      case 'md': return textBlob(blocksToMd(blocks), 'text/markdown');
      case 'rtf': return new Blob([blocksToRtf(blocks)], { type: 'application/rtf' });
      case 'docx': return blocksToDocx(blocks);
      case 'odt': return blocksToOdt(blocks);
    }
    throw new Error('Unknown format ' + fmt);
  }
  async function importFile(file) {
    const m = /\.([a-z0-9]+)$/i.exec(file.name);
    const ext = (m ? m[1] : 'txt').toLowerCase();
    let blocks, fmt = ext;
    if (ext === 'docx') blocks = await docxToBlocks(await file.arrayBuffer());
    else if (ext === 'odt') blocks = await odtToBlocks(await file.arrayBuffer());
    else {
      const text = await file.text();
      if (ext === 'rtf' || /^\s*\{\\rtf/.test(text)) { blocks = rtfToBlocks(text); fmt = 'rtf'; }
      else if (ext === 'md' || ext === 'markdown') { blocks = mdToBlocks(text); fmt = 'md'; }
      else { blocks = txtToBlocks(text); fmt = 'txt'; }
    }
    if (!blocks.length) blocks = [{ type: 'p', runs: [] }];
    return { html: blocksToHtml(blocks), format: fmt, name: file.name.replace(/\.[^.]+$/, '') };
  }

  window.Convert = { htmlToBlocks, blocksToHtml, exportHtml, importFile, FORMATS, countWords, WORD_RE, blocksToTxt, esc, escAttr };
})();

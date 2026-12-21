/* SEditor – the editing surface.
 * contenteditable with inline Markdown shortcuts, and *every* kind of
 * autocorrect / spellcheck / grammar / prediction switched off.
 * Exposes window.createEditor(el, { onChange }).
 */
(function () {
  'use strict';

  function hardenAgainstAutocorrect(el) {
    const attrs = {
      spellcheck: 'false', autocorrect: 'off', autocapitalize: 'off', autocomplete: 'off',
      translate: 'no', writingsuggestions: 'false', 'data-gramm': 'false', 'data-gramm_editor': 'false',
      'data-enable-grammarly': 'false', 'data-ms-editor': 'false', 'data-lt-active': 'false',
      'data-1p-ignore': 'true', 'data-lpignore': 'true', 'aria-autocomplete': 'none',
    };
    for (const k in attrs) el.setAttribute(k, attrs[k]);
    el.spellcheck = false;
    try { el.autocapitalize = 'off'; } catch (e) { /* older browsers */ }
    // Anything that tries to swap text behind the student's back is cancelled.
    el.addEventListener('beforeinput', e => {
      const t = e.inputType;
      if (t === 'insertReplacementText' || t === 'insertCompositionText' && e.isComposing === false && e.dataTransfer) {
        e.preventDefault();
      }
    });
  }

  window.createEditor = function (el, opts) {
    opts = opts || {};
    hardenAgainstAutocorrect(el);
    el.setAttribute('contenteditable', 'true');
    el.setAttribute('role', 'textbox');
    el.setAttribute('aria-multiline', 'true');
    try { document.execCommand('defaultParagraphSeparator', false, 'p'); } catch (e) { /* ignore */ }
    if (!el.innerHTML.trim()) el.innerHTML = '<p><br></p>';

    const sel = () => window.getSelection();
    const exec = (c, v) => document.execCommand(c, false, v);
    // Chrome sometimes leaves <p><ul>…</ul></p> after a list command; unwrap it.
    function normalize() {
      el.querySelectorAll('p > ul, p > ol').forEach(list => {
        const p = list.parentNode;
        if ([...p.childNodes].every(n => n === list || (n.nodeType === 1 && n.tagName === 'BR') || (n.nodeType === 3 && !n.nodeValue.trim()))) p.replaceWith(list);
      });
    }
    const changed = () => { normalize(); if (opts.onChange) opts.onChange(); };

    // ---------- helpers ----------
    function currentBlock() {
      const s = sel(); if (!s.rangeCount) return null;
      let n = s.anchorNode;
      while (n && n.parentNode !== el && n !== el) n = n.parentNode;
      return n && n !== el ? n : null;
    }
    function textBeforeCaretInBlock(block) {
      const s = sel(); const r = document.createRange();
      r.selectNodeContents(block); r.setEnd(s.anchorNode, s.anchorOffset);
      return r.toString();
    }
    function deleteRangeBeforeCaret(len) {
      const s = sel();
      for (let i = 0; i < len; i++) s.modify('extend', 'backward', 'character');
      exec('delete');
    }
    const clean = t => t.replace(/[\u200b\ufeff]/g, '');

    // ---------- block markdown shortcuts: "# ", "- ", "1. ", "> " ----------
    function tryBlockRule() {
      const block = currentBlock(); if (!block) return false;
      if (!/^(P|DIV|H[1-6])$/.test(block.tagName)) return false;
      const t = clean(textBeforeCaretInBlock(block));
      let m;
      if (block.tagName !== 'P' && block.tagName !== 'DIV') return false;
      if ((m = /^(#{1,3})[ \u00a0]$/.exec(t))) { deleteRangeBeforeCaret(t.length); exec('formatBlock', 'H' + m[1].length); return true; }
      if (/^[-*+][ \u00a0]$/.test(t)) { deleteRangeBeforeCaret(t.length); exec('insertUnorderedList'); return true; }
      if (/^\d{1,3}[.)][ \u00a0]$/.test(t)) {
        const start = parseInt(t, 10);
        deleteRangeBeforeCaret(t.length); exec('insertOrderedList');
        const ol = sel().anchorNode && (sel().anchorNode.nodeType === 1 ? sel().anchorNode : sel().anchorNode.parentNode).closest('ol');
        if (ol && start > 1) ol.setAttribute('start', start);
        return true;
      }
      if (/^>[ \u00a0]$/.test(t)) { deleteRangeBeforeCaret(t.length); exec('formatBlock', 'BLOCKQUOTE'); return true; }
      return false;
    }

    // ---------- inline markdown shortcuts ----------
    const INLINE = [
      { re: /\*\*([^*\s](?:[^*]*[^*\s])?)\*\*$/, cmd: 'bold' },
      { re: /(?<![\w])__([^_\s](?:[^_]*[^_\s])?)__$/, cmd: 'bold' },
      { re: /~~([^~\s](?:[^~]*[^~\s])?)~~$/, cmd: 'strikeThrough' },
      { re: /(?<![*\w])\*([^*\s](?:[^*]*[^*\s])?)\*$/, cmd: 'italic' },
      { re: /(?<![_\w])_([^_\s](?:[^_]*[^_\s])?)_$/, cmd: 'italic' },
      { re: /`([^`]+)`$/, cmd: 'code' },
    ];
    function tryInlineRule() {
      const s = sel(); if (!s.rangeCount || !s.isCollapsed) return false;
      const node = s.anchorNode; if (!node || node.nodeType !== 3) return false;
      if (node.parentNode.closest && node.parentNode.closest('code')) return false;
      const before = node.nodeValue.slice(0, s.anchorOffset);
      for (const rule of INLINE) {
        const m = rule.re.exec(before);
        if (!m) continue;
        const start = m.index, end = s.anchorOffset, inner = m[1];
        const r = document.createRange(); r.setStart(node, start); r.setEnd(node, end);
        s.removeAllRanges(); s.addRange(r);
        exec('insertText', inner);
        // after insertText the caret sits right after `inner`; re-select it
        const s2 = sel(); const cn = s2.anchorNode, co = s2.anchorOffset;
        if (cn.nodeType !== 3 || co < inner.length) return true;
        const r2 = document.createRange(); r2.setStart(cn, co - inner.length); r2.setEnd(cn, co);
        s2.removeAllRanges(); s2.addRange(r2);
        if (rule.cmd === 'code') {
          const code = document.createElement('code');
          r2.surroundContents(code);
          const after = document.createTextNode('\u200b');
          code.after(after);
          const r3 = document.createRange(); r3.setStart(after, 1); r3.collapse(true);
          s2.removeAllRanges(); s2.addRange(r3);
        } else {
          exec(rule.cmd);
          s2.collapseToEnd();
          if (document.queryCommandState(rule.cmd)) exec(rule.cmd); // stop the format continuing
        }
        return true;
      }
      return false;
    }

    // ---------- events ----------
    el.addEventListener('input', e => {
      if (e.inputType === 'insertText' && e.data) {
        if (e.data === ' ' || e.data === '\u00a0') { if (tryBlockRule()) { changed(); return; } }
        if (/[*_~`]/.test(e.data)) tryInlineRule();
      }
      if (!el.firstChild) el.innerHTML = '<p><br></p>';
      changed();
    });

    el.addEventListener('keydown', e => {
      const mod = e.metaKey || e.ctrlKey;
      if (mod && !e.altKey) {
        const k = e.key.toLowerCase();
        if (k === 'b') { e.preventDefault(); exec('bold'); changed(); return; }
        if (k === 'i') { e.preventDefault(); exec('italic'); changed(); return; }
        if (k === 'u') { e.preventDefault(); exec('underline'); changed(); return; }
        if (k === 'x' && e.shiftKey) { e.preventDefault(); exec('strikeThrough'); changed(); return; }
      }
      const s = sel();
      // Backspace at the very start of a heading / quote turns it back into a paragraph
      if (e.key === 'Backspace' && s.isCollapsed) {
        const b = currentBlock();
        if (b && /^(H[1-3]|BLOCKQUOTE)$/.test(b.tagName) && clean(textBeforeCaretInBlock(b)) === '') {
          e.preventDefault(); exec('formatBlock', 'P'); changed(); return;
        }
      }
      // "---" + Enter => horizontal rule
      if (e.key === 'Enter' && !e.shiftKey && s.isCollapsed) {
        const b = currentBlock();
        if (b && b.tagName === 'P' && clean(b.textContent).trim() === '---') {
          e.preventDefault();
          const hr = document.createElement('hr'); const p = document.createElement('p'); p.innerHTML = '<br>';
          b.replaceWith(hr, p);
          const r = document.createRange(); r.setStart(p, 0); r.collapse(true); s.removeAllRanges(); s.addRange(r);
          changed();
        }
      }
      if (e.key === 'Tab') { e.preventDefault(); exec('insertText', '\t'); }
    });

    // Paste as plain text only: no foreign HTML, styles or scripts get in.
    el.addEventListener('paste', e => {
      e.preventDefault();
      const text = (e.clipboardData || window.clipboardData).getData('text/plain').replace(/\r\n?/g, '\n');
      const lines = text.split('\n');
      lines.forEach((ln, i) => { if (i) exec('insertParagraph'); if (ln) exec('insertText', ln); });
      changed();
    });
    el.addEventListener('drop', e => e.preventDefault());

    // ---------- API ----------
    const api = {
      el,
      getHTML() { return el.innerHTML.replace(/\u200b/g, ''); },
      setHTML(html) { el.innerHTML = html || '<p><br></p>'; changed(); },
      getText() { return el.innerText.replace(/[\u200b\ufeff]/g, ''); },
      isEmpty() { return !clean(el.innerText).trim(); },
      focus() { el.focus(); },
      command(name, val) {
        el.focus();
        if (name === 'code') {
          const s = sel(); if (!s.rangeCount || s.isCollapsed) return;
          const text = s.toString(); exec('insertHTML', '<code>' + window.Convert.esc(text) + '</code>');
        } else if (name === 'hr') {
          exec('insertHTML', '<hr><p><br></p>');
        } else exec(name, val);
        changed();
      },
      state(name) { try { return document.queryCommandState(name); } catch (e) { return false; } },
      blockType() {
        const b = currentBlock(); if (!b) return 'p';
        if (/^H[1-3]$/.test(b.tagName)) return b.tagName.toLowerCase();
        if (b.tagName === 'BLOCKQUOTE') return 'quote';
        if (b.tagName === 'UL') return 'ul';
        if (b.tagName === 'OL') return 'ol';
        return 'p';
      },
    };
    return api;
  };
})();

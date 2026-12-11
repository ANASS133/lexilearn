(() => {
  function isEditableTarget(node) {
    if (!node) return false;
    const el = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
    if (!el) return false;
    if (/^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)) return true;
    return !!el.closest('input, textarea, select, [contenteditable=""], [contenteditable="true"], [contenteditable="plaintext-only"]');
  }

  function selectionData() {
    const selection = window.getSelection();
    const word = selection?.toString().trim() || '';
    let example = '';
    let elementLang = '';
    if (word && selection.rangeCount) {
      const range = selection.getRangeAt(0);
      const parent = range.commonAncestorContainer.nodeType === Node.ELEMENT_NODE
        ? range.commonAncestorContainer
        : range.commonAncestorContainer.parentElement;
      elementLang = parent?.closest('[lang]')?.getAttribute('lang') || '';
      const block = parent?.closest('p,li,blockquote,article,section,div,td') || parent;
      const text = (block?.textContent || '').slice(0, 30000).replace(/\s+/gu, ' ').trim();
      let offset = -1;
      try {
        const prefix = range.cloneRange();
        prefix.selectNodeContents(block);
        prefix.setEnd(range.startContainer, range.startOffset);
        offset = prefix.toString().replace(/\s+/gu, ' ').trimStart().length;
      } catch { /* Fall back to text matching. */ }
      if (offset < 0 || offset > text.length) offset = text.indexOf(word);
      if (offset >= 0) {
        const segments = typeof Intl.Segmenter === 'function'
          ? [...new Intl.Segmenter(document.documentElement.lang || 'en', {granularity: 'sentence'}).segment(text)]
          : [];
        example = segments.find(s => offset >= s.index && offset < s.index + s.segment.length)?.segment?.trim()
          || text.slice(Math.max(0, offset - 180), offset + word.length + 180);
      }
    }
    return {
      word,
      example: example.slice(0, 5000),
      source_url: location.href,
      source_title: document.title,
      element_lang: elementLang.slice(0, 20),
      hint: document.documentElement.lang,
    };
  }

  function speakWord(word, lang) {
    if (!('speechSynthesis' in window) || !word) return;
    speechSynthesis.cancel();
    const u = new SpeechSynthesisUtterance(word);
    u.lang = {en: 'en-US', fr: 'fr-FR', de: 'de-DE'}[lang] || 'en-US';
    u.rate = 0.9;
    speechSynthesis.speak(u);
  }

  function createLogoSvg() {
    const svgNS = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(svgNS, 'svg');
    svg.setAttribute('width', '16');
    svg.setAttribute('height', '16');
    svg.setAttribute('viewBox', '0 0 48 48');
    svg.setAttribute('aria-hidden', 'true');
    const rect = document.createElementNS(svgNS, 'rect');
    rect.setAttribute('x', '2');
    rect.setAttribute('y', '2');
    rect.setAttribute('width', '44');
    rect.setAttribute('height', '44');
    rect.setAttribute('rx', '12');
    rect.setAttribute('fill', '#8ce5c4');
    const path = document.createElementNS(svgNS, 'path');
    path.setAttribute('d', 'M13 14l9 3v19l-9-3zm13 3l10-3v19l-10 3z');
    path.setAttribute('fill', '#10372b');
    svg.append(rect, path);
    return svg;
  }

  async function safeSendMessage(payload) {
    try {
      if (!chrome?.runtime?.id) {
        return {ok: false, invalidated: true, error: 'Extension updated — refresh this tab to continue.'};
      }
      const res = await chrome.runtime.sendMessage(payload);
      if (chrome.runtime.lastError) {
        const msg = chrome.runtime.lastError.message || '';
        const inv = msg.includes('Extension context invalidated') || msg.includes('Receiving end does not exist');
        return {ok: false, invalidated: inv, error: inv ? 'Extension updated — refresh this tab to continue.' : msg};
      }
      return res || {ok: false, error: 'No response from extension.'};
    } catch (err) {
      const msg = String(err?.message || err || '');
      const inv = msg.includes('Extension context invalidated') || msg.includes('Receiving end does not exist');
      return {ok: false, invalidated: inv, error: inv ? 'Extension updated — refresh this tab to continue.' : msg};
    }
  }

  if (!window.__lexilearnInstalled) {
    window.__lexilearnInstalled = true;

    let host, root, iconBtn, card, wordEl, langSelect, speakBtn, transEl, exampleEl, statusEl, retryBtn, addBtn;
    let pending = null, prepared = null, enabled = true, saving = false, cardOpen = false, hideTimer;

    const isVisible = () => host && host.style.display !== 'none';

    const hide = () => {
      clearTimeout(hideTimer);
      cardOpen = false;
      saving = false;
      if (host) host.style.setProperty('display', 'none', 'important');
      if (card) card.style.display = 'none';
      if (iconBtn) iconBtn.style.display = 'grid';
    };

    function clampPosition(anchorRect, width, height) {
      const left = Math.max(8, Math.min(window.innerWidth - width - 8, anchorRect.right + 6));
      const top = anchorRect.bottom + 6 + height > window.innerHeight - 8
        ? Math.max(8, anchorRect.top - height - 6)
        : Math.max(8, anchorRect.bottom + 6);
      host.style.setProperty('left', `${left}px`, 'important');
      host.style.setProperty('top', `${top}px`, 'important');
    }

    function ensureUI() {
      if (host) return;
      host = document.createElement('div');
      host.style.cssText = 'all:initial;position:fixed !important;z-index:2147483647 !important;display:none !important;visibility:visible !important;opacity:1 !important;pointer-events:auto !important;';
      root = host.attachShadow({mode: 'closed'});

      const style = document.createElement('style');
      style.textContent = `
        *{box-sizing:border-box;font-family:system-ui,-apple-system,"Segoe UI",sans-serif;}
        .lexi-icon{
          width:26px;height:26px;padding:0;display:grid;place-items:center;
          border:1px solid #8ce5c4;border-radius:8px;
          background:#132a25;color:#e6fff7;cursor:pointer;
          box-shadow:0 4px 14px rgba(0,0,0,.35);transition:transform .12s;
        }
        .lexi-icon:hover{transform:scale(1.08);}
        .lexi-icon:focus-visible,.lexi-btn:focus-visible,.lexi-close:focus-visible,.lexi-speak:focus-visible{outline:2px solid #8ce5c4;outline-offset:2px;}
        .lexi-card{
          width:256px;max-width:calc(100vw - 16px);
          background:#131c1f;color:#e9f1ef;
          border:1px solid #2a393e;border-radius:12px;
          padding:11px 12px;box-shadow:0 12px 32px rgba(0,0,0,.45);
          font-size:12px;line-height:1.4;
        }
        .lexi-head{display:flex;align-items:center;gap:6px;margin-bottom:6px;}
        .lexi-word{font-size:14px;font-weight:700;flex:1;overflow-wrap:anywhere;color:#fff;}
        .lexi-speak,.lexi-close{
          width:22px;height:22px;border:0;border-radius:6px;
          background:transparent;color:#9bafb0;cursor:pointer;font-size:13px;padding:0;
        }
        .lexi-speak:hover,.lexi-close:hover{background:#1f2c30;color:#fff;}
        .lexi-meta{display:flex;align-items:center;gap:6px;margin-bottom:8px;}
        .lexi-lang{
          background:#192326;color:#8ce5c4;border:1px solid #2a393e;
          border-radius:6px;padding:2px 6px;font-size:11px;font-weight:600;
        }
        .lexi-trans{
          background:#192326;border:1px solid #243338;border-radius:8px;
          padding:8px 10px;margin-bottom:8px;font-size:15px;color:#e9f1ef;
          overflow-wrap:anywhere;min-height:34px;
        }
        .lexi-trans.muted{color:#9bafb0;font-style:italic;font-size:12px;}
        .lexi-example{
          font-size:11px;color:#9bafb0;margin-bottom:8px;overflow-wrap:anywhere;
          display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;
        }
        .lexi-foot{display:flex;align-items:center;justify-content:space-between;gap:8px;}
        .lexi-status{font-size:11px;color:#9bafb0;flex:1;}
        .lexi-status.ok{color:#8ce5c4;font-weight:600;}
        .lexi-status.err{color:#ffb7ae;}
        .lexi-btn{
          border:0;border-radius:8px;padding:6px 12px;
          background:#8ce5c4;color:#10372b;font-weight:700;font-size:12px;
          cursor:pointer;white-space:nowrap;
        }
        .lexi-btn:hover{filter:brightness(1.06);}
        .lexi-btn:disabled{opacity:.55;cursor:default;}
        .lexi-retry{
          border:1px solid #2a393e;border-radius:8px;padding:6px 9px;
          background:#192326;color:#e9f1ef;font-weight:600;font-size:11px;
          cursor:pointer;white-space:nowrap;
        }
        .lexi-retry:hover{background:#223034;}
        .lexi-retry:disabled{opacity:.55;cursor:default;}
      `;

      iconBtn = document.createElement('button');
      iconBtn.type = 'button';
      iconBtn.className = 'lexi-icon';
      iconBtn.title = 'LexiLearn — Translate to Arabic';
      iconBtn.setAttribute('aria-label', 'Open LexiLearn Arabic translation');
      iconBtn.append(createLogoSvg());
      iconBtn.addEventListener('mousedown', e => { e.preventDefault(); e.stopPropagation(); });
      iconBtn.addEventListener('pointerdown', e => { e.preventDefault(); e.stopPropagation(); });
      iconBtn.addEventListener('click', e => { e.stopPropagation(); openCard(); });

      card = document.createElement('div');
      card.className = 'lexi-card';
      card.style.display = 'none';
      card.addEventListener('pointerdown', e => e.stopPropagation());
      card.addEventListener('mousedown', e => e.stopPropagation());

      const head = document.createElement('div');
      head.className = 'lexi-head';
      wordEl = document.createElement('span');
      wordEl.className = 'lexi-word';
      wordEl.dir = 'auto';
      speakBtn = document.createElement('button');
      speakBtn.type = 'button';
      speakBtn.className = 'lexi-speak';
      speakBtn.title = 'Pronounce';
      speakBtn.setAttribute('aria-label', 'Pronounce word');
      speakBtn.textContent = '♪';
      speakBtn.addEventListener('click', () => speakWord(wordEl.textContent, langSelect.value));
      const closeBtn = document.createElement('button');
      closeBtn.type = 'button';
      closeBtn.className = 'lexi-close';
      closeBtn.title = 'Close';
      closeBtn.setAttribute('aria-label', 'Close');
      closeBtn.textContent = '×';
      closeBtn.addEventListener('click', hide);
      head.append(wordEl, speakBtn, closeBtn);

      const meta = document.createElement('div');
      meta.className = 'lexi-meta';
      langSelect = document.createElement('select');
      langSelect.className = 'lexi-lang';
      langSelect.setAttribute('aria-label', 'Detected source language');
      for (const [code, label] of [['en', 'EN'], ['fr', 'FR'], ['de', 'DE']]) {
        const opt = document.createElement('option');
        opt.value = code;
        opt.textContent = label;
        langSelect.append(opt);
      }
      langSelect.addEventListener('change', () => loadTranslation(langSelect.value));
      meta.append(langSelect);

      transEl = document.createElement('div');
      transEl.className = 'lexi-trans muted';
      transEl.dir = 'rtl';
      transEl.lang = 'ar';

      exampleEl = document.createElement('div');
      exampleEl.className = 'lexi-example';
      exampleEl.hidden = true;

      const foot = document.createElement('div');
      foot.className = 'lexi-foot';
      statusEl = document.createElement('span');
      statusEl.className = 'lexi-status';
      retryBtn = document.createElement('button');
      retryBtn.type = 'button';
      retryBtn.className = 'lexi-retry';
      retryBtn.textContent = 'Retry';
      retryBtn.hidden = true;
      retryBtn.addEventListener('click', () => loadTranslation(langSelect.value));
      addBtn = document.createElement('button');
      addBtn.type = 'button';
      addBtn.className = 'lexi-btn';
      addBtn.textContent = '+ Add';
      addBtn.addEventListener('click', commitCapture);
      foot.append(statusEl, retryBtn, addBtn);

      card.append(head, meta, transEl, exampleEl, foot);

      root.append(style, iconBtn, card);
      document.documentElement.append(host);
    }

    async function loadTranslation(overrideLang) {
      if (!pending) return;
      prepared = null;
      transEl.className = 'lexi-trans muted';
      transEl.dir = 'ltr';
      transEl.textContent = 'Translating…';
      statusEl.className = 'lexi-status';
      statusEl.textContent = '';
      retryBtn.hidden = true;
      retryBtn.disabled = true;
      addBtn.disabled = true;
      addBtn.textContent = '+ Add';

      const payload = overrideLang ? {...pending, language: overrideLang} : pending;
      const res = await safeSendMessage({type: 'PREPARE_CAPTURE', data: payload});

      if (!res.ok) {
        statusEl.className = 'lexi-status err';
        statusEl.textContent = res.error;
        transEl.className = 'lexi-trans muted';
        transEl.textContent = 'Translation unavailable';
        retryBtn.hidden = !!res.invalidated;
        retryBtn.disabled = !!res.invalidated;
        addBtn.disabled = !!res.invalidated;
        addBtn.textContent = 'Save draft';
        return;
      }

      prepared = res.data;
      langSelect.value = prepared.language;
      langSelect.title = prepared.confident
        ? 'Detected source language (click to correct if needed)'
        : 'Uncertain detection — verify source language';

      if (prepared.translation) {
        transEl.className = 'lexi-trans';
        transEl.dir = 'rtl';
        transEl.textContent = prepared.translation;
        retryBtn.hidden = true;
      } else {
        transEl.className = 'lexi-trans muted';
        transEl.dir = 'ltr';
        transEl.textContent = 'Translation unavailable';
        statusEl.className = 'lexi-status err';
        statusEl.textContent = prepared.translationNote || 'Translation unavailable';
        retryBtn.hidden = false;
        retryBtn.disabled = false;
      }

      if (prepared.example) {
        exampleEl.hidden = false;
        exampleEl.dir = 'auto';
        exampleEl.textContent = prepared.example;
      } else {
        exampleEl.hidden = true;
        exampleEl.textContent = '';
      }

      if (prepared.duplicate) {
        statusEl.className = 'lexi-status';
        statusEl.textContent = 'Already in vocabulary';
        retryBtn.hidden = true;
        addBtn.disabled = true;
        addBtn.textContent = 'Saved';
      } else {
        addBtn.disabled = false;
        addBtn.textContent = prepared.translation ? '+ Add' : 'Save draft';
      }
    }

    async function openCard() {
      if (!pending) return;
      cardOpen = true;
      iconBtn.style.display = 'none';
      card.style.display = 'block';
      wordEl.textContent = pending.word;

      const selection = window.getSelection();
      if (selection?.rangeCount) {
        clampPosition(selection.getRangeAt(0).getBoundingClientRect(), 256, 175);
      }

      await loadTranslation();
    }

    async function commitCapture() {
      if (saving || !pending) return;
      saving = true;
      retryBtn.hidden = true;
      addBtn.disabled = true;
      addBtn.textContent = 'Enriching…';
      statusEl.className = 'lexi-status';
      statusEl.textContent = 'Enriching with Gemini…';

      const res = await safeSendMessage({
        type: 'COMMIT_CAPTURE',
        data: {
          word: pending.word,
          language: langSelect.value,
          translation: prepared?.translation || '',
          translation_language: 'ar',
          example: pending.example || '',
          source_url: pending.source_url,
          source_title: pending.source_title,
        },
      });

      if (!res.ok) {
        statusEl.className = 'lexi-status err';
        statusEl.textContent = res.error;
        addBtn.disabled = !!res.invalidated;
        addBtn.textContent = prepared?.translation ? '+ Add' : 'Save draft';
        saving = false;
        return;
      }

      if (res.data?.duplicate) {
        statusEl.className = 'lexi-status';
        statusEl.textContent = 'Already saved';
        addBtn.textContent = 'Saved';
      } else if (res.data?.enriched) {
        if (res.data.entry?.translation) {
          transEl.className = 'lexi-trans';
          transEl.dir = 'rtl';
          transEl.textContent = res.data.entry.translation;
        }
        statusEl.className = 'lexi-status ok';
        statusEl.textContent = 'Saved & enriched';
        addBtn.textContent = '✓ Saved';
      } else if (res.data?.entry?.translation) {
        statusEl.className = 'lexi-status';
        statusEl.textContent = 'Saved (preview only)';
        addBtn.textContent = 'Saved';
      } else {
        statusEl.className = 'lexi-status';
        statusEl.textContent = 'Saved as draft';
        addBtn.textContent = 'Draft saved';
      }
      saving = false;
      hideTimer = setTimeout(hide, 1500);
    }

    function showIcon() {
      if (cardOpen || saving) return;
      if (!enabled) { hide(); return; }
      const selection = window.getSelection();
      if (!selection || !selection.rangeCount) { hide(); return; }
      const range = selection.getRangeAt(0);
      if (isEditableTarget(document.activeElement) || isEditableTarget(range.startContainer)) {
        hide();
        return;
      }
      const data = selectionData();
      if (!data.word || data.word.length > 200) { hide(); return; }

      let rect = range.getBoundingClientRect();
      if (!rect.width || !rect.height) {
        const rects = range.getClientRects();
        if (rects.length) rect = rects[0];
      }
      if (!rect.width || !rect.height) { hide(); return; }

      ensureUI();
      pending = data;
      prepared = null;
      card.style.display = 'none';
      iconBtn.style.display = 'grid';
      host.style.setProperty('display', 'block', 'important');
      clampPosition(rect, 26, 26);
    }

    let showTimer;
    function scheduleShow() {
      clearTimeout(showTimer);
      showTimer = setTimeout(showIcon, 15);
    }

    document.addEventListener('dblclick', e => {
      if (host && e.composedPath().includes(host)) return;
      scheduleShow();
    });
    document.addEventListener('mouseup', e => {
      if (host && e.composedPath().includes(host)) return;
      scheduleShow();
    });
    document.addEventListener('mousedown', e => {
      if (isVisible() && !e.composedPath().includes(host)) hide();
    });
    document.addEventListener('keyup', e => {
      if (e.key === 'Escape') hide();
      else if (!cardOpen && (e.shiftKey || e.key.startsWith('Arrow'))) scheduleShow();
    });
    document.addEventListener('selectionchange', () => {
      if (!cardOpen && !saving && !window.getSelection()?.toString().trim()) hide();
    });
    document.addEventListener('scroll', () => {
      if (!cardOpen && !saving) hide();
    }, true);

    if (chrome?.runtime?.id) {
      safeSendMessage({type: 'CONTENT_SETTINGS'})
        .then(r => { if (r.ok) enabled = r.data?.floating !== false; });
      try {
        chrome.storage.onChanged.addListener(() => {
          if (!chrome?.runtime?.id) return;
          safeSendMessage({type: 'CONTENT_SETTINGS'}).then(r => {
            if (r.ok) enabled = r.data?.floating !== false;
            if (!enabled) hide();
          });
        });
        chrome.runtime.onMessage.addListener(message => {
          if (message.type === 'FLOATING_STATE') {
            enabled = !!message.enabled;
            if (!enabled) hide();
          }
        });
      } catch { /* Ignore if context is already invalidated. */ }
    }
  }

  return selectionData();
})();

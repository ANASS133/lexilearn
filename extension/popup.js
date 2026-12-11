import {api, $, node, applySettings, notice} from './ui.js';
import {detectLanguage} from './model.js';
import {pronounce} from './speech.js';

let state;
let editing = null;
let deleteEntry = null;
const captureId = new URLSearchParams(location.search).get('capture');

const speak = (word, lang) => pronounce(word, lang, msg => notice(msg, true));

async function refresh() {
  state = await api('STATE');
  applySettings(state.settings);
  renderList();
}

function renderList() {
  const entries = [...state.entries].sort(
    (a, b) => (Date.parse(b.created_at) - Date.parse(a.created_at)) || a.id.localeCompare(b.id),
  );
  $('total').textContent = entries.length;
  const recent = $('recent');
  if (!entries.length) {
    const empty = node('div', undefined, 'empty');
    empty.append(
      node('strong', 'No words collected yet.'),
      node('p', 'Double-click any word on a webpage and click the LexiLearn icon to capture it.'),
    );
    recent.replaceChildren(empty);
    return;
  }

  recent.replaceChildren(...entries.slice(0, 8).map(entry => {
    const card = node('article', undefined, 'word-card');
    const head = node('div', undefined, 'word-head');
    const title = node('span', entry.word, 'word-name');
    title.dir = 'auto';

    const speaker = node('button', '♪', 'icon-button');
    speaker.title = 'Pronounce';
    speaker.setAttribute('aria-label', `Pronounce ${entry.word}`);
    speaker.addEventListener('click', () => speak(entry.word, entry.language));

    const editBtn = node('button', 'Edit', 'small');
    editBtn.addEventListener('click', () => startEdit(entry));

    let retryBtn = null;
    const needsTranslation = !String(entry.translation || '').trim();
    const needsExample = !String(entry.example || '').trim();
    if (needsTranslation || needsExample) {
      const label = needsTranslation ? 'Translate' : 'Enrich';
      retryBtn = node('button', label, 'small');
      retryBtn.addEventListener('click', () => action(async () => {
        retryBtn.disabled = true;
        retryBtn.textContent = '…';
        try {
          const updated = await api('ENRICH_ENTRY', {id: entry.id});
          await refresh();
          notice(`Enriched: ${updated.translation}`);
        } finally {
          retryBtn.disabled = false;
          retryBtn.textContent = label;
        }
      }));
    }

    const delBtn = node('button', '×', 'small');
    delBtn.title = 'Delete';
    delBtn.addEventListener('click', () => {
      deleteEntry = entry;
      $('delete-word').textContent = entry.word;
      $('delete-dialog').showModal();
    });

    head.append(title, node('span', entry.language, 'pill'), speaker, ...(retryBtn ? [retryBtn] : []), editBtn, delBtn);
    const trans = node('p', entry.translation || 'Untranslated draft', 'word-translation');
    trans.dir = 'auto';
    if (!entry.translation) trans.classList.add('hint');
    card.append(head, trans);
    return card;
  }));
}

function resetForm() {
  editing = null;
  $('quick-form').reset();
  $('form-heading').textContent = 'Quick manual word input';
  $('save').textContent = '+ Add';
  $('edit-actions').hidden = true;
}

function startEdit(entry) {
  editing = entry;
  $('word').value = entry.word;
  $('language').value = entry.language;
  $('translation').value = entry.translation || '';
  $('form-heading').textContent = 'Edit captured word';
  $('save').textContent = 'Save';
  $('edit-actions').hidden = false;
  $('word').focus();
}

async function action(fn) {
  try {
    await fn();
  } catch (e) {
    notice(e.message, true);
  }
}

$('cancel-edit').addEventListener('click', resetForm);

$('word').addEventListener('change', () => {
  if (state?.settings?.detect && !editing) {
    $('language').value = detectLanguage($('word').value, $('language').value);
  }
});

$('quick-form').addEventListener('submit', e => {
  e.preventDefault();
  action(async () => {
    $('save').disabled = true;
    try {
      const payload = {
        word: $('word').value,
        language: $('language').value,
        translation: $('translation').value,
        translation_language: editing?.translation_language || state.settings.target,
        example: editing?.example || '',
        notes: editing?.notes || '',
        source_url: editing?.source_url || '',
        source_title: editing?.source_title || '',
      };
      if (editing) {
        payload.id = editing.id;
        payload.updated_at = editing.updated_at;
      }
      await api('SAVE', {entry: payload});
      if (captureId) await api('DROP_CAPTURE', {id: captureId});
      resetForm();
      await refresh();
      notice('Saved.');
    } finally {
      $('save').disabled = false;
    }
  });
});

$('cancel-delete').addEventListener('click', () => $('delete-dialog').close());
$('confirm-delete').addEventListener('click', () => action(async () => {
  $('confirm-delete').disabled = true;
  try {
    await api('DELETE', {id: deleteEntry.id, updated_at: deleteEntry.updated_at});
    $('delete-dialog').close();
    await refresh();
    notice('Word deleted.');
  } finally {
    $('confirm-delete').disabled = false;
  }
}));

function offline() {
  $('offline').textContent = navigator.onLine ? '' : 'Offline';
}
window.addEventListener('online', offline);
window.addEventListener('offline', offline);

async function init() {
  await refresh();
  if (navigator.onLine) {
    api('SYNC').then(refresh).catch(() => {});
  }
  if (captureId) {
    const data = await api('READ_CAPTURE', {id: captureId});
    if (data?.word) {
      $('word').value = data.word;
      if (state.settings.detect) $('language').value = detectLanguage(data.word, data.hint);
    }
  }
  offline();
}

init().catch(e => notice(e.message, true));

chrome.storage.onChanged.addListener((changes, area) => {
  if (area !== 'local' || !changes.state || !state) return;
  const next = changes.state.newValue;
  if (!next) return;
  state = {
    ...state,
    entries: next.entries.filter(e => !e.deleted),
    settings: next.settings,
  };
  applySettings(state.settings);
  renderList();
});

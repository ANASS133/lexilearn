import {DEFAULTS, cleanEntry, detectLanguageWithConfidence, normalize} from './model.js';
import {schedule} from './review.js';
import {validateConfig, signInAnonymously, refreshSession, readVocabulary, writeVocabulary} from './supabase.js';
import {FIXED_TARGET_LANGUAGE, previewTranslateWithMyMemory, translateWordWithGemini} from './translation.js';

// Supabase-only mode: no local vocabulary storage. Only the anonymous auth session
// is cached in chrome.storage.session for the browser session.
let chain = Promise.resolve();
function serial(fn) { const next = chain.then(fn); chain = next.catch(() => {}); return next; }
const ready = chrome.storage.local.remove('state').catch(() => {});
let memSession = null;
async function load() {
  await ready;
  if (!memSession) {
    try {
      const {session} = await chrome.storage.session.get('session');
      if (session) memSession = session;
    } catch {}
  }
  return {
    version: 1,
    settings: {
      ...DEFAULTS,
      detect: true,
      floating: true,
      theme: 'dark',
      target: FIXED_TARGET_LANGUAGE,
      url: DEFAULTS.url,
      key: DEFAULTS.key,
      autoSync: true,
    },
    entries: [],
    session: memSession,
    owner: null,
    cloudStatus: 'Connected',
    cloudError: '',
  };
}
async function commit(state) {
  memSession = state.session || null;
  try { await chrome.storage.session.set({session: memSession}); } catch {}
}
function status(state) {
  if (!state.settings.url || !state.settings.key) return 'Local only';
  if (state.cloudError) return 'Sync error';
  if (!state.session) return 'Local only';
  if (state.entries.some(w => w.sync_status !== 'synced')) return 'Pending changes';
  return 'Connected';
}
function trusted(sender) { return sender.id === chrome.runtime.id && sender.url?.startsWith(chrome.runtime.getURL('')); }
async function floatingRegistration() {
  // Content script is registered declaratively in manifest.json; visibility
  // is controlled via CONTENT_SETTINGS and FLOATING_STATE messages.
}
async function capture(data) {
  const draft = {word:String(data.word || '').trim(), example:String(data.example || '').slice(0,5000),source_url:String(data.source_url || '').slice(0,4000),source_title:String(data.source_title || '').slice(0,500),hint:String(data.hint || '').slice(0,20),warning:String(data.warning || '').slice(0,300)};
  if (!draft.word) draft.warning = 'No selected text. You can enter a word manually.';
  if (draft.word.length > 200) { draft.word = ''; draft.warning = 'Selection is too long. Select a word or phrase up to 200 characters.'; }
  const id = crypto.randomUUID();
  await chrome.storage.session.set({['capture:'+id]:draft});
  await chrome.windows.create({url:chrome.runtime.getURL('popup.html')+'?capture='+id,type:'popup',width:410,height:690});
}
async function ensureAnonymousSession(state) {
  if (!state.settings.url || !state.settings.key) throw new Error('Enter your Supabase URL and publishable key in Settings.');
  if (!state.session) {
    state.session = await signInAnonymously(state.settings);
    await commit(state);
  } else {
    state.session = await refreshSession(state.settings, state.session);
    await commit(state);
  }
  return state.session;
}

async function sync(state) {
  if (!state.settings.url || !state.settings.key) throw new Error('Supabase is not configured.');
  await ensureAnonymousSession(state);
  const remote = await readVocabulary(state.settings, state.session);
  state.entries = remote.filter(r => !r.deleted).map(r => ({...r, sync_status: 'synced'}));
  state.cloudError = '';
  state.cloudStatus = 'Connected';
  return {status: 'Connected', error: ''};
}
async function handle(message, sender) {
  if (message.type === 'CONTENT_SETTINGS') { const s = await load(); return {floating:s.settings.floating}; }
  if (message.type === 'CAPTURE' && sender.tab && /^https?:\/\//.test(sender.url || '')) {
    // The sender supplies only untrusted text; no cloud or storage APIs are exposed to it.
    await capture({...message.data,source_url:sender.url,source_title:sender.tab.title || ''}); return {};
  }
  if (message.type === 'PREPARE_CAPTURE' && sender.tab && /^https?:\/\//.test(sender.url || '')) {
    const raw = message.data || {};
    const word = String(raw.word || '').trim().replace(/\s+/gu, ' ');
    const example = String(raw.example || '').slice(0, 5000);
    if (!word || word.length > 200) throw new Error('Select a word or phrase up to 200 characters.');
    return serial(async () => {
      const state = await load();
      state.settings = {...DEFAULTS, ...state.settings};
      let language = ['en', 'fr', 'de'].includes(raw.language) ? raw.language : '';
      let confident = true;

      if (!language) {
        const heuristic = detectLanguageWithConfidence({
          word,
          example,
          elementLang: String(raw.element_lang || ''),
          pageLang: String(raw.hint || ''),
        });
        language = heuristic.language;
        confident = heuristic.confident;
      }

      // Action 1 — Preview only: use MyMemory (never Gemini, no example generation).
      const preview = await previewTranslateWithMyMemory({word, language});
      const translation = preview.ok ? preview.translation : '';
      const translationNote = preview.ok ? '' : preview.unavailableReason;

      return {
        language,
        confident,
        translation_language: FIXED_TARGET_LANGUAGE,
        translation,
        example: '',
        example_ar: '',
        translationNote,
        duplicate: false,
      };
    });
  }
  if (message.type === 'COMMIT_CAPTURE' && sender.tab && /^https?:\/\//.test(sender.url || '')) {
    const raw = message.data || {};
    const word = String(raw.word || '').trim().replace(/\s+/gu, ' ');
    const context = String(raw.example || '').slice(0, 1000);
    const previewTranslation = String(raw.translation || '').trim().slice(0, 2000);
    if (!word || word.length > 200) throw new Error('Select a word or phrase up to 200 characters.');
    return serial(async () => {
      const state = await load();
      state.settings = {...DEFAULTS, ...state.settings, target: FIXED_TARGET_LANGUAGE};
      let language = ['en', 'fr', 'de'].includes(raw.language) ? raw.language : 'en';
      let translation = previewTranslation;
      let exampleOut = '';
      let exampleAr = '';
      let enriched = false;
      let enrichError = '';

      // Action 2 — Add Word: call Gemini ONLY after clicking + Add.
      try {
        const gem = await translateWordWithGemini({
          word,
          context,
          languageHint: language,
        });
        if (gem.ok) {
          language = gem.language || language;
          translation = gem.translation || previewTranslation;
          exampleOut = gem.example || '';
          exampleAr = gem.example_ar || '';
          enriched = Boolean(gem.translation && gem.example);
        } else {
          enrichError = gem.unavailableReason || 'Gemini enrichment unavailable.';
        }
      } catch (e) {
        enrichError = e?.message || 'Gemini enrichment unavailable.';
      }

      await ensureAnonymousSession(state);
      const entry = cleanEntry({
        word,
        language,
        translation,
        translation_language: FIXED_TARGET_LANGUAGE,
        example: exampleOut,
        notes: exampleAr,
        source_url: sender.url || '',
        source_title: sender.tab?.title || '',
      });
      const result = await writeVocabulary(state.settings, state.session, entry);
      if (result.conflict && result.reason === 'duplicate_word') {
        return {duplicate: true, enriched: false, entry: result.entry};
      }
      return {
        saved: true,
        duplicate: false,
        synced: true,
        enriched,
        enrichError,
        entry: result.entry || entry,
      };
    });
  }
  if (!trusted(sender)) throw new Error('This operation is restricted to extension pages.');
  if (message.type === 'READ_CAPTURE') return (await chrome.storage.session.get('capture:'+message.id))['capture:'+message.id] || null;
  if (message.type === 'DROP_CAPTURE') { await chrome.storage.session.remove('capture:'+message.id); return {}; }
  return serial(async () => {
    const state = await load();
    state.settings = {...DEFAULTS,...state.settings};
    if (message.type === 'STATE') {
      await sync(state);
      return {entries:state.entries, settings:state.settings, status:'Connected', cloudError:'', signedIn:!!state.session, user:state.session?.user?.email || '', redirect:chrome.identity.getRedirectURL('callback'), conflicts:[]};
    }
    if (message.type === 'SAVE') {
      await sync(state);
      const old = message.entry.id ? state.entries.find(e=>e.id===message.entry.id && !e.deleted) : null;
      if (message.entry.id && !old) throw new Error('This word was deleted. Reopen your vocabulary.');
      const entry = cleanEntry(message.entry, old);
      const result = await writeVocabulary(state.settings, state.session, entry);
      if (result.conflict && result.reason === 'duplicate_word') throw new Error('This word is already saved in this language. Edit it from Vocabulary.');
      return result.entry || entry;
    }
    if (message.type === 'DELETE' || message.type === 'REVIEW') {
      await sync(state);
      const existing = state.entries.find(e=>e.id===message.id && !e.deleted);
      if (!existing) throw new Error('This word no longer exists.');
      let updated = message.type === 'DELETE'
        ? {...existing, deleted: true, updated_at: new Date(Math.max(Date.now(), Date.parse(existing.updated_at)+1)).toISOString()}
        : schedule(existing, message.rating);
      let res;
      try {
        res = await writeVocabulary(state.settings, state.session, updated);
      } catch (e) {
        if (message.type === 'DELETE' && String(e.message || '').includes('Cloud row missing')) {
          return {};
        }
        throw e;
      }
      if (res?.conflict && res.reason === 'version_mismatch' && res.entry) {
        updated = message.type === 'DELETE'
          ? {...res.entry, deleted: true, updated_at: new Date(Math.max(Date.now(), Date.parse(res.entry.updated_at)+1)).toISOString()}
          : schedule(res.entry, message.rating);
        res = await writeVocabulary(state.settings, state.session, updated);
      }
      if (res?.conflict) throw new Error('Conflict while updating word. Try again.');
      return {};
    }
    if (message.type === 'SYNC') return sync(state);
    if (message.type === 'RESOLVE') {
      const entry = state.entries.find(e=>e.id===message.id && e.sync_status==='conflict');
      if (!entry?.conflict) throw new Error('Conflict no longer exists.');
      if (message.choice === 'cloud') {
        const remote=entry.conflict;
        if (!remote.deleted && state.entries.some(e=>!e.deleted && e.id!==entry.id && e.language===remote.language && normalize(e.word)===normalize(remote.word))) throw new Error('Cloud version duplicates another local word. Edit or delete that word first.');
        Object.assign(entry,remote,{sync_status:'synced'});
      } else if (message.choice === 'local') { entry.server_version=entry.conflict.server_version; entry.sync_status='pending'; entry.updated_at=new Date().toISOString(); }
      else throw new Error('Invalid conflict resolution.');
      delete entry.conflict; state.cloudError=''; await commit(state); return {};
    }
    if (message.type === 'TRANSLATE') {
      const res = await translateWordWithGemini({...(message.data || {})});
      if (!res.ok) throw new Error(res.unavailableReason || 'Translation unavailable.');
      return res.translation;
    }
    if (message.type === 'ENRICH_ENTRY') {
      await sync(state);
      const existing = state.entries.find(e => e.id === message.id && !e.deleted);
      if (!existing) throw new Error('This word no longer exists.');
      const hasTranslation = Boolean(String(existing.translation || '').trim());
      const hasExample = Boolean(String(existing.example || '').trim());
      if (hasTranslation && hasExample) return existing;
      const res = await translateWordWithGemini({
        word: existing.word,
        context: existing.example || '',
        languageHint: existing.language,
      });
      if (!res.ok) throw new Error(res.unavailableReason || 'Translation unavailable.');
      const updated = {
        ...existing,
        language: res.language || existing.language,
        translation: res.translation || existing.translation || '',
        translation_language: FIXED_TARGET_LANGUAGE,
        example: String(existing.example || '').trim() || res.example || '',
        notes: String(existing.notes || '').trim() || res.example_ar || '',
        updated_at: new Date(Math.max(Date.now(), Date.parse(existing.updated_at) + 1)).toISOString(),
      };
      const applied = await writeVocabulary(state.settings, state.session, updated);
      if (applied.conflict && applied.reason === 'duplicate_word') {
        throw new Error('This word already exists in the detected language.');
      }
      return applied.entry || updated;
    }
    throw new Error('Unknown extension operation.');
  });
}
function maybeSync(state) {
  if (!state.settings.autoSync || !state.settings.url || !state.settings.key) return;
  chrome.alarms.create('lexilearn-sync', {delayInMinutes: .5, periodInMinutes: 5});
  queueMicrotask(() => {
    serial(async () => {
      const latest = await load();
      if (latest.settings.autoSync && latest.settings.url && latest.settings.key) {
        await sync(latest);
      }
    }).catch(() => {});
  });
}
chrome.runtime.onMessage.addListener((message,sender,reply) => {
  handle(message,sender).then(data=>reply({ok:true,data})).catch(e=>reply({ok:false,error:e.message || 'Operation failed.'})); return true;
});
chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll().then(()=>chrome.contextMenus.create({id:'lexilearn-add',title:'Add to LexiLearn',contexts:['selection']}));
  serial(async()=>{const state=await load();await commit(state);maybeSync(state);}).catch(console.error);
});
chrome.runtime.onStartup.addListener(()=>serial(async()=>{const state=await load();maybeSync(state);}).catch(console.error));
chrome.alarms.onAlarm.addListener(alarm => { if (alarm.name==='lexilearn-sync') serial(async()=>{const state=await load();if(state.settings.autoSync && state.settings.url && state.settings.key) await sync(state);}).catch(console.error); });
chrome.contextMenus.onClicked.addListener((info,tab) => {
  if (info.menuItemId!=='lexilearn-add') return;
  (async()=>{
    let data = {word:info.selectionText || '',source_url:info.frameUrl || tab?.url || '',source_title:tab?.title || ''};
    if (/^https?:\/\//.test(tab?.url || '')) {
      try {
        const result=await chrome.scripting.executeScript({target:{tabId:tab.id,frameIds:[info.frameId || 0]},files:['content.js']});
        const context=result[0]?.result;
        if (context?.word?.trim()===data.word.trim()) data={...data,...context};
      } catch { data.warning='Sentence context is unavailable on this page. You can still save the selected word.'; }
    } else { data.source_url='';data.warning='This browser page does not support context capture. Enter or review your word below.'; }
    await capture(data);
  })().catch(console.error);
});

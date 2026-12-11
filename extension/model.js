export const DEFAULTS = Object.freeze({target: 'ar', interface: 'en', detect: true, floating: true, theme: 'dark', url: 'https://jmrmeeybsfjvwlpwzknb.supabase.co', key: 'sb_publishable_YAahQmRPMP1Cm3AdrRYaFw_4Ho3tmOA', autoSync: true, translation: false, provider: 'google'});
export const LANGUAGES = {en: 'English', fr: 'Français', de: 'Deutsch'};
export function normalize(word) { return word.normalize('NFKC').trim().replace(/\s+/gu, ' ').toLocaleLowerCase(); }
function scoreText(text) {
  const raw = String(text || '');
  const lower = ` ${raw.toLowerCase()} `;
  const scores = {
    en: 0,
    fr: (/[àâçéèêëîïôœùûÿ]/iu.test(raw) ? 4 : 0) + (/\b(?:l'|d'|qu'|n'|c'|j'|s')[a-zàâçéèêëîïôœùûÿ]+/iu.test(raw) ? 4 : 0),
    de: (/[äöüß]/iu.test(raw) ? 5 : 0) + (/(?:ung|heit|keit|schaft|chen|lein)\b/iu.test(raw) ? 2 : 0),
  };
  if (/\b\w+(?:n't|'re|'ve|'ll|'d)\b/i.test(raw) || /\bth(?:e|is|at|ese|ose|ere|eir|ey|with)\b/i.test(raw)) scores.en += 2;
  const common = {
    en: ['the','and','with','this','that','is','are','was','were','of','to','in','for','on','from','have','has','will','would','could','should','nevertheless'],
    fr: ['le','la','les','des','une','un','du','au','aux','avec','est','sont','dans','pour','sur','par','pas','qui','que','bonjour','néanmoins','mais','ou','et'],
    de: ['der','die','das','den','dem','des','ein','eine','einen','einem','und','ist','sind','mit','für','auf','aus','nicht','auch','noch','hallo','trotzdem','aber','oder'],
  };
  for (const [lang, list] of Object.entries(common)) {
    for (const w of list) {
      if (lower.includes(` ${w} `)) scores[lang] += 2;
    }
  }
  return scores;
}

export function detectLanguageWithConfidence({word = '', example = '', elementLang = '', pageLang = ''} = {}) {
  const totals = {en: 0, fr: 0, de: 0};
  const sentence = String(example || '').trim();
  const token = String(word || '').trim();

  // Prioritize surrounding sentence over isolated single-word heuristics.
  if (sentence.length > token.length + 4) {
    const s = scoreText(sentence);
    for (const k of ['en', 'fr', 'de']) totals[k] += s[k] * 2;
  }
  const w = scoreText(token);
  for (const k of ['en', 'fr', 'de']) totals[k] += w[k];

  const elem = String(elementLang || '').slice(0, 2).toLowerCase();
  const page = String(pageLang || '').slice(0, 2).toLowerCase();
  if (Object.hasOwn(LANGUAGES, elem)) totals[elem] += 3;
  if (Object.hasOwn(LANGUAGES, page)) totals[page] += 1;

  const ranked = Object.entries(totals).sort((a, b) => b[1] - a[1]);
  const [bestLang, bestScore] = ranked[0];
  const secondScore = ranked[1][1];
  const confident = bestScore >= 4 && (bestScore - secondScore) >= 2;
  const fallback = Object.hasOwn(LANGUAGES, elem) ? elem : (Object.hasOwn(LANGUAGES, page) ? page : 'en');
  return {
    language: bestScore > 0 ? bestLang : fallback,
    confident,
  };
}

export function detectLanguage(text, hint = '') {
  return detectLanguageWithConfidence({word: text, pageLang: hint}).language;
}
export function cleanEntry(input, previous) {
  const word = String(input.word || '').trim().replace(/\s+/gu, ' ');
  if (!word || word.length > 200) throw new Error('Enter a word or short phrase (up to 200 characters).');
  if (!Object.hasOwn(LANGUAGES, input.language)) throw new Error('Choose English, French, or German.');
  if (!['en','fr','de','ar'].includes(input.translation_language)) throw new Error('Invalid translation language.');
  let url = String(input.source_url || '').trim();
  if (url && !/^https?:\/\//i.test(url)) throw new Error('Source URL must start with https:// or http://.');
  if (url) url = new URL(url).href;
  const now = new Date(Math.max(Date.now(), previous ? Date.parse(previous.updated_at)+1 : 0)).toISOString();
  return {...(previous || {id: crypto.randomUUID(), created_at: now, review_count: 0, repetitions: 0, interval_days: 0, ease_factor: 2.5, next_review_at: now, server_version: 0}),
    word, language: input.language, translation: String(input.translation || '').trim().slice(0,2000), translation_language: input.translation_language,
    example: String(input.example || '').slice(0,5000), notes: String(input.notes || '').slice(0,5000), source_url: url.slice(0,4000), source_title: String(input.source_title || '').slice(0,500), updated_at: now, sync_status: 'pending', deleted: false};
}

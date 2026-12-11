export const FIXED_TARGET_LANGUAGE = 'ar';

/**
 * Action 1 (Preview only): Translates a selected word into Arabic via MyMemory.
 * Never calls Gemini and never generates example sentences.
 */
export async function previewTranslateWithMyMemory({word, language}) {
  const text = String(word || '').trim();
  const lang = ['en', 'fr', 'de'].includes(language) ? language : '';
  if (!text || text.length > 200 || !lang) {
    return {ok: false, translation: '', unavailableReason: 'Unsupported input.'};
  }

  const url = new URL('https://api.mymemory.translated.net/get');
  url.searchParams.set('q', text);
  url.searchParams.set('langpair', `${lang}|${FIXED_TARGET_LANGUAGE}`);

  let response;
  try {
    response = await fetch(url.href, {
      method: 'GET',
      credentials: 'omit',
      cache: 'no-store',
      signal: AbortSignal.timeout(8000),
    });
  } catch {
    return {ok: false, translation: '', unavailableReason: 'Preview unavailable (offline or timeout).'};
  }

  if (response.status === 429) {
    return {ok: false, translation: '', unavailableReason: 'MyMemory rate limit reached.'};
  }
  if (!response.ok) {
    return {ok: false, translation: '', unavailableReason: `Preview unavailable (${response.status}).`};
  }

  let data = null;
  try {
    data = await response.json();
  } catch {
    return {ok: false, translation: '', unavailableReason: 'Invalid preview response.'};
  }

  let translated = String(data?.responseData?.translatedText || '').trim();
  const statusNum = Number(data?.responseStatus);
  if (statusNum === 429 || translated.toUpperCase().includes('MYMEMORY WARNING')) {
    return {ok: false, translation: '', unavailableReason: 'MyMemory rate limit reached.'};
  }
  const hasArabic = s => /[\u0600-\u06FF]/.test(s);
  if ((!translated || translated.toLowerCase() === text.toLowerCase() || !hasArabic(translated)) && Array.isArray(data?.matches)) {
    const bestMatch = data.matches
      .map(m => ({text: String(m?.translation || '').trim(), q: Number(m?.quality) || 0}))
      .filter(m => m.text && m.text.toLowerCase() !== text.toLowerCase() && hasArabic(m.text))
      .sort((a, b) => b.q - a.q)[0];
    if (bestMatch) translated = bestMatch.text;
  }
  if (statusNum !== 200 || !translated || translated.toLowerCase() === text.toLowerCase()) {
    return {ok: false, translation: '', unavailableReason: 'Translation unavailable.'};
  }

  return {
    ok: true,
    translation: translated.slice(0, 2000),
    unavailableReason: '',
  };
}

const SYSTEM_INSTRUCTION = `You are a multilingual vocabulary assistant for LexiLearn.
Analyze the supplied word or short phrase.
Detect whether its language is English (en), French (fr), or German (de).
Translate it accurately into Modern Standard Arabic (ar).
Generate one short, natural, grammatically correct example sentence in the detected source language.
Translate the example sentence accurately into Arabic.
Use supplied context to disambiguate meanings.
Return only valid JSON matching the specified schema.`;

const RESPONSE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    word: {type: 'STRING'},
    language: {type: 'STRING', enum: ['en', 'fr', 'de']},
    translation: {type: 'STRING'},
    translation_language: {type: 'STRING', enum: ['ar']},
    example: {type: 'STRING'},
    example_ar: {type: 'STRING'},
    confidence: {type: 'STRING', enum: ['high', 'medium', 'low']},
  },
  required: [
    'word',
    'language',
    'translation',
    'translation_language',
    'example',
    'example_ar',
    'confidence',
  ],
};

let envCache = null;

function parseEnvText(raw) {
  const out = {};
  for (const line of String(raw || '').split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;
    const eq = trimmed.indexOf('=');
    if (eq <= 0) continue;
    const key = trimmed.slice(0, eq).trim();
    const val = trimmed.slice(eq + 1).trim().replace(/^['"]|['"]$/g, '');
    out[key] = val;
  }
  return out;
}

async function loadGeminiEnv() {
  if (envCache?.apiKey && envCache.apiKey !== 'YOUR_GEMINI_API_KEY') return envCache;
  for (const file of ['.env', 'env-config.json']) {
    try {
      const res = await fetch(chrome.runtime.getURL(file), {cache: 'no-store'});
      if (!res.ok) continue;
      const parsed = file.endsWith('.json') ? await res.json() : parseEnvText(await res.text());
      const apiKey = String(parsed?.GEMINI_API_KEY || '').trim();
      const model = String(parsed?.GEMINI_MODEL || 'gemini-3.5-flash-lite').trim() || 'gemini-3.5-flash-lite';
      if (apiKey && apiKey !== 'YOUR_GEMINI_API_KEY') {
        envCache = {apiKey, model};
        return envCache;
      }
    } catch {
      // Try next source.
    }
  }
  return {apiKey: '', model: 'gemini-3.5-flash-lite'};
}

async function callGeminiDirect(apiKey, model, text, context, languageHint) {
  const promptParts = [`Word or phrase: "${text}"`];
  if (context) {
    promptParts.push(`Surrounding sentence context: "${String(context).slice(0, 1000)}"`);
  }
  if (['en', 'fr', 'de'].includes(languageHint)) {
    promptParts.push(`Optional language hint (verify independently): ${languageHint}`);
  }

  const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(apiKey)}`;
  const response = await fetch(endpoint, {
    method: 'POST',
    headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({
      systemInstruction: {parts: [{text: SYSTEM_INSTRUCTION}]},
      contents: [{role: 'user', parts: [{text: promptParts.join('\n')}]}],
      generationConfig: {
        temperature: 0.2,
        responseMimeType: 'application/json',
        responseSchema: RESPONSE_SCHEMA,
      },
    }),
    credentials: 'omit',
    cache: 'no-store',
    signal: AbortSignal.timeout(14000),
  });

  if (!response.ok) {
    let detail = '';
    try {
      const errBody = await response.json();
      detail = errBody?.error?.message || '';
    } catch {
      detail = '';
    }
    return {
      ok: false,
      status: response.status,
      unavailableReason: response.status === 429
        ? 'Gemini rate limit reached.'
        : detail || `Gemini API error (${response.status}).`,
    };
  }

  const payload = await response.json();
  const parts = Array.isArray(payload?.candidates?.[0]?.content?.parts)
    ? payload.candidates[0].content.parts
    : [];
  const textPart =
    parts.find((p) => p && p.thought !== true && typeof p.text === 'string' && p.text.trim()) ||
    parts.find((p) => p && typeof p.text === 'string' && p.text.trim());
  const rawText = String(textPart?.text || '').trim();
  if (!rawText) {
    return {ok: false, status: 502, unavailableReason: 'Gemini returned an empty response.'};
  }
  return {ok: true, data: JSON.parse(rawText)};
}

/**
 * Calls Google Gemini API directly using extension/.env (or env-config.json)
 * to detect source language (en | fr | de), translate to Arabic (ar), and
 * generate an example sentence + Arabic translation.
 */
export async function translateWordWithGemini({word, context = '', languageHint = ''}) {
  const text = String(word || '').trim();
  if (!text || text.length > 200) {
    return {ok: false, unavailableReason: 'Check word length (up to 200 characters).'};
  }

  const {apiKey, model} = await loadGeminiEnv();
  if (!apiKey || apiKey === 'YOUR_GEMINI_API_KEY') {
    return {ok: false, unavailableReason: 'Set GEMINI_API_KEY in extension/.env.'};
  }

  let result;
  try {
    result = await callGeminiDirect(apiKey, model, text, context, languageHint);
    if (!result.ok && result.status === 404 && model !== 'gemini-3.8-flash') {
      result = await callGeminiDirect(apiKey, 'gemini-3.8-flash', text, context, languageHint);
    }
  } catch {
    return {ok: false, unavailableReason: 'Translation unavailable (offline or timeout).'};
  }

  if (!result.ok) {
    return {ok: false, status: result.status, unavailableReason: result.unavailableReason};
  }

  const data = result.data;
  const language = String(data?.language || '').toLowerCase();
  const translation = String(data?.translation || '').trim().slice(0, 2000);
  if (!['en', 'fr', 'de'].includes(language) || !translation || translation.toLowerCase() === text.toLowerCase()) {
    return {ok: false, unavailableReason: 'No valid Arabic translation returned.'};
  }

  return {
    ok: true,
    language,
    translation,
    example: String(data?.example || '').trim().slice(0, 500),
    example_ar: String(data?.example_ar || '').trim().slice(0, 500),
    confidence: ['high', 'medium', 'low'].includes(data?.confidence) ? data.confidence : 'medium',
    unavailableReason: '',
  };
}

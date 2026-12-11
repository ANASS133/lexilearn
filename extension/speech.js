const audioCache = new Map();
let currentAudio = null;
let lastWord = '', lastAt = 0, lastSlow = false;

async function resolveHumanAudio(word, language) {
  const cleaned = String(word || '').trim();
  const head = cleaned.replace(/^(?:the|a|an|le|la|les|un|une|des|du|l'|d'|der|die|das|ein|eine)\s+/i, '').trim();
  if (!head || head.includes(' ')) return '';
  const key = `${language}:${head.toLowerCase()}`;
  if (audioCache.has(key)) return audioCache.get(key);

  let audioUrl = '';
  if (language === 'en') {
    try {
      const r = await fetch(`https://api.dictionaryapi.dev/api/v2/entries/en/${encodeURIComponent(head.toLowerCase())}`, {signal: AbortSignal.timeout(2500)});
      if (r.ok) {
        const d = await r.json();
        const first = d?.[0];
        audioUrl = first?.phonetics?.find(p => p.audio?.includes('-us.mp3'))?.audio ||
                   first?.phonetics?.find(p => p.audio?.startsWith('https://'))?.audio || '';
      }
    } catch {}
  }
  if (!audioUrl) {
    try {
      const r = await fetch(`https://en.wiktionary.org/api/rest_v1/page/media-list/${encodeURIComponent(head)}`, {signal: AbortSignal.timeout(2500)});
      if (r.ok) {
        const d = await r.json();
        const prefix = language + '-';
        const items = (d?.items || []).filter(i => i.type === 'audio' && i.original?.source);
        const match = items.find(i => String(i.title || '').toLowerCase().includes(prefix)) || items[0];
        if (match) {
          let src = match.original.source;
          if (src.startsWith('//')) src = 'https:' + src;
          audioUrl = src;
        }
      }
    } catch {}
  }
  audioCache.set(key, audioUrl);
  return audioUrl;
}

function selectBestVoice(voices, language) {
  const targetLocale = {en: 'en-us', fr: 'fr-fr', de: 'de-de', ar: 'ar-sa'}[language] || language;
  const candidates = voices.filter(v => v.lang.toLowerCase().replace('_', '-').startsWith(language));
  if (!candidates.length) return null;
  const score = v => {
    const name = v.name.toLowerCase();
    const loc = v.lang.toLowerCase().replace('_', '-');
    let s = 0;
    if (loc === targetLocale) s += 20;
    if (name.includes('natural') || name.includes('neural')) s += 50;
    if (name.includes('online') || !v.localService) s += 35;
    if (name.includes('google') || name.includes('microsoft')) s += 25;
    if (name.includes('premium') || name.includes('enhanced')) s += 20;
    return s;
  };
  return candidates.sort((a, b) => score(b) - score(a))[0];
}

function speakTtsFallback(trimmed, language, useSlow, onError) {
  if (!('speechSynthesis' in window)) { onError('Pronunciation is unavailable in this browser.'); return; }
  speechSynthesis.cancel();
  const utterance = new SpeechSynthesisUtterance(trimmed);
  utterance.lang = {en:'en-US',fr:'fr-FR',de:'de-DE'}[language] || 'en-US';
  const voices = speechSynthesis.getVoices();
  const voice = selectBestVoice(voices, language);
  if (voices.length && !voice) { onError('No voice for this language is installed. Add a voice in your system settings.'); return; }
  if (voice) utterance.voice = voice;
  utterance.rate = useSlow ? 0.72 : 0.92;
  utterance.volume = 1.0;
  utterance.onerror = e => { if (!['interrupted','canceled'].includes(e.error)) onError('Pronunciation is unavailable. Check installed system voices.'); };
  speechSynthesis.speak(utterance);
}

export function pronounce(word, language, onError) {
  const trimmed = String(word || '').trim();
  if (!trimmed) return;
  const now = Date.now();
  const useSlow = lastWord === trimmed && (now - lastAt) < 4000 && !lastSlow;
  lastWord = trimmed; lastAt = now; lastSlow = useSlow;
  try { currentAudio?.pause(); currentAudio = null; } catch {}
  if ('speechSynthesis' in window) speechSynthesis.cancel();

  if (!useSlow && !trimmed.includes(' ')) {
    resolveHumanAudio(trimmed, language).then(url => {
      if (url) {
        const audio = new Audio(url);
        currentAudio = audio;
        audio.play().catch(() => speakTtsFallback(trimmed, language, useSlow, onError));
      } else {
        speakTtsFallback(trimmed, language, useSlow, onError);
      }
    }).catch(() => speakTtsFallback(trimmed, language, useSlow, onError));
    return;
  }
  speakTtsFallback(trimmed, language, useSlow, onError);
}

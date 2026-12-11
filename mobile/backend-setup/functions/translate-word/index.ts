// Supabase Edge Function: translate-word
// Uses Google Gemini API (gemini-2.5-flash-lite with fallback to gemini-2.5-flash)
// to detect language (en | fr | de), translate to Arabic (ar), and generate
// a natural example sentence + Arabic translation.

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const SYSTEM_INSTRUCTION = `You are a multilingual vocabulary assistant for LexiLearn.
Analyze the supplied word or short phrase.
Detect whether its language is English, French, or German.
Translate it accurately into Modern Standard Arabic.
Generate one short, natural, grammatically correct example sentence in the detected source language.
Translate the example sentence accurately into Arabic.
Use supplied context to disambiguate meanings.
Do not invent unsupported factual details.
Return only valid JSON matching the specified schema.
If language detection is genuinely ambiguous, indicate uncertainty rather than pretending to be certain.`;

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

// Best-effort per-isolate sliding window rate limit (20 requests / 60s per user).
const RATE_WINDOW_MS = 60_000;
const RATE_MAX_REQUESTS = 20;
const rateBuckets = new Map<string, number[]>();

function isRateLimited(userId: string): boolean {
  const now = Date.now();
  const recent = (rateBuckets.get(userId) ?? []).filter((t) => now - t < RATE_WINDOW_MS);
  if (recent.length >= RATE_MAX_REQUESTS) {
    rateBuckets.set(userId, recent);
    return true;
  }
  recent.push(now);
  rateBuckets.set(userId, recent);
  return false;
}

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {...CORS_HEADERS, 'Content-Type': 'application/json; charset=utf-8'},
  });
}

async function verifySupabaseUser(req: Request): Promise<string | null> {
  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) return null;
  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const supabaseKey =
    Deno.env.get('SUPABASE_ANON_KEY') ??
    req.headers.get('apikey') ??
    '';
  if (!supabaseUrl || !supabaseKey) return null;

  try {
    const res = await fetch(`${supabaseUrl}/auth/v1/user`, {
      method: 'GET',
      headers: {
        Authorization: authHeader,
        apikey: supabaseKey,
      },
      signal: AbortSignal.timeout(6000),
    });
    if (!res.ok) return null;
    const user = await res.json();
    return typeof user?.id === 'string' ? user.id : null;
  } catch {
    return null;
  }
}

async function callGemini(
  apiKey: string,
  model: string,
  word: string,
  context: string,
  languageHint: string,
): Promise<{ok: true; data: Record<string, unknown>; model: string} | {ok: false; status: number; error: string}> {
  const userPromptParts = [`Word or phrase: "${word}"`];
  if (context) {
    userPromptParts.push(`Surrounding sentence context: "${context}"`);
  }
  if (['en', 'fr', 'de'].includes(languageHint)) {
    userPromptParts.push(`Optional language hint (verify independently): ${languageHint}`);
  }

  const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${encodeURIComponent(apiKey)}`;

  let res: Response;
  try {
    res = await fetch(endpoint, {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({
        systemInstruction: {parts: [{text: SYSTEM_INSTRUCTION}]},
        contents: [{role: 'user', parts: [{text: userPromptParts.join('\n')}]}],
        generationConfig: {
          temperature: 0.2,
          responseMimeType: 'application/json',
          responseSchema: RESPONSE_SCHEMA,
        },
      }),
      signal: AbortSignal.timeout(12_000),
    });
  } catch {
    return {ok: false, status: 504, error: 'Gemini request timed out or network failed.'};
  }

  if (res.status === 429) {
    return {ok: false, status: 429, error: 'Gemini rate limit or Free Tier quota exceeded.'};
  }
  if (res.status === 404) {
    return {ok: false, status: 404, error: `Gemini model ${model} unavailable.`};
  }
  if (!res.ok) {
    return {ok: false, status: 502, error: `Gemini API error (${res.status}).`};
  }

  let payload: Record<string, unknown>;
  try {
    payload = await res.json();
  } catch {
    return {ok: false, status: 502, error: 'Invalid JSON returned by Gemini API.'};
  }

  const candidates = payload?.candidates as Array<Record<string, unknown>> | undefined;
  const content = candidates?.[0]?.content as Record<string, unknown> | undefined;
  const parts = content?.parts as Array<Record<string, unknown>> | undefined;
  const rawText = typeof parts?.[0]?.text === 'string' ? parts[0].text.trim() : '';
  if (!rawText) {
    return {ok: false, status: 502, error: 'Gemini returned an empty response.'};
  }

  try {
    const parsed = JSON.parse(rawText) as Record<string, unknown>;
    return {ok: true, data: parsed, model};
  } catch {
    return {ok: false, status: 502, error: 'Gemini returned malformed JSON.'};
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', {headers: CORS_HEADERS});
  }
  if (req.method !== 'POST') {
    return jsonResponse({error: 'Method not allowed.'}, 405);
  }

  const userId = await verifySupabaseUser(req);
  if (!userId) {
    return jsonResponse({error: 'Valid Supabase session required.'}, 401);
  }

  if (isRateLimited(userId)) {
    return jsonResponse({error: 'Too many requests. Please wait a moment.'}, 429);
  }

  const geminiKey = Deno.env.get('GEMINI_API_KEY') ?? '';
  if (!geminiKey) {
    return jsonResponse({error: 'GEMINI_API_KEY secret is not configured.'}, 503);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return jsonResponse({error: 'Invalid JSON request body.'}, 400);
  }

  const word = String(body.word ?? '').trim().replace(/\s+/gu, ' ');
  if (!word || word.length > 200) {
    return jsonResponse({error: 'Provide a word or short phrase (1–200 characters).'}, 400);
  }
  const context = String(body.context ?? '').trim().replace(/\s+/gu, ' ').slice(0, 1000);
  const languageHint = String(body.language_hint ?? '').trim().toLowerCase();

  let result = await callGemini(geminiKey, 'gemini-2.5-flash-lite', word, context, languageHint);
  if (!result.ok && result.status === 404) {
    result = await callGemini(geminiKey, 'gemini-2.5-flash', word, context, languageHint);
  }
  if (!result.ok) {
    return jsonResponse({error: result.error}, result.status);
  }

  const d = result.data;
  const language = String(d.language ?? '').toLowerCase();
  const translation = String(d.translation ?? '').trim().slice(0, 2000);
  const example = String(d.example ?? '').trim().slice(0, 500);
  const exampleAr = String(d.example_ar ?? '').trim().slice(0, 500);
  const confidence = ['high', 'medium', 'low'].includes(String(d.confidence))
    ? String(d.confidence)
    : 'medium';

  if (!['en', 'fr', 'de'].includes(language)) {
    return jsonResponse({error: 'Unsupported source language detected.'}, 422);
  }
  if (!translation || translation.toLowerCase() === word.toLowerCase()) {
    return jsonResponse({error: 'Could not produce a valid Arabic translation.'}, 502);
  }

  return jsonResponse({
    word,
    language,
    translation,
    translation_language: 'ar',
    example,
    example_ar: exampleAr,
    confidence,
    model: result.model,
  });
});

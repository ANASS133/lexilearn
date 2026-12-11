// This module runs only in the trusted service worker. No SDK or remote scripts.
export function validateConfig(settings) {
  if (!settings.url && !settings.key) return;
  let url;
  try { url = new URL(settings.url); } catch { throw new Error('Enter a valid Supabase HTTPS URL.'); }
  if (url.protocol !== 'https:' || url.username || url.password || url.pathname !== '/' || url.search || url.hash) throw new Error('Supabase URL must be an HTTPS origin with no path or credentials.');
  // Accept only the modern public key format; legacy JWTs and secret keys are rejected.
  if (!/^sb_publishable_[A-Za-z0-9_-]+$/.test(settings.key)) throw new Error('Use a Supabase public publishable key (sb_publishable_…). Secret and service-role keys are never accepted.');
}
export async function request(settings, path, {token, method = 'GET', body} = {}) {
  validateConfig(settings);
  const origin = new URL(settings.url).origin;
  if (!await chrome.permissions.contains({origins: [origin+'/*']})) throw new Error('Grant access to your Supabase host in Settings.');
  let response;
  try {
    response = await fetch(origin + path, {method, headers: {apikey: settings.key, ...(token ? {Authorization: `Bearer ${token}`} : {}), ...(body ? {'Content-Type':'application/json'} : {})}, ...(body ? {body: JSON.stringify(body)} : {}), signal: AbortSignal.timeout(20000), cache:'no-store', credentials:'omit', redirect:'error'});
  } catch { throw new Error('Cloud unavailable or offline. Changes remain safely queued locally.'); }
  if (!response.ok) throw new Error(`Cloud request failed (${response.status}). Check authentication, schema, and RLS policies. Local changes are retained.`);
  if (response.status === 204) return null;
  return response.json();
}
export async function signIn(settings) {
  validateConfig(settings);
  const verifier = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(48)))).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)));
  const challenge = btoa(String.fromCharCode(...hash)).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
  const redirect = chrome.identity.getRedirectURL('callback');
  const authorize = new URL('/auth/v1/authorize', settings.url);
  authorize.search = new URLSearchParams({provider: settings.provider, redirect_to: redirect, code_challenge: challenge, code_challenge_method:'s256'}).toString();
  const result = await chrome.identity.launchWebAuthFlow({url: authorize.href, interactive: true});
  if (!result || new URL(result).origin !== new URL(redirect).origin || new URL(result).pathname !== new URL(redirect).pathname) throw new Error('Unexpected authentication redirect.');
  const code = new URL(result).searchParams.get('code');
  if (!code) throw new Error('Sign-in did not return an authorization code. Check the Supabase redirect allowlist.');
  const session = await request(settings, '/auth/v1/token?grant_type=pkce', {method:'POST', body:{auth_code:code, code_verifier:verifier}});
  const user = await request(settings, '/auth/v1/user', {token:session.access_token});
  return {...session, user, expires_at:Date.now() + session.expires_in*1000};
}
export async function signInAnonymously(settings) {
  validateConfig(settings);
  const res = await request(settings, '/auth/v1/signup', {method:'POST', body:{}});
  if (!res?.access_token) throw new Error('Enable Anonymous Sign-Ins in Supabase Authentication Providers.');
  const user = res.user || await request(settings, '/auth/v1/user', {token:res.access_token});
  return {...res, user, expires_at:Date.now() + res.expires_in*1000};
}
export async function refreshSession(settings, session) {
  if (!session) throw new Error('Sign in to Supabase in Settings first.');
  if (session.expires_at > Date.now()+60000) return session;
  const fresh = await request(settings, '/auth/v1/token?grant_type=refresh_token', {method:'POST',body:{refresh_token:session.refresh_token}});
  return {...fresh, expires_at:Date.now()+fresh.expires_in*1000};
}
export async function readVocabulary(settings, session) {
  const result = [];
  for (let offset = 0; ; offset += 500) {
    const page = await request(settings, `/rest/v1/vocabulary?select=*&order=id&limit=500&offset=${offset}`, {token:session.access_token});
    result.push(...page);
    if (page.length < 500) return result;
  }
}
// RPC contract in cloud-contract.sql / 001_lexilearn_sync_contract.sql: transactional compare-and-swap, including tombstones.
export async function writeVocabulary(settings, session, entry) {
  const {sync_status, conflict, user_id, ...payload} = entry;
  try {
    return await request(settings, '/rest/v1/rpc/lexilearn_apply', {method:'POST',token:session.access_token,body:{p_entry:payload,p_expected_version:entry.server_version || 0}});
  } catch (e) {
    if (String(e.message).includes('(404)')) {
      throw new Error('Database RPC lexilearn_apply is missing. Run mobile/backend-setup/001_lexilearn_sync_contract.sql in Supabase SQL Editor.');
    }
    throw e;
  }
}
